/* CHORD + FOLLOW, heard through the real instrument. The same scenario runs two ways:
 *   offline (PH_OFFLINE=1, paced in real time): each segment's pitch is measured in-process;
 *   real audio (no PH_OFFLINE): the PipeWire stream plays it, chordfollow_pipewire.sh records a private null sink, and this prints
 *   "MARK name hz t" lines the script uses to find each segment in the recording.
 * Scenario (C major, key note C3 = 130.8 Hz): a chord track holds IV (F A C) for the whole loop, its fader at 0 so only the MELODIC
 * track is heard; the melodic track plays one D (146.8 Hz, between the chord's C and F). What the D becomes is FOLLOW:
 *   OFF -> D 146.8 | SNAP -> C 130.8 (nearest chord tone, deterministic) | LINE -> C (strong step) | TRANSPOSE -> G 196.0 (D moved with the IV chord)
 *   chord track MUTED -> no harmony, D | transport STOPPED -> no ghost chord, D | chord track CLEARED -> D */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
extern int ph_init(void); extern void ph_shutdown(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern void ph_free(char *); extern int ph_audio_streaming(void);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static int offline = 1, ok = 1;
static void check(const char *name, int cond, const char *detail) { printf("%s %s%s%s\n", cond ? "ok  " : "FAIL", name, detail ? "  " : "", detail ? detail : ""); if (!cond) ok = 0; }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
#define BLK 512
static float mono[48000 * 4]; static int nmono = 0;
static void run(double seconds) {                      /* paced; offline also captures */
    static float buf[BLK * 2]; double t0 = now(); nmono = 0;
    while (now() - t0 < seconds) {
        ph_pump();
        if (offline) { ph_render(buf, BLK); for (int i = 0; i < BLK && nmono < (int)(sizeof mono / sizeof *mono); i++) mono[nmono++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]); usleep(BLK * 1000000 / 48000); }
        else usleep(4000);
    }
}
static double freq_of(int a, int b) {
    int n = b - a; if (n > 8192) n = 8192; double best = -1; int bestLag = 0;
    for (int lag = 40; lag < 700; lag++) { double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        double v = c / (sqrt(e) + 1e-9); if (v > best) { best = v; bestLag = lag; } }
    for (int lag = 40; lag < bestLag; lag++) { double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        if (c / (sqrt(e) + 1e-9) > 0.92 * best && c > 0) { bestLag = lag; break; } }
    return bestLag ? 48000.0 / bestLag : 0;
}
/* play the pattern for ~1.6 s, measure (offline) or mark (real audio) */
static void segment(const char *name, double expect) {
    act("play", "[]");
    if (!offline) { printf("MARK %s %.1f %.3f\n", name, expect, now()); fflush(stdout); }
    run(1.6); act("stop", "[]");
    if (offline) {
        int on = -1; for (int i = 0; i < nmono; i++) if (fabsf(mono[i]) > 0.02f) { on = i; break; }
        double f = on >= 0 ? freq_of(on + 6000, on + 20000) : 0; char d[96]; snprintf(d, sizeof d, "(%.1f Hz, expected %.1f)", f, expect);
        check(name, on >= 0 && fabs(f / expect - 1) < 0.05, d);
    }
    run(0.8);
}
int main(void) {
    offline = getenv("PH_OFFLINE_OFF") == NULL;
    if (offline) setenv("PH_OFFLINE", "1", 1); else unsetenv("PH_OFFLINE");
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    run(0.5);
    if (!offline) check("the PipeWire stream is up", ph_audio_streaming() == 1, NULL);
    act("deskScale", "[0,\"Major\"]");
    /* chord track 4 (index 3): IV held all loop, silent fader */
    act("deskTrack", "[3]"); act("deskSeqLen", "[16]"); act("deskChordSet", "[0,3,16]"); act("deskVol", "[3,0]");
    /* melodic track 1: one D, 6 steps long */
    act("deskTrack", "[0]"); act("deskSeqLen", "[16]"); act("deskNoteSet", "[-1,-1,0,1,0,6,-1,-1]");
    const double D = 146.83, C = 130.81, G = 196.00;
    segment("FOLLOW OFF: the D is a D", D);
    act("deskFollow", "[0]"); segment("FOLLOW SNAP: the D snaps to the nearest chord tone (C of the F chord)", C);
    act("deskFollow", "[0]"); segment("FOLLOW LINE: a strong step is a chord tone too (C)", C);
    act("deskFollow", "[0]"); segment("FOLLOW TRANSPOSE: the D moves with the IV chord (G)", G);
    act("deskFollow", "[0]");                                                         /* back to OFF */
    act("deskFollow", "[0]");                                                         /* SNAP again */
    act("deskMute", "[3]"); segment("chord track MUTED: no harmony to follow (D)", D); act("deskMute", "[3]");
    segment("chord track audible again (SNAP: C)", C);
    act("deskTrack", "[3]"); act("deskChordClear", "[0]"); act("deskTrack", "[0]");
    segment("chord CLEARED: no ghost chord (D)", D);
    act("deskTrack", "[3]"); act("deskChordSet", "[0,3,16]"); act("deskTrack", "[0]");
    segment("chord back (SNAP: C)", C);
    if (offline) {
        /* a pad auditioned after STOP hears no ghost chord from the stopped sequence */
        act("deskAuditionDown", "[1,0,false]"); run(0.7);
        int on = -1; for (int i = 0; i < nmono; i++) if (fabsf(mono[i]) > 0.02f) { on = i; break; }
        double f = on >= 0 ? freq_of(on + 6000, on + 20000) : 0; char d[96]; snprintf(d, sizeof d, "(%.1f Hz)", f);
        check("after STOP an audition pad plays the D (the sequenced chord is gone)", on >= 0 && fabs(f / D - 1) < 0.05, d);
        act("deskAuditionUp", "[]"); run(0.5);
    }
    if (!offline) { check("the stream is still up", ph_audio_streaming() == 1, NULL); printf("MARK END 0 %.3f\n", now()); }
    ph_shutdown();
    puts(ok ? "CHORDFOLLOW: ALL OK" : "CHORDFOLLOW: FAILED");
    return ok ? 0 : 1;
}
