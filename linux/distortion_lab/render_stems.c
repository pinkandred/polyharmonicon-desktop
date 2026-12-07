/* Dry stems from the REAL instrument (AppState → sequencer → ANALOG / PRISM / FLOW / QUANTA voices → master), no reverb on the track:
 * a sequenced 6-note chord that sounds for ~2 bars and a few single notes, captured as stereo float32 WAV.
 *   build: gcc render_stems.c -o render_stems -L../build -lpolyharmonicon_bridge -Wl,-rpath,<abs>/linux/build -lm
 *   run:   XDG_DATA_HOME=<empty scratch> ./render_stems <sub|fm|wave|gran|smpl|song> <out.wav> [sample.wav for gran / smpl]
 *   (song = the built-in demo song, every track as the instrument plays it, no extra FX)
 * Paced in real time (the sequencer follows the wall clock). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <math.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern void ph_free(char *); extern char *ph_state(void);
static void act(const char *n, const char *a) { char *r = ph_call(n, a); ph_free(r); }
#define BLK 256
#define MAXS (48000 * 14)
static float out[MAXS * 2]; static int nout = 0;
static void run(double sec) { static float b[BLK * 2]; int n = (int)(sec * 48000 / BLK); for (int k = 0; k < n && nout + BLK <= MAXS; k++) { ph_pump(); ph_render(b, BLK); memcpy(out + nout * 2, b, sizeof b); nout += BLK; usleep(5300); } }
static void wav(const char *p) {
    FILE *f = fopen(p, "wb"); unsigned dsz = nout * 8, rate = 48000, br = rate * 8, fsz = 16, tot = 36 + dsz; unsigned short fmt = 3, ch = 2, blk = 8, bits = 32;
    fwrite("RIFF", 1, 4, f); fwrite(&tot, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fsz, 4, 1, f); fwrite(&fmt, 2, 1, f); fwrite(&ch, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&blk, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dsz, 4, 1, f); fwrite(out, 8, nout, f); fclose(f);
}
int main(int argc, char **argv) {
    if (argc < 3) return 2;
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) return 1;
    int slot = !strcmp(argv[1], "fm") ? 64 : !strcmp(argv[1], "wave") ? 20 : !strcmp(argv[1], "gran") ? 50 : !strcmp(argv[1], "smpl") ? 40 : 0;
    if (!strcmp(argv[1], "song")) { act("demo", "[]"); act("play", "[]"); run(12.0); act("stop", "[]"); wav(argv[2]); return 0; }
    char a[600];
    act("deskTrack", "[0]"); snprintf(a, sizeof a, "[1,%d]", slot); act("deskEngineSlot", a);
    if ((slot == 50 || slot == 40) && argc > 3) { act("deskMode", "[\"SOUND\"]"); act("soundBtn", "[\"load\"]"); snprintf(a, sizeof a, "[\"%s\"]", argv[3]); act("importFile", a);
        for (int i = 0; i < 300; i++) { static float b[512]; ph_pump(); ph_render(b, 256); usleep(10000); } }
    act("deskMode", "[\"SOUND\"]");
    /* a sparse phrase: single notes, then a 6-note chord (steps are 16ths) */
    const int steps[] = { 0, 8, 16 }; const int degs[] = { 0, 2, 4 };
    for (int i = 0; i < 3; i++) { snprintf(a, sizeof a, "[-1,-1,%d,%d,0,6,-1,0.9]", steps[i], degs[i]); act("deskNoteSet", a); }
    for (int d = 0; d < 6; d++) { snprintf(a, sizeof a, "[-1,-1,32,%d,0,24,-1,0.9]", d); act("deskNoteSet", a); }
    act("play", "[]"); run(12.0); act("stop", "[]");
    wav(argv[2]);
    return 0;
}
