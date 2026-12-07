/* GRAN listening material, rendered by the REAL instrument (the C bridge: AppState, sequencer, the shared Grainer — CLASSIC or QUANTA —
 * voice ADSR, master glue, SR-1 tape when the example says so). One fresh instrument per run (XDG_DATA_HOME = empty scratch dir). Paced in real
 * time because the sequencer follows the wall clock.
 *   build: gcc render_listening.c -o render_gran_listening -L../build -lpolyharmonicon_bridge -Wl,-rpath,<abs>/linux/build -lm
 *   run:   XDG_DATA_HOME=<scratch> ./render_gran_listening <example> <old|new|new2> <materials-dir> <out.wav>
 * old = CLASSIC voice, new = QUANTA, new2 = QUANTA with a second setting the example compares (velocity: TOUCH / VEL>POS off).
 * Knob space is 0..100 everywhere. QUANTA slots: TEXTURE POS TIME SPRAY DENS GRAIN SHIFT CHAOS SCATTER | SHAPE LEVEL WIDTH WINDOW FILTER VEL>POS TOUCH DIR VOICE. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <math.h>
#include <stdarg.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern void ph_free(char *); extern char *ph_state(void);
/* the file import runs on a background queue: pump until the sample has landed (a loaded machine takes longer) */
static void wait_sample(void) {
    static float b[512];
    for (int i = 0; i < 500; i++) { ph_pump(); ph_render(b, 256); char *s = ph_state(); int ok = s && strstr(s, "\"hasSample\":true"); ph_free(s); if (ok && i > 20) break; usleep(10000); }
    for (int i = 0; i < 200; i++) { ph_pump(); ph_render(b, 256); }
}

static void act(const char *n, const char *fmt, ...) {
    char a[512]; va_list ap; va_start(ap, fmt); vsnprintf(a, sizeof a, fmt, ap); va_end(ap);
    char *r = ph_call(n, a); ph_free(r);
}
static void knob(int page, int slot, double v) { act("deskKnob", "[\"SOUND\",%d,%d,%g]", page, slot, v); }
enum { TEX = 0, SHP = 1, SRC = 2, ADSR = 3, SMP = 4 };
enum { POS, TIME, SPRAY, DENS, GRAIN, SHIFT, CHAOS, SCATTER };           /* TEXTURE slots, QUANTA */
enum { LEVEL, WIDTH, WINDOW, FILTER, VELPOS, TOUCH, DIR, VOICE };        /* SHAPE slots, QUANTA   */
static int MODE = 1;                                                       /* 0 old CLASSIC, 1 new QUANTA, 2 new2 */
static int VARIANT = 0;

typedef struct { const char *file; int root; } Mat;
static const Mat PAD = {"pad", 57}, VOWEL = {"vowel", 52}, DRUMS = {"drums", 60}, NOISY = {"noisy", 63}, BASS = {"bass", 33}, FULL = {"full", 57};

static void note(int step, int deg, int len, double vel) { act("deskNoteSet", "[-1,-1,%d,%d,0,%d,-1,%.2f]", step, deg, len, vel); }
static void notesemi(int step, int semi, int len, double vel) { act("deskNoteSetSemitone", "[-1,-1,%d,%d,%d,-1,%.2f]", step, semi, len, vel); }
static void octave(int n) { for (int i = 0; i < abs(n); i++) act("deskOctave", "[%d]", n > 0 ? 1 : -1); }

/* classic knob values (its own mapping): GRAIN ms, DENS Hz, RATE x */
static double c_grain(double ms) { return (ms - 5) / 495 * 100; }
static double c_dens(double hz) { return (hz - 10) / 990 * 100; }
static double c_rate(double x) { return 50 + x * 25; }

typedef struct { double pos, time, spray, dens, grain, shift, chaos, scatter, level, width, window, filter, velpos, touch, a, d, s, r; } Q;
#define QDEF { 0, 75, 0, 96, 30, 50, 0, 0, 100, 0, 50, 0, 50, 40,   6, 40, 70, 30 }
typedef struct { double grainMs, densHz, spray, jitter, pitch, scatter, rate, fdbk, width, window, filter; } C;
#define CDEF { 119, 320, 0, 0, 0, 0, 0, 0, 0, 50, 0 }

static void apply(const Mat *m, Q q, C c) {
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,50]"); act("deskMode", "[\"SOUND\"]");
    char path[600]; snprintf(path, sizeof path, "%s/%s.wav", getenv("GRAN_MATERIALS"), m->file);
    act("soundBtn", "[\"load\"]"); act("importFile", "[\"%s\"]", path);
    wait_sample();
    knob(SMP, 3, (m->root - 24) / 72.0 * 100);
    knob(ADSR, 0, q.a); knob(ADSR, 1, q.d); knob(ADSR, 2, q.s); knob(ADSR, 3, q.r);
    if (MODE == 0) {
        knob(SHP, VOICE, 0);
        knob(TEX, 0, c_grain(c.grainMs)); knob(TEX, 1, c_dens(c.densHz)); knob(TEX, 2, c.spray); knob(TEX, 3, c.jitter); knob(TEX, 4, c.pitch);
        knob(TEX, 5, c.scatter); knob(TEX, 6, c_rate(c.rate)); knob(TEX, 7, c.fdbk);
        knob(SHP, 1, c.width); knob(SHP, 2, c.window); knob(SHP, 3, c.filter);
    } else {
        knob(TEX, POS, q.pos); knob(TEX, TIME, q.time); knob(TEX, SPRAY, q.spray); knob(TEX, DENS, q.dens); knob(TEX, GRAIN, q.grain);
        knob(TEX, SHIFT, q.shift); knob(TEX, CHAOS, q.chaos); knob(TEX, SCATTER, q.scatter);
        knob(SHP, LEVEL, q.level); knob(SHP, WIDTH, q.width); knob(SHP, WINDOW, q.window); knob(SHP, FILTER, q.filter);
        knob(SHP, VELPOS, MODE == 2 ? 50 : q.velpos); knob(SHP, TOUCH, MODE == 2 ? 0 : q.touch);
    }
}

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
    for (int k = 0; k < 120; k++) { ph_pump(); ph_render(b, BLK); if (nout + BLK <= MAXS) { memcpy(out + nout * 2, b, sizeof b); nout += BLK; } usleep(2000); }   /* tail */
}
static void save(const char *path) {
    FILE *f = fopen(path, "wb"); unsigned n = nout, dsz = n * 8, tot = 36 + dsz, fsz = 16, rate = 48000, br = rate * 8; unsigned short fmt = 3, ch = 2, blk = 8, bits = 32;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&ch, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f); fwrite(out, 4, (size_t)n * 2, f); fclose(f);
}
/* automation helper: linear ramp of one knob between two times */
static double ramp(double t, double t0, double t1, double v0, double v1) { if (t <= t0) return v0; if (t >= t1) return v1; return v0 + (v1 - v0) * (t - t0) / (t1 - t0); }
static int last_knob_step = -1;
static int tick30(double t) { int s = (int)(t / 0.03); if (s == last_knob_step) return 0; last_knob_step = s; return 1; }

/* ------------------------------------------------------------------ the examples ------------------------------------------------------------------ */
static void a_dens(double t) { if (tick30(t)) knob(TEX, DENS, ramp(t, 0.5, 14, 0, 100)); }
static void a_chaos(double t) { if (tick30(t)) knob(TEX, CHAOS, ramp(t, 0.5, 11, 0, 100)); }
static void a_width(double t) { if (tick30(t)) knob(SHP, WIDTH, t < 6 ? ramp(t, 0.5, 6, 0, 100) : ramp(t, 6, 11, 100, 0)); }
static void a_shift(double t) { if (tick30(t)) knob(TEX, SHIFT, t < 10 ? ramp(t, 0.5, 10, 25, 75) : (t < 14 ? 50 : 50)); }
static void a_time(double t) { if (tick30(t)) knob(TEX, TIME, ramp(t, 0.5, 14, 0, 100)); }
static void a_slow(double t) { if (tick30(t)) { knob(TEX, POS, ramp(t, 0.5, 17, 5, 95)); knob(TEX, TIME, 50 + 25 * sin(t * 0.4)); knob(TEX, SHIFT, 50 + 12 * sin(t * 0.23)); knob(SHP, FILTER, 25 + 25 * sin(t * 0.31 + 1)); knob(TEX, SPRAY, 25 + 20 * sin(t * 0.17)); } }
static void a_micro(double t) { if (tick30(t)) knob(TEX, DENS, ramp(t, 0.5, 11, 34, 66)); }
static void a_extreme(double t) { if (tick30(t)) { knob(TEX, SHIFT, 50 + 50 * sin(t * 0.7)); knob(TEX, SPRAY, 70 + 30 * sin(t * 1.1)); knob(TEX, POS, 50 + 50 * sin(t * 0.35)); } }
static void a_win(double t) { if (tick30(t)) knob(SHP, WINDOW, t < 1.2 ? 0 : (t < 2.4 ? 50 : 100)); }
static void a_dir(double t) { if (tick30(t)) knob(SHP, 6, t < 1.6 ? 0 : (t < 3.2 ? 50 : (t < 4.8 ? 100 : 50))); }
static void a_scrub(double t) { if (tick30(t)) knob(TEX, POS, ramp(t, 0.5, 12, 0, 100)); }

int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: %s example old|new|new2 materials out.wav\n", argv[0]); return 2; }
    const char *ex = argv[1]; MODE = !strcmp(argv[2], "old") ? 0 : (!strcmp(argv[2], "new2") ? 2 : 1);
    setenv("GRAN_MATERIALS", argv[3], 1); setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) return 1;
    Q q = QDEF; C c = CDEF; const Mat *m = &PAD; Auto au = NULL; double bpm = 90; int steps = 32; int tape = 0;
    act("deskTrack", "[0]");
    if (!strcmp(ex, "fresh-track")) {                                    /* untouched defaults of each voice */
        m = &PAD; bpm = 80; steps = 32;
    } else if (!strcmp(ex, "sustained-tone")) { m = &PAD; bpm = 70; steps = 32; c.rate = 1; c.grainMs = 120; c.densHz = 250; }
    else if (!strcmp(ex, "vocal-formant")) { m = &VOWEL; bpm = 100; steps = 32; q.grain = 25; c.rate = 1; c.grainMs = 60; c.densHz = 300; }
    else if (!strcmp(ex, "drums-transients")) { m = &DRUMS; bpm = 110; steps = 32; q.time = 75; q.grain = 20; q.a = 0; q.d = 20; q.s = 60; q.r = 10; c.rate = 1; c.grainMs = 30; c.densHz = 400; }
    else if (!strcmp(ex, "bass")) { m = &BASS; bpm = 100; steps = 32; q.grain = 40; c.rate = 1; c.grainMs = 90; c.densHz = 200; }
    else if (!strcmp(ex, "complex-source")) { m = &FULL; bpm = 70; steps = 32; q.time = 75; c.rate = 1; }
    else if (!strcmp(ex, "frozen-texture")) { m = &PAD; bpm = 60; steps = 56; q.time = 50; q.pos = 30; q.spray = 38; q.dens = 62; q.grain = 70; q.chaos = 45; q.width = 70; q.a = 25; q.r = 55; c.rate = 0; c.spray = 38; c.grainMs = 200; c.densHz = 120; c.jitter = 45; c.width = 70; }
    else if (!strcmp(ex, "sparse-grains")) { m = &VOWEL; bpm = 80; steps = 32; q.time = 66; q.dens = 24; q.grain = 12; q.chaos = 20; q.width = 40; c.rate = 0.6; c.grainMs = 25; c.densHz = 10; c.jitter = 50; c.width = 40; }
    else if (!strcmp(ex, "dense-grains")) { m = &FULL; bpm = 60; steps = 48; q.time = 62; q.dens = 78; q.grain = 85; q.chaos = 35; q.spray = 25; q.width = 50; c.rate = 0.5; c.grainMs = 90; c.densHz = 900; c.jitter = 35; c.spray = 25; c.width = 50; }
    else if (!strcmp(ex, "pitched-playing")) { m = &VOWEL; bpm = 120; steps = 32; q.grain = 28; c.rate = 1; c.grainMs = 60; c.densHz = 300; }
    else if (!strcmp(ex, "extreme-transposition")) { m = &VOWEL; bpm = 70; steps = 32; q.grain = 30; c.rate = 1; c.grainMs = 60; c.densHz = 300; }
    else if (!strcmp(ex, "shift-formant")) { m = &VOWEL; bpm = 60; steps = 56; q.grain = 25; au = a_shift; }
    else if (!strcmp(ex, "density-travel")) { m = &PAD; bpm = 60; steps = 60; q.dens = 0; q.grain = 40; q.time = 50; q.chaos = 0; q.a = 3; q.s = 100; q.r = 30; au = a_dens; }
    else if (!strcmp(ex, "chaos-travel")) { m = &VOWEL; bpm = 60; steps = 48; q.chaos = 0; q.spray = 12; au = a_chaos; }
    else if (!strcmp(ex, "stereo-width")) { m = &PAD; bpm = 60; steps = 48; q.grain = 40; q.time = 60; au = a_width; }
    else if (!strcmp(ex, "velocity")) { m = &VOWEL; bpm = 90; steps = 32; q.grain = 30; q.touch = 100; q.velpos = 100; q.time = 50; c.rate = 0; c.grainMs = 60; c.densHz = 300; q.a = 0; q.d = 30; q.s = 50; q.r = 20; }
    else if (!strcmp(ex, "slow-transformation")) { m = &FULL; bpm = 60; steps = 64; q.time = 62; q.spray = 25; q.dens = 70; q.grain = 55; q.chaos = 25; q.width = 55; q.a = 30; q.r = 60; au = a_slow; }
    else if (!strcmp(ex, "microscopic-rhythm")) { m = &DRUMS; bpm = 60; steps = 44; q.dens = 36; q.grain = 12; q.time = 60; q.a = 0; au = a_micro; }
    else if (!strcmp(ex, "extreme-settings")) { m = &FULL; bpm = 70; steps = 32; q.chaos = 100; q.spray = 85; q.dens = 70; q.grain = 100; q.width = 100; q.shift = 100; q.scatter = 75; q.filter = 25; q.time = 100; au = a_extreme;
                                                  c.grainMs = 500; c.densHz = 1000; c.jitter = 100; c.spray = 100; c.pitch = 100; c.scatter = 50; c.rate = 2; c.fdbk = 80; c.width = 100; c.window = 100; c.filter = 50; }
    else if (!strcmp(ex, "time-travel")) { m = &VOWEL; bpm = 60; steps = 56; q.grain = 25; au = a_time; }
    else if (!strcmp(ex, "window-shapes")) { m = &DRUMS; bpm = 100; steps = 24; q.dens = 78; q.grain = 25; q.time = 75; q.a = 0; au = a_win; c.rate = 1; c.grainMs = 40; c.densHz = 400; }
    else if (!strcmp(ex, "reverse-grains")) { m = &DRUMS; bpm = 100; steps = 32; q.dens = 80; q.grain = 40; q.time = 75; q.a = 0; q.d = 30; q.s = 60; q.r = 15; au = a_dir; c.rate = 1; c.grainMs = 120; c.densHz = 300; }
    else if (!strcmp(ex, "position-scrub")) { m = &FULL; bpm = 60; steps = 48; q.time = 50; q.grain = 35; q.dens = 100; au = a_scrub; }
    else if (!strcmp(ex, "through-sr1")) { m = &PAD; bpm = 80; steps = 32; tape = 1; c.rate = 1; c.grainMs = 120; c.densHz = 250; }
    else { fprintf(stderr, "unknown example %s\n", ex); return 2; }
    if (!strcmp(ex, "fresh-track")) {   /* fresh track: just load the sample, change nothing */
        char path[600]; snprintf(path, sizeof path, "%s/%s.wav", argv[3], m->file);
        act("deskEngineSlot", "[1,50]"); act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]"); act("importFile", "[\"%s\"]", path);
        wait_sample();
        knob(SMP, 3, (m->root - 24) / 72.0 * 100);
        if (MODE == 0) knob(SHP, VOICE, 0);
    } else apply(m, q, c);
    act("deskSeqLen", "[%d]", steps); act("setBPM", "[%g]", bpm);
    if (tape) { act("deskTape", "[true]"); act("deskTapeDrive", "[0.6]"); }
    /* ---- the notes (C minor degrees; octave 3 is the default) ---- */
    if (!strcmp(ex, "fresh-track") || !strcmp(ex, "sustained-tone") || !strcmp(ex, "through-sr1")) { note(0, 0, 14, 0.85); note(0, 2, 14, 0.8); note(0, 4, 14, 0.8); note(16, 3, 14, 0.85); note(16, 5, 14, 0.8); note(16, 7, 14, 0.8); }
    else if (!strcmp(ex, "vocal-formant")) { int d[8] = {0, 2, 4, 5, 7, 5, 4, 2}; for (int i = 0; i < 8; i++) note(i * 4, d[i], 4, 0.85); for (int i = 0; i < 4; i++) note(16 + i * 4, d[i] + 2, 4, 0.8); note(28, 0, 4, 0.85); }
    else if (!strcmp(ex, "drums-transients")) { octave(-1); for (int i = 0; i < 8; i++) note(i * 4, i % 4 == 2 ? 2 : 0, 3, 0.9); }
    else if (!strcmp(ex, "bass")) { octave(-1); int d[8] = {0, 0, 2, 0, 3, 0, 4, 2}; for (int i = 0; i < 8; i++) note(i * 4, d[i], 4, 0.9); }
    else if (!strcmp(ex, "complex-source")) { note(0, 0, 14, 0.85); note(0, 4, 14, 0.8); note(16, 3, 14, 0.85); note(16, 7, 14, 0.8); }
    else if (!strcmp(ex, "frozen-texture")) { note(0, 0, 54, 0.9); note(0, 4, 54, 0.8); note(0, 7, 54, 0.8); }
    else if (!strcmp(ex, "sparse-grains")) { note(0, 0, 14, 0.9); note(16, 2, 14, 0.9); }
    else if (!strcmp(ex, "dense-grains")) { note(0, 0, 22, 0.9); note(0, 4, 22, 0.8); note(24, 3, 22, 0.9); note(24, 7, 22, 0.8); }
    else if (!strcmp(ex, "pitched-playing")) { int d[16] = {0, 2, 4, 7, 9, 7, 4, 2, 0, 3, 5, 7, 10, 7, 5, 3}; for (int i = 0; i < 16; i++) note(i * 2, d[i] < 9 ? d[i] : d[i] - 7, 2, 0.8 + 0.02 * (i % 4)); }
    else if (!strcmp(ex, "extreme-transposition")) { octave(-2); int o[8] = {0, 1, 2, 3, 4, 5, 3, 1}; for (int i = 0; i < 8; i++) notesemi(i * 4, 7 + 12 * o[i], 4, 0.85); }
    else if (!strcmp(ex, "shift-formant")) { note(0, 0, 38, 0.9); note(40, 0, 6, 0.9); note(44, 2, 6, 0.9); note(48, 4, 6, 0.9); note(52, 7, 4, 0.9); }
    else if (!strcmp(ex, "density-travel")) { note(0, 0, 58, 0.9); }
    else if (!strcmp(ex, "chaos-travel")) { note(0, 0, 46, 0.9); }
    else if (!strcmp(ex, "stereo-width")) { note(0, 0, 46, 0.85); note(0, 2, 46, 0.8); note(0, 4, 46, 0.8); note(0, 6, 46, 0.8); }
    else if (!strcmp(ex, "velocity")) { double v[8] = {0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.0, 0.25}; for (int i = 0; i < 8; i++) note(i * 4, 2, 3, v[i]); }
    else if (!strcmp(ex, "slow-transformation")) { note(0, 0, 62, 0.85); note(0, 4, 62, 0.8); }
    else if (!strcmp(ex, "microscopic-rhythm")) { octave(-1); note(0, 0, 42, 0.9); }
    else if (!strcmp(ex, "extreme-settings")) { note(0, 0, 14, 0.9); note(0, 4, 14, 0.8); note(16, 2, 14, 0.9); note(16, 6, 14, 0.8); }
    else if (!strcmp(ex, "time-travel")) { note(0, 0, 54, 0.9); }
    else if (!strcmp(ex, "reverse-grains")) { for (int i = 0; i < 8; i++) note(i * 4, i % 2 ? 2 : 0, 3, 0.9); }
    else if (!strcmp(ex, "window-shapes")) { for (int w = 0; w < 3; w++) for (int i = 0; i < 2; i++) note(w * 8 + i * 4, 0, 3, 0.9); }
    else if (!strcmp(ex, "position-scrub")) { note(0, 0, 46, 0.85); note(0, 4, 46, 0.8); }
    double secs = steps * 60.0 / bpm / 4.0;
    run(secs, au);
    save(argv[4]);
    return 0;
}
