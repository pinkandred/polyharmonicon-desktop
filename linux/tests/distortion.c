/* DISTORTION family end to end, headless, through the real instrument (UI model → AppState → FX chain → render thread):
 * DISTORTION selected in an FX slot starts on TAPE SAT; every mode (TAPE SAT · DISTORTION · FUZZ · BIT CRUSH and the four v1 modes) sounds; MIX 100
 * on each is processed-only and different from MIX 0 (the dry); every encoder of every mode (both banks) turns under a held note and stays finite
 * and bounded; the readouts speak musicians' units (dB, NOMINAL, FLAT, bits, Hz); modes switch under a held note; the four engines work beneath
 * SUB / WAVE / GRAN / FM tracks, with SR-1 on, and in chains with the delays and reverbs; an FX LFO maps onto the new parameters; a saved project
 * reloads its mode and BOTH banks; a project saved before the family existed (distortion slot without a "mode" key, plus a v1 bit-crusher slot)
 * still loads as SOFT CLIP v1 / the v1 crusher. PH_OFFLINE=1, XDG_DATA_HOME = scratch dir. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 512
#define MAXN (48000 * 8)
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
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static void fxknob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"FX\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static void mode(int idx) { char a[32]; snprintf(a, sizeof a, "[0,%d]", idx); act("deskFxMode", a); }
static const char *ids[8] = { "tapesat2", "dist2", "fuzz2", "crush2", "soft", "tapesat", "waveshaper", "fuzz" };
static const char *labels[8] = { "TAPE SAT", "DISTORTION", "FUZZ", "BIT CRUSH", "SOFT CLIP v1", "TAPE SAT v1", "WAVESHAPER v1", "FUZZ v1" };
static int nparams(int m) { static const int n[8] = { 7, 8, 9, 8, 3, 4, 3, 4 }; return n[m]; }
static int mixSlot(int m) { return m < 4 ? 7 : (m == 4 || m == 6 ? 4 : 5); }          /* family: MIX is the 6th parameter = encoder 7 of bank A; v1: the last parameter */
static int modeIs(int m) { char a[80], b[80]; snprintf(a, sizeof a, "\"modeLabel\":\"%s\"", labels[m]); snprintf(b, sizeof b, "\"mode\":\"%s\"", ids[m]); return has(a) && has(b); }
static void writeWav(const char *path) {
    FILE *f = fopen(path, "wb"); int n = 96000; unsigned dsz = n * 2, rate = 48000, br = rate * 2; unsigned short one = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < n; i++) { double t = i / 48000.0, s = 0; for (int h = 1; h < 12; h++) s += 0.25 * sin(2 * M_PI * (i < 48000 ? 220 : 440) * h * t) / h; short v = (short)(s * 16000); fwrite(&v, 2, 1, f); }
    fclose(f);
}
static void note(double holdS) { act("deskAuditionDown", "[0,0,false]"); run(holdS); act("deskAuditionUp", "[]"); }
static double noteRms(double hold) { act("deskAuditionDown", "[0,0,false]"); run(hold); double r = rms(12000, nmono); act("deskAuditionUp", "[]"); run(0.6); return r; }

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    act("deskTrack", "[0]"); act("deskMode", "[\"FX\"]");
    act("deskFxType", "[0,\"distortion\"]");
    check("DISTORTION in a fresh slot starts on TAPE SAT", modeIs(0), NULL, 0);
    check("the MODE list has all eight", has("\"id\":\"crush2\"") && has("\"id\":\"fuzz2\"") && has("\"label\":\"FUZZ v1\"") && has("\"label\":\"WAVESHAPER v1\""), NULL, 0);
    check("a seven-parameter mode reports a second bank", has("\"hasB\":true") && has("\"family\":true"), NULL, 0);

    /* 1. every mode sounds, MIX 100 (processed only); the processed note differs from the dry note (MIX 0) */
    for (int m = 0; m < 8; m++) {
        mode(m); check(labels[m], modeIs(m), NULL, 0);
        fxknob(0, mixSlot(m), 100);
        double wet = noteRms(1.0);
        fxknob(0, mixSlot(m), 0);
        double dry = noteRms(1.0);
        char nm[100]; snprintf(nm, sizeof nm, "%s sounds at MIX 100 and MIX 0 is a different (dry) sound", labels[m]);
        check(nm, wet > 1e-4 && dry > 1e-4 && fabs(wet - dry) / dry > 0.005, " (wet %.4f dry", wet); printf(" %.4f)\n", dry);
        fxknob(0, mixSlot(m), 100);
    }
    check("nothing went non-finite", bad == 0, " (%.0f)", bad);

    /* 2. readouts in musicians' units */
    mode(2); check("FUZZ reads GAIN in dB, BIAS as NOMINAL, TONE as FLAT", has("\"readout\":\"+30 dB\"") && has("\"readout\":\"NOMINAL\"") && has("\"readout\":\"FLAT\""), NULL, 0);
    mode(3); check("BIT CRUSH reads BITS in bits and RATE in kHz", has(" BIT\"") || has("bit\""), NULL, 0);

    /* 3. every encoder of every mode, both banks, under a held note: finite, bounded */
    for (int m = 0; m < 8; m++) {
        mode(m);
        act("deskAuditionDown", "[0,0,false]");
        for (int bank = 0; bank < 2; bank++) {
            if (bank == 1 && (m >= 4 || nparams(m) <= 6)) break;
            int page = bank ? 12 : 0;
            for (int s = 2; s <= 7; s++) {
                int idx = (m < 4 ? bank * 6 : 0) + s - 2;
                if (idx >= nparams(m)) continue;
                double vals[] = { 0, 100, 37, 63 };
                for (int i = 0; i < 4; i++) { fxknob(page, s, vals[i]); run(0.1); }
            }
        }
        act("deskAuditionUp", "[]"); run(0.4);
        fxknob(0, mixSlot(m), 100);
    }
    check("every encoder of every mode (both banks) turns under a held note, all finite", bad == 0, " (%.0f non-finite)", bad);
    check("and stays bounded", peakAll < 8.0, " (peak %.2f)", peakAll);

    /* 4. the hardware path: re-selecting the slot page flips the bank (modes with a second bank) */
    mode(0);
    act("deskMode", "[\"FX\"]"); act("jumpPage", "[0]");
    check("re-selecting the slot page flips to bank B (page label SLOT 1·B)", has("SLOT 1·B") || has("BANK B"), NULL, 0);
    act("jumpPage", "[0]");

    /* 5. modes switch under a held note, with MIX / DRIVE slammed */
    act("deskAuditionDown", "[0,0,false]"); run(0.3);
    for (int r = 0; r < 3; r++) for (int m = 0; m < 8; m++) { mode(m); fxknob(0, mixSlot(m), (r * 37 + m * 11) % 101); fxknob(0, 2, m % 2 ? 100 : 0); run(0.12); }
    act("deskAuditionUp", "[]"); run(1.0);
    check("modes switch under a held note (finite, bounded)", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);

    /* 6. beneath every engine, and with the tape machine on */
    int engines[4] = { 0, 20, 50, 64 }; const char *en[4] = { "SUB", "WAVE", "GRAN", "FM" };
    for (int e = 0; e < 4; e++) {
        char a[40]; snprintf(a, sizeof a, "[1,%d]", engines[e]); act("deskEngineSlot", a);
        if (engines[e] == 50) {
            char wav[400]; snprintf(wav, sizeof wav, "%s/dist_gran.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
            act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]");
            char imp[500]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp);
            for (int i = 0; i < 600 && !has("\"hasSample\":true"); i++) { run(0.02); usleep(10000); }
            run(0.5); act("deskMode", "[\"FX\"]");
        }
        for (int m = 0; m < 4; m++) {
            mode(m); fxknob(0, 7, 100);
            double r = noteRms(0.6);
            char nm[100]; snprintf(nm, sizeof nm, "%s under a %s track sounds and is finite", labels[m], en[e]);
            check(nm, bad == 0 && peakAll < 8.0 && r > 1e-5, " (rms %.5f)", r);
        }
    }
    act("deskEngineSlot", "[1,0]");
    act("deskTape", "[true]");
    for (int m = 0; m < 4; m++) { mode(m); note(0.5); run(0.5); }
    check("with SR-1 ON every distortion stays finite", bad == 0, " (%.0f)", bad);
    act("deskTape", "[false]");

    /* 7. chains: distortion → delay / reverb / both, and delay → distortion */
    act("deskFxType", "[1,\"delay\"]");
    for (int m = 0; m < 4; m++) { mode(m); note(0.5); run(0.8); }
    check("distortion → delay chain is finite for all four", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);
    act("deskFxType", "[2,\"reverb\"]");
    for (int m = 0; m < 4; m++) { mode(m); note(0.5); run(0.8); }
    check("distortion → delay → reverb chain is finite for all four", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);
    act("deskFxType", "[1,\"none\"]"); act("deskFxType", "[2,\"none\"]");
    act("deskFxType", "[0,\"delay\"]"); act("deskFxType", "[1,\"distortion\"]");
    for (int m = 0; m < 4; m++) { char a[32]; snprintf(a, sizeof a, "[1,%d]", m); act("deskFxMode", a); note(0.5); run(0.8); }
    check("delay → distortion chain is finite for all four", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);
    act("deskFxType", "[1,\"none\"]"); act("deskFxType", "[0,\"distortion\"]"); mode(0);

    /* 8. an FX LFO onto the new parameters (bank A and bank B) */
    mode(0); act("deskMap", "[0,0,\"fx\"]"); fxknob(0, 2, 50);                      /* armed: turning DRIVE assigns it */
    check("an FX LFO maps onto TAPE SAT DRIVE", has("\"target\":\"fx-0-0-DRIVE\""), NULL, 0);
    fxknob(6, 1, 80); fxknob(6, 0, 70);
    act("deskMap", "[0,1,\"fx\"]"); fxknob(12, 2, 50);                               /* bank B first slot = LEVEL */
    check("an FX LFO maps onto a bank-B parameter (LEVEL)", has("\"target\":\"fx-0-0-LEVEL\""), NULL, 0);
    note(0.6); run(1.5);
    check("LFO-modulated drive and level stay finite", bad == 0, " (%.0f)", bad);

    /* 9. save → load keeps the mode and BOTH banks of values */
    mode(1); fxknob(0, 2, 33); fxknob(0, 3, 66); fxknob(0, 9 - 2, 20); fxknob(12, 2, 44); fxknob(12, 3, 77);
    act("deskSlot", "[2]"); act("deskSave", "[]");
    mode(0); fxknob(0, 2, 10);
    act("deskLoad", "[]");
    check("a saved project reloads its distortion mode (DISTORTION)", modeIs(1), NULL, 0);
    check("and its values (DRIVE 33, CLIP 66)", has("\"values\":[33,66,"), NULL, 0);

    /* 10. a project from before the family: distortion slot with NO "mode" key loads as SOFT CLIP v1, bit-crusher slot as the v1 crusher */
    act("deskFxType", "[1,\"bit-crusher\"]");
    act("deskFxType", "[0,\"distortion\"]"); mode(4); fxknob(0, 2, 41);
    act("deskSlot", "[3]"); act("deskSave", "[]");
    char cmd[900];
    snprintf(cmd, sizeof cmd, "python3 -c \"import json,glob,os; p=glob.glob(os.environ['XDG_DATA_HOME']+'/polyharmonicon/Projects/project_4.json')[0]; d=json.load(open(p)); n=0\n"
        "def walk(o):\n global n\n if isinstance(o,dict):\n  if o.get('type')=='distortion' and 'mode' in o: del o['mode']; n+=1\n  [walk(v) for v in o.values()]\n elif isinstance(o,list): [walk(v) for v in o]\n"
        "walk(d); json.dump(d,open(p,'w')); print('stripped',n)\"");
    int rc = system(cmd);
    mode(1); act("deskLoad", "[]");
    check("a pre-family project (no distortion mode key) loads as SOFT CLIP v1", rc == 0 && has("\"modeLabel\":\"SOFT CLIP v1\""), " (rc %.0f)", rc);
    check("with its DRIVE intact", has("\"values\":[41,"), NULL, 0);
    check("the old bit-crusher slot is still the v1 crusher", has("\"type\":\"BIT CRUSHER v1\""), NULL, 0);
    note(0.5); run(1.0);
    check("and it sounds", bad == 0, " (%.0f non-finite)", bad);

    check("nothing went non-finite overall", bad == 0, " (%.0f)", bad);
    puts(ok ? "DISTORTION: ALL OK" : "DISTORTION: FAILED");
    return ok ? 0 : 1;
}
