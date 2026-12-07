/* Engine selection is authoritative for the sampler (headless, real instrument, PH_OFFLINE=1, XDG_DATA_HOME = scratch dir).
 *   mode A : an assigned sample never plays under SUB / WAVE / FM / GRAN / MIDI (pads, sequencer, direct play, ARP, STRUM); back on SMPL it plays again;
 *            leaving SMPL while a looped sample sounds releases it; CLEAR unassigns without touching the library or the WAV; a shared sample and a MULTI map survive; save
 *   mode B : a NEW process: the cleared track is still empty, the library still holds the sample, the WAV is still on disk
 * "Sampler trigger count" = melodic note-ons that reached the sampler on the render thread (played or dropped), read from the instrument state. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
#include <dirent.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 256
#define MAXS (48000 * 6)
static float L[MAXS]; static int n = 0, bad = 0, ok = 1, paced = 0;
static void run(double seconds) {
    static float buf[BLK * 2]; int blocks = (int)(seconds * 48000 / BLK); n = 0;
    for (int b = 0; b < blocks; b++) {
        ph_pump(); ph_render(buf, BLK); if (paced) usleep(5300);
        for (int i = 0; i < BLK; i++) { if (!isfinite(buf[2 * i]) || !isfinite(buf[2 * i + 1])) bad++; if (n < MAXS) L[n++] = buf[2 * i]; }
    }
}
/* the sequencer / ARP step clock is serviced by the main-thread pump in real time: paced runs for anything that needs steps to advance */
static void runp(double seconds) { paced = 1; run(seconds); paced = 0; }
static double peak(int a, int b) { double p = 0; for (int i = a; i < b && i < n; i++) if (fabs(L[i]) > p) p = fabs(L[i]); return p; }
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static void smp(const char *args) { act("smp", args); run(0.05); }
static void knob(int page, int slot, double v) { char a[96]; snprintf(a, sizeof a, "[\"SOUND\",%d,%d,%g]", page, slot, v); act("deskKnob", a); }
static void writeWav(const char *path, double fq, double secs, double amp) {
    FILE *f = fopen(path, "wb"); int frames = (int)(secs * 48000); unsigned dsz = frames * 2, rate = 48000, br = rate * 2; unsigned short ch = 1, bits = 16, fmt = 1, blk = 2; unsigned fsz = 16, tot = 36 + dsz;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&ch, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f);
    for (int i = 0; i < frames; i++) { short v = (short)(amp * 32000 * sin(2 * M_PI * fq * i / 48000.0)); fwrite(&v, 2, 1, f); }
    fclose(f);
}
static void import(const char *path) {
    char a[700]; act("soundBtn", "[\"load\"]"); snprintf(a, sizeof a, "[\"%s\"]", path); act("importFile", a);
    for (int i = 0; i < 400; i++) { run(0.02); usleep(8000); if (has("\"missing\":false")) break; }
    run(0.2);
}
/* the sampler-trigger counter of one track, from the instrument state */
static int trig(int track) {
    char *s = ph_state(); char *q = s ? strstr(s, "\"samplerTriggers\":[") : NULL; int v = -1;
    if (q) { q += 19; for (int i = 0; i <= track; i++) { v = atoi(q); q = strchr(q, ','); if (!q) break; q++; } }
    ph_free(s); return v;
}
static double libCount(void) { char *s = ph_state(); double v = 0; char *q = s ? strstr(s, "\"libCount\":") : NULL; if (q) v = atof(q + 11); ph_free(s); return v; }
static double zoneCount(void) { char *s = ph_state(); double c = 0; char *q = s ? strstr(s, "\"zones\":[") : NULL; if (q) { q += 9; if (*q != ']') { int d = 0; for (; *q; q++) { if (*q == '{') { if (d == 0) c++; d++; } else if (*q == '}') d--; else if (*q == ']' && d == 0) break; } } } ph_free(s); return c; }
static int wavFiles(const char *dir) {
    char p[600]; snprintf(p, sizeof p, "%s/polyharmonicon/Samples", dir); DIR *d = opendir(p); if (!d) return 0; int c = 0; struct dirent *e;
    while ((e = readdir(d))) if (strstr(e->d_name, ".wav")) c++; closedir(d); return c;
}
static void select_engine(int track, int slot) { char a[40]; snprintf(a, sizeof a, "[%d]", track); act("deskTrack", a); snprintf(a, sizeof a, "[1,%d]", slot); act("deskEngineSlot", a); act("deskMode", "[\"SOUND\"]"); run(0.15); }

/* every way a note reaches a melodic track; returns the sampler triggers it caused. `peakOut` = loudest output while they played. */
static double g_peak;
static int fire_all(int track, int arpPage, int seqPlayable) {
    int c0 = trig(track); g_peak = 0;
    /* pad (live play) */
    act("deskAuditionDown", "[0,0,false]"); run(0.6); g_peak = fmax(g_peak, peak(2000, n)); act("deskAuditionUp", "[]"); run(1.2);
    if (getenv("ROUTE_DEBUG")) printf("  pad -> %d\n", trig(track) - c0);
    /* direct play (the path MIDI input and the tests use) */
    smp("[\"play\",0,60,0.9,0.3,0]"); run(0.6); g_peak = fmax(g_peak, peak(2000, n)); run(1.0);
    if (getenv("ROUTE_DEBUG")) printf("  +play -> %d\n", trig(track) - c0);
    /* sequencer */
    if (seqPlayable) {
        act("deskSeqLen", "[16]"); act("deskNoteSet", "[-1,-1,0,2,0,4,-1,-1]");
        act("play", "[]"); runp(1.4); g_peak = fmax(g_peak, peak(2000, n)); act("stop", "[]"); run(0.6);
        act("deskNoteClear", "[5,0]");
    }
    if (getenv("ROUTE_DEBUG")) printf("  +seq -> %d\n", trig(track) - c0);
    /* ARP: a held pad is captured by the arp while the transport runs, then dealt out */
    if (arpPage >= 0) {
        knob(arpPage, 0, 12);
        act("play", "[]"); runp(0.2); act("deskAuditionDown", "[0,0,false]"); runp(1.0); g_peak = fmax(g_peak, peak(2000, n));
        act("deskAuditionUp", "[]"); run(0.3); act("stop", "[]"); run(0.6);
        knob(arpPage, 0, 0);
    }
    return trig(track) - c0;
}
static void phaseA(const char *dir) {
    char p[600];
    select_engine(0, 0); select_engine(0, 40);                       /* SMPL */
    check("track 0 is on SMPL", has("\"engine\":2"), NULL, 0);
    snprintf(p, sizeof p, "%s/route440.wav", dir); writeWav(p, 440, 3, 0.5); import(p); smp("[\"sample\",\"root\",69]");
    check("1. the imported sample is assigned", has("\"hasSample\":true"), NULL, 0);
    int d = fire_all(0, 5, 1);
    check("1. SMPL: pad, direct play, sequencer and ARP all reach the sampler", d >= 4, " (%.0f triggers)", d);
    check("1. SMPL: and it sounds", g_peak > 0.05, " (peak %.3f)", g_peak);
    /* 2-6: engines with the sample still assigned */
    struct { const char *name; int slot, arp; } eng[] = { {"2. SUB (ANALOG)", 0, 3}, {"3. WAVE (FLOW)", 25, 4}, {"4. FM (PRISM)", 64, 6}, {"5. GRAN (QUANTA)", 50, 5}, {"6. MIDI", 92, 1} };
    for (int e = 0; e < 5; e++) {
        select_engine(0, eng[e].slot);
        check(eng[e].name, has("\"hasSample\":true"), " ... the sample stays assigned", 0);
        int dd = fire_all(0, eng[e].arp, e < 4 ? 1 : 0);
        char nm[120]; snprintf(nm, sizeof nm, "%s: pad / play / sequencer / ARP -> sampler triggers", eng[e].name); check(nm, dd == 0, " (%.0f)", dd);
        if (e == 0 || e == 1 || e == 2) { snprintf(nm, sizeof nm, "%s: its own engine plays", eng[e].name); check(nm, g_peak > 0.02, " (peak %.3f)", g_peak); }
    }
    /* 7: back on SMPL */
    select_engine(0, 40);
    check("7. back on SMPL the assignment is intact", has("\"hasSample\":true"), NULL, 0);
    d = fire_all(0, 5, 1);
    check("7. back on SMPL the sample plays again", d >= 4 && g_peak > 0.05, " (%.0f triggers)", d);
    /* STRUM on a chord track (type chord, engine switched under it) */
    act("deskTrack", "[3]"); act("deskEngineSlot", "[1,40]"); snprintf(p, sizeof p, "%s/route440.wav", dir); import(p);
    int c0 = trig(3); act("stripTouch", "[0.5,true]"); run(0.4); act("stripTouch", "[0.3,false]"); run(0.4); act("stripEnd", "[]"); run(0.6);
    check("STRUM on SMPL reaches the sampler", trig(3) - c0 >= 1, " (%.0f)", trig(3) - c0);
    act("deskEngineSlot", "[1,0]"); run(0.2); c0 = trig(3); double pk;
    act("stripTouch", "[0.5,true]"); run(0.4); act("stripTouch", "[0.3,false]"); run(0.4); pk = peak(1000, n); act("stripEnd", "[]"); run(0.8);
    check("STRUM on SUB: sampler triggers stay 0", trig(3) - c0 == 0, " (%.0f)", trig(3) - c0);
    check("STRUM on SUB: the synth plays", pk > 0.02, " (peak %.3f)", pk);
    act("deskEngineSlot", "[1,50]"); run(0.2); c0 = trig(3);
    act("stripTouch", "[0.5,true]"); run(0.4); act("stripTouch", "[0.3,false]"); run(0.4); act("stripEnd", "[]"); run(0.8);
    check("STRUM on GRAN: sampler triggers stay 0", trig(3) - c0 == 0, " (%.0f)", trig(3) - c0);
    act("deskEngineSlot", "[1,0]");
    /* switching away from SMPL while a looped sample is sounding: it releases, nothing hangs, nothing new triggers */
    act("deskTrack", "[0]"); select_engine(0, 40);
    smp("[\"sample\",\"loopMode\",1]"); smp("[\"sample\",\"loopStart\",12000]"); smp("[\"sample\",\"loopEnd\",40000]"); smp("[\"sample\",\"crossfade\",2000]");
    smp("[\"play\",0,69,0.9,30,0]"); smp("[\"play\",0,72,0.9,30,0]"); run(0.8);
    double live = peak(4000, n); c0 = trig(0);
    select_engine(0, 0); run(2.5); double after = peak(n - 4000, n);
    check("a held, looped sample is sounding before the switch", live > 0.05, " (peak %.3f)", live);
    check("switching to SUB releases it: no hanging sample voice", after < 0.002, " (peak after 2.5 s %.5f)", after);
    check("switching away triggers nothing", trig(0) == c0, NULL, 0);
    for (int k = 0; k < 6; k++) { select_engine(0, 40); smp("[\"play\",0,69,0.9,30,0]"); run(0.15); select_engine(0, k % 2 ? 25 : 64); run(0.1); }   /* rapid flips under held notes */
    run(2.5); check("rapid engine flips under held notes leave nothing sounding", peak(n - 4000, n) < 0.002, " (peak %.5f)", peak(n - 4000, n));
    smp("[\"sample\",\"loopMode\",0]");
    /* sample referenced elsewhere: track 1 maps the same library sample as a zone */
    act("deskTrack", "[1]"); select_engine(1, 40); smp("[\"zoneAddSample\",0]");
    check("track 1 uses the same library sample (1 zone)", zoneCount() == 1, " (%.0f)", zoneCount());
    double lib0 = libCount(); int w0 = wavFiles(dir);
    act("deskTrack", "[0]"); select_engine(0, 40);
    /* 8: CLEAR */
    act("soundBtn", "[\"clear\"]"); run(0.2);
    check("8. CLEAR: track 0 has no sample", has("\"hasSample\":false"), NULL, 0);
    c0 = trig(0); smp("[\"play\",0,69,0.9,0.5,0]"); run(0.8); act("deskAuditionDown", "[0,0,false]"); run(0.6); double pc = peak(1000, n); act("deskAuditionUp", "[]"); run(0.8);
    check("8. CLEAR: the pad plays nothing on SMPL", pc < 0.002, " (peak %.5f)", pc);
    check("8. CLEAR: no sample voice triggered", trig(0) == c0, " (%.0f)", trig(0) - c0);
    check("10. CLEAR keeps the sample in the library", libCount() == lib0, " (%.0f)", libCount());
    check("10. CLEAR keeps the WAV on disk", wavFiles(dir) == w0 && w0 >= 1, " (%.0f files)", wavFiles(dir));
    act("deskTrack", "[1]"); select_engine(1, 40);
    c0 = trig(1); smp("[\"play\",1,69,0.9,0.5,0]"); run(0.8);
    check("11. the sample on track 1 is intact and plays", trig(1) - c0 >= 1 && peak(1000, n) > 0.05, " (peak %.3f)", peak(1000, n));
    /* CLEAR on a MULTI map removes only the selected zone */
    smp("[\"zoneAddSample\",0]"); check("track 1 maps two zones", zoneCount() == 2, " (%.0f)", zoneCount());
    act("soundBtn", "[\"clear\"]"); run(0.2);
    check("CLEAR on a MULTI map drops only the selected zone", zoneCount() == 1 && has("\"hasSample\":true"), " (%.0f zones)", zoneCount());
    act("soundBtn", "[\"clear\"]"); run(0.2);
    check("CLEAR on the last zone empties the track", zoneCount() == 0 && has("\"hasSample\":false"), " (%.0f zones)", zoneCount());
    check("... and the WAV is still there", wavFiles(dir) == w0, NULL, 0);
    /* 9: save (track 0 cleared, track 1 cleared) -> reload in the same process, then mode B in a new one */
    act("deskTrack", "[0]"); act("deskSlot", "[2]"); act("deskSave", "[]"); run(0.3);
    act("deskLoad", "[]"); run(0.5); act("deskTrack", "[0]"); select_engine(0, 40);
    check("9. CLEAR -> save -> reload: still empty", has("\"hasSample\":false"), NULL, 0);
    printf("(project saved, library %.0f, wav %d)\n", libCount(), wavFiles(dir));
}
static void phaseB(const char *dir) {
    act("deskSlot", "[2]"); act("deskLoad", "[]"); run(0.5); act("deskTrack", "[0]"); select_engine(0, 40);
    check("9. after a restart the cleared track is still empty", has("\"hasSample\":false"), NULL, 0);
    int c0 = trig(0); smp("[\"play\",0,69,0.9,0.5,0]"); run(0.8);
    check("9. ... and plays nothing", trig(0) == c0 && peak(1000, n) < 0.002, NULL, 0);
    check("10. after a restart the WAV is still on disk", wavFiles(dir) >= 1, " (%.0f)", wavFiles(dir));
    check("10. ... and the library still lists the sample", libCount() >= 1, " (%.0f)", libCount());
}
int main(int argc, char **argv) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    char dir[512]; snprintf(dir, sizeof dir, "%s", getenv("XDG_DATA_HOME"));
    if (argc > 1 && argv[1][0] == 'B') phaseB(dir); else phaseA(dir);
    check("nothing went non-finite", bad == 0, " (%.0f)", bad);
    printf("%s\n", ok ? "SAMPLE ROUTING: ALL OK" : "SAMPLE ROUTING: FAILED");
    return ok ? 0 : 1;
}
