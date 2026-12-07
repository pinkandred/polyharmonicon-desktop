/* Reverb render cost through the real instrument: ph_render() timed per 256-frame block at 48 kHz (budget 5.33 ms), paced in real time
 * (the sequencer's timer runs on wall-clock time). One reverb alone, several tracks with reverbs, the worst sensible settings, dense
 * ANALOG / PRISM / FLOW / QUANTA polyphony beneath reverbs, reverb + SR-1, and FX-LFO automation on the reverb parameters — for the four
 * new engines and, for comparison, the first engine (v1). PH_OFFLINE=1, XDG_DATA_HOME points at a scratch dir. */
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
static const char *ids[8] = { "HALL", "PLATE", "SPRING", "SHIMMER", "HALL v1", "PLATE v1", "SPRING v1", "SHIM v1" };
static double base_p99 = 0;
static void measure(const char *name, int blocks, double limit_ms) {
    static float buf[256 * 2]; static double t[8000]; if (blocks > 8000) blocks = 8000;
    for (int b = 0; b < 200; b++) { ph_pump(); ph_render(buf, 256); usleep(5000); }
    double pk = 0;
    for (int b = 0; b < blocks; b++) { ph_pump(); double t0 = now(); ph_render(buf, 256); t[b] = (now() - t0) * 1000; for (int i = 0; i < 512; i++) if (fabs(buf[i]) > pk) pk = fabs(buf[i]); usleep(5000); }
    double sum = 0, worst = 0; for (int i = 0; i < blocks; i++) { sum += t[i]; if (t[i] > worst) worst = t[i]; }
    qsort(t, blocks, sizeof *t, cmp);
    double p99 = t[(int)(blocks * 0.99)];
    printf("%-66s mean %5.2f  p99 %5.2f  worst %5.2f ms  (%4.1f %% / %4.1f %% / %4.1f %% of 5.33)  peak %.2f%s\n", name, sum / blocks, p99, worst, sum / blocks / 5.333 * 100, p99 / 5.333 * 100, worst / 5.333 * 100, pk, p99 > limit_ms ? "  <-- OVER LIMIT" : "");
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
static void fxknob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static void reverb(int track, int slot, int mode) {                                   /* mode: index into the MODE list */
    char a[64]; snprintf(a, sizeof a, "[%d]", track); act("deskTrack", a);
    snprintf(a, sizeof a, "[%d,\"reverb\"]", slot); act("deskFxType", a);
    snprintf(a, sizeof a, "[%d,%d]", slot, mode); act("deskFxMode", a);
}
static void clear_reverbs(void) {
    for (int t = 0; t < 8; t++) { char a[64]; snprintf(a, sizeof a, "[%d]", t); act("deskTrack", a); for (int s = 0; s < 4; s++) { snprintf(a, sizeof a, "[%d,\"none\"]", s); act("deskFxType", a); } }
}
static void settle(int blocks) { static float b[512]; for (int i = 0; i < blocks; i++) { ph_pump(); ph_render(b, 256); } }

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char wav[512]; snprintf(wav, sizeof wav, "%s/reverb_bench.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
    printf("== reverb cost through the real instrument (PH_OFFLINE, 256-frame blocks, paced; mean / p99 / worst per block) ==\n");
    /* ---- 1. one reverb, one held note ---- */
    act("deskTrack", "[0]"); clear_reverbs();
    act("deskTrack", "[0]"); measure("no reverb: 1 held note (baseline)", 600, 2.0);
    for (int m = 0; m < 8; m++) {
        reverb(0, 0, m);
        act("deskAuditionDown", "[0,0,false]");
        char n[100]; snprintf(n, sizeof n, "1 reverb, %s, 1 held note", ids[m]); measure(n, 800, 2.0);
        act("deskAuditionUp", "[]"); clear_reverbs();
    }
    /* ---- 2. the demo song (8 tracks of the instrument) with reverbs on several tracks ---- */
    act("stop", "[]"); act("demo", "[]"); clear_reverbs(); act("play", "[]");
    measure("demo song, no reverbs (baseline for the rows below)", 1200, 4.0);
    for (int m = 0; m < 8; m++) {
        clear_reverbs();
        for (int t = 0; t < 6; t++) reverb(t, 0, m);
        char n[100]; snprintf(n, sizeof n, "demo song + 6 tracks with a %s each", ids[m]); measure(n, 1200, 4.5);
    }
    clear_reverbs();
    { /* worst sensible: eight tracks, a different reverb each, SHIMMER in DUAL (two phase vocoders), MIX 100, long decays; two reverbs on two tracks */
        for (int t = 0; t < 8; t++) { reverb(t, 0, t % 4); fxknob(0, 2 + 4, 100); fxknob(0, 2, 100); }
        reverb(3, 0, 3); fxknob(0, 3, 100); fxknob(0, 4, 100);                      /* track 3: SHIMMER, PITCH → DUAL, AMOUNT 100 */
        reverb(7, 0, 3); fxknob(0, 3, 100); fxknob(0, 4, 100);
        reverb(0, 1, 2); reverb(1, 1, 0);                                           /* second reverb in the chain on two tracks */
        measure("demo song + WORST: 8 tracks, HALL/PLATE/SPRING/SHIMMER-DUAL, MIX 100, DECAY 100, +2 more", 1200, 5.0);
        act("deskTape", "[true]"); measure("  ... with SR-1 tape on", 1200, 5.0); act("deskTape", "[false]");
    }
    clear_reverbs();
    /* ---- 3. dense polyphony beneath reverbs: ANALOG (SUB) · PRISM (FM) · FLOW (WAVE) · QUANTA (GRAN), 6-note chords on each ---- */
    act("stop", "[]");
    const int eng[4] = { 0, 64, 20, 50 }; const char *en[4] = { "ANALOG", "PRISM", "FLOW", "QUANTA" };
    for (int t = 0; t < 4; t++) {
        char a[64]; snprintf(a, sizeof a, "[%d]", t); act("deskTrack", a);
        snprintf(a, sizeof a, "[1,%d]", eng[t]); act("deskEngineSlot", a);
        if (eng[t] == 50) { act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp); settle(400); act("deskMode", "[\"FX\"]"); }
        for (int i = 0; i < 6; i++) chord_note(i);
    }
    act("deskMode", "[\"FX\"]");
    act("play", "[]"); settle(300);
    measure("ANALOG+PRISM+FLOW+QUANTA 6-note chords, no reverb (baseline)", 1200, 5.0);
    for (int m = 0; m < 8; m++) {
        clear_reverbs();
        for (int t = 0; t < 4; t++) reverb(t, 0, m);
        char n[100]; snprintf(n, sizeof n, "  same + a %s on each of the four tracks", ids[m]); measure(n, 1200, 5.0);
    }
    clear_reverbs(); for (int t = 0; t < 4; t++) reverb(t, 0, 3);
    act("deskTape", "[true]"); measure("  same + SHIMMER on each + SR-1 tape on", 1200, 5.0); act("deskTape", "[false]");
    /* ---- 4. automation / modulation: an FX LFO on each reverb's DECAY and DAMP, fast rate ---- */
    clear_reverbs();
    for (int t = 0; t < 4; t++) {
        reverb(t, 0, t);                                                              /* HALL PLATE SPRING SHIMMER */
        char a[64]; snprintf(a, sizeof a, "[%d,0,\"fx\"]", t); act("deskMap", a); fxknob(0, 2, 50);
        fxknob(4, 1, 90); fxknob(4, 0, 100);
    }
    measure("  four reverbs (HALL PLATE SPRING SHIMMER) with a fast FX LFO on DECAY", 1200, 5.0);
    act("stop", "[]");
    puts(fails ? "REVERB BENCH: OVER LIMIT" : "REVERB BENCH: ALL OK");
    return fails ? 1 : 0;
}
