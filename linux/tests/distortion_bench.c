/* Distortion-family render cost through the real instrument: ph_render() timed per 256-frame block at 48 kHz (budget 5.33 ms), paced in real time
 * (the sequencer's timer runs on wall-clock time). Every mode alone (defaults and worst settings), eight tracks, all four modes mixed, + DELAY / REVERB / both,
 * + SR-1, dense ANALOG / PRISM / FLOW / QUANTA polyphony beneath them, FX-LFO automation, and an abusive but bounded whole-instrument case.
 * PH_OFFLINE=1, XDG_DATA_HOME points at a scratch dir. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int cmp(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static int fails = 0;
static void measure(const char *name, int blocks, double limit_ms) {
    static float buf[256 * 2]; static double t[8000]; if (blocks > 8000) blocks = 8000;
    for (int b = 0; b < 200; b++) { ph_pump(); ph_render(buf, 256); usleep(5000); }
    double pk = 0;
    for (int b = 0; b < blocks; b++) { ph_pump(); double t0 = now(); ph_render(buf, 256); t[b] = (now() - t0) * 1000; for (int i = 0; i < 512; i++) if (fabs(buf[i]) > pk) pk = fabs(buf[i]); usleep(5000); }
    double sum = 0, worst = 0; for (int i = 0; i < blocks; i++) { sum += t[i]; if (t[i] > worst) worst = t[i]; }
    qsort(t, blocks, sizeof *t, cmp);
    double p99 = t[(int)(blocks * 0.99)];
    printf("%-72s mean %5.2f  p99 %5.2f  worst %5.2f ms  (%4.1f %% / %4.1f %% / %4.1f %% of 5.33)  peak %.2f%s\n", name, sum / blocks, p99, worst, sum / blocks / 5.333 * 100, p99 / 5.333 * 100, worst / 5.333 * 100, pk, p99 > limit_ms ? "  <-- OVER LIMIT" : "");
    if (p99 > limit_ms) fails++;
}
static void writeWav(const char *path) {
    FILE *f = fopen(path, "wb"); int n = 96000; unsigned dsz = n * 2, rate = 48000, br = rate * 2; unsigned short one = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < n; i++) { double t = i / 48000.0, s = 0; for (int h = 1; h < 14; h++) s += 0.3 * sin(2 * M_PI * 220 * h * t) / h * (1 + 0.3 * sin(2 * M_PI * 0.7 * t)); short v = (short)(s * 16000); fwrite(&v, 2, 1, f); }
    fclose(f);
}
static void chord_note(int i) { char a[96]; snprintf(a, sizeof a, "[-1,-1,0,%d,0,16,-1,-1]", i); act("deskNoteSet", a); }
/* FX knob: page 0…3 = slot, 7…10 = bank B of slot 0…3; slot = encoder 2…7 */
static void fxknob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static void fxtype(int track, int slot, const char *type, int mode) {
    char a[64]; snprintf(a, sizeof a, "[%d]", track); act("deskTrack", a);
    snprintf(a, sizeof a, "[%d,\"%s\"]", slot, type); act("deskFxType", a);
    if (mode >= 0) { snprintf(a, sizeof a, "[%d,%d]", slot, mode); act("deskFxMode", a); }
}
static void dist(int track, int slot, int mode) { fxtype(track, slot, "distortion", mode); fxknob(slot, 7, 100); }       /* MIX 100 → the wet path is fully loud */
static void delay(int track, int slot, int mode) { fxtype(track, slot, "delay", mode); fxknob(slot, 7, 100); }
static void clear_fx(void) {
    for (int t = 0; t < 8; t++) { char a[64]; snprintf(a, sizeof a, "[%d]", t); act("deskTrack", a); for (int s = 0; s < 4; s++) { snprintf(a, sizeof a, "[%d,\"none\"]", s); act("deskFxType", a); } }
}
static void settle(int blocks) { static float b[512]; for (int i = 0; i < blocks; i++) { ph_pump(); ph_render(b, 256); } }
static const char *ids[4] = { "TAPE SAT", "DISTORTION", "FUZZ", "BIT CRUSH" };
/* worst settings per mode on slot `s` (the mode is already selected): everything that costs or stresses is up */
static void worst(int s, int mode) {
    switch (mode) {
    case 0: fxknob(s, 2, 100); fxknob(s, 3, 100); fxknob(s, 4, 100); fxknob(s, 5, 100); break;
    case 1: fxknob(s, 2, 100); fxknob(s, 3, 100); fxknob(s, 4, 100); fxknob(s, 5, 100); fxknob(7 + s, 3, 100); break;
    case 2: fxknob(s, 2, 100); fxknob(s, 3, 100); fxknob(s, 4, 100); fxknob(7 + s, 3, 100); fxknob(7 + s, 4, 100); break;
    case 3: fxknob(s, 2, 0); fxknob(s, 3, 0); fxknob(s, 4, 100); fxknob(s, 5, 100); fxknob(s, 6, 100); break;
    }
}

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char wav[512]; snprintf(wav, sizeof wav, "%s/dist_bench.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
    printf("== distortion family cost through the real instrument (PH_OFFLINE, 256-frame blocks, paced; mean / p99 / worst per block) ==\n");
    act("deskTrack", "[0]"); clear_fx();
    act("deskTrack", "[0]"); measure("no distortion: 1 held note (baseline)", 600, 2.0);
    for (int m = 0; m < 4; m++) {
        dist(0, 0, m);
        act("deskAuditionDown", "[0,0,false]");
        char n[120]; snprintf(n, sizeof n, "1 %s, defaults (MIX 100), 1 held note", ids[m]); measure(n, 800, 2.0);
        worst(0, m); snprintf(n, sizeof n, "1 %s, WORST settings, 1 held note", ids[m]); measure(n, 800, 2.5);
        act("deskAuditionUp", "[]"); clear_fx();
    }
    act("stop", "[]"); act("demo", "[]"); clear_fx(); act("play", "[]");
    measure("demo song, no distortion (baseline for the rows below)", 1200, 4.0);
    for (int m = 0; m < 4; m++) {
        clear_fx();
        for (int t = 0; t < 8; t++) { dist(t, 0, m); worst(0, m); }
        char n[120]; snprintf(n, sizeof n, "demo song + 8 tracks with a %s each at its worst", ids[m]); measure(n, 1200, 4.5);
    }
    clear_fx();
    for (int t = 0; t < 8; t++) { dist(t, 0, t % 4); worst(0, t % 4); }
    measure("demo song + 8 tracks, all four modes mixed, worst settings", 1200, 4.5);
    act("deskTape", "[true]"); measure("  ... + SR-1 tape on", 1200, 5.0); act("deskTape", "[false]");
    clear_fx();
    for (int t = 0; t < 8; t++) { dist(t, 0, t % 4); delay(t, 1, t % 6); }
    measure("demo song + 8 tracks: (all four modes) → DELAY", 1200, 5.0);
    clear_fx();
    for (int t = 0; t < 8; t++) { dist(t, 0, t % 4); fxtype(t, 1, "reverb", t % 4); }
    measure("demo song + 8 tracks: (all four modes) → REVERB", 1200, 5.0);
    for (int t = 0; t < 8; t++) delay(t, 2, t % 6);
    measure("demo song + 8 tracks: (all four modes) → REVERB → DELAY", 1200, 5.0);
    act("deskTape", "[true]"); measure("  ... + SR-1 tape on (distortion + reverb + delay + SR-1)", 1200, 5.33); act("deskTape", "[false]");
    clear_fx();
    for (int t = 0; t < 8; t++) { dist(t, 0, t % 4); fxtype(t, 1, "none", -1); delay(t, 1, t % 6); fxtype(t, 2, "reverb", t % 4); fxtype(t, 3, "none", -1); }
    /* ---- dense polyphony beneath: ANALOG · PRISM · FLOW · QUANTA, 6-note chords ---- */
    act("stop", "[]");
    const int eng[4] = { 0, 64, 20, 50 };
    for (int t = 0; t < 4; t++) {
        char a[64]; snprintf(a, sizeof a, "[%d]", t); act("deskTrack", a);
        snprintf(a, sizeof a, "[1,%d]", eng[t]); act("deskEngineSlot", a);
        if (eng[t] == 50) { act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp); settle(400); act("deskMode", "[\"FX\"]"); }
        for (int i = 0; i < 6; i++) chord_note(i);
    }
    act("deskMode", "[\"FX\"]");
    clear_fx();
    act("play", "[]"); settle(300);
    measure("ANALOG+PRISM+FLOW+QUANTA 6-note chords, no distortion (baseline)", 1200, 5.0);
    for (int m = 0; m < 4; m++) {
        clear_fx();
        for (int t = 0; t < 4; t++) { dist(t, 0, m); worst(0, m); }
        char n[120]; snprintf(n, sizeof n, "  same + a %s (worst) on each of the four tracks", ids[m]); measure(n, 1200, 5.0);
    }
    for (int t = 0; t < 4; t++) { dist(t, 0, t); worst(0, t); delay(t, 1, 5); fxtype(t, 2, "reverb", 3); }
    act("deskTape", "[true]"); measure("  same, a different mode per track → GRANULAR → SHIMMER, + SR-1 tape on", 1200, 5.0); act("deskTape", "[false]");
    /* ---- automation: an FX LFO on each DRIVE ---- */
    clear_fx();
    for (int t = 0; t < 4; t++) {
        dist(t, 0, t);
        char a[64]; snprintf(a, sizeof a, "[%d,0,\"fx\"]", t); act("deskMap", a); fxknob(0, 2, 50);
        fxknob(4, 1, 90); fxknob(4, 0, 100);
    }
    measure("  four modes with a fast FX LFO on DRIVE / GAIN / BITS", 1200, 5.0);
    /* ---- abusive but bounded: every track four slots: all four modes in series at worst + DELAY... (slots are 4) ---- */
    clear_fx();
    for (int t = 0; t < 8; t++) { for (int s = 0; s < 4; s++) { dist(t, s, s); worst(s, s); } }
    act("deskTape", "[true]");
    measure("ABUSE: 8 tracks × (TAPE SAT → DISTORTION → FUZZ → BIT CRUSH, all at worst) + SR-1, 4 dense chord tracks", 1200, 5.33);
    act("deskTape", "[false]");
    act("stop", "[]");
    puts(fails ? "DISTORTION BENCH: OVER LIMIT" : "DISTORTION BENCH: ALL OK");
    return fails ? 1 : 0;
}
