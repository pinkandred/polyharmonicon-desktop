/* FM listening material, rendered by the REAL instrument (the C bridge: AppState, sequencer, FM engine, track FX slots
 * empty, master glue + ceiling, TAPE OFF unless the example says otherwise). One fresh instrument per run
 * (XDG_DATA_HOME = empty scratch dir). Paced in real time because the sequencer follows the wall clock.
 *   build: gcc render_listening.c -o render_listening -L../build -lpolyharmonicon_bridge -Wl,-rpath,<abs>/linux/build -lm
 *   run:   XDG_DATA_HOME=<scratch> ./render_listening <example> <new|old> <out.wav>
 * Both takes use the same panel settings; OLD turns FILT ▸ VOICE to CLASSIC (STRIKE / TOUCH, which only PRISM has, are
 * simply ignored there). The fresh-track example plays each voice's own defaults. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <math.h>
#include <stdarg.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern void ph_free(char *);

static void act(const char *n, const char *fmt, ...) {
    char a[256]; va_list ap; va_start(ap, fmt); vsnprintf(a, sizeof a, fmt, ap); va_end(ap);
    char *r = ph_call(n, a); ph_free(r);
}
static void knob(int page, int slot, double v) { act("deskKnob", "[\"SOUND\",%d,%d,%g]", page, slot, v); }
enum { OPS = 0, FILT = 1, MOD = 2, ADSR = 3, MATRIX = 4, MX2 = 5 };
enum { CHAIN, PAIRS, FORK, DUAL, ORGAN, CROSS, TRI, ADD4 };
#define ALGO(a) ((a) * 100.0 / 7)
#define RATIO(i) ((i) * 100.0 / 24)       /* index into FMRatioTable (see M2DXCore.swift) */

typedef struct {
    double tone, ratio, algo, color, fdbk, mix, dtun, haunt;           /* OPS */
    double matk, mdec, msus, mrel, clvl, mlvl, strike, touch;          /* MOD */
    double atk, dec, sus, rel;                                         /* ADSR (amp) */
    double cut, res, fenv, width, ktrk, offset, growl;                 /* FILT (voice slot 3 is set separately) */
} Patch;

static int NEW = 1;
static void patch(int track, Patch p) {
    act("deskTrack", "[%d]", track);
    act("deskEngineSlot", "[1,64]");                        /* ENGINE → FM */
    double o[8] = {p.tone, p.ratio, p.algo, p.color, p.fdbk, p.mix, p.dtun, p.haunt};
    for (int i = 0; i < 8; i++) knob(OPS, i, o[i]);
    double m[8] = {p.matk, p.mdec, p.msus, p.mrel, p.clvl, p.mlvl, p.strike, p.touch};
    for (int i = 0; i < 8; i++) knob(MOD, i, m[i]);
    double e[4] = {p.atk, p.dec, p.sus, p.rel};
    for (int i = 0; i < 4; i++) knob(ADSR, i, e[i]);
    double f[8] = {p.cut, p.res, p.fenv, NEW ? 100 : 0, p.width, p.ktrk, p.offset, p.growl};
    for (int i = 0; i < 8; i++) knob(FILT, i, f[i]);
}
static void note(int step, int deg, int len, double vel) { act("deskNoteSet", "[-1,-1,%d,%d,0,%d,-1,%.2f]", step, deg, len, vel); }
static void octave(int n) { for (int i = 0; i < abs(n); i++) act("deskOctave", "[%d]", n > 0 ? 1 : -1); }

#define BLK 256
#define MAXS (48000 * 60)
static float out[MAXS * 2]; static int nout = 0;
typedef void (*Auto)(double t);
static void run(double seconds, Auto automation) {
    static float b[BLK * 2];
    act("play", "[]");
    int blocks = (int)(seconds * 48000 / BLK);
    for (int k = 0; k < blocks && nout + BLK <= MAXS; k++) {
        if (automation) automation(k * BLK / 48000.0);
        ph_pump(); ph_render(b, BLK);
        memcpy(out + nout * 2, b, sizeof b); nout += BLK;
        usleep(BLK * 1000000 / 48000);
    }
    act("stop", "[]");
    for (int k = 0; k < 48000 * 3 / BLK && nout + BLK <= MAXS; k++) {   /* 3 s of release tail */
        ph_pump(); ph_render(b, BLK); memcpy(out + nout * 2, b, sizeof b); nout += BLK; usleep(BLK * 1000000 / 48000);
    }
}
static void wav(const char *path) {
    FILE *f = fopen(path, "wb"); if (!f) { perror(path); exit(1); }
    unsigned bytes = nout * 8, v; unsigned short h[2] = {3, 2}, h2[2] = {8, 32};
    fwrite("RIFF", 1, 4, f); v = 36 + bytes; fwrite(&v, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f);
    v = 16; fwrite(&v, 4, 1, f); fwrite(h, 2, 2, f); v = 48000; fwrite(&v, 4, 1, f); v = 48000 * 8; fwrite(&v, 4, 1, f);
    fwrite(h2, 2, 2, f); fwrite("data", 1, 4, f); fwrite(&bytes, 4, 1, f); fwrite(out, 4, nout * 2, f); fclose(f);
}

static double bpm = 96;
static void bars(int steps) { act("deskSeqLen", "[%d]", steps); }
static double secs(int steps) { return steps * 60.0 / bpm / 4; }
static void solo_track(int t) { act("deskSolo", "[%d]", t); }

/* defaults to start from: quiet, plain sine-ish EP-voiced defaults of a fresh track, then each example overrides */
#define BASE { 0, RATIO(3), ALGO(PAIRS), 50, 0, 0, 50, 0,   3, 38, 0, 28, 78, 52, 40, 60,   0, 58, 22, 16,   100, 0, 0, 0, 0, 50, 0 }

static void autoSweepTone(double t) { double v = 10 + 70 * (t / 14.0); if (v > 80) v = 80; act("deskTrack", "[0]"); knob(OPS, 0, v); }
static void autoFeedback(double t) { double v = t / 14.0 * 100; if (v > 100) v = 100; act("deskTrack", "[0]"); knob(OPS, 4, v); }
static void autoVelSweep(double t) { (void)t; }

static void phrase(const int *st, const int *dg, const int *ln, int n, double vel, double accent) {
    for (int i = 0; i < n; i++) note(st[i], dg[i], ln[i], (i % 4 == 0) ? accent : vel);
}

static void example(const char *name) {
    act("setBPM", "[%d]", (int)bpm);
    act("deskScale", "[9,\"Minor\"]");
    act("deskTrack", "[0]"); act("deskPatternClear", "[]");
    Patch P = BASE;
    if (!strcmp(name, "electric-piano")) {            /* PAIRS, 1:1 modulator, tine pair on the Y tap */
        P = (Patch){38, RATIO(3), ALGO(PAIRS), 50, 8, 35, 54, 0,   2, 30, 8, 25, 80, 50, 55, 70,   0, 62, 18, 22,   100, 0, 0, 35, 35, 54, 0};
        patch(0, P); bars(32);
        int st[] = {0, 3, 6, 8, 12, 16, 19, 22, 24, 28}, dg[] = {4, 6, 7, 6, 4, 2, 4, 7, 9, 7}, ln[] = {2, 2, 2, 4, 4, 2, 2, 2, 4, 4};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], ln[i], (i % 3 == 0) ? 0.95 : 0.55 + 0.05 * (i % 4));
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "bell")) {                      /* 3.5:1 inharmonic modulator, long decay */
        P = (Patch){45, RATIO(9), ALGO(PAIRS), 50, 0, 40, 52, 0,   1, 52, 6, 50, 80, 50, 60, 55,   0, 80, 0, 60,   100, 0, 0, 30, 30, 50, 0};
        patch(0, P); octave(1); bars(32);
        int st[] = {0, 8, 16, 22, 24}, dg[] = {4, 2, 0, 4, 7}, ln[] = {6, 6, 6, 4, 8};
        for (int i = 0; i < 5; i++) note(st[i], dg[i], ln[i], i == 4 ? 0.9 : 0.75);
        run(secs(32) * 1.6, 0); return;
    }
    if (!strcmp(name, "glass")) {                     /* ORGAN: A→C plus two sines; high ratio, low index, slow bloom */
        P = (Patch){26, RATIO(11), ALGO(ORGAN), 50, 0, 55, 60, 10,   8, 60, 30, 50, 75, 50, 25, 70,   8, 72, 45, 55,   100, 0, 0, 55, 55, 58, 0};
        patch(0, P); octave(1); bars(32);
        int st[] = {0, 4, 8, 12, 16, 22}, dg[] = {4, 6, 7, 9, 7, 4}, ln[] = {4, 4, 4, 4, 6, 8};
        for (int i = 0; i < 6; i++) note(st[i], dg[i], ln[i], 0.5 + 0.08 * (i % 4));
        run(secs(32) * 1.6, 0); return;
    }
    if (!strcmp(name, "mallet")) {
        P = (Patch){35, RATIO(10), ALGO(PAIRS), 50, 0, 0, 50, 0,   1, 14, 0, 18, 80, 50, 75, 75,   0, 30, 0, 18,   100, 0, 0, 25, 40, 50, 0};
        patch(0, P); bars(32);
        int dg[] = {0, 2, 4, 7, 4, 2, 5, 9};
        for (int i = 0; i < 32; i += 2) note(i, dg[(i / 2) % 8], 1, (i % 8 == 0) ? 1.0 : 0.45 + 0.1 * ((i / 2) % 4));
        run(secs(32) * 1.7, 0); return;
    }
    if (!strcmp(name, "woody-percussion")) {
        P = (Patch){52, RATIO(6), ALGO(CHAIN), 50, 35, 0, 50, 0,   1, 10, 0, 10, 80, 50, 85, 65,   0, 24, 0, 10,   78, 25, 20, 0, 0, 50, 0};
        patch(0, P); octave(-1); bars(32);
        int st[] = {0, 3, 6, 10, 12, 14, 16, 19, 22, 26, 28, 30}, dg[] = {0, 0, 4, 0, 2, 0, 0, 0, 4, 0, 5, 7};
        for (int i = 0; i < 12; i++) note(st[i], dg[i], 1, (i % 4 == 0) ? 1.0 : 0.55);
        run(secs(32) * 1.8, 0); return;
    }
    if (!strcmp(name, "fm-bass")) {
        P = (Patch){40, RATIO(3), ALGO(CHAIN), 50, 25, 0, 50, 0,   2, 30, 30, 15, 80, 50, 40, 70,   0, 40, 65, 14,   100, 0, 0, 0, 0, 50, 0};
        patch(0, P); octave(-2); bars(32);
        int st[] = {0, 3, 6, 8, 10, 12, 14, 16, 19, 22, 24, 27, 28, 30}, dg[] = {0, 0, 7, 0, 5, 6, 0, 3, 3, 10, 3, 4, 6, 7};
        for (int i = 0; i < 14; i++) note(st[i], dg[i], (i % 3 == 0) ? 2 : 1, (i % 4 == 0) ? 1.0 : 0.65);
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "bright-bass")) {
        P = (Patch){62, RATIO(6), ALGO(CHAIN), 50, 45, 0, 50, 0,   1, 22, 20, 14, 80, 55, 55, 70,   0, 35, 55, 12,   100, 0, 0, 0, 0, 50, 0};
        patch(0, P); octave(-1); bars(32);
        int st[] = {0, 3, 6, 8, 10, 12, 14, 16, 19, 22, 24, 27, 28, 30}, dg[] = {0, 0, 7, 0, 5, 6, 0, 3, 3, 10, 3, 4, 6, 7};
        for (int i = 0; i < 14; i++) note(st[i], dg[i], (i % 3 == 0) ? 2 : 1, (i % 4 == 0) ? 1.0 : 0.6);
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "digital-brass")) {
        P = (Patch){55, RATIO(3), ALGO(CHAIN), 50, 30, 0, 52, 0,   14, 40, 55, 20, 80, 50, 15, 80,   14, 40, 70, 25,   100, 0, 0, 25, 0, 50, 0};
        patch(0, P); bars(32);
        int st[] = {0, 8, 16, 24}, dg[] = {4, 6, 5, 4}, ln[] = {7, 7, 7, 8};
        for (int i = 0; i < 4; i++) note(st[i], dg[i], ln[i], 0.5 + 0.15 * i);
        act("deskNoteSet", "[-1,-1,2,9,0,4,-1,0.9]");
        run(secs(32) * 1.5, 0); return;
    }
    if (!strcmp(name, "crystalline-pad")) {
        P = (Patch){30, RATIO(8), ALGO(PAIRS), 50, 0, 60, 65, 20,   50, 60, 50, 60, 80, 50, 10, 55,   55, 70, 80, 70,   100, 0, 0, 70, 50, 54, 0};
        patch(3, P); bars(64);
        int prog[] = {0, 5, 2, 6};
        for (int b = 0; b < 4; b++) act("deskChordSet", "[%d,%d,15]", b * 16, prog[b]);
        solo_track(3);
        run(secs(64), 0); return;
    }
    if (!strcmp(name, "evolving-pad")) {
        P = (Patch){35, RATIO(15), ALGO(DUAL), 50, 12, 40, 62, 55,   80, 90, 40, 80, 80, 50, 0, 50,   60, 80, 85, 80,   100, 0, 0, 80, 40, 52, 0};
        patch(3, P); bars(64);
        int prog[] = {0, 3, 5, 4};
        for (int b = 0; b < 4; b++) act("deskChordSet", "[%d,%d,15]", b * 16, prog[b]);
        knob(MX2, 1, 45); knob(MX2, 0, 15);          /* GHOST → DEPTH, GHOST → RATIO: slow drift in the spectrum */
        solo_track(3); run(secs(64), 0); return;
    }
    if (!strcmp(name, "metallic-percussion")) {
        P = (Patch){70, RATIO(20), ALGO(TRI), 62, 40, 50, 55, 15,   1, 20, 0, 15, 80, 55, 85, 60,   0, 25, 0, 18,   100, 0, 0, 0, 0, 50, 0};
        patch(0, P); octave(1); bars(32);
        int st[] = {0, 4, 6, 8, 12, 16, 20, 22, 24, 28}, dg[] = {2, 4, 4, 7, 4, 2, 4, 4, 9, 4};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], 1, (i % 4 == 0) ? 1.0 : 0.6);
        run(secs(32) * 1.7, 0); return;
    }
    if (!strcmp(name, "aggressive-feedback")) {
        P = (Patch){50, RATIO(3), ALGO(CHAIN), 55, 80, 0, 50, 0,   2, 50, 60, 20, 80, 50, 50, 60,   0, 70, 60, 20,   80, 35, 0, 0, 0, 50, 60};
        patch(0, P); octave(-1); bars(32);
        int st[] = {0, 6, 8, 14, 16, 22, 24}, dg[] = {0, 0, 3, 0, 5, 3, 0}, ln[] = {4, 2, 4, 2, 4, 2, 6};
        for (int i = 0; i < 7; i++) note(st[i], dg[i], ln[i], 0.9);
        run(secs(32) * 1.6, 0); return;
    }
    if (!strcmp(name, "inharmonic-texture")) {
        P = (Patch){65, RATIO(17), ALGO(CROSS), 50, 15, 50, 58, 70,   30, 60, 35, 60, 75, 55, 30, 60,   40, 80, 70, 70,   100, 0, 0, 70, 0, 50, 0};
        patch(0, P); bars(32);
        knob(MX2, 1, 50); knob(MX2, 0, 20);
        note(0, 0, 12, 0.8); note(14, 3, 12, 0.7); note(26, 5, 6, 0.75);
        run(secs(32) * 1.6, 0); return;
    }
    if (!strcmp(name, "delicate-high")) {
        P = (Patch){22, RATIO(8), ALGO(PAIRS), 50, 0, 30, 52, 0,   1, 40, 0, 30, 75, 50, 20, 85,   0, 55, 0, 35,   100, 0, 0, 40, 65, 52, 0};
        patch(0, P); octave(2); bars(32);
        int st[] = {0, 3, 6, 10, 12, 16, 19, 22, 24, 28}, dg[] = {4, 6, 7, 9, 7, 6, 4, 2, 4, 0};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], 1, 0.30 + 0.07 * (i % 5));
        run(secs(32) * 1.6, 0); return;
    }
    if (!strcmp(name, "velocity-ladder")) {           /* the same EP, one note at each of 8 velocities, twice */
        P = (Patch){38, RATIO(3), ALGO(PAIRS), 50, 8, 35, 54, 0,   2, 30, 8, 25, 80, 50, 55, 70,   0, 62, 18, 22,   100, 0, 0, 35, 35, 54, 0};
        patch(0, P); bars(32);
        double v[] = {0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.0, 0.25};
        for (int i = 0; i < 8; i++) note(i * 4, 4, 3, v[i]);
        run(secs(32) * 1.0, 0); return;
    }
    if (!strcmp(name, "feedback-sweep")) {            /* FDBK 0 → 100 over 14 s on one held note */
        P = (Patch){40, RATIO(3), ALGO(CHAIN), 50, 0, 0, 50, 0,   2, 30, 100, 30, 80, 50, 0, 0,   0, 60, 100, 40,   100, 0, 0, 0, 0, 50, 0};
        patch(0, P); octave(-1); bars(64); note(0, 0, 60, 0.85);
        run(14.5, autoFeedback); return;
    }
    if (!strcmp(name, "tone-sweep")) {                /* TONE 10 → 80 on a bell, repeated notes (NEW shows the bandwidth management) */
        P = (Patch){10, RATIO(9), ALGO(PAIRS), 50, 0, 40, 52, 0,   1, 52, 6, 50, 80, 50, 60, 55,   0, 80, 0, 60,   100, 0, 0, 30, 30, 50, 0};
        patch(0, P); octave(2); bars(64);
        for (int i = 0; i < 16; i++) note(i * 4, (i * 2) % 7, 3, 0.8);
        run(14.5, autoSweepTone); return;
    }
    if (!strcmp(name, "sequence")) {                  /* bass + bell-EP lead + pad, three FM tracks */
        P = (Patch){40, RATIO(3), ALGO(CHAIN), 50, 25, 0, 50, 0,   2, 30, 30, 15, 80, 50, 40, 70,   0, 40, 65, 14,   100, 0, 0, 0, 0, 50, 0};
        patch(0, P); octave(-2); bars(32);
        int st[] = {0, 3, 6, 8, 10, 12, 14, 16, 19, 22, 24, 27, 28, 30}, dg[] = {0, 0, 7, 0, 5, 6, 0, 3, 3, 10, 3, 4, 6, 7};
        for (int i = 0; i < 14; i++) note(st[i], dg[i], (i % 3 == 0) ? 2 : 1, (i % 4 == 0) ? 1.0 : 0.65);
        P = (Patch){38, RATIO(3), ALGO(PAIRS), 50, 8, 35, 54, 0,   2, 30, 8, 25, 80, 50, 55, 70,   0, 62, 18, 22,   100, 0, 0, 35, 35, 54, 0};
        patch(1, P); bars(32);
        int dg2[] = {4, 7, 9, 7, 11, 9, 7, 4};
        for (int i = 0; i < 32; i += 2) if ((i / 2) % 4 != 3) note(i, dg2[(i / 2) % 8], 1, (i % 8 == 0) ? 0.95 : 0.6);
        P = (Patch){45, RATIO(9), ALGO(PAIRS), 50, 0, 40, 52, 0,   1, 52, 6, 50, 70, 50, 60, 55,   0, 80, 0, 60,   100, 0, 0, 30, 30, 50, 0};
        patch(2, P); octave(1); bars(32);
        note(6, 4, 4, 0.7); note(14, 2, 4, 0.7); note(22, 6, 4, 0.7); note(30, 4, 2, 0.8);
        run(secs(32) * 3, 0); return;
    }
    if (!strcmp(name, "fresh-track")) {               /* nothing touched: each voice's own defaults */
        act("deskTrack", "[0]"); act("deskEngineSlot", "[1,64]");
        if (!NEW) knob(FILT, 3, 0);
        bars(32);
        int st[] = {0, 4, 8, 10, 12, 16, 20, 24, 26, 28}, dg[] = {0, 2, 4, 5, 4, 7, 6, 4, 2, 0};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], i == 9 ? 4 : 2, 0.8);
        run(secs(32) * 2, 0); return;
    }
    fprintf(stderr, "unknown example %s\n", name); exit(2);
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s example new|old out.wav\n", argv[0]); return 1; }
    NEW = strcmp(argv[2], "old") != 0;
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { fprintf(stderr, "init failed\n"); return 1; }
    example(argv[1]);
    wav(argv[3]);
    return 0;
}
