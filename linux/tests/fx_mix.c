/* TRUE 100 % WET, through the real instrument: for every reverb and delay mode (new and v1), MIX 100 = wet only (no dry in the first 15 ms after a click) and
 * MIX 0 = dry only (no tail), with an intermediate position that has both. The source is a 2 ms click played by an SMPL track, so the dry signal is unmistakable. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 256
#define MAXN (48000 * 4)
static float L[MAXN]; static int n = 0, bad = 0;
static void run(double s) { static float buf[BLK * 2]; int blocks = (int)(s * 48000 / BLK); n = 0; for (int b = 0; b < blocks; b++) { ph_pump(); ph_render(buf, BLK); for (int i = 0; i < BLK; i++) { if (!isfinite(buf[2 * i])) bad++; if (n < MAXN) L[n++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]); } } }
static double peak(int a, int b) { double p = 0; for (int i = a; i < b && i < n; i++) if (fabs(L[i]) > p) p = fabs(L[i]); return p; }
static double energy(int a, int b) { double s = 0; for (int i = a; i < b && i < n; i++) s += (double)L[i] * L[i]; return s; }
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static void fxknob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static void writeClick(const char *path) {
    FILE *f = fopen(path, "wb"); int nn = 48000; unsigned dsz = nn * 2, rate = 48000, br = rate * 2; unsigned short one = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < nn; i++) { short v = i < 96 ? (short)(20000 * sin(2 * M_PI * 2000 * i / 48000.0)) : 0; fwrite(&v, 2, 1, f); }
    fclose(f);
}
static void click(void) { act("smp", "[\"audition\",60,1.0]"); run(2.6); }
static const char *rl[8] = { "HALL", "PLATE", "SPRING", "SHIMMER", "HALL v1", "PLATE v1", "SPRING v1", "SHIM v1" };
static const char *dl[9] = { "TAPE ECHO", "MULTI-TAP", "SLAPBACK", "REVERSE", "PITCH SHIFT", "GRANULAR", "PING-PONG", "SLAPBACK v1", "MULTI-TAP v1" };
static int rparams(int m) { return m < 4 ? 5 : 4; }
static int dmix(int m) { return m < 6 ? 7 : 5; }
static void dump(const char *t) { printf("%s:", t); for (int i = 0; i < 700; i += 35) printf(" %.3f", L[i]); printf("\n"); }
static double ref[720];
static double bleed(void) {                                  /* gain of the dry click inside the first 15 ms of the current render (projection on the dry reference) */
    double xy = 0, yy = 0; for (int i = 0; i < 720; i++) { xy += L[i] * ref[i]; yy += ref[i] * ref[i]; } return yy > 0 ? xy / yy : 0;
}
static void probe(const char *name, int mixSlot) {
    char nm[160];
    fxknob(0, mixSlot, 0); run(0.6); click();                   /* the dry reference: MIX 0 */
    double dryEarly = peak(0, 720), dryTail = energy(720, 48000 * 2);
    for (int i = 0; i < 720; i++) ref[i] = L[i];
    fxknob(0, mixSlot, 100); run(0.6); click();
    double wetBleed = bleed(), wetAll = energy(720, 48000 * 2);
    fxknob(0, mixSlot, 50); run(0.6); click();
    double midBleed = bleed(), midAll = energy(720, 48000 * 2);
    snprintf(nm, sizeof nm, "%s  MIX 100: wet only (dry gain in the first 15 ms)", name); check(nm, fabs(wetBleed) < 0.001 && wetAll > 1e-9, " (dry gain %.5f", wetBleed); printf(", wet energy %.3g)\n", wetAll);
    snprintf(nm, sizeof nm, "%s  MIX 0: dry only (click present, nothing after it)", name); check(nm, dryEarly > 0.05 && dryTail < 1e-9, " (click peak %.3f", dryEarly); printf(", after-click energy %.3g)\n", dryTail);
    snprintf(nm, sizeof nm, "%s  MIX 50: both", name); check(nm, midBleed > 0.3 && midAll > 1e-9, " (dry gain %.3f", midBleed); printf(", wet energy %.3g)\n", midAll);
}
/* DISTORTION family: the wet is instantaneous, so the click test cannot separate dry from wet. Instead: MIX 0 is the click untouched in shape (the dry),
 * MIX 100 is a different waveform (distorted) with ZERO of the dry left in it, and MIX 50 is their average. */
static float D0[2048], D1[2048], D5[2048];
static void grab(float *o, int *lag) { int pk = 0; for (int i = 0; i < 1500; i++) if (fabs(L[i]) > fabs(L[pk])) pk = i; for (int i = 0; i < 2048; i++) o[i] = L[i]; *lag = pk; }
static void probeDist(const char *name, int mixSlot, double tol) {
    char nm[200]; int l0, l1, l5;
    fxknob(0, mixSlot, 0); run(0.6); click(); grab(D0, &l0);
    fxknob(0, mixSlot, 100); run(0.6); click(); grab(D1, &l1);
    fxknob(0, mixSlot, 50); run(0.6); click(); grab(D5, &l5);
    double e0 = 0, ed = 0, em = 0, e1 = 0;
    for (int i = 0; i < 2048; i++) { e0 += (double)D0[i] * D0[i]; e1 += (double)D1[i] * D1[i]; double d = D1[i] - D0[i]; ed += d * d; double m = D5[i] - 0.5 * (D0[i] + D1[i]); em += m * m; }
    snprintf(nm, sizeof nm, "%s  MIX 0: dry click present", name); check(nm, e0 > 1e-4, " (energy %.4g)", e0);
    snprintf(nm, sizeof nm, "%s  MIX 100: processed only, not the dry", name); check(nm, e1 > 1e-6 && ed > 0.02 * e0, " (|wet-dry|/dry %.3f)", ed / (e0 + 1e-30));
    snprintf(nm, sizeof nm, "%s  MIX 50: the average of dry and wet (linear crossfade)", name); check(nm, em < tol * (e0 + e1) + 1e-9, " (residual %.4g)", em / (e0 + e1 + 1e-30));
}
int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char wav[512]; snprintf(wav, sizeof wav, "%s/click.wav", getenv("XDG_DATA_HOME")); writeClick(wav);
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,40]"); act("deskMode", "[\"SOUND\"]"); run(0.2);
    act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp);
    for (int i = 0; i < 300; i++) { run(0.02); usleep(8000); char *s = ph_state(); int d = s && strstr(s, "\"missing\":false"); ph_free(s); if (d) break; }
    act("smp", "[\"sample\",\"attack\",0]");
    act("deskMode", "[\"FX\"]");
    act("deskFxType", "[0,\"reverb\"]");
    for (int m = 0; m < 8; m++) { char a[32]; snprintf(a, sizeof a, "[0,%d]", m); act("deskFxMode", a); probe(rl[m], 2 + rparams(m) - 1); }
    act("deskFxType", "[0,\"delay\"]");
    for (int m = 0; m < 9; m++) { char a[32]; snprintf(a, sizeof a, "[0,%d]", m); act("deskFxMode", a); probe(dl[m], dmix(m)); }
    act("deskFxType", "[0,\"distortion\"]");
    { const char *nmz[4] = { "TAPE SAT", "DISTORTION", "FUZZ", "BIT CRUSH" };
      for (int m = 0; m < 4; m++) { char a[32]; snprintf(a, sizeof a, "[0,%d]", m); act("deskFxMode", a); fxknob(0, 2, 90); probeDist(nmz[m], 7, m == 3 ? 0.1 : 0.01);   /* BIT CRUSH: its sample-rate clock free-runs, so the click lands on a different hold phase each time */ } }
    check("nothing went non-finite", bad == 0, " (%.0f)", (double)bad);
    puts(ok ? "FX MIX: ALL OK" : "FX MIX: FAILED");
    return ok ? 0 : 1;
}
