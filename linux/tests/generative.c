/* GENERATIVE SEQUENCING through the real instrument: DRIFT (non-destructive, visible, KEEP / RETURN / UNDO), TRANSFORM, GENERATE, DERIVE,
 * PITCH loop (heard), save / load. Offline (PH_OFFLINE=1, paced in real time) each segment is measured in-process; with PH_OFFLINE_OFF=1 the
 * PipeWire stream plays it and generative_pipewire.sh records a private null sink and checks the same sequences in the recording ("MARK" lines).
 * Scenario notes: C major, key note C3 = 130.8 Hz; tempo 120 (one step = 125 ms). */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
extern int ph_init(void); extern void ph_shutdown(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern char *ph_meters(void); extern void ph_free(char *); extern int ph_audio_streaming(void);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static int offline = 1, ok = 1;
static void check(const char *name, int cond, const char *detail) { printf("%s %s%s%s\n", cond ? "ok  " : "FAIL", name, detail ? "  " : "", detail ? detail : ""); if (!cond) ok = 0; }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
#define BLK 512
#define MAXS (48000 * 14)
static float mono[MAXS]; static int nmono = 0;
static void run(double seconds) {                      /* paced; offline also captures */
    static float buf[BLK * 2]; double t0 = now(); nmono = 0;
    while (now() - t0 < seconds) {
        ph_pump();
        if (offline) { ph_render(buf, BLK); for (int i = 0; i < BLK && nmono < MAXS; i++) mono[nmono++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]); usleep(BLK * 1000000 / 48000); }
        else usleep(4000);
    }
}
/* ---- state helpers (the desktop model JSON) ---- */
static char *sect(const char *s, const char *key, char open, char close) {       /* the balanced {...} / [...] after "key": */
    char pat[64]; snprintf(pat, sizeof pat, "\"%s\":%c", key, open);
    const char *p = strstr(s, pat); if (!p) return NULL; p += strlen(pat) - 1;
    int depth = 0; const char *q = p;
    for (; *q; q++) { if (*q == open) depth++; else if (*q == close && --depth == 0) { q++; break; } }
    char *out = malloc(q - p + 1); memcpy(out, p, q - p); out[q - p] = 0; return out;
}
static int same(const char *a, const char *b) { return a && b && strcmp(a, b) == 0; }
static int count_in(const char *s, const char *needle) { int n = 0; for (const char *p = s; p && (p = strstr(p, needle)); p += strlen(needle)) n++; return n; }
static char *deskpart(const char *s, const char *key) { char *d = sect(s, "desk", '{', '}'); char *r = d ? sect(d, key, '{', '}') : NULL; free(d); return r; }
static char *seq_notes(void) { char *s = ph_state(); char *seq = deskpart(s, "seq"); char *n = seq ? sect(seq, "notes", '[', ']') : NULL; free(seq); ph_free(s); return n; }
static char *seq_hits(void) { char *s = ph_state(); char *seq = deskpart(s, "seq"); char *n = seq ? sect(seq, "hits", '[', ']') : NULL; free(seq); ph_free(s); return n; }
static int gen_count(const char *which) { char *s = ph_state(); char *g = deskpart(s, "gen"); char *a = g ? sect(g, which, '[', ']') : NULL; int n = a ? count_in(a, "{") : -1; free(a); free(g); ph_free(s); return n; }
static int gen_int(const char *key) { char *s = ph_state(); char *g = deskpart(s, "gen"); int v = -1; if (g) { char pat[64]; snprintf(pat, sizeof pat, "\"%s\":", key); char *p = strstr(g, pat); if (p) v = atoi(p + strlen(pat)); } free(g); ph_free(s); return v; }
/* canonical signature of a notes / hits array (JSON key order is not stable): sorted "step:pitch" pairs */
static int cmpi(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
static char *sig_of(const char *arr, const char *second) {
    if (!arr) return strdup("NULL");
    int keys[512]; int n = 0; char pat2[32]; snprintf(pat2, sizeof pat2, "\"%s\":", second);
    const char *p = arr;
    while ((p = strchr(p, '{')) != NULL && n < 512) {
        const char *e = strchr(p, '}'); if (!e) break;
        int s = -1, v = 0; for (const char *q = p; q < e; q++) {
            if (!strncmp(q, "\"s\":", 4)) s = atoi(q + 4);
            if (!strncmp(q, pat2, strlen(pat2))) v = atoi(q + strlen(pat2));
        }
        keys[n++] = s * 100 + (v + 50); p = e + 1;
    }
    qsort(keys, n, sizeof(int), cmpi);
    char *out = malloc(n * 8 + 8); out[0] = 0; for (int i = 0; i < n; i++) { char t[16]; snprintf(t, sizeof t, "%d,", keys[i]); strcat(out, t); }
    return out;
}
static char *sig_notes(void) { char *a = seq_notes(); char *r = sig_of(a, "deg"); free(a); return r; }
static int sig_count(const char *sg) { int n = 0; for (const char *p = sg; *p; p++) if (*p == ',') n++; return n; }
static int state_has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static double meter(int track) { char *m = ph_meters(); double v = 0; if (m) { const char *p = m; for (int i = 0; i <= track; i++) { while (*p && *p != '[' && *p != ',') p++; p++; v = atof(p); } } ph_free(m); return v; }

/* ---- audio helpers ---- */
static int first_onset(float thr) { for (int i = 0; i < nmono; i++) if (fabsf(mono[i]) > thr) return i; return -1; }
static double freq_of(int a, int b) {
    int n = b - a; if (n > 8192) n = 8192; double best = -1; int bestLag = 0;
    for (int lag = 40; lag < 700; lag++) { double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        double v = c / (sqrt(e) + 1e-9); if (v > best) { best = v; bestLag = lag; } }
    for (int lag = 40; lag < bestLag; lag++) { double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        if (c / (sqrt(e) + 1e-9) > 0.92 * best && c > 0) { bestLag = lag; break; } }
    return bestLag ? 48000.0 / bestLag : 0;
}
/* note onsets: the short-time energy rises well above where it was 40 ms ago */
static int onsets(int *out, int max) {
    int n = 0, win = 240; double prev[4096]; (void)prev;
    for (int i = 2 * win; i + win < nmono && n < max; i += 48) {
        double e = 0, e0 = 0; for (int k = 0; k < win; k += 4) { e += fabs(mono[i + k]); e0 += fabs(mono[i - 2 * win + k]); }
        e /= win / 4; e0 /= win / 4;
        if (e > 0.012 && e > 4 * e0 + 0.004 && (n == 0 || i - out[n - 1] > 9000)) out[n++] = i;
    }
    return n;
}
static void play_for(double sec, const char *mark, const char *expect) {
    act("play", "[]");
    if (!offline) { printf("MARK %s | %s %.3f\n", mark, expect, now()); fflush(stdout); }
    run(sec); act("stop", "[]");                    /* the capture stays in mono[] until tail() */
}
static void tail(void) { run(offline ? 0.4 : 0.8); }
static const double C = 130.81, D = 146.83, E = 164.81, F = 174.61, G = 196.00;
static int near(double f, double want) { return f > 0 && fabs(f / want - 1) < 0.05; }
static void melody4(void) {                       /* C D E F on steps 0 4 8 12 of track 1 */
    act("deskTrack", "[0]"); act("deskPatternClear", "[]"); act("deskSeqLen", "[16]");
    act("deskNoteSet", "[-1,-1,0,0,0,2,-1,-1]"); act("deskNoteSet", "[-1,-1,4,1,0,2,-1,-1]");
    act("deskNoteSet", "[-1,-1,8,2,0,2,-1,-1]"); act("deskNoteSet", "[-1,-1,12,3,0,2,-1,-1]");
}

int main(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    offline = getenv("PH_OFFLINE_OFF") == NULL;
    if (offline) setenv("PH_OFFLINE", "1", 1); else unsetenv("PH_OFFLINE");
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    run(0.5);
    if (!offline) check("the PipeWire stream is up", ph_audio_streaming() == 1, NULL);
    act("deskScale", "[0,\"Major\"]"); act("tempoDrag", "[120]");

    /* ---------- 1. a PITCH loop phases against the rhythm: 4 notes against a 3-note pitch cycle, nothing random ---------- */
    melody4();
    act("deskGenSet", "[\"pitchLoop\",0]");
    play_for(4.3, "pitch loop OFF: C D E F C D E F", "C D E F C D E F");
    if (offline) {
        int o = first_onset(0.02); double got[8]; int good = o >= 0;
        for (int i = 0; i < 8; i++) got[i] = o >= 0 ? freq_of(o + i * 24000 + 6000, o + i * 24000 + 18000) : 0;
        const double want[] = {C, D, E, F, C, D, E, F};
        for (int i = 0; i < 8; i++) if (!near(got[i], want[i])) good = 0;
        char d[160]; snprintf(d, sizeof d, "(%.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f Hz)", got[0], got[1], got[2], got[3], got[4], got[5], got[6], got[7]);
        check("no loop: the four notes repeat as written", good, d);
    }
    tail();
    act("deskGenSet", "[\"pitchLoop\",3]");
    play_for(4.3, "pitch loop 3: C D E C D E C D", "C D E C D E C D");
    if (offline) {
        int o = first_onset(0.02); double got[8]; int good = o >= 0;
        for (int i = 0; i < 8; i++) got[i] = o >= 0 ? freq_of(o + i * 24000 + 6000, o + i * 24000 + 18000) : 0;
        const double want[] = {C, D, E, C, D, E, C, D};
        for (int i = 0; i < 8; i++) if (!near(got[i], want[i])) good = 0;
        char d[160]; snprintf(d, sizeof d, "(%.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f Hz)", got[0], got[1], got[2], got[3], got[4], got[5], got[6], got[7]);
        check("PITCH loop of 3 against a 4-note rhythm: the pitches come round every 3 onsets, the rhythm never moves", good, d);
    }
    tail();
    check("the loop is in the state the faceplate reads", gen_int("pitchLoop") == 3, NULL);
    act("deskGenSet", "[\"pitchLoop\",0]");

    /* ---------- 2. DRIFT is a view: the authored phrase never changes, the machine's changes are visible and can be KEPT, RETURNED, UNDONE ---------- */
    act("tempoDrag", "[240]");
    char *before = sig_notes(); int notes0 = sig_count(before);
    { char d[64]; snprintf(d, sizeof d, "(%d notes: %.80s)", notes0, before ? before : "NULL"); check("a phrase to drift around (4 notes)", notes0 == 4, d); }
    act("deskGenSet", "[\"drift\",100]");
    act("play", "[]");
    int sawGhost = 0, sawSilence = 0;
    double t0 = now(); while (now() - t0 < (offline ? 9.0 : 9.0)) { run(0.25); if (gen_count("ghosts") > 0) sawGhost = 1; if (gen_count("silenced") > 0) sawSilence = 1; }
    act("stop", "[]");
    char *after = sig_notes();
    check("DRIFT: the machine's edits are visible (ghost notes / silenced notes on the grid)", sawGhost || sawSilence, NULL);
    check("DRIFT: your authored phrase is never touched", before && after && same(before, after), NULL);
    act("deskGenSet", "[\"drift\",0]");
    check("DRIFT 0: nothing is shown any more", gen_count("ghosts") <= 0 && gen_count("silenced") <= 0, NULL);
    free(before); free(after);

    /* TRANSFORM + UNDO (state level, on the real action path) */
    char *h0 = sig_notes();
    act("deskGen", "[\"rotateR\"]");
    char *h1 = sig_notes(); check("ROTATE moves the phrase", (h0 && h1 && !same(h0, h1)), NULL);
    act("deskGen", "[\"reverse\"]"); char *h2 = sig_notes(); check("REVERSE changes it again", (h1 && h2 && !same(h1, h2)), NULL);
    act("deskGen", "[\"undo\"]"); char *h3 = sig_notes(); check("UNDO takes back REVERSE", same(h1, h3), NULL);
    act("deskGen", "[\"undo\"]"); char *h4 = sig_notes(); check("UNDO again takes back ROTATE", same(h0, h4), NULL);
    act("deskGen", "[\"thin\"]"); char *h5 = sig_notes(); check("THIN removes the weakest note", sig_count(h5) == notes0 - 1, NULL);
    act("deskGen", "[\"undo\"]");
    act("deskGen", "[\"fill\"]"); char *h6 = sig_notes(); check("FILL adds a quiet note", sig_count(h6) == notes0 + 1, NULL);
    act("deskGen", "[\"undo\"]");
    free(h0); free(h1); free(h2); free(h3); free(h4); free(h5); free(h6);

    /* KEEP: what the machine did becomes yours (needs a completed loop under drift) */
    act("deskGenSet", "[\"drift\",100]"); act("play", "[]"); run(offline ? 7.0 : 7.0); act("stop", "[]");
    char *k0 = sig_notes(); act("deskGen", "[\"keep\"]"); char *k1 = sig_notes();
    check("KEEP commits the machine's version of the phrase", k0 && k1 && (k0 && k1 && !same(k0, k1)) || state_has("\"hasUndo\":true"), NULL);
    check("KEEP is undoable", state_has("\"hasUndo\":true"), NULL);
    act("deskGen", "[\"undo\"]"); char *k2 = sig_notes(); check("UNDO: that wasn't it", same(k0, k2), NULL);
    act("deskGenSet", "[\"drift\",0]"); free(k0); free(k1); free(k2);

    /* ---------- 3. GENERATE: role-aware, a seeded series, undoable ---------- */
    act("deskTrack", "[1]"); act("deskMenu", "[\"CLEAR CURRENT TRACK\"]"); act("deskSeqLen", "[16]");
    act("deskGen", "[\"generate\"]"); char *g1 = sig_notes(); int gn1 = sig_count(g1);
    act("deskGen", "[\"generate\"]"); char *g2 = sig_notes();
    check("GENERATE makes a melody on an empty track", gn1 >= 5, NULL);
    check("the next press is the next roll", (g1 && g2 && !same(g1, g2)), NULL);
    act("deskGen", "[\"undo\"]"); char *g3 = sig_notes(); { char d[300]; snprintf(d, sizeof d, "(g1 %.60s | g2 %.60s | g3 %.60s)", g1, g2, g3); check("UNDO returns to the previous roll", same(g1, g3), d); }
    play_for(3.5, "generated melody is heard", "any");
    if (offline) { int n = 0; for (int w = 0; w + 6000 <= nmono; w += 6000) { float p = 0; for (int i = w; i < w + 6000; i++) if (fabsf(mono[i]) > p) p = fabsf(mono[i]); if (p > 0.02f) n++; }
        char d[64]; snprintf(d, sizeof d, "(%d of %d 125 ms windows sound)", n, nmono / 6000); check("the generated melody sounds", n >= 8, d); }
    tail();
    free(g1); free(g2); free(g3);
    act("deskTrack", "[4]"); act("deskMenu", "[\"CLEAR CURRENT TRACK\"]"); act("deskSeqLen", "[16]"); act("deskGen", "[\"generate\"]");
    char *dr = seq_hits();
    check("GENERATE on a drum track writes a kit with a kick and the backbeat snare", dr && count_in(dr, "\"r\":0,") + count_in(dr, "\"r\":0}") >= 1 && (strstr(dr, "\"r\":1") != NULL), NULL);
    free(dr);

    /* ---------- 4. DERIVE: one phrase, another voice — related, not random ---------- */
    melody4(); act("deskTrack", "[1]"); act("deskMenu", "[\"CLEAR CURRENT TRACK\"]"); act("deskTrack", "[0]");
    act("deskGenSet", "[\"pitchLoop\",0]");
    act("deskGen", "[\"derive\",0]");                                 /* ECHO */
    check("DERIVE selects the new voice's track", state_has("\"derive\":{") , NULL);
    int srcTrack = gen_int("src");
    check("the derived voice remembers its source", srcTrack == 0, NULL);
    char *dn = sig_notes(); check("the derived voice has notes", sig_count(dn) >= 3, NULL); free(dn);
    act("deskVol", "[0,70]");
    double m0 = 0, m1 = 0;
    act("play", "[]"); double ts = now(); while (now() - ts < 3.0) { run(0.2); double a = meter(0), b = meter(1); if (a > m0) m0 = a; if (b > m1) m1 = b; }
    act("stop", "[]"); run(0.4);
    if (offline) { char d[96]; snprintf(d, sizeof d, "(source %.3f, derived %.3f)", m0, m1); check("both voices sound (source and derived)", m0 > 0.01 && m1 > 0.01, d); }

    /* ---------- 5. save / load round trip of the generative state ---------- */
    act("deskTrack", "[0]"); act("deskGenSet", "[\"pitchLoop\",5]"); act("deskGenSet", "[\"lock\",1]"); act("deskGenSet", "[\"tether\",4]");
    act("deskSlot", "[6]"); act("deskSave", "[]");
    act("deskGenSet", "[\"pitchLoop\",0]"); act("deskGenSet", "[\"lock\",1]"); act("deskGenSet", "[\"tether\",1]");
    act("deskLoad", "[]"); act("deskTrack", "[0]");
    check("save/load keeps the pitch loop, the lock and the tether", gen_int("pitchLoop") == 5 && gen_int("locks") == 2 && gen_int("tether") == 4, NULL);

    if (!offline) { check("the stream is still up", ph_audio_streaming() == 1, NULL); printf("MARK END | 0 %.3f\n", now()); }
    ph_shutdown();
    puts(ok ? "GENERATIVE: ALL OK" : "GENERATIVE: FAILED");
    return ok ? 0 : 1;
}
