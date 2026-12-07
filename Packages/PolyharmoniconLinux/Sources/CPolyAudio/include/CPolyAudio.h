#ifndef CPOLYAUDIO_H
#define CPOLYAUDIO_H
#include "pa_atomics.h"
#include <stdint.h>

/// Called on the PipeWire realtime thread. Fill `frames` interleaved stereo float frames.
typedef void (*pa_render_fn)(void *user, float *out, int32_t frames);

/// Starts a PipeWire playback stream (F32 stereo). Returns 0 on success.
/// `rate_out` receives the requested sample rate. The stream may negotiate a different one
/// (see pa_sample_rate) — the render callback always asks for frames at that rate.
int pa_start(pa_render_fn fn, void *user, int32_t rate, int32_t quantum);
void pa_stop(void);
int32_t pa_sample_rate(void);
/// 1 once the stream reached STREAMING, 0 otherwise. `pa_last_error` is NULL or a static message.
int pa_streaming(void);
const char *pa_last_error(void);

/// Input capture (mono float at `rate`). `fn(user, samples, frames)` runs on the PipeWire thread.
typedef void (*pa_capture_fn)(void *user, const float *in, int32_t frames);
int pa_capture_start(pa_capture_fn fn, void *user, int32_t rate);
void pa_capture_stop(void);
int32_t pa_capture_rate(void);

/// ---- Sampler capture session (pcap.c): INPUT / APP / SYSTEM into a bounded stereo ring ----
enum { PCAP_IDLE = 0, PCAP_CONNECTING = 1, PCAP_STREAMING = 2, PCAP_LOST = 3, PCAP_ERROR = 4 };
/// mode 0 input · 1 application stream (`target` = its node's object.serial) · 2 system (sink monitor; `target` = sink name or NULL).
int pcap_start(int32_t mode, const char *target, int32_t rate, int32_t ring_seconds);
void pcap_stop(void);
int pcap_state(void);
int32_t pcap_rate(void);
int64_t pcap_written(void);
int64_t pcap_capacity(void);
int64_t pcap_silent_frames(void);
int64_t pcap_clipped_frames(void);
const char *pcap_error(void);
void pcap_take_peaks(float *l, float *r);
int32_t pcap_read(float *dst, int64_t from, int32_t n);
#endif
