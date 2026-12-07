/* The delay family under the real audio path: no PH_OFFLINE, so the PipeWire stream "polyharmonicon" pulls the render thread. delay_pipewire.sh points
 * the stream at a private null sink and records it. This program drives the instrument like a player: DELAY in an FX slot, every family mode in turn with a
 * note struck and released (MIX 100 so the recording shows the wet path), encoders (both banks) turned while sounding, modes switched under a held note, SR-1 on.
 * Prints MARK lines (wall-clock) the script uses to find each mode's tail in the recording, then "PW: ALL OK" or FAIL lines. */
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
static void fxknob(int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",0,%d,%g]", slot, v); act("deskKnob", a); }
static void fxknobB(int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",7,%d,%g]", slot, v); act("deskKnob", a); }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int ok = 1;
static void check(const char *name, int cond, const char *detail) { printf("%s %s%s%s\n", cond ? "ok  " : "FAIL", name, detail ? "  " : "", detail ? detail : ""); if (!cond) ok = 0; }
static double worst_gap = 0;
static void wait(double s) { double t0 = now(), last = t0; while (now() - t0 < s) { ph_pump(); double t = now(); if (t - last > worst_gap) worst_gap = t - last; last = t; usleep(4000); } }
int main(void) {
    unsetenv("PH_OFFLINE");
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    wait(0.5);
    check("the PipeWire stream is up", ph_audio_streaming() == 1, NULL);
    char *er = ph_audio_error(); check("no audio error", er == NULL || er[0] == 0, er); ph_free(er);
    act("deskTrack", "[0]"); act("deskMode", "[\"FX\"]"); act("deskFxType", "[0,\"delay\"]");
    const char *names[6] = { "TAPE", "MULTI", "SLAP", "REVERSE", "PITCH", "GRAN" };
    for (int m = 0; m < 6; m++) {
        char a[32]; snprintf(a, sizeof a, "[0,%d]", m); act("deskFxMode", a);
        fxknob(7, 100);                                         /* MIX 100: the recording shows only the delay */
        printf("MARK %s %.3f\n", names[m], now()); fflush(stdout);
        act("deskAuditionDown", "[0,0,false]"); wait(0.3); act("deskAuditionUp", "[]"); wait(2.7);
    }
    /* encoders slammed while a note rings, modes switched under it, SR-1 on */
    act("deskTape", "[true]");
    act("deskAuditionDown", "[2,1,false]");
    for (int i = 0; i < 40; i++) { for (int s = 2; s <= 7; s++) { fxknob(s, (i * (13 + 7 * s)) % 101); fxknobB(s, (i * (17 + 5 * s)) % 101); } fxknob(7, 100); if (i % 5 == 0) { char a[32]; snprintf(a, sizeof a, "[0,%d]", (i / 5) % 9); act("deskFxMode", a); } wait(0.06); }
    act("deskAuditionUp", "[]"); wait(0.5);
    act("deskTape", "[false]");
    check("the stream is still up after encoder slams, mode switches and SR-1", ph_audio_streaming() == 1, NULL);
    char d[160]; snprintf(d, sizeof d, "worst gap between UI pumps %.0f ms", worst_gap * 1000);
    check("the main loop never stalled for 200 ms", worst_gap < 0.2, d);
    ph_shutdown();
    puts(ok ? "PW: ALL OK" : "PW: FAILED");
    return ok ? 0 : 1;
}
