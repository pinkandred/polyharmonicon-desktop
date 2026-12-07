/* GRAN (QUANTA / CLASSIC) render cost through the real instrument: ph_render() timed per 256-frame block at 48 kHz (budget 5.33 ms),
 * alone, as a chord, at the densest/longest settings, extreme transposition, beside the rest of the instrument (the demo
 * sequence running), and with the SR-1 tape on. PH_OFFLINE=1, XDG_DATA_HOME points at a scratch dir. */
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
static void knob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static int cmp(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static int fails = 0;
static void measure(const char *name, int blocks, double limit_ms) {
    static float buf[256 * 2]; static double t[8000]; if (blocks > 8000) blocks = 8000;
    for (int b = 0; b < 200; b++) { ph_pump(); ph_render(buf, 256); usleep(5000); }   /* settle (paced: the sequencer's timer runs on wall-clock time) */
    double pk = 0;
    for (int b = 0; b < blocks; b++) { ph_pump(); double t0 = now(); ph_render(buf, 256); t[b] = (now() - t0) * 1000; for (int i = 0; i < 512; i++) if (fabs(buf[i]) > pk) pk = fabs(buf[i]); usleep(5000); }
    double sum = 0, worst = 0; for (int i = 0; i < blocks; i++) { sum += t[i]; if (t[i] > worst) worst = t[i]; }
    qsort(t, blocks, sizeof *t, cmp);
    double p99 = t[(int)(blocks * 0.99)];
    printf("%-52s mean %5.2f ms  p99 %5.2f ms  worst %5.2f ms  (%.1f %% of budget at p99)  out peak %.2f%s\n", name, sum / blocks, p99, worst, p99 / 5.333 * 100, pk, p99 > limit_ms ? "  <-- OVER LIMIT" : "");
    if (p99 > limit_ms) fails++;
}
static void writeWav(const char *path) {
    FILE *f = fopen(path, "wb"); int n = 96000; unsigned dsz = n * 2, rate = 48000, br = rate * 2; unsigned short one = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < n; i++) { double t = i / 48000.0, s = 0; for (int h = 1; h < 14; h++) s += 0.3 * sin(2 * M_PI * 220 * h * t) / h * (1 + 0.3 * sin(2 * M_PI * 0.7 * t)); short v = (short)(s * 16000); fwrite(&v, 2, 1, f); }
    fclose(f);
}
enum { TEX = 0, SHP = 1 };
static void chord_note(int i) { char a[96]; snprintf(a, sizeof a, "[-1,-1,0,%d,0,16,-1,-1]", i); act("deskNoteSet", a); }
int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char wav[512]; snprintf(wav, sizeof wav, "%s/gran_bench.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,50]"); act("deskMode", "[\"SOUND\"]");
    act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp);
    { static float b[512]; for (int i = 0; i < 200; i++) { ph_pump(); ph_render(b, 256); } }
    printf("== GRAN through the real instrument (PH_OFFLINE, 256-frame blocks; chords are sequenced notes held for the whole bar) ==\n");
    measure("idle (nothing playing)", 1200, 2.0);
    act("deskAuditionDown", "[0,0,false]"); measure("QUANTA: 1 held note, locked, default", 1200, 2.5); act("deskAuditionUp", "[]");
    for (int i = 0; i < 6; i++) chord_note(i);
    act("play", "[]");
    measure("QUANTA: 6-note chord, locked", 1200, 2.5);
    knob(TEX, 3, 80); knob(TEX, 4, 100);
    measure("QUANTA: 6 notes, free clock, 36 grains each (full pool)", 1200, 4.0);
    knob(SHP, 1, 100); knob(TEX, 2, 100); knob(TEX, 6, 100); knob(TEX, 5, 75); knob(SHP, 3, 50);
    measure("QUANTA: 6 notes, worst (WIDTH+SPRAY+CHAOS+SHIFT+FILTER)", 1200, 4.0);
    knob(TEX, 5, 100);
    measure("QUANTA: 6 notes, worst, SHIFT +24 st (mip crossfades)", 1200, 4.0);
    act("deskTape", "[true]"); measure("QUANTA: the same + SR-1 tape on", 1200, 4.5); act("deskTape", "[false]");
    act("stop", "[]");
    for (int s = 0; s < 8; s++) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d]", TEX, s); act("deskKnobReset", a); }
    for (int s = 0; s < 7; s++) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d]", SHP, s); act("deskKnobReset", a); }
    knob(TEX, 3, 80); knob(TEX, 4, 60);     /* a busy but ordinary patch: free clock, ~10 grains per voice */
    act("play", "[]");
    measure("QUANTA: 6-note chord, busy ordinary patch", 1200, 3.0);
    /* beside the rest of the instrument: the demo song plays on the other tracks */
    act("stop", "[]"); act("demo", "[]"); act("deskTrack", "[0]"); act("deskEngineSlot", "[1,50]");
    for (int i = 0; i < 6; i++) chord_note(i);
    act("play", "[]");
    measure("QUANTA 6-note chord + the demo song on the other tracks", 1200, 4.5);
    act("deskTape", "[true]"); measure("  ... with SR-1 tape on", 1200, 4.5); act("deskTape", "[false]");
    act("stop", "[]");
    /* the classic voice for comparison */
    act("deskTrack", "[0]"); knob(SHP, 7, 0);
    act("play", "[]");
    measure("CLASSIC: 6-note chord, default", 1200, 4.0);
    knob(TEX, 1, 100); knob(TEX, 0, 100);
    measure("CLASSIC: 6 notes, densest + longest (pool full)", 1200, 5.0);
    act("stop", "[]");
    puts(fails ? "GRAN BENCH: OVER LIMIT" : "GRAN BENCH: ALL OK");
    return fails ? 1 : 0;
}
