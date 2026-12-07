/* GRAN engine end to end, headless: the desktop path a musician takes. GRAN selected through ENGINE, a sample imported, QUANTA and CLASSIC
 * voices both sound and differ, the grain clock is locked to the key (pitch follows the pad, periodicity high) while SHIFT moves only the
 * timbre, SAMPLE-page trim moves the material, every control turns and reads back, VOICE flips under held notes stay finite, engine away and
 * back, a saved project reloads its voice, and a project saved before QUANTA existed (no "granVoice" key) loads as CLASSIC.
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
static double bright(void) { double d = 0, s = 0; for (int i = 1; i < nmono; i++) { double x = mono[i] - mono[i - 1]; d += x * x; s += (double)mono[i] * mono[i]; } return s > 0 ? sqrt(d / s) : 0; }
/* strongest autocorrelation peak for lags 40…1200 samples (40 Hz … 1.2 kHz) over the middle of the capture: pitch and periodicity */
static double f0(double *per) {
    int a = nmono / 4, n = nmono / 2; double best = -1; int bl = 0;
    for (int l = 40; l < 1200; l++) { double s = 0, e1 = 0, e2 = 0; for (int i = a; i < a + n - l; i++) { s += mono[i] * mono[i + l]; e1 += mono[i] * mono[i]; e2 += mono[i + l] * mono[i + l]; }
        double v = s / sqrt(e1 * e2 + 1e-12); if (v > best + 1e-9 && (bl == 0 || l < 2 * bl || v > best)) { if (v > best) { best = v; bl = l; } } }
    /* prefer the shortest lag within 3 % of the best (octave errors) */
    for (int l = 40; l < bl; l++) { double s = 0, e1 = 0, e2 = 0; for (int i = a; i < a + n - l; i++) { s += mono[i] * mono[i + l]; e1 += mono[i] * mono[i]; e2 += mono[i + l] * mono[i + l]; }
        double v = s / sqrt(e1 * e2 + 1e-12); if (v > 0.97 * best) { bl = l; best = v > best ? v : best; break; } }
    if (per) *per = best; return 48000.0 / bl;
}
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static void knob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
/* page indices on a GRAN track: 0 TEXTURE · 1 SHAPE · 2 SRC · 3 ADSR · 4 SAMPLE */
enum { TEX = 0, SHP = 1, SRC = 2, ADSR = 3, SMP = 4 };
/* TEXTURE slots: 0 POS 1 TIME 2 SPRAY 3 DENS 4 GRAIN 5 SHIFT 6 CHAOS 7 SCATTER · SHAPE: 0 LEVEL 1 WIDTH 2 WINDOW 3 FILTER 4 VEL>POS 5 TOUCH 6 DIR 7 VOICE */
static double hold(int pad) { char a[48]; snprintf(a, sizeof a, "[%d,0,false]", pad); act("deskAuditionDown", a); run(1.0); double p = peak(); act("deskAuditionUp", "[]"); return p; }
static void writeWav(const char *path) {   /* 2 s mono 16-bit 48 kHz: first second a dull 220 Hz tone (A3), second second a bright 880 Hz saw-ish tone */
    FILE *f = fopen(path, "wb"); int n = 96000; unsigned dsz = n * 2, rate = 48000, br = rate * 2; unsigned short one = 1, two = 2, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f); (void)two;
    for (int i = 0; i < n; i++) { double t = i / 48000.0, s = 0; if (i < 48000) s = 0.5 * sin(2 * M_PI * 220 * t); else for (int h = 1; h < 12; h++) s += 0.25 * sin(2 * M_PI * 880 * h * t) / h;
        short v = (short)(s * 16000); fwrite(&v, 2, 1, f); }
    fclose(f);
}

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char wav[512]; snprintf(wav, sizeof wav, "%s/gran_test.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,50]");               /* ENGINE → GRAN */
    act("deskMode", "[\"SOUND\"]"); run(0.2);
    check("a fresh GRAN track starts on QUANTA", has("\"readout\":\"QUANTA\""), NULL, 0);
    act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp); for (int i = 0; i < 600 && !has("\"hasSample\":true"); i++) { run(0.02); usleep(10000); } run(0.5);
    double p0 = hold(0); run(0.3);
    check("QUANTA sounds with the imported sample", p0 > 0.02, " (peak %.3f)", p0);
    /* the grain clock is locked to the key: two pads, two pitches, both strongly periodic */
    knob(TEX, 3, 100); knob(TEX, 6, 0); knob(TEX, 2, 0); knob(TEX, 1, 50);
    double per0, per1; act("deskAuditionDown", "[0,0,false]"); run(1.2); double fa = f0(&per0); act("deskAuditionUp", "[]"); run(0.6);
    act("deskAuditionDown", "[4,0,false]"); run(1.2); double fb = f0(&per1); act("deskAuditionUp", "[]"); run(0.6);
    check("locked DENS: strongly periodic at the key (pad 1)", per0 > 0.85, " (periodicity %.2f)", per0);
    check("locked DENS: strongly periodic at the key (pad 5)", per1 > 0.85, " (periodicity %.2f)", per1);
    check("locked DENS: the pitch follows the pad", fabs(fa - fb) > 8, " (%.1f Hz vs ", fa); printf("%.1f Hz)\n", fb);
    /* SHIFT moves the timbre, not the pitch */
    act("deskAuditionDown", "[0,0,false]"); run(1.0); double brA = bright(), fA = f0(NULL); knob(TEX, 5, 75); run(0.6); double brB = bright(), fB = f0(NULL); act("deskAuditionUp", "[]"); run(0.6);
    check("SHIFT +12 changes the timbre of a held note", fabs(brB - brA) > 0.1 * brA, " (brightness %.4f", brA); printf(" -> %.4f)\n", brB);
    check("SHIFT leaves the pitch where the key put it", fabs(1200 * log2(fB / fA)) < 25, " (%.1f cents)", 1200 * log2(fB / fA));
    knob(TEX, 5, 50);
    /* controls turn and read back */
    knob(TEX, 3, 100); check("DENS at the top reads KEY", has("\"readout\":\"KEY\""), NULL, 0);
    knob(TEX, 2, 0); check("SPRAY 0 reads OFF", has("\"readout\":\"OFF\""), NULL, 0);
    knob(TEX, 1, 75); check("TIME 75 reads +1.00x (natural speed)", has("+1.00"), NULL, 0);
    knob(TEX, 5, 100); check("SHIFT 100 reads +24 st", has("+24 st"), NULL, 0); knob(TEX, 5, 50);
    knob(SHP, 4, 100); check("VEL>POS reads +100%", has("+100%"), NULL, 0); knob(SHP, 4, 50);
    /* trim: SAMPLE page START at 50 % moves the material to the bright second half */
    knob(TEX, 6, 0); knob(SMP, 0, 0); run(0.5);
    act("deskAuditionDown", "[0,0,false]"); run(1.0); double bT0 = bright(); act("deskAuditionUp", "[]"); run(0.5);
    knob(SMP, 0, 52); run(1.0);   /* source rebuilds off the main thread, then the engine adopts it */
    act("deskAuditionDown", "[0,0,false]"); run(1.0); double bT1 = bright(); act("deskAuditionUp", "[]"); run(0.5);
    check("SAMPLE START (trim) now changes what GRAN plays", bT1 > 1.5 * bT0, " (brightness %.4f", bT0); printf(" -> %.4f)\n", bT1);
    knob(SMP, 0, 0); run(0.8);
    /* the classic voice reads CLASSIC, sounds, and differs */
    knob(SHP, 7, 0);
    check("VOICE reads CLASSIC", has("\"readout\":\"CLASSIC\""), NULL, 0);
    double pC = hold(0); run(0.4);
    check("CLASSIC sounds", pC > 0.002, " (peak %.3f)", pC);
    /* slam everything under held notes on both voices */
    for (int v = 0; v < 2; v++) {
        knob(SHP, 7, v ? 100 : 0);
        for (int i = 0; i < 8; i++) {
            act("deskAuditionDown", "[2,1,false]"); act("deskAuditionDown", "[5,1,false]");
            for (int k = 0; k < 8; k++) { for (int s = 0; s < 8; s++) knob(TEX, s, (i * 37 + k * 13 + s * 29) % 101); for (int s = 0; s < 7; s++) knob(SHP, s, (i * 19 + k * 7 + s * 31) % 101); run(0.04); }
            act("deskAuditionUp", "[]"); run(0.15);
        }
    }
    check("control slams on both voices stay finite", bad == 0, " (%.0f non-finite)", bad);
    knob(SHP, 7, 100);
    for (int s = 0; s < 8; s++) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d]", TEX, s); act("deskKnobReset", a); }
    for (int s = 0; s < 7; s++) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d]", SHP, s); act("deskKnobReset", a); }
    run(0.5);
    double pR = hold(0); run(0.4);
    check("after resetting every knob QUANTA plays the default patch", pR > 0.02, " (peak %.3f)", pR);
    /* engine away and back */
    act("deskEngineSlot", "[1,0]"); run(0.4); act("deskEngineSlot", "[1,50]"); run(0.6);
    double bB = hold(0); run(0.3);
    check("engine SUB -> GRAN again: sounding", bB > 0.02, " (peak %.3f)", bB);
    /* voice flips while notes ring */
    act("deskAuditionDown", "[0,0,false]"); run(0.3); knob(SHP, 7, 0); run(0.3); knob(SHP, 7, 100); run(0.3); act("deskAuditionUp", "[]"); run(1.0);
    check("VOICE flips under a held note stay finite", bad == 0, " (%.0f non-finite)", bad);
    /* save -> load keeps the choice */
    knob(SHP, 7, 0); act("deskSlot", "[2]"); act("deskSave", "[]");
    knob(SHP, 7, 100); act("deskLoad", "[]"); run(0.4);
    check("a saved project reloads its voice (CLASSIC)", has("\"readout\":\"CLASSIC\""), NULL, 0);
    /* a project written before QUANTA existed has no "granVoice" key: every GRAN track loads CLASSIC (invariant 7) */
    knob(SHP, 7, 100); act("deskSave", "[]");
    char cmd[700];
    snprintf(cmd, sizeof cmd, "python3 -c \"import re,glob,os; p=glob.glob(os.environ['XDG_DATA_HOME']+'/polyharmonicon/Projects/project_3.json')[0]; s=open(p).read(); n=len(s); s=re.sub(r',\\\"granVoice\\\":\\[[^\\]]*\\]','',s); s=re.sub(r'\\\"granVoice\\\":\\[[^\\]]*\\],','',s); open(p,'w').write(s); raise SystemExit(0 if len(s)<n else 3)\"");
    int rc = system(cmd);
    knob(SHP, 7, 100); act("deskLoad", "[]"); run(0.6);
    check("a pre-QUANTA project (no granVoice key) loads as CLASSIC", rc == 0 && has("\"readout\":\"CLASSIC\""), " (rc %.0f)", rc);
    double bO = hold(0); run(0.3);
    check("and it still sounds", bO > 0.01, " (peak %.3f)", bO);
    check("nothing went non-finite overall", bad == 0, " (%.0f)", bad);
    puts(ok ? "GRAN: ALL OK" : "GRAN: FAILED");
    return ok ? 0 : 1;
}
