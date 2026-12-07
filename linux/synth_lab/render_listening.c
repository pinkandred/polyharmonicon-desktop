/* Subtractive listening material, rendered by the REAL instrument (the C bridge: AppState, sequencer, SUB engine,
 * track FX slots empty, master glue + ceiling, TAPE OFF unless the example says otherwise). One fresh instrument per
 * run (XDG_DATA_HOME = empty scratch dir), so every take starts from the same state. Paced in real time because the
 * sequencer follows the wall clock.
 *   build: gcc render_listening.c -o render_listening -L../build -lpolyharmonicon_bridge -Wl,-rpath,<abs>/linux/build -lm
 *   run:   XDG_DATA_HOME=<scratch> ./render_listening <example> <new|old> <out.wav>
 * Every patch is written in ANALOG-voice knob positions; "old" then turns VOICE to CLASSIC, which keeps both
 * filters at the same frequency (at C3) — the same panel, played on the other voice. Examples that are about the
 * default sound use each voice's own defaults instead. */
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
enum { OSC = 0, FILT = 1, ADSR = 2 };
enum { SAW = 0, SQR = 30, TRI = 60, SIN = 80 };
#define OCT(o) (50 + 20 * (o))

typedef struct {
    double w1, o1, c1, r1, w2, o2, c2, r2;          /* OSC page */
    double a1, d1, s1, rl1, a2, d2, s2, rl2;        /* ADSR page */
    double env, fdec, velf, vela, drive, detune;    /* FILT page */
} Patch;

static int NEW = 1;
static void patch(int track, Patch p) {
    act("deskTrack", "[%d]", track);
    knob(FILT, 7, 100);                                     /* ANALOG while the panel is set */
    double o[8] = {p.w1, p.o1, p.c1, p.r1, p.w2, p.o2, p.c2, p.r2};
    for (int i = 0; i < 8; i++) knob(OSC, i, o[i]);
    double e[8] = {p.a1, p.d1, p.s1, p.rl1, p.a2, p.d2, p.s2, p.rl2};
    for (int i = 0; i < 8; i++) knob(ADSR, i, e[i]);
    knob(FILT, 0, p.env); knob(FILT, 1, p.fdec); knob(FILT, 2, p.velf); knob(FILT, 3, p.vela);
    knob(FILT, 4, p.drive); knob(FILT, 5, p.detune);
    if (!NEW) knob(FILT, 7, 0);                             /* the same panel on the CLASSIC voice */
}
/* note on the melodic roll: step, scale degree, semitone offset, length (steps), velocity 0…1 */
static void note(int step, int deg, int len, double vel) { act("deskNoteSet", "[-1,-1,%d,%d,0,%d,-1,%.2f]", step, deg, len, vel); }
static void octave(int n) { for (int i = 0; i < abs(n); i++) act("deskOctave", "[%d]", n > 0 ? 1 : -1); }

#define BLK 256
#define MAXS (48000 * 40)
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
    for (int k = 0; k < 48000 * 2 / BLK && nout + BLK <= MAXS; k++) {   /* 2 s of release tail */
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

/* ---- the examples ---- */
static double bpm = 100;
static void bars(int trackLen) { act("deskSeqLen", "[%d]", trackLen); }
static double secs(int steps) { return steps * 60.0 / bpm / 4; }

static void solo_track(int t) { act("deskSolo", "[%d]", t); }

static void bassline(int vel_accent) {                     /* A minor, 2 bars of 16ths-and-8ths */
    int st[] = {0, 3, 6, 8, 10, 12, 14, 16, 19, 22, 24, 27, 28, 30};
    int dg[] = {0, 0, 7, 0, 5, 6, 0, 3, 3, 10, 3, 4, 6, 7};
    for (int i = 0; i < 14; i++) note(st[i], dg[i], (i % 3 == 0) ? 2 : 1, vel_accent && (i % 4 == 0) ? 1.0 : 0.72);
}
static double sweepCut = 20;
static void autoSweep(double t) {                          /* 20 → 95 → 20 over 14 s, on both filters */
    double x = t / 7.0; double v = x < 1 ? 20 + 75 * x : 95 - 75 * (x - 1); if (v < 20) v = 20;
    act("deskTrack", "[0]"); knob(OSC, 2, v); knob(OSC, 6, v - 6);
}
static void autoSelfOsc(double t) {                        /* cutoff glides the self-oscillation around */
    double v = 55 + 25 * sin(t * 0.9); act("deskTrack", "[0]"); knob(OSC, 2, v); knob(OSC, 6, v);
}
static void autoDrive(double t) { act("deskTrack", "[0]"); knob(FILT, 4, t / 14.0 * 100 > 100 ? 100 : t / 14.0 * 100); }

static void example(const char *name) {
    act("setBPM", "[%d]", (int)bpm);
    act("deskScale", "[9,\"Minor\"]");
    act("deskTrack", "[0]"); act("deskPatternClear", "[]");
    Patch P;
    if (!strcmp(name, "default")) {
        /* a fresh track: NEW = the ANALOG voice's defaults; OLD = the classic defaults every older project had */
        act("deskTrack", "[0]");
        if (!NEW) { knob(FILT, 7, 0); knob(OSC, 2, 65); knob(OSC, 6, 50); knob(FILT, 0, 17); }
        bars(32);
        int st[] = {0, 4, 8, 10, 12, 16, 20, 24, 26, 28}, dg[] = {0, 2, 4, 5, 4, 7, 6, 4, 2, 0};
        for (int i = 0; i < 10; i++) note(st[i], dg[i], i == 9 ? 4 : 2, 0.8);
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "held-note")) {                       /* movement: one held low note on each voice's default */
        act("deskTrack", "[0]"); if (!NEW) { knob(FILT, 7, 0); knob(OSC, 2, 65); knob(OSC, 6, 50); knob(FILT, 0, 17); }
        knob(ADSR, 2, 80); knob(ADSR, 6, 80); octave(-1); bars(64); note(0, 0, 64, 0.8);
        run(secs(64), 0); return;
    }
    if (!strcmp(name, "single-osc-bass")) {                 /* one saw; chain B closed right down */
        P = (Patch){SAW, OCT(0), 52, 15, SAW, OCT(0), 0, 0,   0, 40, 60, 20, 0, 40, 60, 20,   30, 20, 30, 100, 45, 0};
        patch(0, P); octave(-2); bars(32); bassline(1); run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "three-osc-bass")) {                  /* saw pair + a saw an octave down: four VCOs */
        P = (Patch){SAW, OCT(0), 55, 18, SAW, OCT(-1), 48, 12,   0, 45, 55, 20, 0, 45, 55, 20,   28, 22, 30, 100, 55, 35};
        patch(0, P); octave(-1); bars(32); bassline(1); run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "detuned-stack")) {                   /* two long notes on a wide saw stack */
        P = (Patch){SAW, OCT(0), 72, 12, SAW, OCT(0), 68, 12,   6, 60, 85, 45, 6, 60, 85, 45,   44, 0, 0, 100, 45, 75};
        patch(0, P); octave(-1); bars(32); note(0, 0, 14, 0.8); note(16, 3, 14, 0.8); run(secs(32), 0); return;
    }
    if (!strcmp(name, "resonant-bass")) {
        P = (Patch){SAW, OCT(0), 44, 66, SQR, OCT(-1), 40, 55,   0, 30, 30, 15, 0, 30, 30, 15,   22, 15, 50, 100, 50, 30};
        patch(0, P); octave(-2); bars(32); bassline(1); run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "warm-lead")) {
        P = (Patch){SAW, OCT(0), 66, 34, SQR, OCT(0), 60, 30,   6, 50, 75, 35, 6, 50, 75, 35,   36, 30, 40, 100, 62, 40};
        patch(0, P); octave(1); bars(32);
        int st[] = {0, 6, 8, 12, 16, 22, 24, 28}, dg[] = {4, 3, 2, 0, 2, 4, 6, 4}, ln[] = {6, 2, 4, 4, 6, 2, 4, 4};
        for (int i = 0; i < 8; i++) note(st[i], dg[i], ln[i], 0.8);
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "bright-lead")) {
        P = (Patch){SAW, OCT(0), 92, 24, SAW, OCT(1), 88, 18,   2, 50, 80, 30, 2, 50, 80, 30,   40, 20, 30, 100, 55, 50};
        patch(0, P); octave(1); bars(32);
        int st[] = {0, 2, 4, 6, 8, 12, 16, 18, 20, 22, 24, 28}, dg[] = {0, 2, 4, 7, 6, 4, 5, 4, 2, 4, 1, 0};
        for (int i = 0; i < 12; i++) note(st[i], dg[i], 2, 0.85);
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "pluck")) {
        P = (Patch){SAW, OCT(0), 82, 30, SQR, OCT(0), 76, 25,   0, 28, 0, 25, 0, 28, 0, 25,   12, 12, 60, 100, 45, 40};
        patch(0, P); bars(32);
        int dg[] = {0, 2, 4, 7, 4, 2, 5, 9};
        for (int i = 0; i < 32; i += 2) note(i, dg[(i / 2) % 8], 1, (i % 8 == 0) ? 1.0 : 0.7);
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "chords")) {                          /* chord track 4 (index 3), one chord per bar */
        P = (Patch){SAW, OCT(0), 62, 15, SAW, OCT(0), 58, 12,   25, 60, 70, 55, 25, 60, 70, 55,   40, 40, 0, 100, 40, 50};
        patch(3, P); bars(64);
        int prog[] = {0, 5, 2, 6};
        for (int b = 0; b < 4; b++) act("deskChordSet", "[%d,%d,15]", b * 16, prog[b]);
        solo_track(3); run(secs(64), 0); return;
    }
    if (!strcmp(name, "filter-sweep")) {
        P = (Patch){SAW, OCT(0), 20, 45, SAW, OCT(-1), 14, 40,   4, 60, 90, 40, 4, 60, 90, 40,   50, 0, 0, 100, 50, 45};
        patch(0, P); octave(-1); bars(64); note(0, 0, 30, 0.85); note(32, 5, 30, 0.85); run(14.5, autoSweep); return;
    }
    if (!strcmp(name, "high-resonance")) {
        P = (Patch){SAW, OCT(0), 20, 72, SAW, OCT(0), 14, 70,   4, 60, 90, 40, 4, 60, 90, 40,   50, 0, 0, 100, 45, 30};
        patch(0, P); octave(-1); bars(64); note(0, 0, 30, 0.85); note(32, 3, 30, 0.85); run(14.5, autoSweep); return;
    }
    if (!strcmp(name, "self-oscillation")) {                /* RESO full, mixer nearly shut: the ladder sings */
        P = (Patch){SIN, OCT(-2), 60, 100, SIN, OCT(-2), 60, 100,   10, 60, 100, 50, 10, 60, 100, 50,   50, 0, 0, 100, 0, 0};
        patch(0, P); bars(32);
        int dg[] = {0, 4, 7, 4, 2, 5, 4, 0};
        for (int i = 0; i < 8; i++) note(i * 4, dg[i], 4, 0.8);
        run(secs(32) * 2, autoSelfOsc); return;
    }
    if (!strcmp(name, "driven")) {
        P = (Patch){SAW, OCT(0), 58, 45, SAW, OCT(-1), 52, 35,   0, 35, 50, 15, 0, 35, 50, 15,   26, 18, 40, 100, 100, 60};
        patch(0, P); octave(-2); bars(32); bassline(1); run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "drive-sweep")) {                     /* same bass, DRIVE 0 → 100 over 14 s (NEW only) */
        P = (Patch){SAW, OCT(0), 58, 35, SAW, OCT(-1), 52, 30,   0, 35, 50, 15, 0, 35, 50, 15,   26, 18, 40, 100, 0, 40};
        patch(0, P); octave(-2); bars(32); bassline(1); run(14.5, autoDrive); return;
    }
    if (!strcmp(name, "clean")) {
        P = (Patch){TRI, OCT(0), 76, 10, SAW, OCT(0), 70, 8,   10, 55, 65, 40, 10, 55, 65, 40,   40, 30, 20, 100, 15, 0};
        patch(0, P); bars(32);
        int st[] = {0, 4, 8, 12, 16, 20, 24, 28}, dg[] = {0, 4, 2, 5, 4, 7, 6, 4};
        for (int i = 0; i < 8; i++) note(st[i], dg[i], 3, 0.75);
        run(secs(32) * 2, 0); return;
    }
    if (!strcmp(name, "sequence")) {                        /* bass + pluck lead together, 2 tracks */
        P = (Patch){SAW, OCT(0), 55, 25, SQR, OCT(-1), 50, 18,   0, 35, 45, 15, 0, 35, 45, 15,   26, 18, 40, 100, 55, 35};
        patch(0, P); octave(-2); bars(32); bassline(1);
        P = (Patch){SAW, OCT(0), 80, 28, SAW, OCT(1), 72, 20,   0, 30, 10, 30, 0, 30, 10, 30,   16, 14, 50, 100, 45, 45};
        patch(1, P); bars(32);
        int dg[] = {4, 7, 9, 7, 11, 9, 7, 4};
        for (int i = 0; i < 32; i += 2) if ((i / 2) % 4 != 3) note(i, dg[(i / 2) % 8], 1, (i % 8 == 0) ? 0.95 : 0.7);
        run(secs(32) * 3, 0); return;
    }
    fprintf(stderr, "unknown example %s\n", name); exit(2);
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: render_listening <example> <new|old|new+tape> <out.wav>\n"); return 2; }
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("init failed"); return 1; }
    NEW = strncmp(argv[2], "old", 3) != 0;
    if (strstr(argv[2], "tape")) { act("deskTapeDrive", "[0.5]"); act("deskTape", "[true]"); }
    act("stop", "[]");
    example(argv[1]);
    wav(argv[3]);
    float pk = 0; for (int i = 0; i < nout * 2; i++) { float a = fabsf(out[i]); if (a > pk) pk = a; if (!isfinite(out[i])) { puts("NON-FINITE"); return 1; } }
    printf("%s %s: %.1f s, peak %.3f\n", argv[1], argv[2], nout / 48000.0, pk);
    return 0;
}
