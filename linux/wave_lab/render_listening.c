/* WAVE listening material, rendered by the REAL instrument (the C bridge: AppState, sequencer, WAVE engine, filter, VCA, track FX slots
 * empty, master glue + ceiling, TAPE OFF unless the example says otherwise). One fresh instrument per run (XDG_DATA_HOME = empty
 * scratch dir). Paced in real time because the sequencer follows the wall clock.
 *   build: gcc render_listening.c -o render_listening -L../build -lpolyharmonicon_bridge -Wl,-rpath,<abs>/linux/build -lm
 *   run:   XDG_DATA_HOME=<scratch> ./render_listening <example> <new|old> <out.wav>
 * Both takes use the same panel settings; OLD turns FILT > VOICE to CLASSIC (SCAN ENV, VEL>SCAN and CHARACTER, which only FLOW has,
 * are ignored there). Table knob values: id N sits at (N-1)*100/27 (28 factory tables, no drawn ones in a fresh data dir). */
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
enum { WT = 0, OSC = 1, FILT = 2, ADSR = 3 };
#define TBL(id) (((id) - 1) * 100.0 / 27)

typedef struct {
    double t1, t2, morph, sc1, sc2, uni, mot, mrate;       /* WT page */
    double cut, res;                                        /* OSC page (both chains) */
    double atk, dec, sus, rel;                              /* ADSR (both chains) */
    double fenv, fdec, velf, vela, senv, vscan, chr;        /* FILT page */
} WP;
/* a warm, open default: sine+saw pair on OSC 1, no movement, quick envelope, filter mostly open */
#define BASE { TBL(17), TBL(17), 0, 0, 0, 0, 50, 35,   78, 15,   6, 50, 60, 40,   50, 0, 0, 100, 50, 40, 0 }
static int NEW = 1;
static void patch(int track, WP p) {
    act("deskTrack", "[%d]", track);
    act("deskEngineSlot", "[1,20]");                        /* ENGINE → WAVE */
    double w[8] = {p.t1, p.t2, p.morph, p.sc1, p.sc2, p.uni, p.mot, p.mrate};
    for (int i = 0; i < 8; i++) knob(WT, i, w[i]);
    knob(OSC, 2, p.cut); knob(OSC, 3, p.res); knob(OSC, 6, p.cut); knob(OSC, 7, p.res);
    for (int i = 0; i < 4; i++) { double e[4] = {p.atk, p.dec, p.sus, p.rel}; knob(ADSR, i, e[i]); knob(ADSR, 4 + i, e[i]); }
    double f[8] = {p.fenv, p.fdec, p.velf, p.vela, p.senv, p.vscan, p.chr, NEW ? 100 : 0};
    for (int i = 0; i < 8; i++) knob(FILT, i, f[i]);
}
static void note(int step, int deg, int len, double vel) { act("deskNoteSet", "[-1,-1,%d,%d,0,%d,-1,%.2f]", step, deg, len, vel); }
static void octave(int n) { for (int i = 0; i < abs(n); i++) act("deskOctave", "[%d]", n > 0 ? 1 : -1); }

#define BLK 256
#define MAXS (48000 * 75)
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

static double bpm = 92;
static void bars(int steps) { act("deskSeqLen", "[%d]", steps); }
static double secs(int steps) { return steps * 60.0 / bpm / 4; }
static void solo_track(int t) { act("deskSolo", "[%d]", t); }

/* automation: SCAN 1 (and 2) travels 0 → 100 over a held note, on the knob — classic freezes it at note-on, FLOW follows it live */
static void autoScan(double t) { double v = t / 9.0 * 100; if (v > 100) v = 100; act("deskTrack", "[0]"); knob(WT, 3, v); knob(WT, 4, v); }
static void autoMotionRate(double t) { double v = 70 + 28 * (t / 12.0); if (v > 98) v = 98; act("deskTrack", "[0]"); knob(WT, 7, v); }

static void example(const char *name) {
    act("setBPM", "[%d]", (int)bpm);
    act("deskScale", "[9,\"Minor\"]");
    act("deskTrack", "[0]"); act("deskPatternClear", "[]");
    WP P = BASE;
    if (!strcmp(name, "static-warm")) {              /* SILK, between soft triangle and warm: pure static frame, no movement at all */
        P = (WP){TBL(17), TBL(17), 0, 30, 30, 0, 50, 35,   66, 10,   20, 55, 55, 50,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); bars(32);
        int st[] = {0, 4, 8, 12, 16, 22}, dg[] = {0, 2, 4, 2, 0, 4}, ln[] = {4, 4, 4, 4, 6, 8};
        for (int i = 0; i < 6; i++) note(st[i], dg[i], ln[i], 0.75);
        run(secs(32) * 1.25, 0); return;
    }
    if (!strcmp(name, "static-bright")) {            /* BRASS SWELL frame 4 (bright), no movement: does a bright static wave stay beautiful? */
        P = (WP){TBL(22), TBL(22), 0, 88, 88, 0, 50, 35,   92, 12,   8, 45, 65, 40,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); octave(1); bars(32);
        int st[] = {0, 3, 6, 10, 14, 16, 20, 24, 28}, dg[] = {4, 6, 7, 4, 2, 4, 6, 7, 4}, ln[] = {2, 2, 4, 2, 2, 2, 4, 4, 4};
        for (int i = 0; i < 9; i++) note(st[i], dg[i], ln[i], 0.8);
        run(secs(32) * 1.25, 0); return;
    }
    if (!strcmp(name, "slow-liquid-scan")) {         /* BRASS SWELL, held notes; SCAN travels 0 → 100 on the knob while they ring */
        P = (WP){TBL(22), TBL(22), 0, 0, 0, 30, 50, 35,   88, 10,   30, 60, 80, 60,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); bars(32);
        note(0, 0, 16, 0.85); note(0, 4, 16, 0.8); note(0, 7, 16, 0.8);
        run(10.5, autoScan); return;
    }
    if (!strcmp(name, "motion-liquid")) {            /* GLASS HARP scanned by MOTION (triangle, 0.5 Hz) over held chord tones */
        P = (WP){TBL(18), TBL(18), 0, 0, 0, 25, 92, 42,   80, 12,   25, 60, 80, 60,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); octave(1); bars(32);
        note(0, 0, 12, 0.8); note(0, 4, 12, 0.75); note(16, 5, 12, 0.8); note(16, 2, 12, 0.75);
        run(secs(32) * 1.1, 0); return;
    }
    if (!strcmp(name, "stepped-digital")) {          /* DIGITAL COMB, CHARACTER fully stepped, MOTION 2 Hz: the hard digital scan */
        P = (WP){TBL(24), TBL(24), 0, 0, 0, 0, 100, 62,   82, 10,   4, 40, 70, 30,   50, 0, 0, 100, 50, 40, 100};
        patch(0, P); bars(32);
        int st[] = {0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30}, dg[] = {0, 2, 4, 2, 0, 4, 5, 4, 7, 5, 4, 2, 0, 2, 4, 0};
        for (int i = 0; i < 16; i++) note(st[i], dg[i], 2, 0.75 + 0.05 * (i % 3));
        run(secs(32) * 1.2, 0); return;
    }
    if (!strcmp(name, "glass")) {                    /* GLASS HARP, upper register, scan contour brightens each note and settles */
        P = (WP){TBL(18), TBL(18), 0, 10, 10, 40, 50, 35,   86, 8,   3, 55, 35, 55,   50, 0, 0, 80, 70, 50, 0};
        patch(0, P); octave(2); bars(32);
        int st[] = {0, 3, 6, 10, 12, 16, 19, 22, 24, 28}, dg[] = {4, 6, 7, 9, 7, 6, 4, 2, 4, 0};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], 2, 0.55 + 0.05 * (i % 5));
        run(secs(32) * 1.4, 0); return;
    }
    if (!strcmp(name, "hollow-woody")) {             /* HOLLOW REED, mid register melody: the reed sharpens when played harder */
        P = (WP){TBL(20), TBL(20), 0, 18, 18, 10, 50, 35,   58, 12,   10, 45, 60, 35,   50, 0, 0, 70, 58, 90, 0};
        patch(0, P); bars(32);
        int st[] = {0, 3, 6, 8, 12, 16, 19, 22, 24, 28}, dg[] = {4, 6, 5, 4, 2, 4, 7, 6, 4, 0}, ln[] = {2, 2, 2, 4, 4, 2, 2, 2, 4, 4};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], ln[i], (i % 3 == 0) ? 0.95 : 0.45 + 0.06 * (i % 5));
        run(secs(32) * 1.25, 0); return;
    }
    if (!strcmp(name, "vocal-formant")) {            /* LIQUID VOWEL, slow MOTION drifting the vowel while notes hold */
        P = (WP){TBL(19), TBL(19), 0, 0, 0, 20, 100, 38,   70, 12,   25, 60, 75, 60,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); bars(32);
        note(0, 4, 14, 0.8); note(16, 2, 14, 0.8); note(16, 6, 14, 0.7);
        run(secs(32) * 1.15, 0); return;
    }
    if (!strcmp(name, "evolving-pad")) {             /* CHOIR STACK ↔ AIR SHIMMER on MORPH, slow MOTION, chords */
        P = (WP){TBL(21), TBL(28), 40, 10, 0, 55, 88, 28,   72, 12,   55, 70, 85, 75,   50, 0, 0, 100, 50, 40, 0};
        patch(3, P); bars(64);
        int prog[] = {0, 3, 5, 4};
        for (int b = 0; b < 4; b++) act("deskChordSet", "[%d,%d,15]", b * 16, prog[b]);
        solo_track(3); run(secs(64), 0); return;
    }
    if (!strcmp(name, "moving-bass")) {              /* SUB DRONE, each hit opens the table and settles (SCAN ENV + VEL>SCAN) */
        P = (WP){TBL(26), TBL(26), 0, 0, 0, 0, 50, 35,   82, 12,   2, 38, 55, 14,   50, 0, 0, 55, 80, 80, 0};
        patch(0, P); octave(-2); bars(32);
        int st[] = {0, 3, 6, 8, 10, 12, 14, 16, 19, 22, 24, 27, 28, 30}, dg[] = {0, 0, 7, 0, 5, 6, 0, 3, 3, 10, 3, 4, 6, 7};
        for (int i = 0; i < 14; i++) note(st[i], dg[i], (i % 3 == 0) ? 2 : 1, (i % 4 == 0) ? 1.0 : 0.6);
        run(secs(32) * 1.25, 0); return;
    }
    if (!strcmp(name, "metallic-scan")) {            /* BELL STRIKE: strike is the far end of the table, settling to the body */
        P = (WP){TBL(23), TBL(23), 0, 0, 0, 10, 50, 35,   90, 10,   1, 55, 10, 55,   50, 0, 0, 80, 92, 70, 0};
        patch(0, P); octave(1); bars(32);
        int st[] = {0, 6, 8, 14, 16, 22, 24, 28}, dg[] = {4, 2, 0, 4, 7, 4, 2, 4};
        for (int i = 0; i < 8; i++) note(st[i], dg[i], 4, 0.6 + 0.08 * (i % 4));
        run(secs(32) * 1.5, 0); return;
    }
    if (!strcmp(name, "delicate-high")) {            /* AIR SHIMMER, two octaves up, quiet */
        P = (WP){TBL(28), TBL(28), 0, 30, 30, 20, 50, 35,   84, 8,   14, 50, 50, 55,   50, 0, 0, 90, 55, 40, 0};
        patch(0, P); octave(2); bars(32);
        int st[] = {0, 3, 6, 10, 12, 16, 19, 22, 24, 28}, dg[] = {4, 6, 7, 9, 7, 6, 4, 2, 4, 0};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], 2, 0.30 + 0.07 * (i % 5));
        run(secs(32) * 1.5, 0); return;
    }
    if (!strcmp(name, "aggressive-high")) {          /* the classic SYNC table, an octave up, hard: aliasing vs character in the top register */
        P = (WP){TBL(13), TBL(13), 0, 55, 55, 35, 50, 35,   98, 25,   2, 35, 70, 25,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); octave(2); bars(32);
        int st[] = {0, 2, 4, 8, 10, 12, 16, 18, 20, 24, 26}, dg[] = {0, 4, 7, 9, 7, 4, 0, 5, 9, 11, 9};
        for (int i = 0; i < 11; i++) note(st[i], dg[i], 2, 0.95);
        run(secs(32) * 1.3, 0); return;
    }
    if (!strcmp(name, "velocity-ladder")) {          /* BRASS SWELL, one note at each of 8 velocities: FLOW changes gesture, classic changes level */
        P = (WP){TBL(22), TBL(22), 0, 12, 12, 0, 50, 35,   92, 12,   5, 50, 60, 35,   50, 0, 0, 35, 50, 100, 0};
        patch(0, P); bars(32);
        double v[] = {0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.0, 0.25};
        for (int i = 0; i < 8; i++) note(i * 4, 4, 3, v[i]);
        run(secs(32) * 1.0, 0); return;
    }
    if (!strcmp(name, "fast-position-mod")) {        /* ALIEN BLOOM, M RATE 70 → 98 while notes hold: slow travel, then audio-rate scanning (FLOW) / 8 Hz (classic) */
        P = (WP){TBL(25), TBL(25), 0, 30, 30, 10, 100, 70,   78, 12,   10, 60, 90, 60,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); bars(32);
        note(0, 0, 32, 0.8); note(0, 4, 32, 0.7);
        run(12.5, autoMotionRate); return;
    }
    if (!strcmp(name, "strange-inharmonic")) {       /* ALIEN BLOOM chords, unison 70, slow drift */
        P = (WP){TBL(25), TBL(25), 0, 45, 45, 70, 82, 30,   70, 15,   40, 70, 80, 70,   50, 0, 0, 100, 50, 40, 0};
        patch(3, P); bars(64);
        int prog[] = {0, 4, 2, 6};
        for (int b = 0; b < 4; b++) act("deskChordSet", "[%d,%d,15]", b * 16, prog[b]);
        solo_track(3); run(secs(64), 0); return;
    }
    if (!strcmp(name, "eerie-drone")) {              /* SUB DRONE ↔ AIR SHIMMER, unison 100, very slow MOTION */
        P = (WP){TBL(26), TBL(28), 45, 20, 10, 100, 80, 12,   60, 18,   80, 80, 100, 90,   50, 0, 0, 100, 50, 40, 0};
        patch(0, P); octave(-1); bars(32);
        note(0, 0, 32, 0.8); note(0, 7, 32, 0.6);
        run(14.0, 0); return;
    }
    if (!strcmp(name, "sequence")) {                 /* bass + vowel lead + choir pad, three WAVE tracks */
        P = (WP){TBL(26), TBL(26), 0, 0, 0, 0, 50, 35,   80, 12,   2, 38, 55, 14,   50, 0, 0, 55, 80, 80, 0};
        patch(0, P); octave(-2); bars(32);
        int st[] = {0, 3, 6, 8, 10, 12, 14, 16, 19, 22, 24, 27, 28, 30}, dg[] = {0, 0, 7, 0, 5, 6, 0, 3, 3, 10, 3, 4, 6, 7};
        for (int i = 0; i < 14; i++) note(st[i], dg[i], (i % 3 == 0) ? 2 : 1, (i % 4 == 0) ? 1.0 : 0.65);
        P = (WP){TBL(19), TBL(19), 0, 20, 20, 20, 86, 35,   72, 14,   6, 50, 60, 35,   50, 0, 0, 80, 60, 70, 0};
        patch(1, P); bars(32);
        int dg2[] = {4, 7, 9, 7, 11, 9, 7, 4};
        for (int i = 0; i < 32; i += 2) if ((i / 2) % 4 != 3) note(i, dg2[(i / 2) % 8], 1, (i % 8 == 0) ? 0.95 : 0.6);
        P = (WP){TBL(21), TBL(28), 35, 10, 0, 45, 88, 26,   70, 12,   50, 70, 85, 70,   50, 0, 0, 100, 50, 40, 0};
        patch(2, P); bars(32);
        note(0, 0, 14, 0.7); note(16, 3, 14, 0.7);
        run(secs(32) * 3, 0); return;
    }
    if (!strcmp(name, "fresh-track")) {              /* nothing touched: each voice's own defaults */
        act("deskTrack", "[0]"); act("deskEngineSlot", "[1,20]");
        if (!NEW) knob(FILT, 7, 0);
        bars(32);
        int st[] = {0, 4, 8, 10, 12, 16, 20, 24, 26, 28}, dg[] = {0, 2, 4, 5, 4, 7, 6, 4, 2, 0};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], i == 9 ? 4 : 2, 0.8);
        run(secs(32) * 1.25, 0); return;
    }
    fprintf(stderr, "unknown example %s\n", name); exit(2);
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s example new|old out.wav\n", argv[0]); return 1; }
    NEW = strcmp(argv[2], "old") != 0;
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { fprintf(stderr, "init failed\n"); return 1; }
    if (!strcmp(argv[1], "full-context")) { act("deskTapeDrive", "[0.6]"); act("deskTape", "[true]"); example("sequence"); }
    else example(argv[1]);
    wav(argv[3]);
    return 0;
}
