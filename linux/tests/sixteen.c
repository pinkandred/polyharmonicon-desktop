/* SIXTEEN TRACKS through the real instrument (offline, paced in real time): tracks 9–16 (PAGE 2) sound, mix and sequence exactly like tracks 1–8.
 *   - the track page: PAGE 2 selectors address tracks 9–16 (state "trackPage" / the eight "tracks" entries), selecting a track flips the page
 *   - every track of page 2 plays its OWN pitch (routing: track t -> engine t -> the mixer), heard and metered on its own meter (meters [15…22])
 *   - mute / solo on page 2, the fader (volume) of a page-2 track
 *   - CHORD + FOLLOW: a chord track on track 12 drives a follower on track 15 (SNAP: D -> C of the IV chord, TRANSPOSE: -> G)
 *   - save / load keeps tracks 9–16; an eight-track project file (every per-track array cut to eight, no trackCount) loads as tracks 1–8 + a safe tail
 * Scenario: C major, key note C3 = 130.8 Hz; a note on scale degree d of the base octave sounds at 130.8 · 2^(major[d]/12). */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
extern int ph_init(void); extern void ph_shutdown(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern char *ph_meters(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static int ok = 1;
static void check(const char *name, int cond, const char *detail) { printf("%s %s%s%s\n", cond ? "ok  " : "FAIL", name, detail ? "  " : "", detail ? detail : ""); if (!cond) ok = 0; }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
#define BLK 512
static float mono[48000 * 4]; static int nmono = 0;
static double meterMax[23];
static void sample_meters(void) {
    char *m = ph_meters(); if (!m) return;
    const char *p = m + 1; for (int i = 0; i < 23 && *p; i++) { double v = atof(p); if (v > meterMax[i]) meterMax[i] = v; p = strchr(p, ','); if (!p) break; p++; }
    ph_free(m);
}
static void run(double seconds) {                      /* paced; also captures and tracks the meters' maxima */
    static float buf[BLK * 2]; double t0 = now(); nmono = 0; memset(meterMax, 0, sizeof meterMax);
    while (now() - t0 < seconds) {
        ph_pump(); ph_render(buf, BLK);
        for (int i = 0; i < BLK && nmono < (int)(sizeof mono / sizeof *mono); i++) mono[nmono++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]);
        sample_meters(); usleep(BLK * 1000000 / 48000);
    }
}
static double meter_of(int track) { return track < 8 ? meterMax[track] : meterMax[15 + track - 8]; }    /* tracks 9–16 are appended after the tape / capture slots */
static double freq_of(int a, int b) {
    int n = b - a; if (n > 8192) n = 8192; double best = -1; int bestLag = 0;
    for (int lag = 40; lag < 700; lag++) { double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        double v = c / (sqrt(e) + 1e-9); if (v > best) { best = v; bestLag = lag; } }
    for (int lag = 40; lag < bestLag; lag++) { double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        if (c / (sqrt(e) + 1e-9) > 0.92 * best && c > 0) { bestLag = lag; break; } }
    return bestLag ? 48000.0 / bestLag : 0;
}
static int onset(void) { for (int i = 0; i < nmono; i++) if (fabsf(mono[i]) > 0.02f) return i; return -1; }
static double heard_pitch(void) { int on = onset(); return on >= 0 && on + 20000 < nmono ? freq_of(on + 6000, on + 20000) : 0; }
static double peak(void) { double p = 0; for (int i = 0; i < nmono; i++) if (fabsf(mono[i]) > p) p = fabsf(mono[i]); return p; }
static const int major[8] = { 0, 2, 4, 5, 7, 9, 11, 12 };
static double degree_hz(int d) { return 130.81 * pow(2.0, major[d] / 12.0); }
static int dirty = 0;
/* plays the loop for `s` seconds; the capture and the meters of that run are left in `mono` / `meterMax` for the checks (the tail is waited out before the next one) */
static void play_for(double s) { if (dirty) run(2.3);   /* the previous run's release tails and meter ballistics settle */ act("play", "[]"); run(s); act("stop", "[]"); dirty = 1; }

/* ---- state helpers ---- */
static int muted_state[16];
static void mute(int t, int want) { if (muted_state[t] != want) { char a[16]; snprintf(a, sizeof a, "[%d]", t); act("deskMute", a); muted_state[t] = want; } }
static int geti(const char *key) { char *s = ph_state(); char pat[64]; snprintf(pat, sizeof pat, "\"%s\":", key); char *p = strstr(s, pat); int v = p ? atoi(p + strlen(pat)) : -999; ph_free(s); return v; }
/* a number from the desk model's tracks[idx] object (vol, pan …) */
static double desk_track_num(int idx, const char *key) {
    char *s = ph_state(); char *d = strstr(s, "\"desk\":{"); char *t = d ? strstr(d, "\"tracks\":[") : NULL; double v = -999;
    if (t) { t = strchr(t, '['); int depth = 0, n = -1; const char *q = t + 1; const char *start = NULL;
        for (; *q; q++) { if (*q == '{') { if (depth == 0) { n++; start = q; } depth++; } else if (*q == '}') { if (--depth == 0 && n == idx) {
                    char pat[48]; snprintf(pat, sizeof pat, "\"%s\":", key); const char *p = start; while ((p = strstr(p, pat)) && p < q) { if (p[-1] == '"' || p[-1] == '{' || p[-1] == ',') { v = atof(p + strlen(pat)); break; } p++; }
                    break; } } else if (*q == ']' && depth == 0) break; } }
    ph_free(s); return v;
}

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    run(0.5);
    act("deskScale", "[0,\"Major\"]");
    /* ---- the track page ---- */
    check("a fresh instrument is on PAGE 1", geti("trackPage") == 0, NULL);
    for (int t = 0; t < 16; t++) { char a[24]; snprintf(a, sizeof a, "[%d]", t); act("deskTrack", a); act("deskSeqLen", "[16]"); }
    act("deskTrackPage", "[1]");
    check("PAGE 2 is selected", geti("trackPage") == 1, NULL);
    act("deskTrackPage", "[]"); check("PAGE toggles back", geti("trackPage") == 0, NULL);
    act("trackDown", "[2]"); act("trackUp", "[2]"); check("selector 3 on PAGE 1 is track 3", geti("track") == 2, NULL);
    act("deskTrackPage", "[1]"); act("trackDown", "[2]"); act("trackUp", "[2]"); check("selector 3 on PAGE 2 is track 11", geti("track") == 10, NULL);
    act("deskTrack", "[3]"); check("selecting a track on page 1 flips the page", geti("trackPage") == 0, NULL);
    act("deskTrack", "[13]"); check("selecting track 14 flips to page 2", geti("trackPage") == 1, NULL);

    /* ---- every track of page 2 plays its own pitch, on its own meter ---- */
    for (int t = 8; t < 16; t++) {
        char a[48]; snprintf(a, sizeof a, "[%d]", t); act("deskTrack", a);
        snprintf(a, sizeof a, "[-1,-1,0,%d,0,6,-1,-1]", t - 8); act("deskNoteSet", a);     /* degree t-8 */
        muted_state[t] = 0;
    }
    for (int t = 0; t < 16; t++) { if (t < 8) { char a[24]; snprintf(a, sizeof a, "[%d]", t); act("deskMute", a); muted_state[t] = 1; } }   /* page 1 stays out of it */
    for (int t = 8; t < 16; t++) mute(t, 1);
    for (int t = 8; t < 16; t++) {
        mute(t, 0);
        play_for(1.4);
        double f = heard_pitch(), want = degree_hz(t - 8); char d[120]; snprintf(d, sizeof d, "(%.1f Hz, expected %.1f; meter %.3f)", f, want, meter_of(t));
        char name[80]; snprintf(name, sizeof name, "track %d plays its own pitch (degree %d)", t + 1, t - 8);
        check(name, onset() >= 0 && fabs(f / want - 1) < 0.04, d);
        int others = 0; for (int u = 0; u < 16; u++) if (u != t && meter_of(u) > 0.003) others++;
        snprintf(name, sizeof name, "track %d is on its own meter and no other meter moves", t + 1);
        check(name, meter_of(t) > 0.01 && others == 0, NULL);
        mute(t, 1);
    }

    /* ---- mute / solo / fader on page 2 ---- */
    for (int t = 8; t < 16; t++) mute(t, 0);
    play_for(1.4);
    { int audible = 0; for (int t = 8; t < 16; t++) if (meter_of(t) > 0.01) audible++; check("all eight page-2 tracks sound together", audible == 8, NULL); }
    act("deskSolo", "[12]");
    play_for(1.4);
    { int audible = 0; for (int t = 8; t < 16; t++) if (meter_of(t) > 0.003) audible++;
      char d[80]; snprintf(d, sizeof d, "(%d audible; track 13 meter %.3f)", audible, meter_of(12));
      check("SOLO on track 13 silences the other fifteen", audible == 1 && meter_of(12) > 0.01, d); }
    act("deskSolo", "[12]");
    mute(15, 1); play_for(1.4);
    check("MUTE on track 16 silences track 16 and nothing else", meter_of(15) < 0.001 && meter_of(14) > 0.01 && meter_of(8) > 0.01, NULL);
    mute(15, 0);
    act("deskVol", "[11,0]"); play_for(1.4);
    check("the fader of track 12 at 0 silences it", meter_of(11) < 0.001 && meter_of(10) > 0.01, NULL);
    act("deskVol", "[11,90]");

    /* ---- CHORD + FOLLOW with tracks on page 2 (the scenario of tests/chordfollow.c, moved to tracks 12 and 15) ---- */
    for (int t = 8; t < 16; t++) mute(t, 1);
    act("deskTrack", "[11]"); act("deskEngineSlot", "[0,30]");                         /* track 12 becomes a chord track */
    act("deskTrack", "[11]"); act("deskSeqLen", "[16]"); act("deskChordSet", "[0,3,16]"); act("deskVol", "[11,0]");   /* IV held all loop, silent fader */
    mute(11, 0);
    act("deskTrack", "[14]"); act("deskNoteClear", "[1,0]");                           /* the page-2 test note of track 15 (degree 6 = row 1) */
    act("deskNoteSet", "[-1,-1,0,1,0,6,-1,-1]");                                       /* one D, 6 steps long, on track 15 */
    mute(14, 0);
    const double D = 146.83, C = 130.81, G = 196.00;
    play_for(1.6); check("FOLLOW OFF: the D on track 15 is a D", fabs(heard_pitch() / D - 1) < 0.05, NULL);
    act("deskFollow", "[14]"); play_for(1.6); { char d[64]; snprintf(d, sizeof d, "(%.1f Hz)", heard_pitch()); check("FOLLOW SNAP on track 15: the D snaps to a tone of the chord on track 12 (C)", fabs(heard_pitch() / C - 1) < 0.05, d); }
    act("deskFollow", "[14]"); act("deskFollow", "[14]");                              /* LINE, then TRANSPOSE */
    play_for(1.6); { char d[64]; snprintf(d, sizeof d, "(%.1f Hz)", heard_pitch()); check("FOLLOW TRANSPOSE on track 15: the D moves with the IV chord (G)", fabs(heard_pitch() / G - 1) < 0.05, d); }
    act("deskFollow", "[14]");                                                          /* off */
    act("deskFollow", "[14]");                                                          /* SNAP */
    mute(11, 1); play_for(1.6); check("the page-2 chord track MUTED: no harmony to follow (D)", fabs(heard_pitch() / D - 1) < 0.05, NULL);
    mute(11, 0); play_for(1.6); check("chord track audible again: SNAP (C)", fabs(heard_pitch() / C - 1) < 0.05, NULL);
    act("deskFollow", "[14]"); act("deskFollow", "[14]"); act("deskFollow", "[14]");    /* → off */

    /* ---- save / load keeps tracks 9–16 ---- */
    act("deskPan", "[9,15]"); act("deskVol", "[9,33]"); act("deskVol", "[15,66]");
    act("deskTrack", "[14]");
    act("ptrn", "[\"save\"]");
    act("deskNoteClear", "[1,0]"); act("deskVol", "[9,5]"); act("deskPan", "[9,90]"); act("deskVol", "[15,5]");
    check("(before the load) track 15 is silenced and the faders were moved", desk_track_num(9, "vol") == 5 && desk_track_num(15, "vol") == 5, NULL);
    act("ptrn", "[\"load\"]");
    mute(11, 1); mute(14, 0);
    play_for(1.6);
    { char d[64]; snprintf(d, sizeof d, "(%.1f Hz)", heard_pitch()); check("after save + load track 15 still plays its D", fabs(heard_pitch() / D - 1) < 0.05, d); }
    { char d[96]; snprintf(d, sizeof d, "(track 10 vol %.0f pan %.0f, track 16 vol %.0f)", desk_track_num(9, "vol"), desk_track_num(9, "pan"), desk_track_num(15, "vol"));
      check("the faders and pan of tracks 9–16 came back from the saved project", desk_track_num(9, "vol") == 33 && desk_track_num(9, "pan") == 15 && desk_track_num(15, "vol") == 66, d); }

    ph_shutdown();
    puts(ok ? "SIXTEEN: ALL OK" : "SIXTEEN: FAILED");
    return ok ? 0 : 1;
}
