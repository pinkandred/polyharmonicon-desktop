/* FM engine end to end, headless: the desktop path a musician takes. FM engine selected through ENGINE, both voices sound and
 * differ, VOICE / STRIKE / TOUCH turn, switching engine away and back and PRISM ⇄ CLASSIC mid-session stay sane (finite, sounding),
 * a saved project reloads with its voice choice, and a project saved before PRISM existed (no "voice" key) loads as CLASSIC.
 * PH_OFFLINE=1, XDG_DATA_HOME points at a scratch dir. */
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
/* brightness: energy-weighted mean |derivative| / |signal| ratio — rises with harmonic content */
static double bright(void) { double d = 0, s = 0; for (int i = 1; i < nmono; i++) { double x = mono[i] - mono[i - 1]; d += x * x; s += (double)mono[i] * mono[i]; } return s > 0 ? sqrt(d / s) : 0; }
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static void knob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static double hold(void) { act("deskAuditionDown", "[0,0,false]"); run(0.9); act("deskAuditionUp", "[]"); double b = bright(); double p = peak(); run(1.2); return p > 0.01 ? b : -1; }

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,64]");               /* ENGINE → FM */
    act("deskMode", "[\"SOUND\"]");
    knob(0, 0, 55); knob(0, 2, 100.0 / 7);                                   /* TONE 55, ALGO PAIRS */
    knob(0, 1, 50);                                                          /* a RATIO with content */
    check("a fresh FM track starts on PRISM", has("\"readout\":\"PRISM\""), NULL, 0);
    double bP = hold(); run(0.3);
    check("PRISM sounds", bP > 0, " (brightness %.4f)", bP);
    knob(1, 3, 0);                                                           /* FILT ▸ VOICE → CLASSIC */
    check("VOICE reads CLASSIC", has("\"readout\":\"CLASSIC\""), NULL, 0);
    double bC = hold(); run(0.3);
    check("CLASSIC sounds", bC > 0, " (brightness %.4f)", bC);
    check("the two voices are different instruments", fabs(bP - bC) > 0.01 * bC, " (P %.4f vs C %.4f)", bP);
    knob(1, 3, 100);
    knob(2, 6, 90); knob(2, 7, 90);                                          /* MOD ▸ STRIKE, TOUCH */
    double bS = hold();
    check("STRIKE / TOUCH turn and keep sounding", bS > 0, " (brightness %.4f)", bS);
    for (int i = 0; i < 6; i++) { knob(0, 4, 20 * i); knob(0, 0, 100 - 15 * i); act("deskAuditionDown", "[2,1,false]"); run(0.2); act("deskAuditionUp", "[]"); }
    check("extreme FDBK / TONE sweeps stay finite", bad == 0, " (%.0f non-finite)", bad);
    /* engine away and back */
    act("deskEngineSlot", "[1,0]"); run(0.4); act("deskEngineSlot", "[1,64]"); run(0.4);
    knob(0, 0, 40); knob(0, 4, 10);
    double bB = hold();
    check("engine SUB → FM again: still PRISM and sounding", bB > 0 && has("\"readout\":\"PRISM\""), NULL, 0);
    /* voice flips while notes ring */
    act("deskAuditionDown", "[0,0,false]"); run(0.3); knob(1, 3, 0); run(0.3); knob(1, 3, 100); run(0.3); act("deskAuditionUp", "[]"); run(1.0);
    check("VOICE flips under a held note stay finite", bad == 0, " (%.0f non-finite)", bad);
    /* save → load keeps the choice */
    knob(1, 3, 0); act("deskSlot", "[2]"); act("deskSave", "[]");
    knob(1, 3, 100); act("deskLoad", "[]");
    check("a saved project reloads its voice (CLASSIC)", has("\"readout\":\"CLASSIC\""), NULL, 0);
    /* a project written before PRISM existed has no "voice" key: it must load as CLASSIC (invariant 7) */
    knob(1, 3, 100); act("deskSave", "[]");
    char cmd[600];
    snprintf(cmd, sizeof cmd, "python3 -c \"import re,glob,os; p=glob.glob(os.environ['XDG_DATA_HOME']+'/polyharmonicon/Projects/project_3.json')[0]; s=open(p).read(); s=re.sub(r',\\\"voice\\\":[0-9.]+(?=[,}])','',s); s=re.sub(r'\\\"voice\\\":[0-9.]+,','',s); open(p,'w').write(s)\"");
    int rc = system(cmd);
    knob(1, 3, 100); act("deskLoad", "[]");
    check("a pre-PRISM project (no voice key) loads as CLASSIC", rc == 0 && has("\"readout\":\"CLASSIC\""), " (rc %.0f)", rc);
    check("nothing went non-finite overall", bad == 0, " (%.0f)", bad);
    puts(ok ? "FM: ALL OK" : "FM: FAILED");
    return ok ? 0 : 1;
}
