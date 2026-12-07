/* Sampler render cost through the real instrument: ph_render() timed per 256-frame block at 48 kHz (budget 5.33 ms), paced in real time.
 * Single sample, dense polyphony (up to 32 held voices, mixed transpositions), heavy upward transposition, looped, a 12-zone multisample with velocity
 * layers (voices switching zones), SMPL beneath reverbs / delays / SR-1, a dense mixed-engine song, AUTO SAMPLE recording while the instrument runs, and
 * (when CAPTURE_BENCH=1 and the capture test's player is running) WEB capture while Polyharmonicon plays. PH_OFFLINE=1, XDG_DATA_HOME = scratch dir. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int cmp(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static int fails = 0;
static void measure(const char *name, int blocks, double limit_ms) {
    static float buf[256 * 2]; static double t[8000]; if (blocks > 8000) blocks = 8000;
    for (int b = 0; b < 150; b++) { ph_pump(); ph_render(buf, 256); usleep(5000); }
    double pk = 0;
    for (int b = 0; b < blocks; b++) { ph_pump(); double t0 = now(); ph_render(buf, 256); t[b] = (now() - t0) * 1000; for (int i = 0; i < 512; i++) if (fabs(buf[i]) > pk) pk = fabs(buf[i]); usleep(5000); }
    double sum = 0, worst = 0; for (int i = 0; i < blocks; i++) { sum += t[i]; if (t[i] > worst) worst = t[i]; }
    qsort(t, blocks, sizeof *t, cmp);
    double p99 = t[(int)(blocks * 0.99)];
    printf("%-84s mean %5.2f  p99 %5.2f  worst %5.2f ms  (%4.1f %% / %4.1f %% / %4.1f %% of 5.33)  peak %.2f%s\n", name, sum / blocks, p99, worst, sum / blocks / 5.333 * 100, p99 / 5.333 * 100, worst / 5.333 * 100, pk, p99 > limit_ms ? "  OVER LIMIT" : "");
    if (p99 > limit_ms) fails++;
}
static void settle(int blocks) { static float b[512]; for (int i = 0; i < blocks; i++) { ph_pump(); ph_render(b, 256); } }
static void writeWav(const char *path, int stereo) {
    FILE *f = fopen(path, "wb"); int n = 48000 * 8, ch = stereo ? 2 : 1; unsigned dsz = n * 2 * ch, rate = 48000, br = rate * 2 * ch; unsigned short c = ch, bits = 16, fmt = 1, blk = 2 * ch; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&c, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < n; i++) for (int k = 0; k < ch; k++) { double t = i / 48000.0, s = 0; for (int h = 1; h < 16; h++) s += 0.3 * sin(2 * M_PI * (220 + 7 * k) * h * t) / h; short v = (short)(s * 14000); fwrite(&v, 2, 1, f); }
    fclose(f);
}
static void import(const char *p) { char a[700]; act("soundBtn", "[\"load\"]"); snprintf(a, sizeof a, "[\"%s\"]", p); act("importFile", a);
    for (int i = 0; i < 300; i++) { settle(2); usleep(8000); char *s = ph_state(); int d = s && strstr(s, "\"missing\":false"); ph_free(s); if (d) break; } act("smp", "[\"closeBrowser\"]"); }
static void smp(const char *a) { act("smp", a); }
static void track_smpl(int t, const char *wav) { char a[48]; snprintf(a, sizeof a, "[%d]", t); act("deskTrack", a); act("deskEngineSlot", "[1,40]"); act("deskMode", "[\"SOUND\"]"); import(wav); smp("[\"sample\",\"root\",57]"); smp("[\"sample\",\"loopMode\",1]"); smp("[\"sample\",\"loopStart\",20000]"); smp("[\"sample\",\"loopEnd\",300000]"); smp("[\"sample\",\"crossfade\",2000]"); }
static void hold(int track, int voices, int base, int spread) { for (int v = 0; v < voices; v++) { char a[96]; snprintf(a, sizeof a, "[\"play\",%d,%d,%g,60,0]", track, base + (v * 7) % spread, 0.5 + 0.4 * ((v * 13) % 10) / 10.0); act("smp", a); } settle(10); }
static double pk(const char *tag) { if (!getenv("DBG")) return 0; static float bb[512]; double p = 0; for (int i = 0; i < 20; i++) { ph_pump(); ph_render(bb, 256); for (int k = 0; k < 512; k++) if (fabs(bb[k]) > p) p = fabs(bb[k]); } printf("DBG %s: peak %.3f\n", tag, p); return p; }
static void release_all(void) { act("deskMode", "[\"SOUND\"]"); for (int t = 0; t < 8; t++) { char a[48]; snprintf(a, sizeof a, "[%d]", t); } settle(300); }
static void fxtype(int track, int slot, const char *type, int mode) { char a[64]; snprintf(a, sizeof a, "[%d]", track); act("deskTrack", a); snprintf(a, sizeof a, "[%d,\"%s\"]", slot, type); act("deskFxType", a); if (mode >= 0) { snprintf(a, sizeof a, "[%d,%d]", slot, mode); act("deskFxMode", a); } }
static void fxknob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char m[600], s[600]; snprintf(m, sizeof m, "%s/bm_mono.wav", getenv("XDG_DATA_HOME")); snprintf(s, sizeof s, "%s/bm_st.wav", getenv("XDG_DATA_HOME")); writeWav(m, 0); writeWav(s, 1);
    for (int t = 1; t < 4; t++) track_smpl(t, t % 2 ? m : s);      /* switching a track's engine releases every held note, so all sampler tracks are made first */
    track_smpl(0, s);
    act("deskMode", "[\"SEQ\"]");
    measure("idle SMPL track, no notes", 400, 3.0);
    hold(0, 1, 57, 1); measure("1 voice, root, stereo, looped", 500, 3.0);
    hold(0, 7, 57, 12); measure("8 voices, mixed pitches within an octave", 500, 3.0);
    hold(0, 24, 45, 40); measure("32 voices (pool full + stealing), mixed pitches over 3+ octaves", 600, 3.0);
    hold(0, 32, 81, 14); measure("32 voices, heavy upward transposition (+24…+38 st: wide kernel, looped)", 600, 3.0);
    /* a 12-zone multisample with velocity layers */
    for (int k = 0; k < 6; k++) { char a[96]; snprintf(a, sizeof a, "[\"zoneAddSample\",0]"); smp(a); }
    smp("[\"zoneAutoMap\"]");
    for (int z = 0; z < 7; z++) { char a[96]; snprintf(a, sizeof a, "[\"zoneSet\",%d,\"root\",%d]", z, 36 + 8 * z); smp(a); snprintf(a, sizeof a, "[\"zoneSet\",%d,\"lowVel\",%d]", z, z % 2 ? 64 : 1); smp(a); snprintf(a, sizeof a, "[\"zoneSet\",%d,\"highVel\",%d]", z, z % 2 ? 127 : 63); smp(a); }
    smp("[\"zoneAutoMap\"]"); smp("[\"velFade\",8]");
    hold(0, 32, 36, 48); measure("32 voices over a 7-zone multisample with velocity cross-fade", 600, 3.0);
    /* SMPL beneath reverbs, delays, SR-1 */
    act("deskMode", "[\"FX\"]");
    fxtype(0, 0, "delay", 0); fxknob(0, 7, 60); fxtype(0, 1, "reverb", 0); fxknob(1, 6, 60);
    act("deskTrack", "[0]");
    act("deskMode", "[\"SEQ\"]"); measure("32 voices + TAPE ECHO + HALL", 600, 3.5);
    act("deskTape", "[true]"); measure("32 voices + TAPE ECHO + HALL + SR-1", 600, 3.5);
    /* dense mixed song: 4 sampler tracks, delays and reverbs on each */
    for (int t = 1; t < 4; t++) { if (0) { static float bb[512]; double p = 0; for (int i = 0; i < 20; i++) { ph_pump(); ph_render(bb, 256); for (int k = 0; k < 512; k++) if (fabs(bb[k]) > p) p = fabs(bb[k]); } printf("DBG before track %d: peak %.3f\n", t, p); } fxtype(t, 0, "delay", t % 3); fxknob(0, 7, 50); pk("after delay"); fxtype(t, 1, "reverb", t % 4); fxknob(1, 6, 50); pk("after reverb"); hold(t, 12, 48 + 3 * t, 30); pk("after hold"); }
    act("deskMode", "[\"SEQ\"]"); measure("4 sampler tracks (44 held voices), delay + reverb on each, SR-1", 700, 4.0);
    /* AUTO SAMPLE recording while the instrument runs (internal source: track 5 SUB) */
    act("deskTrack", "[0]"); smp("[\"autoSet\",\"trigger\",5]"); smp("[\"autoSet\",\"low\",36]"); smp("[\"autoSet\",\"high\",84]"); smp("[\"autoSet\",\"step\",6]"); smp("[\"autoSet\",\"length\",1.5]"); smp("[\"autoSet\",\"tail\",0.5]"); smp("[\"autoSet\",\"layers\",1]");
    smp("[\"autoStart\"]"); measure("AUTO SAMPLE session recording (tap + state machine) over the busy instrument", 700, 4.0);
    smp("[\"autoCancel\"]");
    if (getenv("CAPTURE_BENCH")) {                                              /* WEB capture of a running application while the instrument plays */
        smp("[\"capKind\",1]"); smp("[\"capRefresh\"]"); settle(300); usleep(500000); smp("[\"capSource\",0]"); smp("[\"capArm\"]"); settle(200); usleep(300000); smp("[\"capRec\"]");
        measure("same + WEB/APP capture recording through PipeWire", 700, 4.0);
        smp("[\"capRec\"]"); smp("[\"capDisarm\"]");
    }
    puts(fails ? "SAMPLER BENCH: OVER LIMIT" : "SAMPLER BENCH: ALL OK");
    return fails ? 1 : 0;
}
