/* GRAN under the real audio path: the instrument runs WITHOUT PH_OFFLINE, so the PipeWire stream "polyharmonicon" pulls the render thread.
 * gran_pipewire.sh points the stream at a private null sink (PIPEWIRE_NODE) and records that sink, so nothing reaches the speakers and
 * the recording is analysed afterwards. This program drives the instrument the way a player does: GRAN selected, a sample imported,
 * notes held through the pads, controls turned while they sound, VOICE flipped, and checks the stream stays up and the meters move.
 * argv[1] = sample wav. Prints "PW: ALL OK" or FAIL lines. Timing log: <XDG_DATA_HOME>/pw_times.txt. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <unistd.h>
#include <time.h>
extern int ph_init(void); extern void ph_shutdown(void); extern void ph_pump(void);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern char *ph_meters(void); extern char *ph_audio_error(void);
extern int ph_audio_streaming(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static void knob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int ok = 1;
static void check(const char *name, int cond, const char *detail) { printf("%s %s%s%s\n", cond ? "ok  " : "FAIL", name, detail ? "  " : "", detail ? detail : ""); if (!cond) ok = 0; }
/* pump the main loop for `s` seconds of wall time (the sequencer / async loads need it), track the master meter peak and the worst gap between pumps */
static double worst_gap = 0, meter_peak = 0;
static void wait(double s) {
    double t0 = now(), last = t0;
    while (now() - t0 < s) {
        ph_pump(); double t = now(); if (t - last > worst_gap) worst_gap = t - last; last = t;
        char *m = ph_meters(); if (m) { double v[16] = {0}; int n = 0; char *p = m + 1; while (*p && n < 16) { v[n++] = strtod(p, &p); if (*p == ',') p++; else break; } if (n >= 10) { if (v[8] > meter_peak) meter_peak = v[8]; if (v[9] > meter_peak) meter_peak = v[9]; } ph_free(m); }
        usleep(5000);
    }
}
int main(int argc, char **argv) {
    unsetenv("PH_OFFLINE");
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    wait(0.5);
    check("the PipeWire stream is up", ph_audio_streaming() == 1, NULL);
    char *er = ph_audio_error(); check("no audio error", er == NULL || er[0] == 0, er); ph_free(er);
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,50]"); act("deskMode", "[\"SOUND\"]");
    act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", argv[1]); act("importFile", imp);
    wait(1.5);
    knob(4, 3, (57 - 24) / 72.0 * 100);                       /* ROOT = A3 (the sample is a 220 Hz tone) */
    knob(0, 3, 100); knob(0, 4, 30); knob(0, 1, 50); knob(0, 6, 0); knob(0, 2, 0);   /* locked, 2.1 periods, TIME frozen, no chaos/spray */
    /* marker 1: pad 0 held 2.5 s, then pad 4 held 2.5 s (the recording is analysed at these times: see gran_pipewire.sh) */
    printf("MARK pad0 %.3f\n", now()); fflush(stdout);
    act("deskAuditionDown", "[0,0,false]"); wait(2.5); act("deskAuditionUp", "[]"); wait(0.4);
    printf("MARK pad4 %.3f\n", now()); fflush(stdout);
    act("deskAuditionDown", "[4,0,false]"); wait(2.5); act("deskAuditionUp", "[]"); wait(0.4);
    check("QUANTA reached the speakers' path (master meter moved)", meter_peak > 0.01, NULL);
    /* controls turned while a note rings, VOICE flipped under it, a 6-note chord from the sequencer */
    act("deskAuditionDown", "[2,1,false]");
    for (int i = 0; i < 40; i++) { knob(0, 3, (i * 37) % 101); knob(0, 4, (i * 53) % 101); knob(0, 5, (i * 29) % 101); knob(0, 6, (i * 17) % 101); knob(1, 1, (i * 13) % 101); wait(0.05); }
    knob(1, 7, 0); wait(0.5); knob(1, 7, 100); wait(0.5);
    act("deskAuditionUp", "[]"); wait(0.3);
    knob(0, 3, 100); knob(0, 4, 30); knob(0, 5, 50); knob(0, 6, 0); knob(1, 1, 0);
    for (int i = 0; i < 6; i++) { char a[96]; snprintf(a, sizeof a, "[-1,-1,0,%d,0,16,-1,-1]", i); act("deskNoteSet", a); }
    act("play", "[]"); wait(6.0); act("stop", "[]"); wait(0.5);
    check("the stream is still up after control slams, a VOICE flip and a sequenced chord", ph_audio_streaming() == 1, NULL);
    char d[160]; snprintf(d, sizeof d, "worst gap between UI pumps %.0f ms", worst_gap * 1000);
    check("the main loop never stalled for 200 ms", worst_gap < 0.2, d);
    char *st = ph_state(); check("state still reads QUANTA", st && strstr(st, "\"readout\":\"QUANTA\""), NULL); ph_free(st);
    ph_shutdown();
    puts(ok ? "PW: ALL OK" : "PW: FAILED");
    return ok ? 0 : 1;
}
