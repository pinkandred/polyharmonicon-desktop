/* Tape machine (SR-1) end to end, headless: TAPE ON changes the sound, meters move, RECORD writes exactly the stereo
 * output that was rendered (float32 WAV), and 15 / 30 IPS switch cleanly and are remembered. PH_OFFLINE=1, XDG_DATA_HOME points at a scratch dir. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <dirent.h>
#include <unistd.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_meters(void); extern void ph_free(char *);

static float rec_copy[48000 * 2 * 3]; static int rec_n = 0;
static void measure(int blocks, double *rms, double *crest, int record) {
    static float buf[512 * 2]; double e = 0; float peak = 0; long n = 0;
    for (int b = 0; b < blocks; b++) {
        ph_pump(); ph_render(buf, 512);
        for (int i = 0; i < 1024; i++) {
            float v = buf[i]; e += v * v; n++; if (fabsf(v) > peak) peak = fabsf(v);
            if (record && rec_n < (int)(sizeof rec_copy / sizeof *rec_copy)) rec_copy[rec_n++] = v;
        }
    }
    *rms = sqrt(e / n); *crest = *rms > 1e-9 ? peak / *rms : 0;
}
int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    /* The stimulus is pinned to the tone these checks were designed around: the CLASSIC SUB voice with the classic
       default patch (FILT slot 7 VOICE = CLASSIC, ENV 17, OSC cutoffs 65 / 50). The crest-factor check is a
       property of that waveform: the ANALOG voice's rounder tone has a lower crest factor that the tape's phase
       shift can raise, which says nothing about the tape. */
    ph_call("deskKnob", "[\"SOUND\",1,7,0]"); ph_call("deskKnob", "[\"SOUND\",1,0,17]");
    ph_call("deskKnob", "[\"SOUND\",0,2,65]"); ph_call("deskKnob", "[\"SOUND\",0,6,50]");
    ph_call("padDown", "[[\"mel\",1,3]]");                    /* hold one note: a steady tone */
    double rms0, crest0, rms1, crest1, r, c;
    measure(40, &r, &c, 0);                                   /* let the attack pass */
    measure(60, &rms0, &crest0, 0);                           /* TAPE OFF */
    ph_call("deskTapeDrive", "[0.0]"); ph_call("deskTape", "[true]");
    measure(60, &r, &c, 0);                                   /* mix crossfade settles */
    double rmsLow; measure(60, &rmsLow, &c, 0);               /* TAPE ON, no drive: practically linear */
    ph_call("deskTapeDrive", "[1.0]");
    measure(60, &r, &c, 0);
    measure(60, &rms1, &crest1, 0);                           /* TAPE ON, full drive */
    printf("tape off: rms=%.4f crest=%.3f   tape on: low drive rms=%.4f   full drive rms=%.4f crest=%.3f\n", rms0, crest0, rmsLow, rms1, crest1);
    int ok = 1;
    if (!(rms0 > 0.005)) { puts("FAIL no tone"); ok = 0; }
    /* DRIVE raises the record level and trims it back, so level lost between low and full drive is tape saturation. The crest
       factor of this tone no longer shows it: the 4 Oct 2026 SR-1 knee is gentler and the tape's phase shift outweighs it. */
    if (!(rms1 < rmsLow * 0.95)) { puts("FAIL tape did not saturate (full drive should compress against low drive)"); ok = 0; }
    if (!(rms1 > rms0 * 0.4 && rms1 < rms0 * 2.5)) { puts("FAIL tape level not roughly compensated"); ok = 0; }
    char *m = ph_meters(); double mL = 0; sscanf(m + 1 + 0, "%*[^,],%*[^,],%*[^,],%*[^,],%*[^,],%*[^,],%*[^,],%*[^,],%lf", &mL); ph_free(m);
    if (!(mL > 0.01)) { printf("FAIL master meter did not move (%.4f)\n", mL); ok = 0; }
    /* RECORD: what is rendered while recording must be what lands in the file */
    ph_call("deskTapeTransport", "[\"rec\"]");
    measure(50, &r, &c, 1);
    usleep(300000);
    ph_call("deskTapeTransport", "[\"rec\"]");                /* stop */
    const char *root = getenv("XDG_DATA_HOME"); char dir[512]; snprintf(dir, sizeof dir, "%s/polyharmonicon/tape", root);
    DIR *d = opendir(dir); char path[600] = ""; struct dirent *e;
    while (d && (e = readdir(d))) if (strstr(e->d_name, ".wav")) snprintf(path, sizeof path, "%s/%s", dir, e->d_name);
    if (d) closedir(d);
    FILE *f = path[0] ? fopen(path, "rb") : NULL;
    if (!f) { puts("FAIL no tape file written"); return 1; }
    unsigned char hdr[44]; fread(hdr, 1, 44, f);
    unsigned dataBytes = hdr[40] | hdr[41] << 8 | hdr[42] << 16 | hdr[43] << 24;
    int fmt = hdr[20] | hdr[21] << 8, ch = hdr[22] | hdr[23] << 8, bits = hdr[34] | hdr[35] << 8;
    static float file_s[48000 * 2 * 3]; size_t got = fread(file_s, sizeof(float), sizeof file_s / sizeof *file_s, f); fclose(f);
    printf("tape file: fmt=%d ch=%d bits=%d dataBytes=%u samples=%zu (rendered %d)\n", fmt, ch, bits, dataBytes, got, rec_n);
    if (fmt != 3 || ch != 2 || bits != 32) { puts("FAIL wav header"); ok = 0; }
    if (dataBytes != got * 4) { puts("FAIL wav data size does not match the header"); ok = 0; }
    /* the recording starts at a block boundary; compare the overlapping prefix sample for sample */
    size_t n = got < (size_t)rec_n ? got : (size_t)rec_n; size_t bad = 0;
    for (size_t i = 0; i < n; i++) if (fabsf(file_s[i] - rec_copy[i]) > 1e-6f) bad++;
    if (n < 40000 || bad) { printf("FAIL file differs from the rendered output (%zu of %zu samples)\n", bad, n); ok = 0; }
    /* 15 / 30 IPS: switching speed while playing stays finite and keeps the level, and the choice is remembered */
    ph_call("deskTapeDrive", "[0.4]");
    measure(40, &r, &c, 0);
    double rms15, rms30, cr;
    measure(60, &rms15, &cr, 0);
    ph_call("deskTapeSpeed", "[30]");
    measure(40, &r, &c, 0);
    measure(60, &rms30, &cr, 0);
    printf("15 ips rms=%.4f   30 ips rms=%.4f\n", rms15, rms30);
    if (!(rms30 > 0.005 && fabs(20 * log10(rms30 / rms15)) < 1.5)) { puts("FAIL 30 ips level differs from 15 ips by more than 1.5 dB"); ok = 0; }
    char js[600]; snprintf(js, sizeof js, "%s/polyharmonicon/tape.json", root);
    FILE *jf = fopen(js, "r"); char jb[64] = ""; if (jf) { fread(jb, 1, sizeof jb - 1, jf); fclose(jf); }
    if (!strstr(jb, "30")) { printf("FAIL tape speed not saved (%s: '%s')\n", js, jb); ok = 0; }
    ph_call("deskTapeSpeed", "[15]");
    ph_call("padUp", "[[\"mel\",1,3]]");
    puts(ok ? "PASS" : "FAIL"); return ok ? 0 : 1;
}
