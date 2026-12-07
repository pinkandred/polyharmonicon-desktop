/* Delay family end to end, headless, through the real instrument (UI model → AppState → FX chain → render thread):
 * DELAY selected in an FX slot starts on TAPE ECHO; every mode (TAPE ECHO MULTI-TAP SLAPBACK REVERSE PITCH SHIFT GRANULAR and the three first-engine
 * modes) sounds and leaves a tail after the note ends; every encoder of every mode, BOTH banks, turns while notes play and stays finite; the
 * hardware path (re-selecting the slot page) flips the bank; readouts speak musicians' units (ms, divisions, intervals, FWD/REV); SYNC toggles;
 * modes switch under a held note; the six engines work beneath SUB / WAVE / GRAN / FM tracks, with SR-1 on, and in a chain with the new reverbs
 * (delay → reverb and reverb → delay); an FX LFO maps onto new parameters; a saved project reloads its delay mode and BOTH banks of values; a project
 * saved before the family existed (delay slot without a "mode" key) loads as PING-PONG, not as TAPE ECHO. PH_OFFLINE=1, XDG_DATA_HOME = scratch dir. */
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
static const char *ids[9] = { "tape2", "multitap2", "slap2", "reverse2", "pitch2", "gran2", "pingpong", "slapback", "multitap" };
static const char *labels[9] = { "TAPE ECHO", "MULTI-TAP", "SLAPBACK", "REVERSE", "PITCH SHIFT", "GRANULAR", "PING-PONG", "SLAPBACK v1", "MULTI-TAP v1" };
static int nparams(int m) { static const int n[9] = { 9, 9, 6, 6, 7, 12, 4, 4, 4 }; return n[m]; }
static int mixSlot(int m) { return m < 6 ? 7 : 5; }                       /* encoder of MIX on bank A (the first engine's page is TIME x x MIX SYNC TONE) */
static int modeIs(int m) { char a[80], b[80]; snprintf(a, sizeof a, "\"modeLabel\":\"%s\"", labels[m]); snprintf(b, sizeof b, "\"mode\":\"%s\"", ids[m]); return has(a) && has(b); }
static void writeWav(const char *path) {
    FILE *f = fopen(path, "wb"); int n = 96000; unsigned dsz = n * 2, rate = 48000, br = rate * 2; unsigned short one = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < n; i++) { double t = i / 48000.0, s = 0; for (int h = 1; h < 12; h++) s += 0.25 * sin(2 * M_PI * (i < 48000 ? 220 : 440) * h * t) / h; short v = (short)(s * 16000); fwrite(&v, 2, 1, f); }
    fclose(f);
}
static void note(double holdS) { act("deskAuditionDown", "[0,0,false]"); run(holdS); act("deskAuditionUp", "[]"); }

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    act("deskTrack", "[0]"); act("deskMode", "[\"FX\"]");
    act("deskFxType", "[0,\"delay\"]");
    check("DELAY in a fresh slot starts on TAPE ECHO", modeIs(0), NULL, 0);
    check("the MODE list has all nine delays", has("\"id\":\"gran2\"") && has("\"id\":\"pingpong\"") && has("\"label\":\"SLAPBACK v1\"") && has("\"label\":\"MULTI-TAP v1\""), NULL, 0);
    check("the family slot reports both banks", has("\"hasB\":true") && has("\"family\":true"), NULL, 0);

    /* 1. every mode sounds and leaves a tail; wet only (MIX 100) so the dry note can't hide a dead delay */
    double tailRms[9];
    for (int m = 0; m < 9; m++) {
        mode(m); fxknob(0, mixSlot(m), 100);
        check(labels[m], modeIs(m), NULL, 0);
        note(0.5); run(1.4);
        tailRms[m] = rms(0, 36000);
        char nm[100]; snprintf(nm, sizeof nm, "%s sounds and leaves a tail after the note ends", labels[m]);
        check(nm, tailRms[m] > 1e-4, " (rms %.5f)", tailRms[m]);
        run(2.0);
    }
    check("nothing went non-finite", bad == 0, " (%.0f)", bad);

    /* 2. readouts in musicians' units */
    mode(0); check("TAPE ECHO TIME reads in ms and HEADS in head numbers", has("\"readout\":\"268ms\"") && has("\"readout\":\"1+2\""), NULL, 0);
    mode(4); check("PITCH SHIFT reads the interval by name (OCT+)", has("\"readout\":\"OCT+\"") && has("\"readout\":\"STACK\""), NULL, 0);
    mode(5); check("GRANULAR reads FWD / UNISON / ×overlap", has("\"readout\":\"FWD\"") && has("\"readout\":\"UNISON\"") && has("\"readout\":\"×2.0\""), NULL, 0);
    mode(1); check("MULTI-TAP reads its pattern", has("\"readout\":\"EVEN\""), NULL, 0);

    /* 3. every encoder of every mode, both banks, while notes play: finite, bounded */
    for (int m = 0; m < 9; m++) {
        mode(m);
        act("deskAuditionDown", "[0,0,false]");
        for (int bank = 0; bank < 2; bank++) {
            if (bank == 1 && nparams(m) <= 6) break;
            int page = bank ? 12 : 0;
            int top = m < 6 ? 7 : 5;
            for (int s = 2; s <= (m < 6 ? top : 7); s++) {
                if (m < 6 && bank == 1 && s - 2 + 6 >= nparams(m)) continue;
                if (m < 6 && bank == 0 && s - 2 >= nparams(m)) continue;
                if (m >= 6 && s - 2 >= nparams(m) && s != 7) continue;
                double vals[] = { 0, 100, 37, 63 };
                for (int i = 0; i < 4; i++) { fxknob(page, s, vals[i]); run(0.12); }
            }
        }
        act("deskAuditionUp", "[]"); run(0.4);
        /* put MIX / TONE back so the next mode starts sane */
        fxknob(0, mixSlot(m), 100); if (m >= 6) fxknob(0, 7, 50);
    }
    check("every encoder of every mode (both banks) turns while playing, all finite", bad == 0, " (%.0f non-finite)", bad);
    check("and stays bounded", peakAll < 8.0, " (peak %.2f)", peakAll);

    /* 4. the hardware path: re-selecting the slot page flips the bank, and the encoders then address the second six */
    mode(5);
    act("deskMode", "[\"FX\"]"); act("jumpPage", "[0]");
    check("re-selecting the slot page flips to bank B (page label SLOT 1·B)", has("SLOT 1·B") || has("BANK B"), NULL, 0);
    act("encoder", "[2,80]");                                                       /* bank B first slot = FBACK */
    check("an encoder on bank B moves FBACK (7th value)", has("\"values\":[25,55,53,23,0,100,80,"), NULL, 0);
    act("jumpPage", "[0]");
    act("encoder", "[2,25]");                                                       /* bank A first slot = TIME again */
    check("and flipping back addresses TIME again", has("\"values\":[25,55,53,23,0,100,80,"), NULL, 0);
    act("encoder", "[2,60]"); act("encoder", "[2,25]");

    /* 5. SYNC */
    mode(1); act("deskFxSync", "[0]");
    check("SYNC toggles on a family delay (MULTI-TAP)", has("\"synced\":true"), NULL, 0);
    check("…and TIME then reads a division with its time", has("8 · 234ms"), NULL, 0);
    act("deskFxSync", "[0]");
    check("SYNC toggles back to free", has("\"synced\":false"), NULL, 0);

    /* 6. switching under a held note */
    act("deskAuditionDown", "[0,0,false]"); run(0.3);
    for (int r = 0; r < 3; r++) for (int m = 0; m < 9; m++) { mode(m); fxknob(0, mixSlot(m), 60); run(0.15); }
    act("deskAuditionUp", "[]"); run(1.0);
    check("modes switch under a held note (finite, bounded)", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);

    /* 7. beneath every engine, and with the tape machine on */
    int engines[4] = { 0, 20, 50, 64 }; const char *en[4] = { "SUB", "WAVE", "GRAN", "FM" };
    for (int e = 0; e < 4; e++) {
        char a[40]; snprintf(a, sizeof a, "[1,%d]", engines[e]); act("deskEngineSlot", a);
        if (engines[e] == 50) {
            char wav[400]; snprintf(wav, sizeof wav, "%s/delay_gran.wav", getenv("XDG_DATA_HOME")); writeWav(wav);
            act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]");
            char imp[500]; snprintf(imp, sizeof imp, "[\"%s\"]", wav); act("importFile", imp);
            for (int i = 0; i < 600 && !has("\"hasSample\":true"); i++) { run(0.02); usleep(10000); }
            run(0.5); act("deskMode", "[\"FX\"]");
        }
        for (int m = 0; m < 6; m++) {
            mode(m); fxknob(0, 7, 100);
            note(0.6); run(0.8);
            double r = rms(0, 24000);
            char nm[100]; snprintf(nm, sizeof nm, "%s under a %s track sounds and is finite", labels[m], en[e]);
            check(nm, bad == 0 && peakAll < 8.0 && r > 1e-6, " (tail rms %.5f)", r);
            run(1.5);
        }
    }
    act("deskEngineSlot", "[1,0]");
    act("deskTape", "[true]");
    for (int m = 0; m < 6; m++) { mode(m); note(0.5); run(0.8); }
    check("with SR-1 ON every new delay stays finite", bad == 0, " (%.0f)", bad);
    act("deskTape", "[false]");

    /* 8. chains with the new reverbs, both orders */
    act("deskFxType", "[1,\"reverb\"]"); act("deskFxMode", "[1,3]");                /* slot 2: SHIMMER */
    for (int m = 0; m < 6; m++) { mode(m); fxknob(0, 7, 60); note(0.5); run(1.0); }
    check("delay → SHIMMER chain sounds finite for all six delays", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);
    act("deskFxType", "[1,\"none\"]"); act("deskFxType", "[0,\"reverb\"]"); act("deskFxMode", "[0,0]");
    act("deskFxType", "[1,\"delay\"]");
    for (int m = 0; m < 6; m++) { char a[32]; snprintf(a, sizeof a, "[1,%d]", m); act("deskFxMode", a); note(0.5); run(1.0); }
    check("reverb → delay chain sounds finite for all six delays", bad == 0 && peakAll < 8.0, " (peak %.2f)", peakAll);
    act("deskFxType", "[1,\"none\"]"); act("deskFxType", "[0,\"delay\"]"); mode(0);

    /* 9. an FX LFO onto new parameters (bank A and bank B) */
    mode(5); act("deskMap", "[0,0,\"fx\"]"); fxknob(0, 4, 50);                      /* armed: turning DENS assigns it */
    check("an FX LFO maps onto GRANULAR DENS", has("\"target\":\"fx-0-0-DENS\""), NULL, 0);
    fxknob(6, 1, 80); fxknob(6, 0, 70);
    act("deskMap", "[0,1,\"fx\"]"); fxknob(12, 3, 50);                               /* bank B slot 2 = SCATTER */
    check("an FX LFO maps onto a bank-B parameter (SCATTER)", has("\"target\":\"fx-0-0-SCATTER\""), NULL, 0);
    note(0.6); run(2.0);
    check("LFO-modulated grain parameters stay finite", bad == 0, " (%.0f)", bad);

    /* 10. save → load keeps mode and BOTH banks of values */
    mode(5); fxknob(0, 2, 33); fxknob(12, 2, 66); fxknob(12, 3, 44);
    act("deskSlot", "[2]"); act("deskSave", "[]");
    mode(0); fxknob(0, 2, 10);
    act("deskLoad", "[]");
    check("a saved project reloads its delay mode (GRANULAR)", modeIs(5), NULL, 0);
    check("and both banks of values (TIME 33; FBACK 66, SCATTER 44)", has("\"values\":[33,") && has(",66,44,"), NULL, 0);

    /* 11. a project from before the family: delay slot with NO "mode" key must load as PING-PONG, params unchanged */
    mode(6); fxknob(0, 2, 41); fxknob(0, 3, 33);
    act("deskSlot", "[3]"); act("deskSave", "[]");
    char cmd[900];
    snprintf(cmd, sizeof cmd, "python3 -c \"import json,glob,os; p=glob.glob(os.environ['XDG_DATA_HOME']+'/polyharmonicon/Projects/project_4.json')[0]; d=json.load(open(p)); n=0\n"
        "def walk(o):\n global n\n if isinstance(o,dict):\n  if o.get('type')=='delay' and 'mode' in o: del o['mode']; n+=1\n  [walk(v) for v in o.values()]\n elif isinstance(o,list): [walk(v) for v in o]\n"
        "walk(d); json.dump(d,open(p,'w')); print('stripped',n)\"");
    int rc = system(cmd);
    mode(1); act("deskLoad", "[]");
    check("a pre-family project (no delay mode key) loads as PING-PONG", rc == 0 && has("\"modeLabel\":\"PING-PONG\""), " (rc %.0f)", rc);
    check("with its TIME and FBACK intact", has("\"values\":[41,33,"), NULL, 0);
    note(0.5); run(1.5);
    check("and it sounds", bad == 0, " (%.0f non-finite)", bad);

    check("nothing went non-finite overall", bad == 0, " (%.0f)", bad);
    puts(ok ? "DELAY: ALL OK" : "DELAY: FAILED");
    return ok ? 0 : 1;
}
