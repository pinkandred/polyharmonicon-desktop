/* The desktop actions, heard: 16 drum voices, pitch audition (scale + chromatic), roll notes at the right pitch and length,
 * and micro-timing. Offline (PH_OFFLINE=1) but paced in real time, because the sequencer follows the wall clock. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern void ph_free(char *);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 512
static float mono[48000 * 8]; static int nmono = 0;
static void run_paced(double seconds, int realtime) {
    static float buf[BLK * 2];
    int blocks = (int)(seconds * 48000 / BLK); nmono = 0;
    for (int b = 0; b < blocks; b++) {
        ph_pump(); ph_render(buf, BLK);
        for (int i = 0; i < BLK && nmono < (int)(sizeof mono / sizeof *mono); i++) mono[nmono++] = 0.5f * (buf[2 * i] + buf[2 * i + 1]);
        if (realtime) usleep(BLK * 1000000 / 48000);
    }
}
static float peak_of(int a, int b) { float p = 0; for (int i = a; i < b && i < nmono; i++) if (fabsf(mono[i]) > p) p = fabsf(mono[i]); return p; }
static int first_onset(float thr) { for (int i = 0; i < nmono; i++) if (fabsf(mono[i]) > thr) return i; return -1; }
/* fundamental by autocorrelation over a steady window (robust for harmonic-rich oscillators) */
static double freq_of(int a, int b) {
    int n = b - a; if (n > 8192) n = 8192;
    double best = 0; int bestLag = 0;
    for (int lag = 40; lag < 1400; lag++) {
        double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        double v = c / (sqrt(e) + 1e-9);
        if (v > best) { best = v; bestLag = lag; }
    }
    /* prefer the shortest lag that is nearly as good (avoids picking a multiple of the period) */
    for (int lag = 40; lag < bestLag; lag++) {
        double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + lag]; e += mono[a + i + lag] * mono[a + i + lag]; }
        if (c / (sqrt(e) + 1e-9) > 0.92 * best && c > 0) { bestLag = lag; break; }
    }
    /* then climb to that period's own correlation peak: on a darker, rounder tone the peak is broad and its
       92 % shoulder sits a few samples early */
    double cur = -1;
    for (;;) {
        double c = 0, e = 0; for (int i = 0; i < n; i++) { c += mono[a + i] * mono[a + i + bestLag + 1]; e += mono[a + i + bestLag + 1] * mono[a + i + bestLag + 1]; }
        double v = c / (sqrt(e) + 1e-9);
        if (cur < 0) { double c0 = 0, e0 = 0; for (int i = 0; i < n; i++) { c0 += mono[a + i] * mono[a + i + bestLag]; e0 += mono[a + i + bestLag] * mono[a + i + bestLag]; } cur = c0 / (sqrt(e0) + 1e-9); }
        if (v > cur && bestLag < 1400) { cur = v; bestLag++; } else break;
    }
    return bestLag ? 48000.0 / bestLag : 0;
}
static int ok = 1;
static void check(const char *name, int cond, const char *fmt, double v) { printf("%s %s", cond ? "ok  " : "FAIL", name); if (fmt) printf(fmt, v); printf("\n"); if (!cond) ok = 0; }

int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    /* --- pitch audition: scale degree, octave, chromatic --- */
    act("deskAuditionDown", "[0,0,false]"); run_paced(0.7, 0); double f0 = freq_of(12000, 30000); float p0 = peak_of(0, nmono); act("deskAuditionUp", "[]"); run_paced(1.5, 0);
    act("deskAuditionDown", "[7,0,false]"); run_paced(0.7, 0); double f7 = freq_of(12000, 30000); act("deskAuditionUp", "[]"); run_paced(1.5, 0);
    act("deskAuditionDown", "[3,0,false]"); run_paced(0.7, 0); double f3 = freq_of(12000, 30000); act("deskAuditionUp", "[]"); run_paced(1.5, 0);
    act("deskAuditionDown", "[1,0,true]"); run_paced(0.7, 0); double fc = freq_of(12000, 30000); act("deskAuditionUp", "[]"); run_paced(1.5, 0);
    check("audition: hovering a pitch sounds it", p0 > 0.02, " (peak %.3f)", p0);
    check("audition: degree 7 is one octave above degree 0", fabs(f7 / f0 - 2.0) < 0.04, " (ratio %.3f)", f7 / f0);
    check("audition: degree 3 of C minor is F (5 semitones)", fabs(f3 / f0 - pow(2, 5 / 12.0)) < 0.03, " (ratio %.3f)", f3 / f0);
    check("audition: chromatic C# is one semitone above the key note", fabs(fc / f0 - pow(2, 1 / 12.0)) < 0.03, " (ratio %.3f)", fc / f0);
    /* --- a roll note plays at its pitch --- */
    act("deskSeqLen", "[16]");
    act("deskNoteSet", "[-1,-1,0,2,0,4,-1,-1]");                 /* step 0, degree 2 (Eb), 4 steps long */
    act("play", "[]"); run_paced(2.2, 1); act("stop", "[]");
    int o = first_onset(0.02); double fr = o >= 0 ? freq_of(o + 6000, o + 20000) : 0;
    check("roll: a placed note sounds at its scale degree (Eb = 3 semitones above C)", o >= 0 && fabs(fr / f0 - pow(2, 3 / 12.0)) < 0.03, " (ratio %.3f)", o >= 0 ? fr / f0 : 0);
    run_paced(1.0, 0);
    /* --- micro-timing: the same note, nudged half a step late (0.5 * 117 ms at 128 BPM), starts later --- */
    act("deskNoteClear", "[5,0]"); act("deskNoteSet", "[-1,-1,0,2,0,1,0,-1]");
    act("play", "[]"); run_paced(1.4, 1); act("stop", "[]"); int on0 = first_onset(0.02); run_paced(1.0, 0);
    act("deskNoteClear", "[5,0]"); act("deskNoteSet", "[-1,-1,0,2,0,1,500,-1]");
    act("play", "[]"); run_paced(1.4, 1); act("stop", "[]"); int on1 = first_onset(0.02); run_paced(1.0, 0);
    double dms = (on1 - on0) * 1000.0 / 48000;
    check("micro-timing: a 50% nudge delays the note by about half a step", on0 >= 0 && on1 >= 0 && dms > 35 && dms < 85, " (%.1f ms; expected ~58)", dms);
    /* --- sixteen drum voices --- */
    act("deskNoteClear", "[5,0]"); act("deskTrack", "[4]"); act("deskSeqLen", "[16]");
    int lanes[] = {0, 5, 9, 12, 15};
    for (int k = 0; k < 5; k++) {
        char a[64]; snprintf(a, sizeof a, "[%d,0,true]", lanes[k]);
        act("deskDrumSet", a); act("play", "[]"); run_paced(1.3, 1); act("stop", "[]");
        float p = peak_of(0, nmono); char nm[80]; snprintf(nm, sizeof nm, "drum lane %d (voice %d) sounds", lanes[k] + 1, lanes[k] + 1);
        check(nm, p > 0.03, " (peak %.3f)", p);
        snprintf(a, sizeof a, "[%d,0,false]", lanes[k]); act("deskDrumSet", a); run_paced(0.8, 0);
    }
    /* --- STRUM on a chord track plays notes --- */
    act("deskTrack", "[3]");
    act("stripTouch", "[0.5,true]"); run_paced(0.4, 1); act("stripTouch", "[0.3,false]"); run_paced(0.4, 1); act("stripEnd", "[]");
    check("strum: touching the strip on a chord track makes sound", peak_of(0, nmono) > 0.02, " (peak %.3f)", peak_of(0, nmono));
    puts(ok ? "PASS" : "FAIL"); return ok ? 0 : 1;
}
