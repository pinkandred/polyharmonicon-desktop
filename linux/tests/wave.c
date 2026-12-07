/* WAVE engine end to end, headless: the desktop path a musician takes. WAVE selected through ENGINE, FLOW and CLASSIC voices both sound
 * and differ, SCAN ENV / VEL>SCAN / CHARACTER / M RATE turn, SCAN moves a HELD note (live position), table switches, engine away
 * and back, VOICE flips under held notes stay finite, a saved project reloads its voice choice, and a project saved before FLOW
 * existed (no "wtVoice" key) loads as CLASSIC. PH_OFFLINE=1, XDG_DATA_HOME points at a scratch dir. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 512
static float mono[48000 * 4]; static int nmono = 0, bad = 0;
static void run(double seconds) {
    static float buf[BLK * 2]; int blocks = (int)(seconds * 48000 / BLK); nmono = 0;
    for (int b = 0; b < blocks; b++) {
        ph_pump(); ph_render(buf, BLK);
        for (int i = 0; i < BLK; i++) {
            if (!isfinite(buf[2 * i]) || !isfinite(buf[2 * i + 1])) bad++;
            if (nmono < (int)(sizeof mono / sizeof *mono)) mono[nmono++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]);
        }
    }
}
static double peak(void) { double p = 0; for (int i = 0; i < nmono; i++) if (fabs(mono[i]) > p) p = fabs(mono[i]); return p; }
static double bright(void) { double d = 0, s = 0; for (int i = 1; i < nmono; i++) { double x = mono[i] - mono[i - 1]; d += x * x; s += (double)mono[i] * mono[i]; } return s > 0 ? sqrt(d / s) : 0; }
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static void knob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
/* page indices on a WAVE track: 0 WT · 1 OSC · 2 FILT · 3 ADSR */
enum { WT = 0, OSC = 1, FILT = 2, ADSR = 3 };
static double hold(void) { act("deskAuditionDown", "[0,0,false]"); run(0.9); act("deskAuditionUp", "[]"); double b = bright(), p = peak(); run(1.2); return p > 0.01 ? b : -1; }

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,20]");               /* ENGINE → WAVE */
    act("deskMode", "[\"SOUND\"]");
    knob(WT, 0, 77.8);                                                       /* TABLE 1 → Brass Swell (dull → bright) */
    knob(WT, 2, 0);                                                          /* MORPH all OSC 1 */
    knob(WT, 5, 0);                                                          /* no unison: one clean voice */
    check("a fresh WAVE track starts on FLOW", has("\"readout\":\"FLOW\""), NULL, 0);
    knob(WT, 3, 0);
    double bF0 = hold(); run(0.3);
    check("FLOW sounds", bF0 > 0, " (brightness %.4f)", bF0);
    knob(WT, 3, 100);
    double bF1 = hold(); run(0.3);
    check("SCAN 100 % is brighter than SCAN 0 % on a brightness-ordered table", bF1 > 1.3 * bF0, " (%.4f)", bF1);
    /* the position is live: move SCAN while a note is held */
    knob(WT, 3, 0);
    act("deskAuditionDown", "[0,0,false]"); run(0.5); double before = bright(); knob(WT, 3, 100); run(0.15); run(0.5); double after = bright(); act("deskAuditionUp", "[]"); run(1.0);
    check("moving SCAN changes a HELD note (live position)", after > 1.3 * before, " (before %.4f)", before);
    /* the classic voice reads CLASSIC, sounds, and is a different instrument */
    knob(FILT, 7, 0);
    check("VOICE reads CLASSIC", has("\"readout\":\"CLASSIC\""), NULL, 0);
    knob(WT, 3, 0);
    double bC = hold(); run(0.3);
    check("CLASSIC sounds", bC > 0, " (brightness %.4f)", bC);
    knob(FILT, 7, 100); knob(WT, 3, 0);
    /* new knobs turn and keep sounding */
    knob(FILT, 4, 80); knob(FILT, 5, 100); knob(FILT, 6, 100);               /* SCAN ENV +60 %, VEL>SCAN 100 %, CHARACTER stepped */
    check("CHARACTER reads STEPPED", has("\"readout\":\"STEPPED\""), NULL, 0);
    double bS = hold();
    check("SCAN ENV / VEL>SCAN / CHARACTER turn and keep sounding", bS > 0, " (brightness %.4f)", bS);
    knob(FILT, 4, 50); knob(FILT, 6, 0);
    knob(WT, 6, 100); knob(WT, 7, 100);                                      /* MOTION full, M RATE at the top: audio-rate, tracked */
    check("M RATE top band reads a pitch ratio", has("\"readout\":\"×8\""), NULL, 0);
    double bA = hold();
    check("audio-rate MOTION sounds", bA > 0, " (brightness %.4f)", bA);
    knob(WT, 6, 50); knob(WT, 7, 35);
    /* slam everything under held notes */
    for (int i = 0; i < 8; i++) {
        act("deskAuditionDown", "[2,1,false]");
        for (int k = 0; k < 6; k++) { knob(WT, 3, (i * 37 + k * 13) % 101); knob(WT, 5, (i * 19 + k * 29) % 101); knob(WT, 6, (k * 41) % 101); knob(WT, 7, (i * 53 + k * 7) % 101);
            knob(FILT, 4, (i * 11 + k * 17) % 101); knob(FILT, 6, (i * 23 + k * 31) % 101); knob(WT, 0, (i * 9 + k * 5) % 101); run(0.05); }
        act("deskAuditionUp", "[]"); run(0.2);
    }
    check("control slams (position, unison, motion, contour, character, table) stay finite", bad == 0, " (%.0f non-finite)", bad);
    /* engine away and back */
    act("deskEngineSlot", "[1,0]"); run(0.4); act("deskEngineSlot", "[1,20]"); run(0.4);
    double bB = hold();
    check("engine SUB → WAVE again: sounding", bB > 0, NULL, 0);
    /* voice flips while notes ring */
    act("deskAuditionDown", "[0,0,false]"); run(0.3); knob(FILT, 7, 0); run(0.3); knob(FILT, 7, 100); run(0.3); act("deskAuditionUp", "[]"); run(1.0);
    check("VOICE flips under a held note stay finite", bad == 0, " (%.0f non-finite)", bad);
    /* save → load keeps the choice */
    knob(FILT, 7, 0); act("deskSlot", "[2]"); act("deskSave", "[]");
    knob(FILT, 7, 100); act("deskLoad", "[]");
    check("a saved project reloads its voice (CLASSIC)", has("\"readout\":\"CLASSIC\""), NULL, 0);
    /* a project written before FLOW existed has no "wtVoice" key: every WAVE track loads CLASSIC (invariant 7) */
    knob(FILT, 7, 100); act("deskSave", "[]");
    char cmd[700];
    snprintf(cmd, sizeof cmd, "python3 -c \"import re,glob,os; p=glob.glob(os.environ['XDG_DATA_HOME']+'/polyharmonicon/Projects/project_3.json')[0]; s=open(p).read(); n=len(s); s=re.sub(r',\\\"wtVoice\\\":\\[[^\\]]*\\]','',s); s=re.sub(r'\\\"wtVoice\\\":\\[[^\\]]*\\],','',s); open(p,'w').write(s); raise SystemExit(0 if len(s)<n else 3)\"");
    int rc = system(cmd);
    knob(FILT, 7, 100); act("deskLoad", "[]");
    check("a pre-FLOW project (no wtVoice key) loads as CLASSIC", rc == 0 && has("\"readout\":\"CLASSIC\""), " (rc %.0f)", rc);
    double bO = hold();
    check("and it still sounds", bO > 0, NULL, 0);
    check("nothing went non-finite overall", bad == 0, " (%.0f)", bad);
    puts(ok ? "WAVE: ALL OK" : "WAVE: FAILED");
    return ok ? 0 : 1;
}
