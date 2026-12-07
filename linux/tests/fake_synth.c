/* A stand-in "external synth / software instrument" for the AUTO SAMPLE tests: an ALSA sequencer client that plays a sine per MIDI note (velocity-scaled) and
 * writes raw s16 stereo 48 kHz to stdout (pipe it into `pw-play --raw --format s16 --channels 2 --rate 48000 -`). It streams silence between notes so the
 * PipeWire node stays alive. Latency is kept small by shrinking the pipe. */
#define _GNU_SOURCE
#include <alsa/asoundlib.h>
#include <math.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <poll.h>
#include <time.h>
typedef struct { int on, rel; double ph, inc, amp, env; } V;
int main(void) {
    snd_seq_t *seq; if (snd_seq_open(&seq, "default", SND_SEQ_OPEN_INPUT, 0) < 0) return 1;
    snd_seq_set_client_name(seq, "PHX FAKE SYNTH");
    snd_seq_create_simple_port(seq, "in", SND_SEQ_PORT_CAP_WRITE | SND_SEQ_PORT_CAP_SUBS_WRITE, SND_SEQ_PORT_TYPE_MIDI_GENERIC | SND_SEQ_PORT_TYPE_SYNTH);
    fcntl(1, F_SETPIPE_SZ, 4096);
    V v[128]; memset(v, 0, sizeof v);
    static short out[480 * 2];
    for (;;) {
        snd_seq_event_t *ev;
        while (snd_seq_event_input_pending(seq, 1) > 0 && snd_seq_event_input(seq, &ev) >= 0) {
            if (ev->type == SND_SEQ_EVENT_NOTEON && ev->data.note.velocity > 0) { V *x = &v[ev->data.note.note & 127]; x->on = 1; x->rel = 0; x->inc = 2 * M_PI * 440 * pow(2, (ev->data.note.note - 69) / 12.0) / 48000; x->amp = ev->data.note.velocity / 127.0 * 0.5; x->env = 0; }
            else if (ev->type == SND_SEQ_EVENT_NOTEOFF || ev->type == SND_SEQ_EVENT_NOTEON) v[ev->data.note.note & 127].rel = 1;
            else if (ev->type == SND_SEQ_EVENT_CONTROLLER && (ev->data.control.param == 120 || ev->data.control.param == 123)) for (int i = 0; i < 128; i++) v[i].rel = 1;
        }
        for (int i = 0; i < 480; i++) {
            double s = 0;
            for (int k = 0; k < 128; k++) if (v[k].on) {
                V *x = &v[k];
                if (x->rel) x->env -= 1.0 / (0.15 * 48000); else if (x->env < 1) x->env += 1.0 / (0.004 * 48000);
                if (x->env <= 0 && x->rel) { x->on = 0; continue; }
                s += sin(x->ph) * x->amp * (x->env > 1 ? 1 : x->env); x->ph += x->inc;
            }
            short q = (short)(s * 28000); out[2 * i] = out[2 * i + 1] = q;
        }
        if (write(1, out, sizeof out) < 0) return 0;
    }
}
