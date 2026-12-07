/* The distortion family under the real audio path: no PH_OFFLINE, so the PipeWire stream "polyharmonicon" pulls the render thread. distortion_pipewire.sh points
 * the stream at a private null sink and records it. This program drives the instrument like a player: every engine (ANALOG, PRISM, FLOW, QUANTA, SMPL) through
 * TAPE SAT / DISTORTION / FUZZ / BIT CRUSH at MIX 0 and MIX 100, DRIVE and MIX moved quickly while a note rings, mode and slot switching, the chains
 * TAPE SAT→DELAY, DISTORTION→REVERB, FUZZ→DELAY, BIT CRUSH→REVERB, DISTORTION→DELAY→REVERB→SR-1 and SMPL→BIT CRUSH→DELAY→SR-1, and a slam of every encoder.
 * Prints "SEG name offset" lines (seconds from the first note) the script uses to find each segment in the recording, then "PW: ALL OK" or FAIL lines. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <unistd.h>
#include <time.h>
extern int ph_init(void); extern void ph_shutdown(void); extern void ph_pump(void);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern char *ph_audio_error(void);
extern int ph_audio_streaming(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static void fxknob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int ok = 1;
static void check(const char *name, int cond, const char *detail) { printf("%s %s%s%s\n", cond ? "ok  " : "FAIL", name, detail ? "  " : "", detail ? detail : ""); if (!cond) ok = 0; }
static double worst_gap = 0, t0 = 0;
static void wait(double s) { double t = now(), last = t; while (now() - t < s) { ph_pump(); double u = now(); if (u - last > worst_gap) worst_gap = u - last; last = u; usleep(4000); } }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static void seg(const char *name) { if (t0 == 0) t0 = now(); printf("SEG %s %.3f\n", name, now() - t0); fflush(stdout); }
static void writeWav(const char *path) {
    FILE *f = fopen(path, "wb"); int n = 96000; unsigned dsz = n * 2, rate = 48000, br = rate * 2; unsigned short one = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < n; i++) { double t = i / 48000.0, s = 0; for (int h = 1; h < 12; h++) s += 0.25 * sin(2 * M_PI * 220 * h * t) / h; short v = (short)(s * 16000); fwrite(&v, 2, 1, f); }
    fclose(f);
}
static void dmode(int slot, int m) { char a[32]; snprintf(a, sizeof a, "[%d,%d]", slot, m); act("deskFxMode", a); }
static void note(double hold, double tail) { act("deskAuditionDown", "[0,0,false]"); wait(hold); act("deskAuditionUp", "[]"); wait(tail); }
int main(void) {
    unsetenv("PH_OFFLINE");
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char wav[512]; snprintf(wav, sizeof wav, "%s/dist_pw.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
    wait(0.5);
    check("the PipeWire stream is up", ph_audio_streaming() == 1, NULL);
    char *er = ph_audio_error(); check("no audio error", er == NULL || er[0] == 0, er); ph_free(er);
    act("deskTrack", "[0]"); act("deskMode", "[\"FX\"]"); act("deskFxType", "[0,\"distortion\"]");
    const char *mn[4] = { "TAPE", "DIST", "FUZZ", "CRUSH" };
    const char *en[5] = { "ANALOG", "PRISM", "FLOW", "QUANTA", "SMPL" }; const int eidx[5] = { 0, 64, 20, 50, 40 };
    for (int e = 0; e < 5; e++) {
        char a[40]; snprintf(a, sizeof a, "[1,%d]", eidx[e]); act("deskEngineSlot", a);
        if (e >= 3) { act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp); for (int i = 0; i < 400 && !has("\"hasSample\":true"); i++) wait(0.02); wait(0.4); act("deskMode", "[\"FX\"]"); }
        for (int m = 0; m < 4; m++) {
            char nm[48];
            dmode(0, m); fxknob(0, 2, 85); fxknob(0, 7, 0);                         /* MIX 0 first: the clean reference for this engine and mode */
            snprintf(nm, sizeof nm, "%s %s MIX0", en[e], mn[m]); seg(nm); note(0.9, 0.5);
            fxknob(0, 7, 100);
            snprintf(nm, sizeof nm, "%s %s MIX100", en[e], mn[m]); seg(nm); note(0.9, 0.5);
        }
    }
    act("deskEngineSlot", "[1,0]");
    /* chains (slot 1 = distortion, slot 2 / 3 = delay / reverb) */
    struct { const char *name; int m; const char *t2; int m2; const char *t3; int m3; int sr1; } ch[] = {
        { "TAPE>DELAY", 0, "delay", 0, NULL, 0, 0 }, { "DIST>REVERB", 1, "reverb", 0, NULL, 0, 0 }, { "FUZZ>DELAY", 2, "delay", 1, NULL, 0, 0 },
        { "CRUSH>REVERB", 3, "reverb", 3, NULL, 0, 0 }, { "DIST>DELAY>REVERB>SR1", 1, "delay", 5, "reverb", 1, 1 } };
    for (int c = 0; c < 5; c++) {
        act("deskFxType", "[0,\"distortion\"]"); dmode(0, ch[c].m); fxknob(0, 7, 100);
        act("deskFxType", "[1,\"none\"]"); act("deskFxType", "[2,\"none\"]");
        char a[64]; snprintf(a, sizeof a, "[1,\"%s\"]", ch[c].t2); act("deskFxType", a); dmode(1, ch[c].m2); if (!strcmp(ch[c].t2, "delay")) fxknob(1, 7, 60);            /* delay: MIX 60 (encoder 7 of a reverb is not its MIX) */
        if (ch[c].t3) { snprintf(a, sizeof a, "[2,\"%s\"]", ch[c].t3); act("deskFxType", a); dmode(2, ch[c].m3); }
        act("deskTape", ch[c].sr1 ? "[true]" : "[false]");
        seg(ch[c].name); note(0.6, 1.4);
    }
    act("deskTape", "[false]"); act("deskFxType", "[1,\"none\"]"); act("deskFxType", "[2,\"none\"]");
    /* SMPL → BIT CRUSH → DELAY → SR-1 */
    act("deskEngineSlot", "[1,40]");
    act("deskFxType", "[0,\"distortion\"]"); dmode(0, 3); fxknob(0, 7, 100);
    act("deskFxType", "[1,\"delay\"]"); dmode(1, 0); fxknob(1, 7, 50); act("deskTape", "[true]");
    seg("SMPL>CRUSH>DELAY>SR1"); note(0.6, 1.4);
    act("deskTape", "[false]"); act("deskFxType", "[1,\"none\"]"); act("deskEngineSlot", "[1,0]");
    /* rapid MIX / DRIVE movement and mode / slot switching under a held note, then every encoder slammed */
    act("deskFxType", "[0,\"distortion\"]");
    seg("SLAM"); act("deskAuditionDown", "[2,1,false]");
    for (int i = 0; i < 80; i++) {
        fxknob(0, 2, (i * 37) % 101); fxknob(0, 7, (i * 53) % 101);
        for (int s = 3; s <= 6; s++) { fxknob(0, s, (i * (13 + 7 * s)) % 101); fxknob(7, s, (i * (17 + 5 * s)) % 101); }
        if (i % 4 == 0) dmode(0, (i / 4) % 8);
        if (i % 20 == 10) { act("deskFxType", "[1,\"distortion\"]"); dmode(1, (i / 20) % 4); fxknob(1, 7, 70); }
        if (i % 20 == 19) act("deskFxType", "[1,\"none\"]");
        wait(0.04);
    }
    act("deskAuditionUp", "[]"); wait(0.6);
    check("the stream is still up after MIX / DRIVE movement, mode and slot switching, and encoder slams", ph_audio_streaming() == 1, NULL);
    er = ph_audio_error(); check("still no audio error", er == NULL || er[0] == 0, er); ph_free(er);
    char d[160]; snprintf(d, sizeof d, "worst gap between UI pumps %.0f ms", worst_gap * 1000);
    check("the main loop never stalled for 200 ms", worst_gap < 0.2, d);
    ph_shutdown();
    puts(ok ? "PW: ALL OK" : "PW: FAILED");
    return ok ? 0 : 1;
}
