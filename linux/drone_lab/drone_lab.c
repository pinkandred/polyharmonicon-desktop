/*
 * DRONE lab: tests, benchmark, allocation check and listening renders for the self-contained
 * drone core (Packages/PolyharmoniconCore/Sources/PHDrone). Plain C, builds with gcc anywhere.
 *
 *   ./run_lab.sh            → test + bench + noalloc + listening WAVs
 *   drone-lab test          → behaviour pins (exit 1 on any FAIL)
 *   drone-lab bench         → cost per track at 48 kHz, 128-frame blocks
 *   drone-lab noalloc       → (under LD_PRELOAD=libmalloc_count.so) zero allocations in render
 *   drone-lab listen DIR    → WAV renders of the demos
 */
#include "ph_drone.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define SR 48000.0
#define BLK 128

static int fails = 0;
#define CHECK(c, ...) do { if (c) { printf("  ok   "); printf(__VA_ARGS__); printf("\n"); } \
                           else { printf("  FAIL "); printf(__VA_ARGS__); printf("\n"); fails++; } } while (0)

static double cents(double a, double b) { return 1200.0 * log2(a / b); }

/* render `sec` seconds, return rms of L and R and the peak; optional capture */
typedef struct { double rms, peak; int nan; } Stat;
static Stat run(PHDrone *d, double sec, float *capL, float *capR) {
    float mid[BLK], side[BLK];
    long total = (long)(sec * SR), done = 0; double acc = 0; Stat s = {0, 0, 0};
    while (done < total) {
        int n = total - done > BLK ? BLK : (int)(total - done);
        memset(mid, 0, sizeof mid); memset(side, 0, sizeof side);
        ph_drone_render(d, mid, side, n);
        for (int i = 0; i < n; i++) {
            float l = mid[i] + side[i], r = mid[i] - side[i];
            if (!isfinite(l) || !isfinite(r)) s.nan = 1;
            acc += 0.5 * (l * l + r * r);
            if (fabsf(l) > s.peak) s.peak = fabsf(l);
            if (fabsf(r) > s.peak) s.peak = fabsf(r);
            if (capL) { capL[done + i] = l; capR[done + i] = r; }
        }
        done += n;
    }
    s.rms = sqrt(acc / (double)(total > 0 ? total : 1));
    return s;
}

static const float CMAJ[3] = {48, 52, 55};   /* C3 E3 G3 */
static const float AMIN[3] = {45, 48, 52};   /* A2 C3 E3 */
static const float FMAJ[3] = {41, 45, 48};
static const float GMAJ[3] = {43, 47, 50};

/* index of the voice whose target is nearest hz */
static int nearestVoice(PHDrone *d, double hz) {
    int best = 0; double bd = 1e9;
    for (int i = 0; i < ph_drone_voice_count(); i++) {
        double c = fabs(cents(ph_drone_debug_target_hz(d, i), hz)); if (c < bd) { bd = c; best = i; }
    }
    return best;
}


/* ---- LEAD ---------------------------------------------------------------- */

static void fft(double *re, double *im, int n) {             /* in place, radix 2 */
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1; for (; j & bit; bit >>= 1) j ^= bit; j ^= bit;
        if (i < j) { double t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
    }
    for (int len = 2; len <= n; len <<= 1) {
        double a = -2 * M_PI / len, wr = cos(a), wi = sin(a);
        for (int i = 0; i < n; i += len) {
            double cr = 1, ci = 0;
            for (int k = 0; k < len / 2; k++) {
                double ur = re[i + k], ui = im[i + k];
                double vr = re[i + k + len / 2] * cr - im[i + k + len / 2] * ci;
                double vi = re[i + k + len / 2] * ci + im[i + k + len / 2] * cr;
                re[i + k] = ur + vr; im[i + k] = ui + vi; re[i + k + len / 2] = ur - vr; im[i + k + len / 2] = ui - vi;
                double t = cr * wr - ci * wi; ci = cr * wi + ci * wr; cr = t;
            }
        }
    }
}

/* Power spectrum of one channel (Blackman–Harris). Returns energy between 20 Hz and 18 kHz outside ±6 bins of the harmonics of f0 relative to the total (dB),
 * and the spectral centroid. */
#define FN 32768
static void spectrum(const float *x, double f0, double *inharmDb, double *centroid) {
    static double re[FN], im[FN];
    for (int i = 0; i < FN; i++) {                            /* 4-term Blackman–Harris: −92 dB side lobes */
        double a = 2 * M_PI * i / (FN - 1);
        double w = 0.35875 - 0.48829 * cos(a) + 0.14128 * cos(2 * a) - 0.01168 * cos(3 * a);
        re[i] = x[i] * w; im[i] = 0; }
    fft(re, im, FN);
    double tot = 0, out = 0, cw = 0;
    for (int k = 1; k < FN / 2; k++) {
        double pw = re[k] * re[k] + im[k] * im[k], hz = k * SR / FN;
        double h = hz / f0, dist = fabs(h - round(h)) * f0 / (SR / FN);
        tot += pw; cw += pw * hz;
        if ((round(h) < 1 || dist > 6) && hz > 20 && hz < 18000) out += pw;   /* audible band: the last 20–24 kHz is the output decimator's edge, shared with the drone */
    }
    *inharmDb = 10 * log10(out / tot + 1e-30); *centroid = cw / tot;
}

static PHDroneParams leadOnly(void) {
    PHDroneParams q; ph_drone_default_params(&q);
    q.drift = 0; q.strings = 0; q.buzz = 0; q.air = 0; q.cut = 1; q.reso = 0; q.drive = 0; q.swirl = 0;
    q.leadWave = 0; q.snarl = 0; q.leadGlide = 0;
    return q;
}

static void leadTests(void) {
    printf("== LEAD ==\n");
    PHDroneParams q = leadOnly();
    PHDrone *d = ph_drone_create(SR);
    ph_drone_set_params(d, &q);
    static float L[(int)SR * 2], R[(int)SR * 2];
    ph_drone_lead_on(d, 69, 1);
    Stat s = run(d, 1.0, L, R);
    CHECK(s.rms > 0.02 && !s.nan, "a lead note sounds on its own, no chord needed (rms %.3f)", s.rms);
    CHECK(fabs(cents(ph_drone_debug_lead_hz(d), 440)) < 0.2, "A4 plays 440 Hz (%.3f ¢)", cents(ph_drone_debug_lead_hz(d), 440));
    {   double ih, c; spectrum(L + 4000, 440, &ih, &c);
        CHECK(ih < -60, "SNARL 0, sine: clean, only harmonics of the note (%.1f dB elsewhere)", ih); }
    ph_drone_lead_off(d); run(d, 3.0, NULL, NULL);
    CHECK(!ph_drone_is_active(d), "lead off → released and parked");

    q.lead = 0; ph_drone_set_params(d, &q); ph_drone_lead_on(d, 69, 1);
    s = run(d, 0.3, NULL, NULL);
    CHECK(s.peak == 0, "LEAD 0 = silent (peak %.3g)", s.peak);
    ph_drone_lead_off(d); run(d, 2.0, NULL, NULL);

    /* pure tuning against the held chord, and re-tuning when the chord moves under it */
    q = leadOnly(); ph_drone_set_params(d, &q);
    ph_drone_set_chord(d, CMAJ, 3, 0);
    ph_drone_lead_on(d, 64, 1); run(d, 0.2, NULL, NULL);
    double ec = cents(ph_drone_debug_lead_hz(d), 440 * pow(2, (64 - 69) / 12.0));
    CHECK(fabs(ec + 13.69) < 0.1, "over C major the lead's E is a pure third (%.2f ¢ from equal temperament)", ec);
    ph_drone_set_chord(d, AMIN, 3, 9); run(d, 0.2, NULL, NULL);
    ec = cents(ph_drone_debug_lead_hz(d), 440 * pow(2, (64 - 69) / 12.0));
    CHECK(fabs(ec - 1.96) < 0.1, "chord moves to A minor: the held E re-tunes to A's pure fifth (%.2f ¢)", ec);

    /* glide + legato */
    q.leadGlide = 0.5f; ph_drone_set_params(d, &q);
    ph_drone_lead_on(d, 72, 1); run(d, 0.03, NULL, NULL);
    double mid = 12 * log2(ph_drone_debug_lead_hz(d) / 440) + 69;
    CHECK(mid > 64.5 && mid < 71.5, "GLIDE: 30 ms into E → C the lead is on its way (%.2f)", mid);
    CHECK(ph_drone_debug_lead_env(d) > 0.99, "legato: a new note while one sounds does not retrigger (env %.3f)", ph_drone_debug_lead_env(d));
    run(d, 0.6, NULL, NULL);
    double land = 12 * log2(ph_drone_debug_lead_hz(d) / 440) + 69;
    CHECK(fabs(land - 72 - 0.0) < 0.2, "GLIDE %.0f ms: landed on C5 (%.3f)", 1000 * ph_drone_lead_glide_seconds(0.5f), land);
    ph_drone_lead_off(d); ph_drone_set_chord(d, NULL, 0, -1); run(d, 15.0, NULL, NULL);
    ph_drone_lead_on(d, 48, 1); run(d, 0.01, NULL, NULL);
    CHECK(fabs(cents(ph_drone_debug_lead_hz(d), 440 * pow(2, (48 - 69) / 12.0))) < 1, "from silence the first note lands, no slide in");
    ph_drone_lead_off(d); run(d, 3.0, NULL, NULL);
    ph_drone_destroy(d);

    /* SNARL: clean at 0, brighter and growling at 100, alias-safe across the keyboard */
    double worst = -200, worst0 = -200, worstNote = 0; double cen0 = 0, cen1 = 0;
    const float notes[] = { 36, 48, 60, 72, 84, 96 };
    for (int wv = 0; wv < 3; wv++) for (int k = 0; k < 6; k++) for (int snl = 0; snl < 2; snl++) {
        PHDrone *e = ph_drone_create(SR);
        PHDroneParams r = leadOnly(); r.snarl = snl ? 1.0f : 0.0f; r.leadWave = 0.5f * wv;
        ph_drone_set_params(e, &r);
        ph_drone_lead_on(e, notes[k], 1);
        run(e, 0.1, NULL, NULL);
        run(e, (double)FN / SR + 0.01, L, R);
        double ih, c; spectrum(L, 440 * pow(2, (notes[k] - 69) / 12.0), &ih, &c);
        if (getenv("LEADSPEC")) printf("    wave %.1f note %.0f snarl %d: %.1f dB, centroid %.0f\n", 0.5 * wv, notes[k], snl, ih, c);
        if (snl) { if (ih > worst) { worst = ih; worstNote = notes[k] + 0.01 * wv; } } else if (ih > worst0) worst0 = ih;
        if (wv == 0 && k == 2) { if (snl) cen1 = c; else cen0 = c; }
        ph_drone_destroy(e);
    }
    CHECK(cen1 > 2.5 * cen0, "SNARL 100 on a sine at C4: much brighter (centroid %.0f → %.0f Hz)", cen0, cen1);
    CHECK(worst0 < -70, "SNARL 0, sine/saw/square C2…C7: aliasing in the audible band below %.1f dB", worst0);
    CHECK(worst < -58, "SNARL 100, sine/saw/square C2…C7: aliasing in the audible band below %.1f dB (worst at %.2f)", worst, worstNote);
}

static void test(void) {
    PHDroneParams p; ph_drone_default_params(&p);
    PHDrone *d = ph_drone_create(SR);
    ph_drone_set_params(d, &p);

    printf("== silence until a chord ==\n");
    Stat s = run(d, 0.5, NULL, NULL);
    CHECK(s.peak == 0, "no chord → output untouched (peak %.3g)", s.peak);

    printf("== chord-born voices, pure tuning ==\n");
    p.spread = 0; ph_drone_set_params(d, &p);
    ph_drone_set_chord(d, CMAJ, 3, 0);
    s = run(d, 3.0, NULL, NULL);
    CHECK(s.rms > 0.01 && !s.nan, "C major sounds (rms %.3f, peak %.3f)", s.rms, s.peak);
    CHECK(s.peak < 1.2, "level sane at defaults (peak %.3f)", s.peak);
    {
        double c = 130.8128, e = c * 5.0 / 4.0, g = c * 3.0 / 2.0;
        double ec = cents(ph_drone_debug_target_hz(d, nearestVoice(d, e)), e);
        double gc = cents(ph_drone_debug_target_hz(d, nearestVoice(d, g)), g);
        double cc = cents(ph_drone_debug_target_hz(d, nearestVoice(d, c)), c);
        CHECK(fabs(cc) < 0.05, "root stays equal-tempered C3 (%.3f ¢)", cc);
        CHECK(fabs(ec) < 0.05, "third is a pure 5/4 (%.3f ¢ off; 12-TET would be +13.7)", ec);
        CHECK(fabs(gc) < 0.05, "fifth is a pure 3/2 (%.3f ¢ off; 12-TET would be −2.0)", gc);
    }

    printf("== voice-leading glide: common tones hold still ==\n");
    {
        float before[8], after[8]; int nv = ph_drone_voice_count();
        for (int i = 0; i < nv; i++) before[i] = ph_drone_debug_target_hz(d, i);
        ph_drone_set_chord(d, AMIN, 3, 9);   /* A minor shares C and E with C major */
        int moved = 0, held = 0;
        for (int i = 0; i < nv; i++) {
            after[i] = ph_drone_debug_target_hz(d, i);
            double c = fabs(cents(after[i], before[i]));
            if (c < 0.5) held++;
            else if (c < 300) moved++;
        }
        /* against an A root, C and E are pure 6/5 and 3/2: they move a few cents, never a step */
        int smallMoves = 0;
        for (int i = 0; i < nv; i++) { double c = fabs(cents(after[i], before[i])); if (c > 0.5 && c < 40) smallMoves++; }
        CHECK(held + smallMoves >= 3, "C major → A minor: %d voices hold or retune by cents (common tones), %d move by a step", held + smallMoves, nv - held - smallMoves);
        double mid0 = ph_drone_debug_voice_hz(d, 0);
        run(d, ph_drone_glide_seconds(p.glide) * 0.5, NULL, NULL);
        int gliding = 0;
        for (int i = 0; i < nv; i++) {
            double now = ph_drone_debug_voice_hz(d, i);
            double tot = fabs(cents(after[i], before[i]));
            double left = fabs(cents(after[i], now));
            if (tot > 50 && left > 5 && left < tot - 5) gliding++;
        }
        (void)mid0;
        CHECK(gliding >= 1, "half-way through the glide the moving voice is between chords (%d gliding)", gliding);
        run(d, ph_drone_glide_seconds(p.glide) * 0.7 + 0.1, NULL, NULL);
        double worst = 0;
        for (int i = 0; i < nv; i++) {
            double c = fabs(cents(ph_drone_debug_voice_hz(d, i), after[i]));
            if (c > worst) worst = c;
        }
        CHECK(worst < 12, "after the glide every voice has landed (worst %.2f ¢ incl. drift)", worst);

        /* GLIDE 0 = OFF: the next chord change is instant (one control tick, < 1 ms) */
        PHDroneParams q = p; q.glide = 0; ph_drone_set_params(d, &q);
        CHECK(ph_drone_glide_seconds(0) == 0.0f, "GLIDE 0 reads OFF");
        for (int i = 0; i < nv; i++) before[i] = ph_drone_debug_voice_hz(d, i);
        ph_drone_set_chord(d, CMAJ, 3, 0);
        run(d, 0.002, NULL, NULL);
        double worstOff = 0;
        for (int i = 0; i < nv; i++) {
            double c = fabs(cents(ph_drone_debug_voice_hz(d, i), ph_drone_debug_target_hz(d, i)));
            if (c > worstOff) worstOff = c;
        }
        CHECK(worstOff < 12, "GLIDE OFF: 2 ms after the change every voice is already on the new chord (worst %.2f ¢ incl. drift)", worstOff);
        ph_drone_set_params(d, &p);
    }

    printf("== tempo-locked beating ==\n");
    {
        PHDroneParams q = p;
        CHECK(ph_drone_beat_step(0) == 0 && ph_drone_beat_step(1) == 5, "DETUNE steps OFF … 4/BEAT");
        q.detune = 0.6f;   /* step 3 = 1/BEAT */
        CHECK(fabs(ph_drone_beat_hz(q.detune, 120) - 2.0) < 1e-6, "120 BPM, 1/BEAT → 2 Hz beat (%.3f)", ph_drone_beat_hz(q.detune, 120));
        CHECK(fabs(ph_drone_beat_hz(0.2f, 90) - 0.375) < 1e-6, "90 BPM, 1/BAR → 0.375 Hz beat (%.4f)", ph_drone_beat_hz(0.2f, 90));
        /* measure: single note, no drift/strings/air/filter colour; amplitude envelope of a low band */
        PHDrone *b = ph_drone_create(SR);
        q.spread = 0; q.drift = 0; q.strings = 0; q.air = 0; q.swirl = 0; q.cut = 1; q.reso = 0; q.drive = 0;
        q.attack = 0; q.detune = 0.6f;
        ph_drone_set_params(b, &q); ph_drone_set_tempo(b, 120);
        float one = 48; ph_drone_set_chord(b, &one, 1, 0);
        int N = (int)(SR * 4); float *L = malloc(sizeof(float) * N), *R = malloc(sizeof(float) * N);
        run(b, 4.0, L, R);
        /* fundamental energy in 10 ms windows via a narrow resonator at 130.8 Hz */
        double w = 2 * M_PI * 130.8128 / SR, y1 = 0, y2 = 0, cw = 2 * cos(w);
        int win = 480, nwin = N / win; double *env = calloc(nwin, sizeof(double));
        for (int i = 0; i < N; i++) {
            double y = L[i] + cw * y1 * 0.999 - y2 * 0.998; y2 = y1; y1 = y;
            env[i / win] += y * y;
        }
        /* smooth (50 ms), then count deep dips after 0.5 s: 2 Hz → 7 in 3.5 s */
        double *sm = calloc(nwin, sizeof(double));
        for (int k = 2; k < nwin - 2; k++) sm[k] = (env[k-2] + env[k-1] + env[k] + env[k+1] + env[k+2]) / 5;
        int minima = 0;
        for (int k = 52; k < nwin - 3; k++) {
            if (!(sm[k] <= sm[k - 1] && sm[k] < sm[k + 1])) continue;
            double mx = 0; for (int j = k - 15; j <= k + 15; j++) if (j > 1 && j < nwin - 2 && sm[j] > mx) mx = sm[j];
            if (sm[k] < 0.35 * mx) minima++;
        }
        free(sm);
        CHECK(minima >= 5 && minima <= 9, "1/BEAT at 120 BPM beats about twice a second (%d dips in 3.5 s)", minima);
        free(env); free(L); free(R); ph_drone_destroy(b);
    }

    printf("== climb = endless rise ==\n");
    {
        ph_drone_set_chord(d, FMAJ, 3, 5);
        ph_drone_climb(d, +1);
        CHECK(ph_drone_debug_rise_active(d), "climb up starts the rise");
        Stat r = run(d, 1.5, NULL, NULL);
        CHECK(!r.nan && r.peak < 1.5, "rise stays clean (peak %.3f)", r.peak);
        run(d, 10.0, NULL, NULL);
        CHECK(!ph_drone_debug_rise_active(d), "rise ends on its own");
        p.rise = 0; ph_drone_set_params(d, &p);
        ph_drone_climb(d, -1);
        Stat r2 = run(d, 0.5, NULL, NULL);
        CHECK(!r2.nan, "fall with RISE 0 is silent and clean");
        p.rise = 0.5f; ph_drone_set_params(d, &p);
    }

    printf("== the rise is heard, the strings are heard ==\n");
    {
        double with[2];
        for (int k = 0; k < 2; k++) {
            PHDroneParams q; ph_drone_default_params(&q); q.rise = k ? 0.85f : 0.0f; q.drift = 0;
            PHDrone *e = ph_drone_create(SR); ph_drone_set_params(e, &q);
            ph_drone_set_chord(e, CMAJ, 3, 0); run(e, 3.0, NULL, NULL);
            ph_drone_set_chord(e, FMAJ, 3, 5); ph_drone_climb(e, 1);
            with[k] = run(e, 3.0, NULL, NULL).rms; ph_drone_destroy(e);
        }
        CHECK(20 * log10(with[1] / with[0]) > 1.0, "a climb at RISE 85 lifts the level by %.1f dB over its length", 20 * log10(with[1] / with[0]));
        for (int k = 0; k < 2; k++) {
            PHDroneParams q; ph_drone_default_params(&q); q.strings = k ? 1.0f : 0.0f; q.air = 0;
            PHDrone *e = ph_drone_create(SR); ph_drone_set_params(e, &q);
            ph_drone_set_chord(e, CMAJ, 3, 0); with[k] = run(e, 3.0, NULL, NULL).rms; ph_drone_destroy(e);
        }
        CHECK(20 * log10(with[1] / with[0]) > 1.5, "STRINGS 100 adds %.1f dB of ringing", 20 * log10(with[1] / with[0]));
    }

    printf("== release ==\n");
    {
        p.release = 0.2f; p.strings = 0.3f; ph_drone_set_params(d, &p);
        ph_drone_set_chord(d, NULL, 0, -1);
        run(d, 8.0, NULL, NULL);
        CHECK(!ph_drone_is_active(d), "after release the engine parks (no cost when silent)");
        Stat z = run(d, 0.2, NULL, NULL);
        CHECK(z.peak == 0, "parked = exactly silent");
        ph_drone_set_chord(d, GMAJ, 3, 7);
        Stat g = run(d, 2.0, NULL, NULL);
        CHECK(g.rms > 0.01, "a new chord after silence lands and sounds (rms %.3f)", g.rms);
    }
    ph_drone_destroy(d);

    printf("== every corner of every knob is stable ==\n");
    {
        int bad = 0; double worstPeak = 0;
        PHDrone *c = ph_drone_create(SR);
        srand(7);
        for (int trial = 0; trial < 160; trial++) {
            PHDroneParams q; float *f = (float *)&q;
            ph_drone_default_params(&q);
            float vals[17]; for (int k = 0; k < 17; k++) vals[k] = trial < 128 ? ((trial >> (k % 7)) & 1 ? 1.0f : 0.0f) : (float)rand() / RAND_MAX;
            q.spread = vals[0]; q.detune = vals[1]; q.drift = vals[2]; q.glide = vals[3] * 0.3f;
            q.swirl = vals[4]; q.strings = vals[5]; q.buzz = vals[6]; q.air = vals[7];
            q.cut = vals[8]; q.reso = vals[9]; q.mode = vals[10] > 0.5f; q.drive = vals[11];
            q.rise = vals[12]; q.airRate = vals[13]; q.attack = vals[14] * 0.3f; q.release = vals[15] * 0.3f; q.level = 0.5f + 0.5f * vals[16];
            (void)f;
            ph_drone_set_params(c, &q);
            ph_drone_set_tempo(c, 60 + (trial * 37) % 200);
            float ch[6] = { 24 + (trial % 30), 31 + (trial % 30), 36 + (trial % 30), 40 + (trial % 30), 43 + (trial % 30), 95 };
            ph_drone_set_chord(c, ch, 2 + trial % 5, trial % 12);
            if (trial % 3 == 0) ph_drone_climb(c, trial % 2 ? 1 : -1);
            Stat r = run(c, 0.35, NULL, NULL);
            if (r.nan || r.peak > 2.01) bad++;
            if (r.peak > worstPeak) worstPeak = r.peak;
        }
        /* hostile input */
        float evil[3] = { NAN, INFINITY, -1e9f };
        ph_drone_set_chord(c, evil, 3, 99);
        Stat r = run(c, 0.3, NULL, NULL);
        CHECK(!r.nan, "NaN / Inf / absurd notes never reach the output");
        ph_drone_set_tempo(c, NAN);
        /* the lead at every corner too */
        for (int trial = 0; trial < 96; trial++) {
            PHDroneParams q; ph_drone_default_params(&q);
            q.lead = (trial & 1) ? 1.0f : (float)rand() / RAND_MAX; q.snarl = (trial & 2) ? 1.0f : (float)rand() / RAND_MAX;
            q.leadWave = (trial & 4) ? 1.0f : 0.0f; q.leadGlide = (trial & 8) ? 1.0f : 0.0f;
            q.drive = (trial & 16) ? 1.0f : 0.0f; q.reso = (trial & 32) ? 1.0f : 0.2f; q.level = 1.0f; q.strings = 1.0f; q.buzz = 1.0f;
            ph_drone_set_params(c, &q);
            float ch[3] = { 36 + trial % 24, 43 + trial % 24, 48 + trial % 24 };
            if (trial % 3) ph_drone_set_chord(c, ch, 3, trial % 12); else ph_drone_set_chord(c, NULL, 0, -1);
            ph_drone_lead_on(c, (trial % 4 == 0) ? 115 : (trial % 4 == 1 ? 12 : 40 + trial % 50), (trial % 5) / 4.0f);
            Stat r = run(c, 0.25, NULL, NULL);
            if (trial % 7 == 0) ph_drone_lead_off(c);
            if (r.nan || r.peak > 2.01) bad++;
            if (r.peak > worstPeak) worstPeak = r.peak;
        }
        ph_drone_lead_on(c, NAN, 1); ph_drone_lead_on(c, INFINITY, NAN);
        r = run(c, 0.2, NULL, NULL);
        CHECK(!r.nan, "NaN / Inf lead notes never reach the output");
        CHECK(bad == 0, "160 knob corners + 96 lead corners + random patches: no NaN, peak ≤ 2 (the soft ceiling) at up to +6 dB LEVEL (worst %.2f)", worstPeak);
        ph_drone_destroy(c);
    }
    leadTests();
}

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }

static void bench(void) {
    PHDroneParams p; ph_drone_default_params(&p);
    const char *names[] = { "defaults", "strings+buzz+air max", "rise running", "lead + SNARL 100" };
    for (int k = 0; k < 4; k++) {
        PHDrone *d = ph_drone_create(SR);
        PHDroneParams q = p;
        if (k == 1) { q.strings = 1; q.buzz = 1; q.air = 1; }
        ph_drone_set_params(d, &q);
        if (k == 3) { q.snarl = 1; q.leadWave = 1; ph_drone_set_params(d, &q); }
        float ch[4] = {48, 52, 55, 59}; ph_drone_set_chord(d, ch, 4, 0);
        if (k == 3) ph_drone_lead_on(d, 72, 1);
        run(d, 0.5, NULL, NULL);
        float mid[BLK], side[BLK]; int blocks = (int)(SR * 10 / BLK);
        double t0 = now();
        for (int b = 0; b < blocks; b++) {
            if (k == 2 && b % 4000 == 0) ph_drone_climb(d, 1);
            memset(mid, 0, sizeof mid); memset(side, 0, sizeof side);
            ph_drone_render(d, mid, side, BLK);
        }
        double dt = now() - t0;
        printf("  %-22s 10 s of audio in %6.1f ms  →  %.2f %% of one core per track (%.0f× real time)\n",
               names[k], dt * 1000, dt / 10.0 * 100, 10.0 / dt);
        ph_drone_destroy(d);
    }
}

extern volatile unsigned long ph_malloc_count __attribute__((weak));
static void noalloc(void) {
    if (!&ph_malloc_count) { printf("  noalloc needs LD_PRELOAD=libmalloc_count.so\n"); fails++; return; }
    PHDroneParams p; ph_drone_default_params(&p);
    PHDrone *d = ph_drone_create(SR);
    float mid[BLK], side[BLK];
    unsigned long before = ph_malloc_count;
    for (int b = 0; b < 4000; b++) {
        p.cut = (b % 100) / 100.0f; p.detune = (b % 6) / 5.0f; p.strings = (b % 7) / 6.0f; p.buzz = (b % 5) / 4.0f;
        ph_drone_set_params(d, &p);
        ph_drone_set_tempo(d, 80 + b % 100);
        if (b % 200 == 0) { float ch[3] = {48 + b % 12, 52, 55}; ph_drone_set_chord(d, ch, 3, b % 12); ph_drone_climb(d, b % 400 ? 1 : -1); }
        if (b % 1000 == 999) ph_drone_set_chord(d, NULL, 0, -1);
        p.snarl = (b % 9) / 8.0f; p.leadWave = (b % 4) / 3.0f; p.leadGlide = (b % 3) / 2.0f;
        if (b % 50 == 0) ph_drone_lead_on(d, 60 + b % 24, 0.8f);
        if (b % 50 == 30) ph_drone_lead_off(d);
        memset(mid, 0, sizeof mid); memset(side, 0, sizeof side);
        ph_drone_render(d, mid, side, BLK);
    }
    unsigned long used = ph_malloc_count - before;
    CHECK(used == 0, "NOALLOC: %lu allocations in 4000 render blocks (chords, climbs, lead notes, releases, every knob moving)", used);
    ph_drone_destroy(d);
}

/* ---- listening renders ------------------------------------------------- */

static void wav(const char *path, const float *L, const float *R, int n) {
    FILE *f = fopen(path, "wb"); if (!f) { perror(path); return; }
    int sr = (int)SR, bytes = n * 4;
    fwrite("RIFF", 1, 4, f); int v = 36 + bytes; fwrite(&v, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f);
    v = 16; fwrite(&v, 4, 1, f); short s = 1; fwrite(&s, 2, 1, f); s = 2; fwrite(&s, 2, 1, f);
    fwrite(&sr, 4, 1, f); v = sr * 4; fwrite(&v, 4, 1, f); s = 4; fwrite(&s, 2, 1, f); s = 16; fwrite(&s, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&bytes, 4, 1, f);
    for (int i = 0; i < n; i++) {
        short a = (short)lrintf(fmaxf(-1, fminf(1, L[i])) * 32000), b = (short)lrintf(fmaxf(-1, fminf(1, R[i])) * 32000);
        fwrite(&a, 2, 1, f); fwrite(&b, 2, 1, f);
    }
    fclose(f);
}

typedef struct { double at; const float *ch; int n; int root; int climb; } Ev;
typedef struct { double beat, len; float note; } LeadEv;          /* beats; len ≥ the gap to the next note = legato */
static const LeadEv *gLead = NULL; static int gLeadN = 0; static double gLeadOct = 0;
static void render(const char *dir, const char *name, PHDroneParams q, double bpm, const Ev *ev, int nev, double len) {
    PHDrone *d = ph_drone_create(SR); ph_drone_set_params(d, &q); ph_drone_set_tempo(d, bpm);
    int N = (int)(SR * len); float *L = calloc(N, sizeof(float)), *R = calloc(N, sizeof(float));
    int e = 0; long pos = 0; float mid[BLK], side[BLK];
    int le = 0, loff = 0; double offAt = -1; const double spb = 60.0 / bpm;
    while (pos < N) {
        if (offAt >= 0 && offAt * SR <= pos && !loff) { ph_drone_lead_off(d); loff = 1; }
        while (le < gLeadN && gLead[le].beat * spb * SR <= pos) {
            ph_drone_lead_on(d, gLead[le].note + (float)gLeadOct, 0.85f); loff = 0;
            offAt = (gLead[le].beat + gLead[le].len) * spb - 0.04;
            if (le + 1 < gLeadN && gLead[le + 1].beat <= gLead[le].beat + gLead[le].len + 1e-6) offAt = -1;   /* legato */
            le++;
        }
        while (e < nev && ev[e].at * SR <= pos) {
            ph_drone_set_chord(d, ev[e].ch, ev[e].n, ev[e].root);
            if (ev[e].climb) ph_drone_climb(d, ev[e].climb);
            e++;
        }
        int n = N - pos > BLK ? BLK : (int)(N - pos);
        memset(mid, 0, sizeof mid); memset(side, 0, sizeof side);
        ph_drone_render(d, mid, side, n);
        for (int i = 0; i < n; i++) { L[pos + i] = mid[i] + side[i]; R[pos + i] = mid[i] - side[i]; }
        pos += n;
    }
    char path[1024]; snprintf(path, sizeof path, "%s/%s.wav", dir, name);
    wav(path, L, R, N); printf("  wrote %s\n", path);
    free(L); free(R); ph_drone_destroy(d);
}

static void listen(const char *dir) {
    PHDroneParams p; ph_drone_default_params(&p);
    static const float Cm[3] = {48, 51, 55}, Ab[3] = {44, 48, 51}, Eb[3] = {51, 55, 58}, Bb[3] = {46, 50, 53};
    Ev prog[] = { {0, CMAJ, 3, 0, 0}, {6, AMIN, 3, 9, 0}, {12, FMAJ, 3, 5, 0}, {18, GMAJ, 3, 7, 0}, {24, NULL, 0, -1, 0} };
    render(dir, "01_defaults_progression", p, 90, prog, 5, 30);
    Ev climb[] = { {0, Cm, 3, 0, 0}, {6, Ab, 3, 8, 1}, {14, Eb, 3, 3, 1}, {22, Bb, 3, 10, -1}, {30, NULL, 0, -1, 0} };
    PHDroneParams q = p; q.rise = 0.85f; q.glide = 0.65f;
    render(dir, "02_climb_rise_and_fall", q, 90, climb, 5, 38);
    q = p; q.detune = 0.4f; Ev hold[] = { {0, CMAJ, 3, 0, 0}, {12, NULL, 0, -1, 0} };
    render(dir, "03_detune_half_bar_90bpm", q, 90, hold, 2, 16);
    q = p; q.detune = 0.8f; render(dir, "04_detune_2_per_beat_90bpm", q, 90, hold, 2, 16);
    q = p; q.strings = 0.9f; q.buzz = 0.8f; q.air = 0.5f; q.cut = 0.75f;
    render(dir, "05_tanpura_strings_buzz_air", q, 90, prog, 5, 30);
    q = p; q.swirl = 1.0f; q.spread = 0.9f; render(dir, "06_wide_swirl", q, 90, prog, 5, 30);
    q = p; q.mode = 1; q.cut = 0.55f; q.reso = 0.85f; q.drive = 0.8f; render(dir, "07_bandpass_driven", q, 90, prog, 5, 30);
    q = p; q.air = 1.0f; q.strings = 1.0f; q.airRate = 0.8f; q.glide = 0.2f; render(dir, "08_air_and_strings_max", q, 90, prog, 5, 30);
    /* LEAD over the defaults progression (C · Am · F · G, six seconds = nine beats each at 90 BPM) */
    static const LeadEv mel[] = {
        {0, 2, 67}, {2, 1, 76}, {3, 1, 74}, {4, 2, 72}, {6, 1, 67}, {7, 1.5, 69},
        {9, 2, 72}, {11, 1.5, 76}, {12.5, 0.5, 74}, {13, 2, 72}, {15, 2.5, 69},
        {18, 1, 69}, {19, 1, 72}, {20, 3, 77}, {23, 1.5, 76},
        {27, 2, 74}, {29, 1, 71}, {30, 1, 74}, {31, 3, 79}, {34, 1, 74}, {35, 1, 71} };
    gLead = mel; gLeadN = (int)(sizeof mel / sizeof mel[0]);
    q = p; gLeadOct = 0; render(dir, "09_lead_over_drone", q, 90, prog, 5, 30);
    q = p; q.snarl = 0.75f; q.leadWave = 0.75f; q.leadGlide = 0.45f; q.cut = 0.66f; q.reso = 0.35f; q.drive = 0.5f; gLeadOct = -12;
    render(dir, "10_lead_snarl_75", q, 90, prog, 5, 30);
    gLead = NULL; gLeadN = 0;
}

int main(int argc, char **argv) {
    const char *cmd = argc > 1 ? argv[1] : "test";
    if (!strcmp(cmd, "test")) test();
    else if (!strcmp(cmd, "bench")) bench();
    else if (!strcmp(cmd, "noalloc")) noalloc();
    else if (!strcmp(cmd, "listen")) listen(argc > 2 ? argv[2] : ".");
    else { fprintf(stderr, "usage: drone-lab test|bench|noalloc|listen DIR\n"); return 2; }
    if (strcmp(cmd, "bench") && strcmp(cmd, "listen")) printf(fails ? "DRONE: %d FAILED\n" : "DRONE: ALL OK\n", fails);
    return fails ? 1 : 0;
}
