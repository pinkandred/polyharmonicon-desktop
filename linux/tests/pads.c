/* Pad presses through the same action path the panel uses must make sound on every track type. */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
extern int ph_init(void); extern void ph_pump(void); extern void ph_render(float *out, int frames); extern char *ph_call(const char *, const char *);
static float burst(void) { static float b[512 * 2]; float p = 0; for (int k = 0; k < 40; k++) { ph_pump(); ph_render(b, 512); for (int i = 0; i < 1024; i++) if (fabsf(b[i]) > p) p = fabsf(b[i]); } return p; }
static int check(const char *what, const char *down, const char *up, float min) {
    ph_call("padDown", down); float p = burst(); if (up) ph_call("padUp", up);
    burst();   /* let it ring out */
    printf("%-22s peak=%.3f %s\n", what, p, p >= min ? "ok" : "FAIL"); return p >= min ? 0 : 1;
}
int main(void) {
    setenv("PH_OFFLINE", "1", 1); ph_init();
    int bad = 0;
    ph_call("trackDown", "[0]"); ph_call("trackUp", "[0]");
    bad += check("melodic pad", "[[\"mel\",3,1]]", "[[\"mel\",3,1]]", 0.02);
    ph_call("trackDown", "[4]"); ph_call("trackUp", "[4]");     /* drum track in the demo */
    bad += check("drum sample-slot pad", "[[\"drumSlot\",0]]", NULL, 0.02);
    ph_call("trackDown", "[3]"); ph_call("trackUp", "[3]");     /* chord track */
    bad += check("chord pad (tonic)", "[[\"chord\",0,0]]", "[[\"chord\",0,0]]", 0.02);
    puts(bad ? "FAIL" : "PASS"); return bad;
}
