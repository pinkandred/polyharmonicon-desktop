#include <stdio.h>
#include <stdlib.h>
#include <time.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames); extern char *ph_call(const char *, const char *);
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
int main(void) {
    setenv("PH_OFFLINE", "1", 1); ph_init();
    ph_call("demo", "[]");
    /* dense 8-track pattern: fill every row of tracks 0-3 with alternating steps, FM engine on track 2 */
    ph_call("play", "[]");
    static float buf[256 * 2]; double worst = 0, total = 0; int n = 48000 * 20 / 256;
    for (int b = 0; b < n; b++) { ph_pump(); double t0 = now(); ph_render(buf, 256); double dt = now() - t0; total += dt; if (dt > worst) worst = dt; }
    printf("20 s audio in %.2f s (%.1fx realtime), worst block %.2f ms (budget %.2f ms)\n", total, 20.0 / total, worst * 1000, 256 / 48.0);
    return 0;
}
