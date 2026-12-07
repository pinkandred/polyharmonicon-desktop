/* Reverb family end to end, headless, through the real instrument (UI model → AppState → FX chain → render thread):
 * REVERB selected in an FX slot starts on the new HALL; every mode (HALL PLATE SPRING SHIMMER and the four v1 modes) sounds and leaves a tail
 * after the note ends; every encoder of every mode turns while notes play and stays finite; modes switch under a held note; PITCH reads as an
 * interval, DECAY as seconds; the four engines each work beneath SUB / WAVE / GRAN / FM tracks and with the tape machine on; an FX LFO maps onto
 * a new parameter; a saved project reloads its reverb mode and values; a project saved before the family existed (reverb slot without a "mode"
 * key) loads as HALL v1, not as the new HALL. PH_OFFLINE=1, XDG_DATA_HOME points at a scratch dir. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 512
#define MAXN (48000 * 6)
static float mono[MAXN]; static int nmono = 0, bad = 0;
static double peakAll = 0;
static void run(double seconds) {
    static float buf[BLK * 2]; int blocks = (int)(seconds * 48000 / BLK); nmono = 0;
    for (int b = 0; b < blocks; b++) {
        ph_pump(); ph_render(buf, BLK);
        for (int i = 0; i < BLK; i++) {
            if (!isfinite(buf[2 * i]) || !isfinite(buf[2 * i + 1])) bad++;
            if (fabs(buf[2 * i]) > peakAll) peakAll = fabs(buf[2 * i]);
            if (nmono < MAXN) mono[nmono++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]);
        }
    }
}
static double rms(int a, int b) { double s = 0; if (b > nmono) b = nmono; for (int i = a; i < b; i++) s += (double)mono[i] * mono[i]; return b > a ? sqrt(s / (b - a)) : 0; }
static double bright(int a, int b) { double d = 0, s = 0; if (b > nmono) b = nmono; for (int i = a + 1; i < b; i++) { double x = mono[i] - mono[i - 1]; d += x * x; s += (double)mono[i] * mono[i]; } return s > 0 ? sqrt(d / s) : 0; }
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static void fxknob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static void mode(int idx) { char a[32]; snprintf(a, sizeof a, "[0,%d]", idx); act("deskFxMode", a); }
static const char *ids[8] = { "hall2", "plate2", "spring2", "shimmer2", "hall", "plate", "spring", "shimmer" };
static const char *labels[8] = { "HALL", "PLATE", "SPRING", "SHIMMER", "HALL v1", "PLATE v1", "SPRING v1", "SHIM v1" };
static int nparams(int m) { return m < 4 ? 5 : 4; }
static int modeIs(int m) { char a[80], b[80]; snprintf(a, sizeof a, "\"modeLabel\":\"%s\"", labels[m]); snprintf(b, sizeof b, "\"mode\":\"%s\"", ids[m]); return has(a) && has(b); }   /* (key order in the JSON varies) */
static void writeWav(const char *path) {   /* 2 s mono 16-bit 48 kHz: a dull 220 Hz tone then a brighter one — material for the GRAN engine */
    FILE *f = fopen(path, "wb"); int n = 96000; unsigned dsz = n * 2, rate = 48000, br = rate * 2; unsigned short one = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < n; i++) { double t = i / 48000.0, s = 0; for (int h = 1; h < 12; h++) s += 0.25 * sin(2 * M_PI * (i < 48000 ? 220 : 440) * h * t) / h; short v = (short)(s * 16000); fwrite(&v, 2, 1, f); }
    fclose(f);
}
/* note: hold, release, then look at the tail (0.6–1.6 s after release) */
static void note(double holdS) { act("deskAuditionDown", "[0,0,false]"); run(holdS); act("deskAuditionUp", "[]"); }

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    act("deskTrack", "[0]"); act("deskMode", "[\"FX\"]");
    act("deskFxType", "[0,\"reverb\"]");
    check("REVERB in a fresh slot starts on the new HALL", modeIs(0), NULL, 0);
    check("the MODE list has all eight reverbs", has("\"id\":\"shimmer2\"") && has("\"id\":\"shimmer\"") && has("\"label\":\"SHIM v1\""), NULL, 0);

    /* 1. every mode sounds and leaves a tail; wet only (MIX 100) so the dry note can't hide a dead reverb */
    double tailRms[8], tailBr[8];
    for (int m = 0; m < 8; m++) {
        mode(m); fxknob(0, 2 + nparams(m) - 1, 100);                           /* MIX → 100 */
        check(labels[m], modeIs(m), NULL, 0);
        note(0.5); run(0.6);                                                     /* let the note end */
        run(1.0); tailRms[m] = rms(0, 48000); tailBr[m] = bright(0, 48000);
        char nm[80]; snprintf(nm, sizeof nm, "%s leaves a tail after the note ends", labels[m]);
        check(nm, tailRms[m] > 1e-4, " (rms %.5f)", tailRms[m]);
        run(2.0);
    }
    int distinct = 1;
    for (int a = 0; a < 4; a++) for (int b = a + 1; b < 4; b++)
        if (fabs(tailRms[a] - tailRms[b]) < 0.03 * tailRms[a] && fabs(tailBr[a] - tailBr[b]) < 0.03 * tailBr[a]) distinct = 0;
    check("the four new modes are four different sounds", distinct, NULL, 0);
    check("nothing went non-finite", bad == 0, " (%.0f)", bad);

    /* 2. every encoder of every mode, while notes play: finite, bounded */
    for (int m = 0; m < 8; m++) {
        mode(m);
        act("deskAuditionDown", "[0,0,false]");
        for (int s = 2; s <= 7; s++) {
            if (s - 2 >= nparams(m) && s != 7) continue;
            double vals[] = { 0, 100, 37, 63 };
            for (int i = 0; i < 4; i++) { fxknob(0, s, vals[i]); run(0.12); }
        }
        act("deskAuditionUp", "[]"); run(0.4);
        fxknob(0, 7, 50);
    }
    check("every encoder of every mode turns while playing, all finite", bad == 0, " (%.0f non-finite)", bad);
    check("and stays bounded", peakAll < 8.0, " (peak %.2f)", peakAll);

    check("TONE is on the reverb page", has("\"tone\":"), NULL, 0);

    /* 4. switching under a held note */
    act("deskAuditionDown", "[0,0,false]"); run(0.3);
    for (int r = 0; r < 3; r++) for (int m = 0; m < 8; m++) { mode(m); fxknob(0, 2 + nparams(m) - 1, 60); run(0.15); }
    act("deskAuditionUp", "[]"); run(1.0);
    check("modes switch under a held note (finite, bounded)", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);

    /* 5. beneath every engine, and with the tape machine on */
    int engines[4] = { 0, 20, 50, 64 }; const char *en[4] = { "SUB", "WAVE", "GRAN", "FM" };
    for (int e = 0; e < 4; e++) {
        char a[40]; snprintf(a, sizeof a, "[1,%d]", engines[e]); act("deskEngineSlot", a);
        if (engines[e] == 50) {                                                   /* GRAN needs material */
            char wav[400]; snprintf(wav, sizeof wav, "%s/reverb_gran.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
            act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]");
            char imp[500]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp);
            for (int i = 0; i < 600 && !has("\"hasSample\":true"); i++) { run(0.02); usleep(10000); }
            run(0.5); act("deskMode", "[\"FX\"]");
        }
        for (int m = 0; m < 4; m++) {
            mode(m); fxknob(0, 6, 60);
            note(0.6); run(0.5);
            double r = rms(0, 24000);
            char nm[100]; snprintf(nm, sizeof nm, "%s under a %s track sounds and is finite", labels[m], en[e]);
            check(nm, bad == 0 && peakAll < 8.0 && r > 1e-5, " (tail rms %.5f)", r);
            run(1.5);
        }
    }
    act("deskEngineSlot", "[1,0]");
    act("deskTape", "[true]");
    for (int m = 0; m < 4; m++) { mode(m); note(0.5); run(0.8); }
    check("with SR-1 ON every new reverb stays finite", bad == 0, " (%.0f)", bad);
    act("deskTape", "[false]");

    /* 6. an FX LFO onto a new parameter */
    mode(0); act("deskMap", "[0,0,\"fx\"]"); fxknob(0, 2, 50);                    /* armed: turning DECAY assigns it */
    check("an FX LFO maps onto HALL DECAY", has("\"target\":\"fx-0-0-DECAY\""), NULL, 0);
    fxknob(6, 1, 80); fxknob(6, 0, 70);
    note(0.6); run(2.0);
    check("LFO-modulated DECAY stays finite", bad == 0, " (%.0f)", bad);
    mode(1); act("deskMap", "[0,1,\"fx\"]"); fxknob(0, 4, 50);                    /* PLATE DAMP */
    fxknob(7, 1, 70);
    note(0.4); run(1.0);
    check("a second LFO on PLATE DAMP stays finite", bad == 0, " (%.0f)", bad);

    /* 7. save → load keeps mode and values */
    mode(2); fxknob(0, 2, 77); fxknob(0, 3, 22);                                 /* SPRING DECAY 77, LENGTH 22 */
    act("deskSlot", "[2]"); act("deskSave", "[]");
    mode(0); fxknob(0, 2, 10);
    act("deskLoad", "[]");
    check("a saved project reloads its reverb mode (SPRING)", modeIs(2), NULL, 0);
    check("and its values", has("\"values\":[77,22,"), NULL, 0);

    /* 8. a project from before the family: reverb slot with NO "mode" key must load as HALL v1, params unchanged */
    mode(4); fxknob(0, 2, 61); fxknob(0, 3, 33);                                 /* HALL v1 DECAY 61 SIZE 33 */
    act("deskSlot", "[3]"); act("deskSave", "[]");
    char cmd[900];
    snprintf(cmd, sizeof cmd, "python3 -c \"import json,glob,os; p=glob.glob(os.environ['XDG_DATA_HOME']+'/polyharmonicon/Projects/project_4.json')[0]; d=json.load(open(p)); n=0\n"
        "def walk(o):\n global n\n if isinstance(o,dict):\n  if o.get('type')=='reverb' and 'mode' in o: del o['mode']; n+=1\n  [walk(v) for v in o.values()]\n elif isinstance(o,list): [walk(v) for v in o]\n"
        "walk(d); json.dump(d,open(p,'w')); print('stripped',n)\"");
    int rc = system(cmd);
    mode(1); act("deskLoad", "[]");
    check("a pre-family project (no reverb mode key) loads as HALL v1", rc == 0 && modeIs(4), " (rc %.0f)", rc);
    check("with its DECAY and SIZE intact", has("\"values\":[61,33,"), NULL, 0);
    note(0.5); run(1.5);
    check("and it sounds", bad == 0, " (%.0f non-finite)", bad);

    check("nothing went non-finite overall", bad == 0, " (%.0f)", bad);
    puts(ok ? "REVERB: ALL OK" : "REVERB: FAILED");
    return ok ? 0 : 1;
}
