#include "CPolyMIDI.h"
#include <alsa/asoundlib.h>
#include <pthread.h>
#include <string.h>
#include <stdio.h>
#include <time.h>

static snd_seq_t *g_seq;
static int g_in_port = -1, g_out_port = -1, g_queue = -1;
static pthread_t g_thread;
static volatile int g_run;
static pm_event_fn g_fn;
static uint64_t g_queue_zero_ns;
static int g_sources;
static struct { int client, port; char name[96]; } g_dests[64];
static int g_ndests;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;

static uint64_t now_ns(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

/* Walk every port: subscribe our input to readable ones, list writable ones as destinations. */
static void rescan(void) {
    snd_seq_client_info_t *ci; snd_seq_port_info_t *pi;
    snd_seq_client_info_alloca(&ci); snd_seq_port_info_alloca(&pi);
    int sources = 0, nd = 0;
    int self = snd_seq_client_id(g_seq);
    snd_seq_client_info_set_client(ci, -1);
    while (snd_seq_query_next_client(g_seq, ci) >= 0) {
        int c = snd_seq_client_info_get_client(ci);
        if (c == self || c == SND_SEQ_CLIENT_SYSTEM) continue;
        snd_seq_port_info_set_client(pi, c);
        snd_seq_port_info_set_port(pi, -1);
        while (snd_seq_query_next_port(g_seq, pi) >= 0) {
            unsigned caps = snd_seq_port_info_get_capability(pi);
            if (caps & SND_SEQ_PORT_CAP_NO_EXPORT) continue;
            int p = snd_seq_port_info_get_port(pi);
            if ((caps & SND_SEQ_PORT_CAP_READ) && (caps & SND_SEQ_PORT_CAP_SUBS_READ)) {
                /* ignore our own output looping back and "Midi Through" style duplicates only by client id */
                if (snd_seq_connect_from(g_seq, g_in_port, c, p) >= 0 || 1) sources++;
            }
            if ((caps & SND_SEQ_PORT_CAP_WRITE) && (caps & SND_SEQ_PORT_CAP_SUBS_WRITE) && nd < 64) {
                g_dests[nd].client = c; g_dests[nd].port = p;
                snprintf(g_dests[nd].name, sizeof g_dests[nd].name, "%s:%s",
                         snd_seq_client_info_get_name(ci), snd_seq_port_info_get_name(pi));
                nd++;
            }
        }
    }
    pthread_mutex_lock(&g_lock); g_sources = sources; g_ndests = nd; pthread_mutex_unlock(&g_lock);
}

static void *input_thread(void *arg) {
    (void)arg;
    int n = snd_seq_poll_descriptors_count(g_seq, POLLIN);
    struct pollfd *pfd = alloca(n * sizeof *pfd);
    snd_seq_poll_descriptors(g_seq, pfd, n, POLLIN);
    while (g_run) {
        if (poll(pfd, n, 200) <= 0) continue;
        snd_seq_event_t *ev;
        while (snd_seq_event_input(g_seq, &ev) >= 0 && ev) {
            uint64_t t = now_ns();
            switch (ev->type) {
            case SND_SEQ_EVENT_NOTEON:
                if (ev->data.note.velocity > 0) g_fn(PM_NOTE_ON, ev->data.note.note, ev->data.note.velocity, t);
                else g_fn(PM_NOTE_OFF, ev->data.note.note, 0, t);
                break;
            case SND_SEQ_EVENT_NOTEOFF: g_fn(PM_NOTE_OFF, ev->data.note.note, 0, t); break;
            case SND_SEQ_EVENT_CLOCK: g_fn(PM_CLOCK, 0, 0, t); break;
            case SND_SEQ_EVENT_START: g_fn(PM_START, 0, 0, t); break;
            case SND_SEQ_EVENT_STOP: g_fn(PM_STOP, 0, 0, t); break;
            case SND_SEQ_EVENT_CONTINUE: g_fn(PM_CONTINUE, 0, 0, t); break;
            case SND_SEQ_EVENT_PORT_START:
            case SND_SEQ_EVENT_PORT_EXIT:
            case SND_SEQ_EVENT_CLIENT_START:
            case SND_SEQ_EVENT_CLIENT_EXIT:
                rescan(); g_fn(PM_SETUP, 0, 0, t); break;
            default: break;
            }
            snd_seq_free_event(ev);
        }
    }
    return NULL;
}

int pm_start(pm_event_fn fn) {
    if (g_seq) return 0;
    g_fn = fn;
    if (snd_seq_open(&g_seq, "default", SND_SEQ_OPEN_DUPLEX, SND_SEQ_NONBLOCK) < 0) { g_seq = NULL; return -1; }
    snd_seq_set_client_name(g_seq, "Polyharmonicon");
    g_in_port = snd_seq_create_simple_port(g_seq, "Polyharmonicon In",
        SND_SEQ_PORT_CAP_WRITE | SND_SEQ_PORT_CAP_SUBS_WRITE, SND_SEQ_PORT_TYPE_MIDI_GENERIC | SND_SEQ_PORT_TYPE_APPLICATION);
    g_out_port = snd_seq_create_simple_port(g_seq, "Polyharmonicon Out",
        SND_SEQ_PORT_CAP_READ | SND_SEQ_PORT_CAP_SUBS_READ, SND_SEQ_PORT_TYPE_MIDI_GENERIC | SND_SEQ_PORT_TYPE_APPLICATION);
    g_queue = snd_seq_alloc_named_queue(g_seq, "Polyharmonicon");
    snd_seq_start_queue(g_seq, g_queue, NULL); snd_seq_drain_output(g_seq);
    g_queue_zero_ns = now_ns();
    /* hear about devices coming and going */
    snd_seq_connect_from(g_seq, g_in_port, SND_SEQ_CLIENT_SYSTEM, SND_SEQ_PORT_SYSTEM_ANNOUNCE);
    rescan();
    g_run = 1;
    pthread_create(&g_thread, NULL, input_thread, NULL);
    return 0;
}

void pm_stop(void) {
    if (!g_seq) return;
    g_run = 0; pthread_join(g_thread, NULL);
    snd_seq_close(g_seq); g_seq = NULL;
}
int pm_source_count(void) { pthread_mutex_lock(&g_lock); int n = g_sources; pthread_mutex_unlock(&g_lock); return n; }
int pm_dest_count(void) { pthread_mutex_lock(&g_lock); int n = g_ndests; pthread_mutex_unlock(&g_lock); return n; }
const char *pm_dest_name(int i) {
    static char buf[96];
    pthread_mutex_lock(&g_lock);
    if (i >= 0 && i < g_ndests) snprintf(buf, sizeof buf, "%s", g_dests[i].name); else snprintf(buf, sizeof buf, "-");
    pthread_mutex_unlock(&g_lock);
    return buf;
}

static void emit(snd_seq_event_t *ev, int dest, uint64_t host_ns) {
    snd_seq_ev_set_source(ev, g_out_port);
    if (dest > 0 && dest - 1 < g_ndests) snd_seq_ev_set_dest(ev, g_dests[dest - 1].client, g_dests[dest - 1].port);
    else snd_seq_ev_set_subs(ev);
    if (host_ns > now_ns()) {
        snd_seq_real_time_t rt; uint64_t rel = host_ns - g_queue_zero_ns;
        rt.tv_sec = (unsigned)(rel / 1000000000ull); rt.tv_nsec = (unsigned)(rel % 1000000000ull);
        snd_seq_ev_schedule_real(ev, g_queue, 0, &rt);
    } else snd_seq_ev_set_direct(ev);
    snd_seq_event_output(g_seq, ev);
    snd_seq_drain_output(g_seq);
}

void pm_send(int status, int d1, int d2, int dest, uint64_t host_ns) {
    if (!g_seq) return;
    snd_seq_event_t ev; snd_seq_ev_clear(&ev);
    int ch = status & 0x0F;
    switch (status & 0xF0) {
    case 0x90: snd_seq_ev_set_noteon(&ev, ch, d1 & 0x7F, d2 & 0x7F); break;
    case 0x80: snd_seq_ev_set_noteoff(&ev, ch, d1 & 0x7F, 0); break;
    case 0xB0: snd_seq_ev_set_controller(&ev, ch, d1 & 0x7F, d2 & 0x7F); break;
    case 0xC0: snd_seq_ev_set_pgmchange(&ev, ch, d1 & 0x7F); break;
    default: return;
    }
    emit(&ev, dest, host_ns);
}

void pm_send_realtime(int status, uint64_t host_ns) {
    if (!g_seq) return;
    snd_seq_event_t ev; snd_seq_ev_clear(&ev);
    switch (status) {
    case 0xF8: ev.type = SND_SEQ_EVENT_CLOCK; break;
    case 0xFA: ev.type = SND_SEQ_EVENT_START; break;
    case 0xFC: ev.type = SND_SEQ_EVENT_STOP; break;
    default: return;
    }
    emit(&ev, 0, host_ns);
}
