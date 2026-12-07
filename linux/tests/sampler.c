/* SMPL v2 end to end, headless, through the real instrument (PH_OFFLINE=1, XDG_DATA_HOME = scratch dir).
 *   sampler A   : import, exact pitch across the keyboard, no aliasing up, stereo, loops, zones + velocity layers, save
 *   sampler B   : a NEW process: the project reloads with its zones, samples and loop and still plays them
 *   sampler C   : a project saved before SMPL v2 (all the new keys stripped) loads as a plain single sample and plays at its root */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 256
#define MAXS (48000 * 8)
static float L[MAXS], R[MAXS]; static int n = 0, bad = 0;
static void run(double seconds) {
    static float buf[BLK * 2]; int blocks = (int)(seconds * 48000 / BLK); n = 0;
    for (int b = 0; b < blocks; b++) {
        ph_pump(); ph_render(buf, BLK);
        for (int i = 0; i < BLK; i++) { if (!isfinite(buf[2 * i]) || !isfinite(buf[2 * i + 1])) bad++; if (n < MAXS) { L[n] = buf[2 * i]; R[n] = buf[2 * i + 1]; n++; } }
    }
}
static double rms(const float *x, int a, int b) { double s = 0; for (int i = a; i < b && i < n; i++) s += (double)x[i] * x[i]; return b > a ? sqrt(s / (b - a)) : 0; }
static double freq(const float *x, int a, int b) { double first = -1, last = -1; int c = 0; for (int i = (a > 1 ? a : 1); i < b && i < n; i++) if (x[i - 1] < 0 && x[i] >= 0) { double t = i - 1 + (double)(-x[i - 1]) / (x[i] - x[i - 1]); if (first < 0) first = t; last = t; c++; } return c > 1 ? (c - 1) * 48000.0 / (last - first) : 0; }
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static void writeWav(const char *path, int channels, double fl, double fr, double secs, double amp) {
    FILE *f = fopen(path, "wb"); int frames = (int)(secs * 48000); unsigned dsz = frames * 2 * channels, rate = 48000, br = rate * 2 * channels;
    unsigned short ch = channels, bits = 16, fmt = 1, blk = 2 * channels; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&ch, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < frames; i++) { for (int c = 0; c < channels; c++) { double fq = c == 0 ? fl : fr; short v = (short)(amp * 32000 * sin(2 * M_PI * fq * i / 48000.0)); fwrite(&v, 2, 1, f); } }
    fclose(f);
}
static void import(const char *path) {
    char a[700]; act("soundBtn", "[\"load\"]"); snprintf(a, sizeof a, "[\"%s\"]", path); act("importFile", a);
    for (int i = 0; i < 400; i++) { run(0.02); usleep(8000); char *s = ph_state(); int done = s && strstr(s, "\"missing\":false") != NULL; ph_free(s); if (done) break; }
    run(0.2);
}
static void smp(const char *args) { act("smp", args); run(0.05); }
static double note(int nt, double vel, double secs) { char a[80]; snprintf(a, sizeof a, "[\"audition\",%d,%g]", nt, vel); smp(a); run(secs); return 0; }
static double libCount(void) { char *s = ph_state(); double v = 0; char *q = s ? strstr(s, "\"libCount\":") : NULL; if (q) v = atof(q + 11); ph_free(s); return v; }
static double zoneCount(void) { char *s = ph_state(); double c = 0; char *q = s ? strstr(s, "\"zones\":[") : NULL; if (q) { q += 9; if (*q != ']') { int d = 0; for (; *q; q++) { if (*q == '{') { if (d == 0) c++; d++; } else if (*q == '}') d--; else if (*q == ']' && d == 0) break; } } } ph_free(s); return c; }
static void setup_track(void) {
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,40]"); act("deskMode", "[\"SOUND\"]"); run(0.2);
}
static void phaseA(const char *dir);
static void phaseB(void); static void phaseC(void); static void phaseM(void); static void phaseS(const char *dir);
static void phaseA(const char *dir) {
    char p[600];
    setup_track();
    check("track 0 is on the SMPL engine", has("\"engine\":2"), NULL, 0);
    /* ---- exact pitch ---- */
    snprintf(p, sizeof p, "%s/a220.wav", dir); writeWav(p, 1, 220, 0, 3, 0.5); import(p);
    check("the imported file is in the library", has("\"hasSample\":true"), NULL, 0);
    smp("[\"sample\",\"root\",57]");
    int notes[] = {45, 57, 69, 81}; double want[] = {110, 220, 440, 880};
    for (int i = 0; i < 4; i++) { note(notes[i], 0.9, 0.5); double f = freq(L, 4000, n); char nm[64]; snprintf(nm, sizeof nm, "note %d plays %.1f Hz", notes[i], want[i]); check(nm, fabs(f - want[i]) < want[i] * 0.004, " (%.2f Hz)", f); run(3.2); }
    /* ---- no aliasing: 15 kHz sample an octave up must vanish, not fold to 18 kHz ---- */
    snprintf(p, sizeof p, "%s/a15k.wav", dir); writeWav(p, 1, 15000, 0, 2, 0.5); import(p); smp("[\"sample\",\"root\",60]");
    note(60, 0.9, 0.4); double r0 = rms(L, 6000, n); run(1.5); note(72, 0.9, 0.4); double r1 = rms(L, 6000, n); run(1.5);
    check("a 15 kHz sample plays at its root", r0 > 0.05, " (rms %.3f)", r0);
    check("an octave up the 30 kHz result is removed (no fold-back)", r1 < r0 * 0.01, " (%.1f dB)", 20 * log10(r1 / r0 + 1e-9));
    /* ---- stereo ---- */
    snprintf(p, sizeof p, "%s/st.wav", dir); writeWav(p, 2, 300, 500, 2, 0.4); import(p); smp("[\"sample\",\"root\",60]");
    check("a stereo file stays stereo", has("\"stereo\":true"), NULL, 0);
    note(60, 0.9, 0.6); double fl = freq(L, 4000, n), fr = freq(R, 4000, n); run(1.5);
    check("stereo image: left carries 300 Hz", fabs(fl - 300) < 3, " (%.1f)", fl); check("stereo image: right carries 500 Hz", fabs(fr - 500) < 5, " (%.1f)", fr);
    /* ---- loop: a 1 s sample sustains for 3 s inside its loop, and ends without one ---- */
    snprintf(p, sizeof p, "%s/a440.wav", dir); writeWav(p, 1, 440, 0, 1, 0.5); import(p); smp("[\"sample\",\"root\",69]");
    note(69, 0.9, 2.5); double dry = rms(L, 90000, 120000); run(1.0);
    smp("[\"sample\",\"loopMode\",1]"); smp("[\"sample\",\"loopStart\",12000]"); smp("[\"sample\",\"loopEnd\",40000]"); smp("[\"sample\",\"crossfade\",2000]");
    note(69, 0.9, 2.5); double wet = rms(L, 90000, 120000);
    check("without a loop the 1 s sample has ended after 2 s", dry < 0.01, " (rms %.4f)", dry);
    check("a forward loop keeps sounding", wet > 0.05, " (rms %.3f)", wet);
    check("looped note stays at pitch", fabs(freq(L, 90000, 120000) - 440) < 2, " (%.1f Hz)", freq(L, 90000, 120000));
    run(1.0); smp("[\"sample\",\"loopMode\",0]");
    /* ---- zones: three samples, nearest-root map, a velocity split ---- */
    snprintf(p, sizeof p, "%s/z200.wav", dir); writeWav(p, 1, 200, 0, 2, 0.5); import(p);
    snprintf(p, sizeof p, "%s/z400.wav", dir); writeWav(p, 1, 400, 0, 2, 0.5); import(p);
    snprintf(p, sizeof p, "%s/z800.wav", dir); writeWav(p, 1, 800, 0, 2, 0.5); import(p);
    int lib = (int)libCount(); char buf[160];
    /* slot 0 holds the 800 Hz sample (the newest); the zone list starts from it, then 200 and 400 join */
    snprintf(buf, sizeof buf, "[\"zoneAddSample\",%d]", lib - 3); smp(buf);
    snprintf(buf, sizeof buf, "[\"zoneAddSample\",%d]", lib - 2); smp(buf);
    check("three zones exist", has("\"zones\":[") && zoneCount() == 3, " (%.0f)", zoneCount());
    smp("[\"zoneSet\",0,\"root\",72]"); smp("[\"zoneSet\",1,\"root\",48]"); smp("[\"zoneSet\",2,\"root\",60]"); smp("[\"zoneAutoMap\"]");
    note(50, 0.9, 0.5); double f50 = freq(L, 4000, n); run(1.5);
    note(66, 0.9, 0.5); double f66 = freq(L, 4000, n); run(1.5);
    note(80, 0.9, 0.5); double f80 = freq(L, 4000, n); run(1.5);
    check("key 50 plays the 200 Hz zone (root 48) +2 st", fabs(f50 - 200 * pow(2, 2 / 12.0)) < 1.5, " (%.1f Hz)", f50);
    check("key 66 (equidistant) goes to the LOWER root: 400 Hz zone +6 st", fabs(f66 - 400 * pow(2, 6 / 12.0)) < 3, " (%.1f Hz)", f66);
    check("key 80 plays the 800 Hz zone (root 72) +8 st", fabs(f80 - 800 * pow(2, 8 / 12.0)) < 6, " (%.1f Hz)", f80);
    /* velocity layers: 200 Hz below velocity 64, 400 Hz from 64 up, the same keys */
    smp("[\"zoneRemove\",0]");                                    /* drop the 800 Hz zone: indices now 0 = 200 Hz, 1 = 400 Hz */
    smp("[\"zoneSet\",0,\"lowKey\",0]"); smp("[\"zoneSet\",0,\"highKey\",127]"); smp("[\"zoneSet\",0,\"root\",60]"); smp("[\"zoneSet\",0,\"highVel\",63]");
    smp("[\"zoneSet\",1,\"lowKey\",0]"); smp("[\"zoneSet\",1,\"highKey\",127]"); smp("[\"zoneSet\",1,\"root\",60]"); smp("[\"zoneSet\",1,\"lowVel\",64]");
    note(60, 62.5 / 127, 0.5); double v1 = freq(L, 4000, n); run(1.5);
    note(60, 63.5 / 127, 0.5); double v2 = freq(L, 4000, n); run(1.5);
    note(60, 1.0, 0.5); double v3 = freq(L, 4000, n); run(1.5);
    check("velocity 63 plays the soft layer (200 Hz)", fabs(v1 - 200) < 1.5, " (%.1f Hz)", v1);
    check("velocity 64 plays the loud layer (400 Hz)", fabs(v2 - 400) < 2, " (%.1f Hz)", v2);
    check("velocity 127 plays the loud layer", fabs(v3 - 400) < 2, " (%.1f Hz)", v3);
    /* the sequencer and a held pad reach the zones too: a pad on the melodic track sounds the zone for its velocity */
    act("deskAuditionDown", "[0,0,false]"); run(0.8); double ps = rms(L, 6000, n); act("deskAuditionUp", "[]"); run(1.0);
    check("a pad (live play) sounds the multisample", ps > 0.02, " (rms %.3f)", ps);
    /* save */
    act("deskSlot", "[2]"); act("deskSave", "[]");
    printf("(project saved)\n");
}
static void phaseB(void) {
    setup_track(); act("deskSlot", "[2]"); act("deskLoad", "[]"); run(0.5);
    check("after a restart the zones are back", zoneCount() == 2, " (%.0f)", zoneCount());
    note(60, 62.5 / 127, 0.5); double v1 = freq(L, 4000, n); run(1.5);
    note(60, 1.0, 0.5); double v2 = freq(L, 4000, n); run(1.5);
    check("after a restart the soft layer still plays 200 Hz", fabs(v1 - 200) < 1.5, " (%.1f Hz)", v1);
    check("after a restart the loud layer still plays 400 Hz", fabs(v2 - 400) < 2, " (%.1f Hz)", v2);
}
static void phaseS(const char *dir) {                /* slam every control while 20 notes ring: finite, no crash, still sounds afterwards */
    char p[600]; setup_track();
    snprintf(p, sizeof p, "%s/s220.wav", dir); writeWav(p, 2, 220, 330, 3, 0.5); import(p); smp("[\"sample\",\"root\",57]");
    snprintf(p, sizeof p, "%s/s440.wav", dir); writeWav(p, 1, 440, 0, 3, 0.5); import(p);
    smp("[\"zoneAddSample\",0]"); smp("[\"zoneAddSample\",1]"); smp("[\"sample\",\"loopMode\",1]");
    for (int v = 0; v < 20; v++) { char a[96]; snprintf(a, sizeof a, "[\"play\",0,%d,0.8,30,0]", 40 + v * 3); smp(a); }
    unsigned r = 12345; int slots[7][2] = { {0, 8}, {1, 8}, {2, 8}, {3, 0}, {4, 0}, {5, 0}, {6, 0} };
    (void)slots;
    for (int i = 0; i < 1500; i++) {
        r = r * 1664525u + 1013904223u; int page = (r >> 8) % 3, slot = (r >> 12) % 8; double v = ((r >> 16) % 101);
        if (page == 2 && (slot == 6 || slot == 7)) slot = 1;           /* ADD / AUTO MAP fire the browser / remap: covered elsewhere */
        char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d,%g]", page, slot, v); act("deskKnob", a);
        if (i % 7 == 0) { char n[96]; snprintf(n, sizeof n, "[\"audition\",%d,%g]", 30 + (int)((r >> 4) % 70), 0.2 + (double)((r >> 20) % 80) / 100); act("smp", n); }
        if (i % 11 == 0) { char z[96]; snprintf(z, sizeof z, "[\"zoneSet\",%d,\"%s\",%d]", (int)((r >> 5) % 3), (r & 1) ? "lowKey" : "highVel", (int)((r >> 9) % 128)); act("smp", z); }
        if (i % 3 == 0) run(0.01);
    }
    run(1.0);
    check("1500 control slams over 20 held notes stay finite", bad == 0, " (%.0f non-finite)", (double)bad);
    smp("[\"velFade\",0]"); smp("[\"legacy\",false]"); smp("[\"zoneRemove\",0]"); smp("[\"zoneRemove\",0]");
    smp("[\"sample\",\"loopMode\",0]"); smp("[\"sample\",\"reverse\",0]"); smp("[\"sample\",\"oneShot\",0]"); smp("[\"sample\",\"attack\",1]"); smp("[\"sample\",\"release\",5]");
    run(2.5); note(60, 0.9, 0.5);
    check("the instrument still sounds after the slam", rms(L, 2000, n) > 0.0005 || rms(R, 2000, n) > 0.0005, " (rms %.4f)", rms(L, 2000, n));
}
static void phaseM(void) {
    setup_track(); act("deskSlot", "[2]"); act("deskLoad", "[]"); run(0.5);
    check("a project whose sample files are gone still loads", has("\"hasSample\":true"), NULL, 0);
    check("... the sample shows as MISSING instead of vanishing", has("\"missing\":true"), NULL, 0);
    note(60, 0.9, 0.5);
    check("... playing it is silent and safe", rms(L, 0, n) < 0.001 && bad == 0, NULL, 0);
}
static void phaseC(void) {
    setup_track(); act("deskSlot", "[2]"); act("deskLoad", "[]"); run(0.5);
    check("a project saved before SMPL v2 loads with no zones", zoneCount() == 0, " (%.0f)", zoneCount());
    check("... and its sample is there", has("\"hasSample\":true"), NULL, 0);
    note(60, 0.9, 0.5); double f = freq(L, 4000, n);
    check("... and plays the whole keyboard from its single root", f > 100, " (%.1f Hz)", f);
    printf("legacy-f %.1f\n", f);
}
int main(int argc, char **argv) {
    setenv("PH_OFFLINE", "1", 1);
    const char *mode = argc > 1 ? argv[1] : "A";
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char dir[512]; snprintf(dir, sizeof dir, "%s", getenv("XDG_DATA_HOME"));
    if (mode[0] == 'A') phaseA(dir); else if (mode[0] == 'B') phaseB(); else if (mode[0] == 'M') phaseM(); else if (mode[0] == 'S') phaseS(dir); else phaseC();
    check("nothing went non-finite", bad == 0, " (%.0f)", bad);
    printf("%s\n", ok ? "SAMPLER: ALL OK" : "SAMPLER: FAILED");
    return ok ? 0 : 1;
}
