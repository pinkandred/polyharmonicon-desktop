/* Sample routing + CLEAR through the real audio path (no PH_OFFLINE): the PipeWire stream "polyharmonicon" pulls the render thread, sample_routing_pipewire.sh
 * points it at a private null sink and records that sink. The program plays the original bug workflow with pads held for 1.5 s each, with silence between:
 *   R1 SMPL (sample plays) · R2 ANALOG (no sample under it) · R3 FM · R4 GRAN/QUANTA · R5 back on SMPL (sample again)
 *   R6 a held, looped sample while the engine is switched to ANALOG (the sample must release, not hang)
 *   then CLEAR on SMPL → pad → silence → save → reload → pad → still silence.
 * The recording must hold exactly six sounding regions; the script checks the sample's tone is in R1/R5 and absent from R2/R3.
 * argv[1] = sample wav (1000 Hz tone, root C4). Prints ok / FAIL lines and "PW: ALL OK". */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <unistd.h>
#include <time.h>
extern int ph_init(void); extern void ph_shutdown(void); extern void ph_pump(void);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern char *ph_audio_error(void);
extern int ph_audio_streaming(void); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static int ok = 1;
static void check(const char *name, int cond, const char *detail) { printf("%s %s%s%s\n", cond ? "ok  " : "FAIL", name, detail ? "  " : "", detail ? detail : ""); if (!cond) ok = 0; }
static void wait(double s) { double t0 = now(); while (now() - t0 < s) { ph_pump(); usleep(5000); } }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static int trig(int track) {
    char *s = ph_state(); char *q = s ? strstr(s, "\"samplerTriggers\":[") : NULL; int v = -1;
    if (q) { q += 19; for (int i = 0; i <= track; i++) { v = atoi(q); q = strchr(q, ','); if (!q) break; q++; } }
    ph_free(s); return v;
}
static void engine(int slot) { char a[40]; snprintf(a, sizeof a, "[1,%d]", slot); act("deskEngineSlot", a); wait(0.2); }
static int pad(const char *label) {                 /* one pad held 1.5 s; returns the sampler triggers it caused */
    int c0 = trig(0); printf("MARK %s\n", label); fflush(stdout);
    act("deskAuditionDown", "[0,0,false]"); wait(1.5); act("deskAuditionUp", "[]"); wait(1.2);
    return trig(0) - c0;
}
int main(int argc, char **argv) {
    unsetenv("PH_OFFLINE");
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    wait(0.5);
    check("the PipeWire stream is up", ph_audio_streaming() == 1, NULL);
    char *er = ph_audio_error(); check("no audio error", er == NULL || er[0] == 0, er); ph_free(er);
    act("deskTrack", "[0]"); act("deskEngineSlot", "[1,40]"); act("deskMode", "[\"SOUND\"]");
    act("soundBtn", "[\"load\"]"); char imp[600]; snprintf(imp, sizeof imp, "[\"%s\"]", argv[1]); act("importFile", imp);
    for (int i = 0; i < 100 && !has("\"missing\":false"); i++) wait(0.05);
    wait(0.3); act("smp", "[\"sample\",\"root\",60]"); wait(0.1);
    check("a sample is recorded/assigned on the SMPL track", has("\"hasSample\":true"), NULL);
    int d;
    d = pad("R1 SMPL");              check("R1 SMPL: the sampler received the note", d >= 1, NULL);
    engine(0);                       check("the sample stays assigned under ANALOG", has("\"hasSample\":true"), NULL);
    d = pad("R2 ANALOG");            check("R2 ANALOG: the sampler received nothing", d == 0, NULL);
    engine(64);
    d = pad("R3 FM");                check("R3 FM: the sampler received nothing", d == 0, NULL);
    engine(50);
    d = pad("R4 GRAN");              check("R4 GRAN/QUANTA: the SMPL sampler received nothing", d == 0, NULL);
    engine(40);
    d = pad("R5 SMPL again");        check("R5 back on SMPL: the sample plays again", d >= 1, NULL);
    /* a held looped sample, engine switched while it sounds */
    act("smp", "[\"sample\",\"loopMode\",1]"); act("smp", "[\"sample\",\"loopStart\",12000]"); act("smp", "[\"sample\",\"loopEnd\",40000]"); wait(0.2);
    printf("MARK R6 held loop, ANALOG at +1.0 s\n"); fflush(stdout);
    act("smp", "[\"play\",0,60,0.9,30,0]"); wait(1.0); engine(0); int c6 = trig(0); wait(2.5);
    check("R6 switching to ANALOG released the held sample (no new triggers)", trig(0) == c6, NULL);
    engine(40); act("smp", "[\"sample\",\"loopMode\",0]"); wait(0.2);
    /* CLEAR, then silence, then save / reload */
    act("soundBtn", "[\"clear\"]"); wait(0.3);
    check("CLEAR: the track has no sample", has("\"hasSample\":false"), NULL);
    d = pad("CLEARED pad (must be silent)");   check("CLEARED: the sampler received nothing", d == 0, NULL);
    act("deskSlot", "[2]"); act("deskSave", "[]"); wait(0.4); act("deskLoad", "[]"); wait(0.6);
    act("deskTrack", "[0]"); engine(40);
    check("save -> reload: the track is still empty", has("\"hasSample\":false"), NULL);
    d = pad("RELOADED pad (must be silent)");  check("reloaded: the sampler received nothing", d == 0, NULL);
    check("the stream is still up", ph_audio_streaming() == 1, NULL);
    ph_shutdown();
    puts(ok ? "PW: ALL OK" : "PW: FAILED");
    return ok ? 0 : 1;
}
