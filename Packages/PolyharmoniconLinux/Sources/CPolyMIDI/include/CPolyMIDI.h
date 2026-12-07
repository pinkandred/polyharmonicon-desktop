#ifndef CPOLYMIDI_H
#define CPOLYMIDI_H
#include <stdint.h>

/// Events delivered from the ALSA input thread. `host_ns` is CLOCK_MONOTONIC nanoseconds.
enum { PM_NOTE_ON = 1, PM_NOTE_OFF = 2, PM_CLOCK = 3, PM_START = 4, PM_STOP = 5, PM_CONTINUE = 6, PM_SETUP = 7 };
typedef void (*pm_event_fn)(int kind, int a, int b, uint64_t host_ns);

int pm_start(pm_event_fn fn);                 /* 0 = ok */
void pm_stop(void);
int pm_source_count(void);                    /* readable ports we listen to */
int pm_dest_count(void);                      /* writable ports we can send to */
const char *pm_dest_name(int i);              /* static buffer, valid until next call */
/* dest: 0 = every destination, else dest-1. host_ns: 0 = now. */
void pm_send(int status, int d1, int d2, int dest, uint64_t host_ns);
void pm_send_realtime(int status, uint64_t host_ns);
#endif
