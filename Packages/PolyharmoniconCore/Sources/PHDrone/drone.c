/*
 * DRONE engine core. See include/ph_drone.h for the contract and linux/DRONE_DSP_RESEARCH.md
 * for the design, numbers and credits. Our own code throughout.
 *
 * Signal path (everything up to the decimator runs at 2× the host rate):
 *   5 voices × (2 PolyBLEP saws, detuned by a tempo-locked beat, sharing one drift walk)
 *     → equal-power pans orbiting the stereo field (SWIRL)
 *   + 5 sympathetic Karplus–Strong strings tuned to the voices, excited by the voices and by
 *     gusty AIR noise, with an asymmetric jawari bridge in the loop (BUZZ)
 *   + a little AIR straight out
 *   → drive → 12 dB TPT state-variable filter (LP / BP) with saturating integrators, L and R
 *   → half-band FIR decimator (31 taps, windowed sinc built in create)
 *   + Shepard–Risset rise / fall layer (sines, host rate) on a climb
 *   × level → C¹ soft ceiling (±2) → ADDED into mid / side.
 */
#include "ph_drone.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define NV        5            /* voices                                   */
#define STR_LEN   8192         /* per-string delay (power of two)          */
#define STR_MASK  (STR_LEN - 1)
#define HB_TAPS   31           /* half-band decimator length               */
#define CTRL      16           /* host-rate frames per control update      */
#define RISE_OCT  8            /* octaves spanned by the rise envelope     */
#define RISE_PC   6            /* pitch classes in the rise                */
#define SIN_N     4096
#define TWO_PI    6.283185307179586
#define PH_PI     3.141592653589793

static const float JI[12] = {   /* just ratios above the chord root (5-limit) */
    1.0f, 16.0f/15.0f, 9.0f/8.0f, 6.0f/5.0f, 5.0f/4.0f, 4.0f/3.0f,
    45.0f/32.0f, 3.0f/2.0f, 8.0f/5.0f, 5.0f/3.0f, 9.0f/5.0f, 15.0f/8.0f };
static const float riseNorm[RISE_PC + 1] = { 0, 1.5f, 1.2f, 1.0f, 0.85f, 0.75f, 0.68f };  /* ~ equal loudness for 1…6 pitch classes */
static const float BEAT_DIV[6] = { 0.0f, 0.25f, 0.5f, 1.0f, 2.0f, 4.0f };  /* beats per quarter */

typedef struct {
    float pitch;        /* current centre pitch, MIDI semitones (gliding)  */
    float from, to;     /* glide endpoints                                 */
    float prog;         /* glide progress 0…1                              */
    float targetHz;     /* JI frequency of `to`                            */
    float jiCents;      /* JI correction of `to` relative to 12-TET        */
    float jiFrom;       /* JI correction of `from`                         */
    float phA, phB;     /* saw phases                                      */
    float drift, driftTarget;
    float hz;           /* current centre frequency (for strings / debug)  */
} Voice;

typedef struct {
    float *buf;
    int    w;
    float  lp;          /* loop damping state */
    float  dc;          /* DC blocker state   */
    float  dcx;
    float  len;         /* delay in 2× samples */
    float  fb;          /* loop gain per pass (sets the ring time) */
    float  pan;
} Str;

typedef struct { float s1, s2; } SVF;

/* LEAD: one monophonic voice, two oscillators (A, B) on the same note. */
typedef struct {
    int   gate;
    float note;         /* the note asked for (MIDI)                          */
    float target;       /* note + its pure-tuning correction (MIDI)           */
    float pitch;        /* current (gliding) pitch, MIDI                      */
    float vel, velT;
    float env;
    float phA, phB, phS; /* A, B (master), S = A's synced phase               */
    float driftA, driftB, dTA, dTB;
    float hzA, hzB;
    float gl, gr;       /* pan gains (control rate)                           */
    float incA, incB0, incS, idx;   /* phase increments at the 2× rate + FM index (control rate) */
    float dcx, dcy;     /* DC blocker (the windowed sync under FM is not zero-mean) */
    float hist[HB_TAPS * 2];        /* 4× → 2× half-band history */
    int   hpos;
    int   fresh;        /* first note after silence: land, don't glide        */
} Lead;

struct PHDrone {
    double sr, sr2;     /* host and internal (2×) rates */
    PHDroneParams p;
    double bpm;
    Voice  v[NV];
    Str    str[NV];
    SVF    fl, fr;
    float  cutSm;       /* smoothed cutoff (Hz)  */
    float  g, k;        /* filter coefficients   */
    float  env;         /* amp envelope 0…1      */
    int    gate;
    int    hasChord;
    int    rootPC;      /* the held chord's root (pure-tuning reference), −1 none */
    Lead   lead;
    int    sounding;    /* voices have been heard since the last silence */
    float  orbit;       /* swirl phase, turns    */
    float  gust, gustTarget, gustTimer;
    float  airLP, airHP, airLP2, airHP2;
    uint32_t rng;
    float  hb[HB_TAPS];
    float  histL[HB_TAPS * 2], histR[HB_TAPS * 2];
    int    hpos;
    float *sinTab;
    /* rise */
    int    riseOn, riseDir;
    float  riseT, riseDur, risePos;     /* seconds, seconds, octaves moved */
    int    risePCn;
    float  risePC[RISE_PC];
    float  risePh[RISE_PC][RISE_OCT];
    float  riseInc[RISE_PC][RISE_OCT];
    float  riseAmp[RISE_PC][RISE_OCT];
    float  peak;        /* output peak of the last block (idle detection) */
    int    ctr;         /* control countdown */
    int    active;
};

/* ---------------------------------------------------------------- helpers */

static inline float clampf(float x, float a, float b) { return x < a ? a : (x > b ? b : x); }
static inline float fin(float x) { return isfinite(x) ? x : 0.0f; }
static inline uint32_t xs(uint32_t *s) { uint32_t x = *s; x ^= x << 13; x ^= x >> 17; x ^= x << 5; *s = x; return x; }
static inline float rnd(uint32_t *s) { return (float)(xs(s) >> 8) * (1.0f / 8388608.0f) * 2.0f - 1.0f; }  /* −1…1 */
static inline float mtof(float m) { return 440.0f * powf(2.0f, (m - 69.0f) / 12.0f); }
static inline float sat(float x) {                         /* smooth tanh-like, C¹, bounded */
    x = clampf(x, -3.0f, 3.0f);
    return x * (27.0f + x * x) / (27.0f + 9.0f * x * x);
}
static inline float polyblep(float t, float dt) {
    if (t < dt) { t /= dt; return t + t - t * t - 1.0f; }
    if (t > 1.0f - dt) { t = (t - 1.0f) / dt; return t * t + t + t + 1.0f; }
    return 0.0f;
}
static inline float saw(float ph, float inc) { return 2.0f * ph - 1.0f - polyblep(ph, inc); }
static inline float smoothstep(float x) { return x * x * (3.0f - 2.0f * x); }
static inline float flush(float x) { return fabsf(x) < 1e-15f ? 0.0f : x; }
static inline float sinLook(const float *tab, float ph) {   /* ph in turns, 0…1 */
    float f = ph * SIN_N; int i = (int)f; float fr = f - i; i &= SIN_N - 1;
    return tab[i] + (tab[(i + 1) & (SIN_N - 1)] - tab[i]) * fr;
}
/* LEAD wave: sine (0) → band-limited saw (0.5) → band-limited square (1), roughly loudness-matched. */
static inline float leadWave(const float *tab, float ph, float inc, float m) {
    if (m <= 0.5f) {
        float s = sinLook(tab, ph);
        if (m < 1e-4f) return s;
        return s + 2.0f * m * (-saw(ph, inc) - s);         /* falling saw: its fundamental is in phase with the sine */
    }
    float x = 2.0f * (m - 0.5f);
    float sw = -saw(ph, inc);
    float ph2 = ph + 0.5f; if (ph2 >= 1.0f) ph2 -= 1.0f;
    float sq = (ph < 0.5f ? 1.0f : -1.0f) + polyblep(ph, inc) - polyblep(ph2, inc);
    return (sw + x * (sq - sw)) * (1.0f - 0.28f * x);
}

/* ------------------------------------------------------------------ maps */

float ph_drone_glide_seconds(float x)  { x = clampf(x, 0, 1); return x < 0.005f ? 0.0f : 0.02f * powf(400.0f, x); }   /* 0 = OFF: chords change at once */
float ph_drone_attack_seconds(float x) { return 0.005f * powf(4000.0f, clampf(x, 0, 1)); }
float ph_drone_release_seconds(float x){ return 0.05f * powf(600.0f, clampf(x, 0, 1)); }
float ph_drone_cut_hz(float x)         { return 40.0f * powf(2.0f, 9.0f * clampf(x, 0, 1)); }
float ph_drone_air_rate_hz(float x)    { return 0.05f * powf(60.0f, clampf(x, 0, 1)); }
int   ph_drone_beat_step(float x)      { int s = (int)lrintf(clampf(x, 0, 1) * 5.0f); return s < 0 ? 0 : (s > 5 ? 5 : s); }
float ph_drone_beat_hz(float x, double bpm) {
    double b = bpm > 1 ? bpm : 120;
    return (float)(b / 60.0) * BEAT_DIV[ph_drone_beat_step(x)];
}
float ph_drone_lead_glide_seconds(float x) { x = clampf(x, 0, 1); return x < 0.005f ? 0.0f : 0.01f * powf(200.0f, x); }
int   ph_drone_voice_count(void) { return NV; }

void ph_drone_default_params(PHDroneParams *p) {
    p->spread = 0.40f; p->detune = 0.0f; p->drift = 0.30f; p->glide = 0.50f;
    p->swirl = 0.30f; p->strings = 0.30f; p->buzz = 0.0f; p->air = 0.15f;
    p->cut = 0.60f; p->reso = 0.20f; p->mode = 0; p->drive = 0.30f;
    p->rise = 0.50f; p->airRate = 0.30f; p->attack = 0.40f; p->release = 0.50f;
    p->level = 0.5f;
    p->lead = 0.60f; p->leadWave = 0.35f; p->leadGlide = 0.30f; p->snarl = 0.0f;
}

/* -------------------------------------------------------------- lifecycle */

PHDrone *ph_drone_create(double sampleRate) {
    PHDrone *d = (PHDrone *)calloc(1, sizeof(PHDrone));
    if (!d) return NULL;
    d->sr = sampleRate > 1000 ? sampleRate : 48000;
    d->sr2 = d->sr * 2.0;
    d->bpm = 120;
    d->rng = 0x9E3779B9u;
    ph_drone_default_params(&d->p);
    d->sinTab = (float *)malloc(sizeof(float) * SIN_N);
    if (!d->sinTab) { free(d); return NULL; }
    for (int i = 0; i < SIN_N; i++) d->sinTab[i] = (float)sin(TWO_PI * i / SIN_N);
    for (int i = 0; i < NV; i++) {
        d->str[i].buf = (float *)calloc(STR_LEN, sizeof(float));
        if (!d->str[i].buf) { ph_drone_destroy(d); return NULL; }
        d->str[i].pan = 0.5f + 0.32f * ((float)i - 2.0f) / 2.0f * ((i & 1) ? -1.0f : 1.0f);
    }
    /* half-band low-pass: windowed sinc at fs/4, Blackman window, unity DC */
    double sum = 0; const int M = HB_TAPS - 1;
    for (int n = 0; n < HB_TAPS; n++) {
        double x = n - M / 2.0;
        double s = x == 0 ? 0.5 : sin(0.5 * PH_PI * x) / (PH_PI * x);
        double w = 0.42 - 0.5 * cos(TWO_PI * n / M) + 0.08 * cos(2 * TWO_PI * n / M);
        d->hb[n] = (float)(s * w); sum += s * w;
    }
    for (int n = 0; n < HB_TAPS; n++) d->hb[n] = (float)(d->hb[n] / sum);
    ph_drone_reset(d);
    return d;
}

void ph_drone_destroy(PHDrone *d) {
    if (!d) return;
    for (int i = 0; i < NV; i++) free(d->str[i].buf);
    free(d->sinTab);
    free(d);
}

void ph_drone_reset(PHDrone *d) {
    for (int i = 0; i < NV; i++) {
        Voice *v = &d->v[i];
        float pa = (rnd(&d->rng) + 1) * 0.5f, pb = (rnd(&d->rng) + 1) * 0.5f;
        memset(v, 0, sizeof(Voice));
        v->phA = pa; v->phB = pb; v->prog = 1; v->pitch = v->from = v->to = 48;
        v->hz = v->targetHz = mtof(48);
        Str *s = &d->str[i];
        memset(s->buf, 0, sizeof(float) * STR_LEN);
        s->w = 0; s->lp = s->dc = s->dcx = 0; s->len = (float)(d->sr2 / mtof(48));
    }
    d->fl.s1 = d->fl.s2 = d->fr.s1 = d->fr.s2 = 0;
    d->cutSm = ph_drone_cut_hz(d->p.cut);
    d->env = 0; d->gate = 0; d->hasChord = 0; d->sounding = 0; d->rootPC = -1;
    memset(&d->lead, 0, sizeof(Lead));
    d->lead.phA = (rnd(&d->rng) + 1) * 0.5f; d->lead.fresh = 1;
    d->lead.pitch = d->lead.target = d->lead.note = 60; d->lead.gl = d->lead.gr = 0.70710678f;
    d->orbit = 0; d->gust = d->gustTarget = 0.5f; d->gustTimer = 0;
    d->airLP = d->airHP = d->airLP2 = d->airHP2 = 0;
    memset(d->histL, 0, sizeof d->histL); memset(d->histR, 0, sizeof d->histR); d->hpos = 0;
    d->riseOn = 0; d->riseT = 0; d->risePos = 0; d->risePCn = 0;
    memset(d->risePh, 0, sizeof d->risePh);
    d->peak = 0; d->ctr = 0; d->active = 0;
}

void ph_drone_set_sample_rate(PHDrone *d, double sampleRate) {
    if (!(sampleRate > 1000) || sampleRate == d->sr) return;
    d->sr = sampleRate; d->sr2 = sampleRate * 2.0;
    ph_drone_reset(d);
}

void ph_drone_set_params(PHDrone *d, const PHDroneParams *p) {
    PHDroneParams q = *p;
    q.spread = clampf(fin(q.spread), 0, 1); q.detune = clampf(fin(q.detune), 0, 1);
    q.drift = clampf(fin(q.drift), 0, 1);   q.glide = clampf(fin(q.glide), 0, 1);
    q.swirl = clampf(fin(q.swirl), 0, 1);   q.strings = clampf(fin(q.strings), 0, 1);
    q.buzz = clampf(fin(q.buzz), 0, 1);     q.air = clampf(fin(q.air), 0, 1);
    q.cut = clampf(fin(q.cut), 0, 1);       q.reso = clampf(fin(q.reso), 0, 1);
    q.mode = q.mode ? 1 : 0;                q.drive = clampf(fin(q.drive), 0, 1);
    q.rise = clampf(fin(q.rise), 0, 1);     q.airRate = clampf(fin(q.airRate), 0, 1);
    q.attack = clampf(fin(q.attack), 0, 1); q.release = clampf(fin(q.release), 0, 1);
    q.level = clampf(fin(q.level), 0, 1);
    q.lead = clampf(fin(q.lead), 0, 1);     q.leadWave = clampf(fin(q.leadWave), 0, 1);
    q.leadGlide = clampf(fin(q.leadGlide), 0, 1); q.snarl = clampf(fin(q.snarl), 0, 1);
    d->p = q;
}

void ph_drone_set_tempo(PHDrone *d, double bpm) {
    if (isfinite(bpm) && bpm >= 20 && bpm <= 400) d->bpm = bpm;
}

/* ---------------------------------------------------------------- chords */

/* JI correction (cents) for a target pitch against the chord root. The root itself stays 12-TET. */
static float jiCents(float m, int rootPC) {
    int mi = (int)lrintf(m);
    int dlt = ((mi - rootPC) % 12 + 12) % 12;
    return 1200.0f * log2f(JI[dlt]) - 100.0f * (float)dlt;
}

static void voiceTargets(const float *midi, int n, float spread, float *out) {
    float notes[16]; int cnt = n > 16 ? 16 : n;
    for (int i = 0; i < cnt; i++) notes[i] = fin(midi[i]);
    for (int i = 1; i < cnt; i++) {                      /* insertion sort, ascending */
        float x = notes[i]; int j = i - 1;
        while (j >= 0 && notes[j] > x) { notes[j + 1] = notes[j]; j--; }
        notes[j + 1] = x;
    }
    float bass = clampf(notes[0], 12, 108);
    /* intervals above the bass, unique pitch classes, ascending */
    float rel[12]; int nr = 0;
    for (int i = 0; i < cnt && nr < 12; i++) {
        float iv = fmodf(notes[i] - bass, 12.0f); if (iv < 0) iv += 12;
        int dup = 0;
        for (int j = 0; j < nr; j++) if (fabsf(rel[j] - iv) < 0.25f) dup = 1;
        if (!dup) rel[nr++] = iv;
    }
    for (int i = 1; i < nr; i++) {
        float x = rel[i]; int j = i - 1;
        while (j >= 0 && rel[j] > x) { rel[j + 1] = rel[j]; j--; }
        rel[j + 1] = x;
    }
    float f = 1.0f + 2.0f * spread;                      /* close → three octaves wide */
    for (int k = 0; k < NV; k++) {
        float close = bass + rel[k % nr] + 12.0f * (float)(k / nr);
        float want = bass + (close - bass) * f;
        out[k] = close + 12.0f * roundf((want - close) / 12.0f);
        if (k > 0 && out[k] < bass) out[k] += 12.0f;
    }
}

void ph_drone_set_chord(PHDrone *d, const float *midi, int n, int rootPC) {
    if (!midi || n <= 0) { d->gate = 0; d->lead.target = d->lead.note; return; }   /* no chord: the lead goes back to equal temperament */
    float t[NV];
    voiceTargets(midi, n, d->p.spread, t);
    if (rootPC < 0 || rootPC > 11) {
        float lo = midi[0]; for (int i = 1; i < n && i < 16; i++) if (midi[i] < lo) lo = midi[i];
        rootPC = (((int)lrintf(lo)) % 12 + 12) % 12;
    }
    int quiet = !d->sounding;
    if (quiet) {                                          /* nothing heard: land, don't glide */
        for (int i = 0; i < NV; i++) {
            Voice *v = &d->v[i];
            v->pitch = v->from = v->to = t[i]; v->prog = 1;
            v->jiCents = v->jiFrom = jiCents(t[i], rootPC);
        }
    } else {                                              /* voice leading: nearest moves first */
        int usedV[NV] = {0}, usedT[NV] = {0};
        for (int round = 0; round < NV; round++) {
            float best = 1e9f; int bv = 0, bt = 0, bk = 0;
            for (int i = 0; i < NV; i++) if (!usedV[i])
                for (int j = 0; j < NV; j++) if (!usedT[j])
                    for (int k = -1; k <= 1; k++) {
                        float c = fabsf(d->v[i].pitch - (t[j] + 12.0f * k)) + 3.0f * (float)abs(k);
                        if (c < best) { best = c; bv = i; bt = j; bk = k; }
                    }
            usedV[bv] = usedT[bt] = 1;
            Voice *v = &d->v[bv];
            float to = clampf(t[bt] + 12.0f * bk, 12, 115);
            float ji = jiCents(to, rootPC);
            /* current correction carried as the glide start (pitch already includes it) */
            v->jiFrom = v->prog >= 1 ? v->jiCents : v->jiFrom + (v->jiCents - v->jiFrom) * smoothstep(v->prog);
            v->from = v->pitch; v->to = to; v->jiCents = ji;
            v->prog = fabsf(v->from - v->to) < 1e-4f && fabsf(v->jiFrom - ji) < 0.01f ? 1.0f : 0.0f;
        }
    }
    for (int i = 0; i < NV; i++) d->v[i].targetHz = mtof(d->v[i].to + d->v[i].jiCents * 0.01f);
    /* the rise speaks the new chord's pitch classes */
    d->risePCn = 0;
    for (int i = 0; i < NV && d->risePCn < RISE_PC; i++) {
        float pc = fmodf(d->v[i].to + d->v[i].jiCents * 0.01f, 12.0f); if (pc < 0) pc += 12;
        int dup = 0; for (int j = 0; j < d->risePCn; j++) if (fabsf(d->risePC[j] - pc) < 0.3f) dup = 1;
        if (!dup) d->risePC[d->risePCn++] = pc;
    }
    d->gate = 1; d->hasChord = 1; d->active = 1; d->rootPC = rootPC;
    if (d->lead.gate) d->lead.target = d->lead.note + 0.01f * jiCents(d->lead.note, rootPC);   /* a held lead note re-tunes to the new root */
}

/* ------------------------------------------------------------------ lead */

void ph_drone_lead_on(PHDrone *d, float midi, float vel) {
    if (!isfinite(midi)) return;
    Lead *l = &d->lead;
    midi = clampf(midi, 12, 115);
    l->note = midi;
    l->target = midi + (d->gate && d->rootPC >= 0 ? 0.01f * jiCents(midi, d->rootPC) : 0.0f);   /* pure only over a held chord */
    l->velT = clampf(fin(vel), 0, 1);
    if (!l->gate && l->env < 1e-3f) { l->fresh = 1; l->vel = l->velT; }   /* from silence: land on the note, no slide */
    if (l->fresh) { l->pitch = l->target; l->fresh = 0; l->phA = l->phB + 0.25f; if (l->phA >= 1.0f) l->phA -= 1.0f; }
    l->gate = 1; d->active = 1;
}

void ph_drone_lead_off(PHDrone *d) { d->lead.gate = 0; }

void ph_drone_climb(PHDrone *d, int dir) {
    if (!dir || !d->hasChord || d->risePCn == 0) return;
    d->riseDir = dir > 0 ? 1 : -1;
    d->riseOn = 1; d->riseT = 0;
    d->risePos -= floorf(d->risePos);   /* keep it bounded; any offset is fine */
    for (int c = 0; c < RISE_PC; c++) for (int o = 0; o < RISE_OCT; o++) { d->riseAmp[c][o] = 0; d->riseInc[c][o] = 0; }
    d->riseDur = clampf(ph_drone_glide_seconds(d->p.glide) * 1.25f, 2.5f, 10.0f);
}

/* ---------------------------------------------------------------- render */

/* One lead sample at 4×: A and B on one note; SNARL = A hard-synced to B (Hann-windowed on B's cycle, so the
 * reset is smooth) + B frequency-modulated by A. */
static inline float leadTick(PHDrone *d, Lead *ld, float m, float sn) {
    float a = leadWave(d->sinTab, ld->phA, ld->incA, m);
    ld->phA += ld->incA; if (ld->phA >= 1.0f) ld->phA -= 1.0f;
    float incB = ld->incB0;
    if (ld->idx > 0) incB = clampf(ld->incB0 * (1.0f + ld->idx * a), ld->incB0 * 0.2f, 0.45f);
    float b = leadWave(d->sinTab, ld->phB, incB, m);
    float sy = 0;
    if (sn > 0.001f) {
        float w = sinLook(d->sinTab, 0.5f * ld->phB); w *= w;      /* sin²(π·phase of B) */
        sy = leadWave(d->sinTab, ld->phS, ld->incS, m) * w;
    }
    ld->phB += incB; ld->phS += ld->incS;
    if (ld->phB >= 1.0f) { ld->phB -= 1.0f; ld->phS = ld->phB / incB * ld->incS; }   /* sync: restart A's copy */
    if (ld->phS >= 1.0f) ld->phS -= floorf(ld->phS);
    return 0.62f * (b + 0.6f * (1.0f - sn) * a + sn * 1.6f * sy);   /* A sits under B: their slow phasing never nulls the note */
}

static inline float svf(SVF *f, float x, float g, float k, int bp) {
    float hp = (x - (k + g) * f->s1 - f->s2) / (1.0f + g * (g + k));
    float b = g * hp + f->s1;
    f->s1 = 2.0f * sat(0.5f * (g * hp + b));  /* saturating integrators (Polivoks idea) */
    float l = g * b + f->s2;
    f->s2 = 2.0f * sat(0.5f * (g * b + l));
    return bp ? b : l;
}

void ph_drone_render(PHDrone *d, float *mid, float *side, int n) {
    if (n <= 0) return;
    if (!d->active && !d->gate) return;
    const PHDroneParams *p = &d->p;
    const float sr = (float)d->sr, sr2 = (float)d->sr2;
    const float beatHz = ph_drone_beat_hz(p->detune, d->bpm);
    const float atkCoef = 1.0f / (ph_drone_attack_seconds(p->attack) * sr);
    const float relCoef = expf(-6.9f / (ph_drone_release_seconds(p->release) * sr));   /* −60 dB at the release time */
    const float glideSec = ph_drone_glide_seconds(p->glide);
    const float driftCents = p->drift * p->drift * 18.0f;
    const float driveG = 1.0f + 7.0f * p->drive * p->drive;
    const float driveComp = 1.0f / sqrtf(driveG);
    const float stringsMix = p->strings * 1.6f;
    const float airLevel = p->air * p->air;
    const float buzzH = 0.42f * (1.0f - p->buzz) + 0.03f;
    const float stringT60 = 2.0f + 4.0f * p->strings;                  /* seconds */
    const float orbitInc = (float)(d->bpm / 60.0 / 16.0) / sr;          /* one turn per 4 bars */
    const float gustRate = ph_drone_air_rate_hz(p->airRate);
    const float outGain = 2.0f * p->level;
    Lead *ld = &d->lead;
    const float leadAtk = 1.0f / (0.006f * sr);
    const float leadRel = expf(-6.9f / (0.15f * sr));
    const float leadGain = 0.775f * powf(p->lead, 1.35f);              /* LEAD 60 ≈ 3 dB under the drone, 100 ≈ 3 dB over */
    const float leadGlideSec = ph_drone_lead_glide_seconds(p->leadGlide);
    const float sn = p->snarl;
    const float leadDC = 1.0f - (float)TWO_PI * 8.0f / sr2;           /* 8 Hz */
    float peak = 0;

    for (int i = 0; i < n; i++) {
        /* ---- control rate ---------------------------------------------------- */
        if (d->ctr <= 0) {
            d->ctr = CTRL;
            const float dt = (float)CTRL / sr;
            float cutT = ph_drone_cut_hz(p->cut);
            d->cutSm += (cutT - d->cutSm) * (1.0f - expf(-dt / 0.02f));
            float fc = clampf(d->cutSm, 20.0f, sr2 * 0.42f);
            d->g = tanf((float)PH_PI * fc / sr2);
            d->k = 2.0f - 1.93f * p->reso;
            for (int j = 0; j < NV; j++) {
                Voice *v = &d->v[j];
                if (v->prog < 1.0f) {
                    v->prog = glideSec > 0.0f ? v->prog + dt / glideSec : 1.0f; if (v->prog > 1.0f) v->prog = 1.0f;
                    float s = smoothstep(v->prog);
                    v->pitch = v->from + (v->to - v->from) * s;
                } else v->pitch = v->to;
                /* slow random walk: a new goal every ~1.5 s, approached smoothly */
                if ((xs(&d->rng) & 127) < 1) v->driftTarget = rnd(&d->rng);
                v->drift += (v->driftTarget - v->drift) * (1.0f - expf(-dt / 0.8f));
                float js = v->prog >= 1 ? v->jiCents : v->jiFrom + (v->jiCents - v->jiFrom) * smoothstep(v->prog);
                v->hz = mtof(v->pitch + 0.01f * (js + driftCents * v->drift));
                float hzS = v->hz; while (sr2 / hzS > (float)(STR_LEN - 8)) hzS *= 2.0f;
                d->str[j].len = sr2 / hzS - 0.43f;   /* minus the loop filter's delay */
                d->str[j].fb = powf(0.001f, 1.0f / (stringT60 * hzS));
            }
            d->gustTimer -= dt;
            if (d->gustTimer <= 0) { d->gustTimer = 1.0f / gustRate; d->gustTarget = 0.5f + 0.5f * rnd(&d->rng); }
            d->gust += (d->gustTarget - d->gust) * (1.0f - expf(-dt * gustRate * 2.5f));
            /* lead: glide, drift, velocity, pan, increments */
            if (ld->gate || ld->env > 1e-6f) {
                if (leadGlideSec <= 0.0f) ld->pitch = ld->target;
                else {
                    ld->pitch += (ld->target - ld->pitch) * (1.0f - expf(-dt * 3.0f / leadGlideSec));
                    if (fabsf(ld->target - ld->pitch) < 1e-4f) ld->pitch = ld->target;
                }
                if ((xs(&d->rng) & 127) < 1) ld->dTA = rnd(&d->rng);
                if ((xs(&d->rng) & 127) < 1) ld->dTB = rnd(&d->rng);
                ld->driftA += (ld->dTA - ld->driftA) * (1.0f - expf(-dt / 0.8f));
                ld->driftB += (ld->dTB - ld->driftB) * (1.0f - expf(-dt / 0.8f));
                ld->vel += (ld->velT - ld->vel) * (1.0f - expf(-dt / 0.01f));
                ld->hzA = mtof(ld->pitch + 0.01f * driftCents * ld->driftA);
                ld->hzB = mtof(ld->pitch + 0.01f * driftCents * ld->driftB);
                float pos = clampf(0.5f + 0.38f * p->swirl * sinLook(d->sinTab, d->orbit + 0.5f), 0, 1);
                ld->gl = sinLook(d->sinTab, 0.25f + 0.25f * pos); ld->gr = sinLook(d->sinTab, 0.25f * pos);
            }
            /* the lead's oscillators run at 4× (its own half-band brings them to the drone's 2×) */
            ld->incA = clampf(ld->hzA / (2.0f * sr2), 0, 0.45f);
            ld->incB0 = clampf(ld->hzB / (2.0f * sr2), 1e-6f, 0.45f);
            /* SNARL: A's synced copy runs at up to 4× B (kept under 0.2 of the 2× rate), B is FM'd by A.
             * The FM index tapers with pitch so the top of the keyboard stays clean. */
            float ratio = 1.0f + 3.0f * powf(sn, 1.3f);
            if (ld->incB0 * ratio > 0.1f) ratio = fmaxf(1.0f, 0.1f / ld->incB0);     /* ≤ 0.1 of 4× ≈ 19 kHz */
            ld->incS = ld->incB0 * ratio;
            ld->idx = 0.8f * sn * sqrtf(clampf(1200.0f / fmaxf(ld->hzB, 1.0f), 0, 1));
        }
        d->ctr--;

        /* ---- envelope ------------------------------------------------------- */
        if (d->gate) { d->env += atkCoef; if (d->env > 1.0f) d->env = 1.0f; }
        else d->env *= relCoef;
        if (d->env > 1e-4f) d->sounding = 1;
        if (ld->gate) { ld->env += leadAtk; if (ld->env > 1.0f) ld->env = 1.0f; }
        else ld->env *= leadRel;
        d->orbit += orbitInc; if (d->orbit >= 1.0f) d->orbit -= 1.0f;

        float L2[2], R2[2];
        for (int os = 0; os < 2; os++) {
            float vl = 0, vr = 0, vm = 0;
            const float e = d->env;
            if (e > 1e-6f) {
                for (int j = 0; j < NV; j++) {
                    Voice *v = &d->v[j];
                    float fa = v->hz - 0.5f * beatHz, fb = v->hz + 0.5f * beatHz;
                    float ia = clampf(fa / sr2, 0, 0.45f), ib = clampf(fb / sr2, 0, 0.45f);
                    float s = saw(v->phA, ia) + saw(v->phB, ib);
                    v->phA += ia; if (v->phA >= 1) v->phA -= 1;
                    v->phB += ib; if (v->phB >= 1) v->phB -= 1;
                    /* pan: fixed fan, orbiting with SWIRL */
                    float base = ((float)j - 2.0f) * 0.22f * (1.0f - p->swirl);
                    float orb = p->swirl * 0.9f * sinLook(d->sinTab, d->orbit + 0.2f * (float)j);
                    float pos = clampf(0.5f + base + 0.5f * orb, 0, 1);   /* 0 = L, 1 = R */
                    float gl = sinLook(d->sinTab, 0.25f + 0.25f * pos);   /* cos(pos·π/2) */
                    float gr = sinLook(d->sinTab, 0.25f * pos);           /* sin(pos·π/2) */
                    vl += s * gl; vr += s * gr; vm += s;
                }
                vl *= 0.11f * e; vr *= 0.11f * e; vm *= 0.11f * e;
            }
            /* lead: A and B on one note; SNARL = A hard-synced to B (Hann-windowed on B's cycle, so the
             * reset is smooth) + B frequency-modulated by A. Both run at the 2× rate like the drone. */
            float lead = 0;
            if (ld->env > 1e-6f && leadGain > 0) {
                float t0 = leadTick(d, ld, p->leadWave, sn), t1 = leadTick(d, ld, p->leadWave, sn);
                int h = ld->hpos;
                ld->hist[h] = ld->hist[h + HB_TAPS] = t0; h = (h + 1) % HB_TAPS;
                ld->hist[h] = ld->hist[h + HB_TAPS] = t1; h = (h + 1) % HB_TAPS;
                ld->hpos = h;
                float raw = 0; const float *hh = &ld->hist[h];
                for (int t = 0; t < HB_TAPS; t++) raw += d->hb[t] * hh[t];
                float y = raw - ld->dcx + leadDC * ld->dcy; ld->dcx = raw; ld->dcy = y;
                lead = y * leadGain * ld->vel * ld->env;
            }
            /* air: band-passed noise, gusting */
            float nz1 = rnd(&d->rng), nz2 = rnd(&d->rng);
            d->airLP += (nz1 - d->airLP) * 0.25f; d->airHP += (d->airLP - d->airHP) * 0.012f;
            d->airLP2 += (nz2 - d->airLP2) * 0.25f; d->airHP2 += (d->airLP2 - d->airHP2) * 0.012f;
            float a1 = (d->airLP - d->airHP), a2 = (d->airLP2 - d->airHP2);
            float airAmt = airLevel * d->gust * d->env;
            /* sympathetic strings */
            float sl = 0, sr_ = 0;
            if (p->strings > 0.001f || p->buzz > 0.001f) {
                float exc = 0.06f * vm + 0.04f * lead + 0.9f * airAmt * a1;     /* the lead rings the strings too */
                for (int j = 0; j < NV; j++) {
                    Str *s = &d->str[j];
                    float rp = (float)s->w - s->len;
                    while (rp < 0) rp += STR_LEN;
                    int i0 = (int)rp; float fr = rp - (float)i0;
                    float y0 = s->buf[i0 & STR_MASK], y1 = s->buf[(i0 + 1) & STR_MASK];
                    float y = y0 + (y1 - y0) * fr;
                    s->lp += (y - s->lp) * (0.70f + 0.25f * p->buzz);
                    float fbk = s->lp * s->fb;
                    if (fbk < -buzzH) fbk = -buzzH + (fbk + buzzH) * 0.18f;      /* jawari bridge */
                    float w = fbk + exc;
                    w = sat(w);                                                  /* keeps the loop bounded */
                    s->buf[s->w] = w; s->w = (s->w + 1) & STR_MASK;
                    /* DC blocker on the pickup (the bridge makes DC) */
                    float out = y - s->dcx + 0.9995f * s->dc; s->dcx = y; s->dc = out;
                    sl += out * (1.0f - s->pan); sr_ += out * s->pan;
                }
                sl *= stringsMix * 0.5f; sr_ *= stringsMix * 0.5f;
            }
            float xl = vl + sl + airAmt * a1 * 0.25f + lead * ld->gl;
            float xr = vr + sr_ + airAmt * a2 * 0.25f + lead * ld->gr;
            /* drive → filter */
            xl = sat(xl * driveG) * driveComp; xr = sat(xr * driveG) * driveComp;
            L2[os] = svf(&d->fl, xl, d->g, d->k, p->mode);
            R2[os] = svf(&d->fr, xr, d->g, d->k, p->mode);
        }
        /* ---- half-band decimation ------------------------------------------- */
        int h = d->hpos;
        d->histL[h] = d->histL[h + HB_TAPS] = L2[0]; d->histR[h] = d->histR[h + HB_TAPS] = R2[0];
        h = (h + 1) % HB_TAPS;
        d->histL[h] = d->histL[h + HB_TAPS] = L2[1]; d->histR[h] = d->histR[h + HB_TAPS] = R2[1];
        h = (h + 1) % HB_TAPS;
        d->hpos = h;
        float ol = 0, orr = 0;
        const float *hl = &d->histL[h], *hr = &d->histR[h];  /* oldest … newest */
        for (int t = 0; t < HB_TAPS; t++) { ol += d->hb[t] * hl[t]; orr += d->hb[t] * hr[t]; }

        /* ---- Shepard–Risset rise / fall ------------------------------------- */
        if (d->riseOn) {
            float tt = d->riseT / d->riseDur;
            float shape = sinLook(d->sinTab, 0.5f * tt); shape *= shape;  /* sin²(π t) */
            float amp = p->rise * p->rise * 0.32f * shape * d->env * riseNorm[d->risePCn];
            if ((i & 7) == 0) {                                   /* 0.45 octave / s, partials re-placed every 8 frames */
                d->risePos += (float)d->riseDir * 0.45f * 8.0f / sr;
                d->risePos -= floorf(d->risePos / RISE_OCT) * RISE_OCT;
                for (int c = 0; c < d->risePCn; c++)
                    for (int o = 0; o < RISE_OCT; o++) {
                        float x = (float)o + d->risePos; x -= floorf(x / RISE_OCT) * RISE_OCT;   /* 0…8 octaves */
                        d->riseAmp[c][o] = 0.5f - 0.5f * sinLook(d->sinTab, 0.25f + x / RISE_OCT); /* raised cosine */
                        d->riseInc[c][o] = 16.3516f * exp2f(d->risePC[c] / 12.0f + x) / sr;
                    }
            }
            float rl = 0, rr = 0;
            for (int c = 0; c < d->risePCn; c++) {
                for (int o = 0; o < RISE_OCT; o++) {
                    float ph = d->risePh[c][o] + d->riseInc[c][o]; ph -= floorf(ph); d->risePh[c][o] = ph;
                    float s = sinLook(d->sinTab, ph) * d->riseAmp[c][o];
                    if ((c + o) & 1) rl += s; else rr += s;
                }
            }
            ol += amp * rl; orr += amp * rr;
            d->riseT += 1.0f / sr;
            if (d->riseT >= d->riseDur) d->riseOn = 0;
        }

        ol = 2.0f * sat(0.5f * ol * outGain); orr = 2.0f * sat(0.5f * orr * outGain);   /* C¹ safety ceiling, ~0.3 dB at normal level */
        mid[i] += 0.5f * (ol + orr);
        side[i] += 0.5f * (ol - orr);
        float a = fabsf(ol) + fabsf(orr); if (a > peak) peak = a;
    }

    /* ---- hygiene --------------------------------------------------------- */
    d->fl.s1 = flush(fin(d->fl.s1)); d->fl.s2 = flush(fin(d->fl.s2));
    d->fr.s1 = flush(fin(d->fr.s1)); d->fr.s2 = flush(fin(d->fr.s2));
    for (int j = 0; j < NV; j++) {
        Str *s = &d->str[j];
        s->lp = flush(fin(s->lp)); s->dc = flush(fin(s->dc)); s->dcx = flush(fin(s->dcx));
    }
    d->airLP = flush(d->airLP); d->airHP = flush(d->airHP); d->airLP2 = flush(d->airLP2); d->airHP2 = flush(d->airHP2);
    if (!isfinite(peak)) { ph_drone_reset(d); return; }
    d->peak = peak;
    ld->vel = flush(ld->vel); ld->env = flush(ld->env); ld->dcx = flush(fin(ld->dcx)); ld->dcy = flush(fin(ld->dcy));
    if (!d->gate && d->env < 1e-5f && peak < 3e-5f && !d->riseOn && !ld->gate && ld->env < 1e-5f) {
        /* below −90 dB: park (the strings have rung out); next chord lands without a glide */
        d->active = 0; d->sounding = 0; d->env = 0; ld->env = 0; ld->fresh = 1;
        for (int j = 0; j < NV; j++) { memset(d->str[j].buf, 0, sizeof(float) * STR_LEN); d->str[j].lp = d->str[j].dc = d->str[j].dcx = 0; }
        d->fl.s1 = d->fl.s2 = d->fr.s1 = d->fr.s2 = 0;
        memset(d->histL, 0, sizeof d->histL); memset(d->histR, 0, sizeof d->histR);   /* a lead from silence starts exactly clean */
        memset(ld->hist, 0, sizeof ld->hist); ld->dcx = ld->dcy = 0;
    }
}

int ph_drone_is_active(const PHDrone *d) { return d->active || d->gate; }

float ph_drone_debug_voice_hz(const PHDrone *d, int v) { return (v >= 0 && v < NV) ? d->v[v].hz : 0; }
float ph_drone_debug_target_hz(const PHDrone *d, int v) { return (v >= 0 && v < NV) ? d->v[v].targetHz : 0; }
float ph_drone_debug_envelope(const PHDrone *d) { return d->env; }
int   ph_drone_debug_rise_active(const PHDrone *d) { return d->riseOn; }
float ph_drone_debug_lead_hz(const PHDrone *d) { return d->lead.hzB; }
float ph_drone_debug_lead_env(const PHDrone *d) { return d->lead.env; }
