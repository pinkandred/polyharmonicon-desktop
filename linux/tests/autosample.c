/* AUTO SAMPLE through the real instrument, headless (PH_OFFLINE=1): track 2 (SUB) is sampled by track 1 (SMPL) over notes 48/60/72 × 2 velocity layers.
 * The session runs on the render clock, so it is deterministic. Checks: the zones it builds (roots, key ranges, velocity layers), that each zone sounds at
 * its own pitch, that the dynamics between layers survive, that CANCEL leaves the project untouched, KEEP saves a partial set, and UNDO restores. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 256
#define MAXS (48000 * 6)
static float L[MAXS]; static int n = 0, bad = 0;
static void run(double seconds) {
    static float buf[BLK * 2]; int blocks = (int)(seconds * 48000 / BLK); n = 0;
    for (int b = 0; b < blocks; b++) { ph_pump(); ph_render(buf, BLK);
        for (int i = 0; i < BLK; i++) { if (!isfinite(buf[2 * i])) bad++; if (n < MAXS) L[n++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]); } }
}
static double rms(int a, int b) { double s = 0; for (int i = a; i < b && i < n; i++) s += (double)L[i] * L[i]; return b > a ? sqrt(s / (b - a)) : 0; }
static double f0(void) {
    int a = n / 4, m = n / 2; double best = -1; int bl = 0;
    for (int l = 40; l < 1300; l++) { double s = 0, e1 = 0, e2 = 0; for (int i = a; i < a + m - l; i++) { s += L[i] * L[i + l]; e1 += L[i] * L[i]; e2 += L[i + l] * L[i + l]; }
        double v = s / sqrt(e1 * e2 + 1e-12); if (v > best) { best = v; bl = l; } }
    for (int l = 40; l < bl; l++) { double s = 0, e1 = 0, e2 = 0; for (int i = a; i < a + m - l; i++) { s += L[i] * L[i + l]; e1 += L[i] * L[i]; e2 += L[i + l] * L[i + l]; }
        double v = s / sqrt(e1 * e2 + 1e-12); if (v > 0.97 * best) { bl = l; break; } }
    double c[3]; for (int d = -1; d <= 1; d++) { int l = bl + d; double s = 0, e1 = 0, e2 = 0; for (int i = a; i < a + m - l; i++) { s += L[i] * L[i + l]; e1 += L[i] * L[i]; e2 += L[i + l] * L[i + l]; } c[d + 1] = s / sqrt(e1 * e2 + 1e-12); }
    double den = c[0] - 2 * c[1] + c[2], sh = fabs(den) > 1e-12 ? 0.5 * (c[0] - c[2]) / den : 0;   /* parabolic peak */
    return 48000.0 / (bl + sh);
}
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static char *state(void) { return ph_state(); }
static int has(const char *needle) { char *s = state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static double num(const char *key) { char *s = state(); char *q = s ? strstr(s, key) : NULL; double v = q ? atof(q + strlen(key)) : -1; ph_free(s); return v; }
static double zoneCount(void) { char *s = state(); double c = 0; char *q = s ? strstr(s, "\"zones\":[") : NULL; if (q) { q += 9; if (*q != ']') { int d = 0; for (; *q; q++) { if (*q == '{') { if (d == 0) c++; d++; } else if (*q == '}') d--; else if (*q == ']' && d == 0) break; } } } ph_free(s); return c; }
static void smp(const char *a) { act("smp", a); run(0.02); }
static void note(int nt, double vel, double secs) { char a[80]; snprintf(a, sizeof a, "[\"audition\",%d,%g]", nt, vel); smp(a); run(secs); }
static void until_idle(double max_s) { for (double t = 0; t < max_s; t += 0.25) { run(0.25); if (has("\"running\":false")) return; } }
int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    act("deskTrack", "[1]"); act("deskEngineSlot", "[1,0]"); act("deskTrack", "[0]"); act("deskEngineSlot", "[1,40]"); act("deskMode", "[\"SOUND\"]"); run(0.3);
    check("track 1 is SMPL", has("\"engine\":2"), NULL, 0);
    /* the SUB source plays a clean, held tone: raise its sustain via a long note length; defaults are fine for a pitch check */
    smp("[\"autoSet\",\"trigger\",1]"); smp("[\"autoSet\",\"low\",48]"); smp("[\"autoSet\",\"high\",72]"); smp("[\"autoSet\",\"step\",12]");
    smp("[\"autoSet\",\"length\",0.6]"); smp("[\"autoSet\",\"tail\",0.4]"); smp("[\"autoSet\",\"layers\",2]");
    check("the plan is 3 notes x 2 layers", has("\"notes\":[48,60,72]"), NULL, 0);
    /* a source equal to the target is refused with a message, not run */
    smp("[\"autoSet\",\"trigger\",0]"); smp("[\"autoStart\"]");
    check("source = target track is refused", has("SOURCE = TARGET TRACK") && has("\"running\":false"), NULL, 0);
    smp("[\"autoSet\",\"trigger\",1]");
    /* cancel mid-session: nothing saved, the track is as it was */
    double zones0 = zoneCount(), lib0 = num("\"libCount\":");
    smp("[\"autoStart\"]"); run(1.4);
    check("the session is running", has("\"running\":true"), NULL, 0);
    smp("[\"autoCancel\"]"); run(0.3);
    check("cancel stops the session", has("\"running\":false"), NULL, 0);
    check("cancel saved nothing: library unchanged", num("\"libCount\":") == lib0, " (%.0f)", num("\"libCount\":"));
    check("cancel left the zones untouched", zoneCount() == zones0, " (%.0f)", zoneCount());
    run(1.0);
    /* keep a partial session */
    smp("[\"autoStart\"]"); run(3.6);
    smp("[\"autoKeep\"]"); run(0.3);
    double zk = zoneCount();
    check("KEEP saves the takes finished so far as zones", zk >= 2 && zk <= 4, " (%.0f zones)", zk);
    check("... and the library grew by that many", num("\"libCount\":") == lib0 + zk, " (%.0f)", num("\"libCount\":"));
    smp("[\"autoUndo\"]"); run(0.2);
    check("UNDO restores the previous zones", zoneCount() == zones0, " (%.0f)", zoneCount());
    check("... the samples stay in the library (nothing deleted)", num("\"libCount\":") == lib0 + zk, NULL, 0);
    /* the full session */
    smp("[\"autoStart\"]"); until_idle(14);
    check("the full session finishes", has("\"running\":false") && has("ZONES"), NULL, 0);
    check("6 zones: 3 notes x 2 velocity layers", zoneCount() == 6, " (%.0f)", zoneCount());
    check("roots are the notes that were played", has("\"root\":48") && has("\"root\":60") && has("\"root\":72"), NULL, 0);
    check("velocity layers tile 1…127", has("\"lowVel\":1") && has("\"highVel\":63") && has("\"lowVel\":64") && has("\"highVel\":127"), NULL, 0);
    check("key ranges tile the keyboard", has("\"lowKey\":0") && has("\"highKey\":127"), NULL, 0);
    for (int k = 0; k < 3; k++) {
        int nt = 48 + 12 * k; double want = 440 * pow(2, (nt - 69) / 12.0);
        note(nt, 0.9, 0.8); double f = f0(); char nm[80]; snprintf(nm, sizeof nm, "the zone for note %d plays that pitch (%.1f Hz)", nt, want);
        check(nm, fabs(1200 * log2(f / want)) < 30, " (%.1f Hz)", f); run(2.0);
    }
    note(60, 0.9, 0.8); double loud = rms(6000, n); run(2.0); note(60, 0.2, 0.8); double soft = rms(6000, n); run(2.0);
    check("the layers keep their relative dynamics (loud layer louder)", loud > soft * 1.15, " (%.1f dB)", 20 * log10(loud / (soft + 1e-9)));
    act("deskSlot", "[3]"); act("deskSave", "[]");
    if (getenv("AUTO_LISTEN_DIR")) {                 /* the listening test: the SAME melody from the source synth (track 2) and from the auto-sampled instrument (track 1) */
        static float SL[48000 * 9], SR[48000 * 9]; int mel[8] = { 48, 52, 55, 60, 64, 67, 72, 76 };
        for (int pass = 0; pass < 2; pass++) {
            for (int k = 0; k < 8; k++) { char a[96]; if (pass == 0) snprintf(a, sizeof a, "[\"play\",1,%d,0.85,0.35,%g]", mel[k], k * 0.5); else snprintf(a, sizeof a, "[\"play\",0,%d,0.85,0.35,%g]", mel[k], k * 0.5); act("smp", a); }
            /* mute the track that is not the one under test */
            static float buf[BLK * 2]; int tot = 0;
            for (int b = 0; b < (int)(5.5 * 48000 / BLK); b++) { ph_pump(); ph_render(buf, BLK); for (int i = 0; i < BLK && tot < 48000 * 9; i++) { SL[tot] = buf[2 * i]; SR[tot] = buf[2 * i + 1]; tot++; } }
            char path[600]; snprintf(path, sizeof path, "%s/%s.raw", getenv("AUTO_LISTEN_DIR"), pass == 0 ? "source_synth" : "auto_sampled");
            FILE *f = fopen(path, "wb"); for (int i = 0; i < tot; i++) { fwrite(&SL[i], 4, 1, f); fwrite(&SR[i], 4, 1, f); } fclose(f);
            run(1.0);
        }
    }
    check("nothing went non-finite", bad == 0, " (%.0f)", (double)bad);
    puts(ok ? "AUTOSAMPLE: ALL OK" : "AUTOSAMPLE: FAILED");
    return ok ? 0 : 1;
}
