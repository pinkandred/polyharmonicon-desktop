/* SR-1 listening material: plays a short Polyharmonicon groove headlessly (PH_OFFLINE, paced in real time because the
 * sequencer follows the wall clock) and writes dry stems + the full mix as 32-bit float stereo WAVs, TAPE OFF, unity
 * gain (tape-lab render applies the default master level when it feeds them to the tape).
 *   build: gcc render_material.c -o render_material -L../build -lpolyharmonicon_bridge -Wl,-rpath,<abs>/linux/build -lm
 *   run:   XDG_DATA_HOME=<scratch> ./render_material <outdir> */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern void ph_free(char *);
static void act(const char *n, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
#include <stdarg.h>
static void act(const char *n, const char *fmt, ...) {
    char a[256]; va_list ap; va_start(ap, fmt); vsnprintf(a, sizeof a, fmt, ap); va_end(ap);
    char *r = ph_call(n, a); ph_free(r);
}
#define BLK 512
static void wav(const char *path, const float *s, int frames) {
    FILE *f = fopen(path, "wb"); if (!f) { perror(path); exit(1); }
    unsigned bytes = frames * 8, v;
    fwrite("RIFF", 1, 4, f); v = 36 + bytes; fwrite(&v, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f);
    v = 16; fwrite(&v, 4, 1, f); unsigned short h[2] = {3, 2}; fwrite(h, 2, 2, f);
    v = 48000; fwrite(&v, 4, 1, f); v = 48000 * 8; fwrite(&v, 4, 1, f); unsigned short h2[2] = {8, 32}; fwrite(h2, 2, 2, f);
    fwrite("data", 1, 4, f); fwrite(&bytes, 4, 1, f); fwrite(s, 4, frames * 2, f); fclose(f);
}
static float buf[48000 * 2 * 20];
static void take(const char *dir, const char *name, double seconds) {
    static float b[BLK * 2];
    act("stop", "[]");
    for (int i = 0; i < 48000 / BLK; i++) { ph_pump(); ph_render(b, BLK); usleep(BLK * 1000000 / 48000); }   /* let tails die */
    act("play", "[]");
    int blocks = (int)(seconds * 48000 / BLK), n = 0;
    for (int k = 0; k < blocks; k++) {
        ph_pump(); ph_render(b, BLK);
        memcpy(buf + n * 2, b, sizeof b); n += BLK;
        usleep(BLK * 1000000 / 48000);
    }
    act("stop", "[]");
    char p[600]; snprintf(p, sizeof p, "%s/%s.wav", dir, name); wav(p, buf, n);
    float pk = 0; double e = 0; for (int i = 0; i < n * 2; i++) { float a = buf[i] < 0 ? -buf[i] : buf[i]; if (a > pk) pk = a; e += buf[i] * buf[i]; }
    printf("%-10s peak %.3f rms %.4f\n", name, pk, e > 0 ? __builtin_sqrt(e / (n * 2)) : 0);
}
int main(int argc, char **argv) {
    const char *dir = argc > 1 ? argv[1] : ".";
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("init failed"); return 1; }
    act("setBPM", "[104]");
    act("deskScale", "[9,\"Minor\"]");                                   /* A minor */
    /* drums: track 5 (index 4) */
    act("deskTrack", "[4]"); act("deskSeqLen", "[16]");
    int kick[] = {0, 7, 8, 11}, snare[] = {4, 12};
    for (int i = 0; i < 4; i++) act("deskDrumSet", "[0,%d,true]", kick[i]);
    for (int i = 0; i < 2; i++) act("deskDrumSet", "[1,%d,true]", snare[i]);
    for (int s = 0; s < 16; s += 2) act("deskDrumSet", "[2,%d,true]", s);
    act("deskDrumSet", "[2,15,true]");
    /* chords: track 4 (index 3), one chord per bar: i – VI – III – VII */
    act("deskTrack", "[3]"); act("deskSeqLen", "[64]");
    int prog[] = {0, 5, 2, 6};
    for (int b = 0; b < 4; b++) act("deskChordSet", "[%d,%d,15]", b * 16, prog[b]);
    /* bass: track 1 (index 0), two octaves down, root of each bar's chord */
    act("deskTrack", "[0]"); act("deskSeqLen", "[64]"); act("deskOctave", "[-1]"); act("deskOctave", "[-1]");
    int rh[] = {0, 3, 6, 10, 12};
    for (int b = 0; b < 4; b++) for (int i = 0; i < 5; i++)
        act("deskNoteSet", "[-1,-1,%d,%d,0,%d,-1,%.2f]", b * 16 + rh[i], prog[b], i == 4 ? 3 : 2, i == 0 ? 0.9 : 0.7);
    /* lead: track 2 (index 1), an octave up, bright eighth-note figure */
    act("deskTrack", "[1]"); act("deskSeqLen", "[64]"); act("deskOctave", "[1]");
    int mel[] = {4, 6, 7, 9, 7, 6, 4, 2,   4, 5, 7, 5, 4, 2, 0, 2,   2, 4, 6, 7, 9, 11, 9, 7,   6, 7, 6, 4, 2, 4, 1, -1};
    for (int i = 0; i < 32; i++) if (mel[i] >= 0) act("deskNoteSet", "[-1,-1,%d,%d,0,1,-1,0.75]", i * 2, mel[i]);
    const double bars4 = 4 * 4 * 60.0 / 104 + 0.4;
    int solo[] = {4, 0, 3, 1}; const char *names[] = {"drums", "bass", "chords", "lead"};
    for (int i = 0; i < 4; i++) { act("deskSolo", "[%d]", solo[i]); take(dir, names[i], bars4); act("deskSolo", "[%d]", solo[i]); }
    take(dir, "full mix", bars4 * 2);
    return 0;
}
