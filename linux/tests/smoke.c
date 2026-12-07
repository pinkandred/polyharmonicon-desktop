/* Headless end-to-end check: the real instrument (AppState) plays a groove through the shared
 * voice engine and the rendered audio must be finite, non-silent and rhythmic. PH_OFFLINE=1: no audio device. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames);
extern char *ph_call(const char *, const char *); extern char *ph_state(void);
int main(void) {
    setenv("PH_OFFLINE", "1", 1);
    if (ph_init() != 0) { puts("FAIL init"); return 1; }
    ph_call("demo", "[]"); ph_call("play", "[]");
    static float buf[512 * 2];
    double e = 0; float peak = 0; int nan = 0; int hits = 0; float prev = 0;
    int blocks = 48000 * 4 / 512;
    for (int b = 0; b < blocks; b++) {
        ph_pump(); ph_render(buf, 512);
        float bp = 0;
        for (int i = 0; i < 1024; i++) { float v = buf[i]; if (!isfinite(v)) nan++; if (fabsf(v) > bp) bp = fabsf(v); e += v * v; }
        if (bp > peak) peak = bp;
        if (bp > 0.05f && prev <= 0.05f) hits++;
        prev = bp;
    }
    char *s = ph_state();
    int playing = strstr(s, "\"playing\":true") != NULL;
    printf("peak=%.3f rms=%.4f onsets=%d nan=%d playing=%d\n", peak, sqrt(e / (blocks * 1024.0)), hits, nan, playing);
    if (nan || peak < 0.05 || peak > 1.0 || hits < 1 || sqrt(e / (blocks * 1024.0)) < 0.01 || !playing) { puts("FAIL"); return 1; }
    puts("PASS"); return 0;
}
