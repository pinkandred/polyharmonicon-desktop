/* WEB/APP + SYSTEM capture through real PipeWire, driven through the real instrument (live audio: no PH_OFFLINE, the instrument plays into a private null sink).
 * The shell wrapper starts `pw-play` clients on another private null sink; this program finds them in the graph, captures them, and checks what ended up
 * in the library and on the keyboard. Args: <scenario>  where scenario is  app | system | lost | reconnect | self */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <sys/wait.h>
extern int ph_init(void); extern void ph_pump(void);
extern char *ph_call(const char *, const char *); extern char *ph_state(void); extern void ph_free(char *); extern char *ph_meters(void);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
static void wait_s(double s) { for (double t = 0; t < s; t += 0.01) { ph_pump(); usleep(10000); } }
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }
static int has(const char *needle) { char *s = ph_state(); int r = s && strstr(s, needle) != NULL; ph_free(s); return r; }
static char *grab(const char *key, char *out, int cap) { char *s = ph_state(); char *q = s ? strstr(s, key) : NULL; out[0] = 0; if (q) { q += strlen(key); int i = 0; while (q[i] && q[i] != '"' && i < cap - 1) { out[i] = q[i]; i++; } out[i] = 0; } ph_free(s); return out; }
static double num(const char *key) { char *s = ph_state(); char *q = s ? strstr(s, key) : NULL; double v = q ? atof(q + strlen(key)) : -1; ph_free(s); return v; }
static void smp(const char *a) { act("smp", a); wait_s(0.05); }
static int find_source(const char *needle) {                          /* index in the filtered list of the current kind whose label contains needle */
    char *s = ph_state(); char *w = s ? strstr(s, "\"workflow\":{") : NULL; int idx = -1, i = 0;
    if (w) { char *q = strstr(w, "\"sources\":["); if (q) { q += 11; char *end = strstr(q, "],\"selected\"");
        while (q && q < end && (q = strstr(q, "\"label\":\""))) { q += 9; char lab[200]; int k = 0; while (q[k] && q[k] != '"' && k < 199) { lab[k] = q[k]; k++; } lab[k] = 0; if (strstr(lab, needle) && idx < 0) idx = i; i++; } } }
    ph_free(s); return idx;
}
static void refresh(void) { smp("[\"capRefresh\"]"); wait_s(1.0); }
static int find_wait(const char *needle) { for (int i = 0; i < 8; i++) { int idx = find_source(needle); if (idx >= 0) return idx; refresh(); } return -1; }
static void wait_live(double max_s) { for (double t = 0; t < max_s && !has("\"status\":\"LIVE\""); t += 0.1) wait_s(0.1); }
static void setup(void) { act("deskTrack", "[0]"); act("deskEngineSlot", "[1,40]"); act("deskMode", "[\"SOUND\"]"); wait_s(0.3); }
int main(int argc, char **argv) {
    const char *sc = argc > 1 ? argv[1] : "app";
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    setup();
    if (!strcmp(sc, "app")) {
        smp("[\"capKind\",1]"); refresh();
        int idx = find_wait("PHX-APP");
        check("the playing application is listed as a WEB/APP source", idx >= 0, " (index %.0f)", idx);
        char b[80]; snprintf(b, sizeof b, "[\"capSource\",%d]", idx); smp(b);
        smp("[\"capArm\"]"); wait_live(6.0);
        check("capture is LIVE", has("\"status\":\"LIVE\""), NULL, 0);
        smp("[\"capRec\"]"); wait_s(2.0); smp("[\"capRec\"]"); wait_s(0.5);
        check("the take became a library sample from an application", has("\"origin\":\"app\""), NULL, 0);
        check("it is stereo (left and right differ)", has("\"stereo\":true"), NULL, 0);
        check("auto root detection found A (MIDI 69)", has("\"root\":69") && has("\"rootDetected\":true"), NULL, 0);
        check("it was auto-trimmed (non-destructive: full buffer kept, markers set)", num("\"start\":") >= 0 && num("\"frames\":") > 80000, " (frames %.0f)", num("\"frames\":"));
        check("it is assigned to the track and sounding on the keyboard", has("\"hasSample\":true"), NULL, 0);
        smp("[\"capDisarm\"]");
        check("disarm releases the stream", has("\"armed\":false"), NULL, 0);
    } else if (!strcmp(sc, "system")) {
        smp("[\"capKind\",2]"); refresh();
        int idx = find_wait("PHX_CAPSINK");
        check("the test sink is listed as a SYSTEM source", idx >= 0, " (index %.0f)", idx);
        char b[80]; snprintf(b, sizeof b, "[\"capSource\",%d]", idx); smp(b);
        smp("[\"capArm\"]"); wait_live(6.0); check("SYSTEM capture is LIVE", has("\"status\":\"LIVE\""), NULL, 0); smp("[\"capRec\"]"); wait_s(1.5); smp("[\"capRec\"]"); wait_s(0.5);
        { char *w = ph_state(); char *q = w ? strstr(w, "\"message\":\"") : NULL; if (q) printf("%.80s\n", q); q = w ? strstr(w, "\"status\":\"") : NULL; if (q) printf("%.60s\n", q); ph_free(w); }
        check("a SYSTEM take reached the library", has("\"origin\":\"system\""), NULL, 0);
        smp("[\"capDisarm\"]");
    } else if (!strcmp(sc, "lost")) {
        smp("[\"capKind\",1]"); refresh();
        int idx = find_wait("PHX-APP"); char b[80]; snprintf(b, sizeof b, "[\"capSource\",%d]", idx); smp(b);
        smp("[\"capArm\"]"); wait_s(0.8); smp("[\"capRec\"]"); wait_s(1.2);
        printf("READY\n"); fflush(stdout);
        wait_s(3.0);                                                   /* the wrapper kills the player meanwhile */
        check("losing the source is reported (not silently re-routed)", has("SOURCE LOST"), NULL, 0);
        check("the take recorded before the loss is kept", has("\"origin\":\"app\""), NULL, 0);
        check("the session is not recording any more", has("\"recording\":false"), NULL, 0);
        smp("[\"capDisarm\"]");
    } else if (!strcmp(sc, "reconnect")) {
        smp("[\"capKind\",1]"); refresh();
        int idx = find_wait("PHX-APP"); check("a new player appears in the list after a refresh", idx >= 0, " (index %.0f)", idx);
        char b[80]; snprintf(b, sizeof b, "[\"capSource\",%d]", idx); smp(b); smp("[\"capArm\"]"); wait_s(0.8);
        check("re-arming on the new stream is LIVE", has("\"status\":\"LIVE\""), NULL, 0);
        smp("[\"capRec\"]"); wait_s(1.0); smp("[\"capRec\"]"); wait_s(0.4);
        check("and records", has("\"origin\":\"app\""), NULL, 0);
        smp("[\"capDisarm\"]");
    } else if (!strcmp(sc, "auto")) {
        /* workflows C + D: AUTO SAMPLE plays MIDI into a software instrument whose audio arrives through PipeWire */
        smp("[\"capKind\",1]"); int idx = find_wait("PHX-SYNTH"); check("the instrument's audio stream is listed", idx >= 0, " (%.0f)", idx);
        char b[80]; snprintf(b, sizeof b, "[\"capSource\",%d]", idx); smp(b); smp("[\"capArm\"]"); wait_s(0.8);
        check("capture is LIVE", has("\"status\":\"LIVE\""), NULL, 0);
        smp("[\"autoSet\",\"trigger\",16]");     /* 16 = MIDI OUT (tracks 1–16 are 0…15) */ smp("[\"autoSet\",\"dest\",2]"); smp("[\"autoSet\",\"low\",48]"); smp("[\"autoSet\",\"high\",72]"); smp("[\"autoSet\",\"step\",12]");
        smp("[\"autoSet\",\"length\",0.5]"); smp("[\"autoSet\",\"tail\",0.4]"); smp("[\"autoSet\",\"layers\",1]");
        { char *w = ph_state(); char *q = w ? strstr(w, "\"dests\":[") : NULL; if (q) printf("%.160s\n", q); ph_free(w); }
        smp("[\"autoStart\"]");
        for (int i = 0; i < 700 && !has("\"running\":false"); i++) wait_s(0.02);
        { char st[120]; grab("\"auto\":{", st, 1); char *w = ph_state(); char *q = w ? strstr(w, "\"auto\":{") : NULL; if (q) { char *z = strstr(q, "\"status\":\""); if (z) { z += 10; int i = 0; while (z[i] && z[i] != '"' && i < 100) { st[i] = z[i]; i++; } st[i] = 0; printf("auto status: %s\n", st); } } ph_free(w); }
        check("the session finished", has("\"running\":false") && has("3 ZONES"), NULL, 0);
        check("roots are the notes that were sent", has("\"root\":48") && has("\"root\":60") && has("\"root\":72"), NULL, 0);
        check("the zone samples came from the instrument (origin auto)", has("\"origin\":\"auto\""), NULL, 0);
        for (int k = 0; k < 3; k++) { int nt = 48 + 12 * k; char a[80]; snprintf(a, sizeof a, "[\"audition\",%d,0.9]", nt); smp(a); wait_s(0.6); }
        smp("[\"capDisarm\"]");
    } else if (!strcmp(sc, "self")) {
        /* SYSTEM capture of the sink Polyharmonicon itself plays into must be flagged, and APP capture must never offer Polyharmonicon */
        smp("[\"capKind\",2]"); refresh();
        check("a sink that Polyharmonicon plays into is flagged INCLUDES POLYHARMONICON", has("INCLUDES POLYHARMONICON"), NULL, 0);
        smp("[\"capKind\",1]"); refresh();
        check("Polyharmonicon is never offered as a WEB/APP source", !has("\"label\":\"POLYHARMONICON"), NULL, 0);
    }
    printf("CAPTURE %s: %s\n", sc, ok ? "ALL OK" : "FAILED");
    return ok ? 0 : 1;
}
