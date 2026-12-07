/* Stereo capture session for the sampler (INPUT / APP / SYSTEM). Linux-only; the shared core never sees it.
 *
 * One PipeWire capture stream feeds a pre-allocated ring of interleaved stereo floats. The PipeWire thread only writes the ring and a few
 * atomics (no allocation, no locks); the control side reads ranges by absolute frame index. The stream asks PipeWire for F32 / 2 ch / `rate`:
 * PipeWire's own adapter converts sample rate and channel count, so a 44.1 kHz or mono or 5.1 source arrives here as stereo at `rate`.
 *
 *   mode 0 INPUT  – a source (default input, or `target` = node name / object.serial)
 *   mode 1 APP    – one application's playback stream (`target` = its Stream/Output/Audio node's object.serial)
 *   mode 2 SYSTEM – the monitor of a sink (`target` = sink name, or NULL for the default sink)
 * The stream never falls back to another node when its target goes away (node.dont-fallback / dont-reconnect): the session reports
 * TARGET LOST and the user re-arms, instead of silently recording something else. */
#include "CPolyAudio.h"
#include <pipewire/pipewire.h>
#include <spa/param/audio/format-utils.h>
#include <spa/utils/result.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>

static struct pw_thread_loop *k_loop;
static struct pw_stream *k_stream;
static float *k_ring;
static int64_t k_cap;                    /* frames */
static int64_t k_written;                /* total frames written since start (atomic) */
static int32_t k_state;                  /* PCAP_* (atomic) */
static int32_t k_rate = 48000;
static int32_t k_peak_l, k_peak_r;       /* float bits, peak since last pcap_peak() call */
static int64_t k_silent_run;             /* consecutive frames below -80 dB (atomic) */
static int64_t k_clip_frames;
static int64_t k_xruns;
static char k_err[160];
static int k_inited;

static inline void st(int v) { __atomic_store_n(&k_state, v, __ATOMIC_RELEASE); }
static inline int32_t fbits(float f) { int32_t i; memcpy(&i, &f, 4); return i; }
static inline float bitsf(int32_t i) { float f; memcpy(&f, &i, 4); return f; }

static void on_process(void *data) {
    (void)data;
    struct pw_buffer *b = pw_stream_dequeue_buffer(k_stream);
    if (!b) return;
    struct spa_buffer *buf = b->buffer;
    const float *src = buf->datas[0].data;
    int32_t n = 0;
    if (buf->datas[0].chunk) n = (int32_t)(buf->datas[0].chunk->size / (sizeof(float) * 2));
    int64_t w = __atomic_load_n(&k_written, __ATOMIC_RELAXED);
    float pl = bitsf(__atomic_load_n(&k_peak_l, __ATOMIC_RELAXED)), pr = bitsf(__atomic_load_n(&k_peak_r, __ATOMIC_RELAXED));
    int64_t silent = __atomic_load_n(&k_silent_run, __ATOMIC_RELAXED);
    if (n > 0 && k_ring) {
        int64_t clip = 0;
        for (int32_t i = 0; i < n; i++) {
            float l = src ? src[2 * i] : 0.f, r = src ? src[2 * i + 1] : 0.f;
            if (!(l == l)) l = 0.f;
            if (!(r == r)) r = 0.f;
            int64_t p = ((w + i) % k_cap) * 2;
            k_ring[p] = l; k_ring[p + 1] = r;
            float al = fabsf(l), ar = fabsf(r);
            if (al > pl) pl = al;
            if (ar > pr) pr = ar;
            if (al >= 0.999f || ar >= 0.999f) clip++;
            if (al < 1e-4f && ar < 1e-4f) silent++; else silent = 0;
        }
        __atomic_store_n(&k_silent_run, silent, __ATOMIC_RELAXED);
        __atomic_store_n(&k_peak_l, fbits(pl), __ATOMIC_RELAXED); __atomic_store_n(&k_peak_r, fbits(pr), __ATOMIC_RELAXED);
        if (clip) __atomic_add_fetch(&k_clip_frames, clip, __ATOMIC_RELAXED);
        __atomic_store_n(&k_written, w + n, __ATOMIC_RELEASE);
    }
    pw_stream_queue_buffer(k_stream, b);
}
static void on_state(void *data, enum pw_stream_state old, enum pw_stream_state s, const char *error) {
    (void)data; (void)old;
    switch (s) {
    case PW_STREAM_STATE_STREAMING: st(PCAP_STREAMING); break;
    case PW_STREAM_STATE_PAUSED: if (__atomic_load_n(&k_state, __ATOMIC_ACQUIRE) == PCAP_STREAMING) st(PCAP_LOST); else st(PCAP_CONNECTING); break;
    case PW_STREAM_STATE_CONNECTING: st(PCAP_CONNECTING); break;
    case PW_STREAM_STATE_UNCONNECTED:
        if (__atomic_load_n(&k_state, __ATOMIC_ACQUIRE) != PCAP_IDLE) st(PCAP_LOST);
        break;
    case PW_STREAM_STATE_ERROR:
        snprintf(k_err, sizeof k_err, "%s", error ? error : "stream error"); st(PCAP_ERROR); break;
    }
}
static void on_param(void *data, uint32_t id, const struct spa_pod *param) {
    (void)data;
    if (!param || id != SPA_PARAM_Format) return;
    struct spa_audio_info_raw info;
    if (spa_format_audio_raw_parse(param, &info) >= 0 && info.rate > 0) __atomic_store_n(&k_rate, (int32_t)info.rate, __ATOMIC_RELEASE);
}
static const struct pw_stream_events k_events = {
    PW_VERSION_STREAM_EVENTS, .state_changed = on_state, .process = on_process, .param_changed = on_param,
};

int pcap_start(int32_t mode, const char *target, int32_t rate, int32_t ring_seconds) {
    if (k_loop) return -10;
    if (ring_seconds < 2) ring_seconds = 2;
    if (ring_seconds > 300) ring_seconds = 300;
    if (!k_inited) { pw_init(NULL, NULL); k_inited = 1; }
    /* PIPEWIRE_NODE steers EVERY stream of the process (the instrument's playback uses it to pick an output); a capture stream must choose its own
     * target, so the variable is lifted while this stream is created and put back afterwards. */
    char *env_node = getenv("PIPEWIRE_NODE"); char *saved_node = env_node ? strdup(env_node) : NULL;
    if (saved_node) unsetenv("PIPEWIRE_NODE");
    k_cap = (int64_t)ring_seconds * rate;
    k_ring = calloc((size_t)k_cap * 2, sizeof(float));
    if (!k_ring) return -11;
    k_written = 0; k_silent_run = 0; k_clip_frames = 0; k_xruns = 0; k_peak_l = k_peak_r = 0; k_err[0] = 0; k_rate = rate;
    st(PCAP_CONNECTING);
    k_loop = pw_thread_loop_new("polyharmonicon-pcap", NULL);
    if (!k_loop) { free(k_ring); k_ring = NULL; if (saved_node) { setenv("PIPEWIRE_NODE", saved_node, 1); free(saved_node); } return -1; }
    struct pw_properties *props = pw_properties_new(
        PW_KEY_MEDIA_TYPE, "Audio", PW_KEY_MEDIA_CATEGORY, "Capture", PW_KEY_MEDIA_ROLE, "Production",
        PW_KEY_APP_NAME, "Polyharmonicon", PW_KEY_NODE_NAME, "polyharmonicon-sampler-capture",
        PW_KEY_NODE_LATENCY, "256/48000",
        "node.dont-fallback", "true", "node.dont-reconnect", "true", "node.passive", "true", NULL);
    if (mode == 2) pw_properties_set(props, PW_KEY_STREAM_CAPTURE_SINK, "true");
    if (target && target[0]) pw_properties_set(props, PW_KEY_TARGET_OBJECT, target);
    k_stream = pw_stream_new_simple(pw_thread_loop_get_loop(k_loop), "Polyharmonicon sampler capture", props, &k_events, NULL);
    if (!k_stream) { pw_thread_loop_destroy(k_loop); k_loop = NULL; free(k_ring); k_ring = NULL; if (saved_node) { setenv("PIPEWIRE_NODE", saved_node, 1); free(saved_node); } return -2; }
    uint8_t pod_buf[1024];
    struct spa_pod_builder b = SPA_POD_BUILDER_INIT(pod_buf, sizeof pod_buf);
    const struct spa_pod *params[1];
    params[0] = spa_format_audio_raw_build(&b, SPA_PARAM_EnumFormat,
        &SPA_AUDIO_INFO_RAW_INIT(.format = SPA_AUDIO_FORMAT_F32, .channels = 2, .rate = (uint32_t)rate,
                                 .position = { SPA_AUDIO_CHANNEL_FL, SPA_AUDIO_CHANNEL_FR }));
    pw_thread_loop_lock(k_loop);
    int rc = pw_stream_connect(k_stream, PW_DIRECTION_INPUT, PW_ID_ANY,
        PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS | PW_STREAM_FLAG_RT_PROCESS, params, 1);
    pw_thread_loop_unlock(k_loop);
    if (saved_node) { setenv("PIPEWIRE_NODE", saved_node, 1); free(saved_node); }
    if (rc < 0) { pcap_stop(); snprintf(k_err, sizeof k_err, "connect failed (%d)", rc); st(PCAP_ERROR); return -3; }
    if (pw_thread_loop_start(k_loop) < 0) { pcap_stop(); return -4; }
    return 0;
}
void pcap_stop(void) {
    if (k_loop) {
        pw_thread_loop_stop(k_loop);
        if (k_stream) { pw_stream_destroy(k_stream); k_stream = NULL; }
        pw_thread_loop_destroy(k_loop); k_loop = NULL;
    }
    free(k_ring); k_ring = NULL; k_cap = 0;
    st(PCAP_IDLE);
}
int pcap_state(void) { return __atomic_load_n(&k_state, __ATOMIC_ACQUIRE); }
int32_t pcap_rate(void) { return __atomic_load_n(&k_rate, __ATOMIC_ACQUIRE); }
int64_t pcap_written(void) { return __atomic_load_n(&k_written, __ATOMIC_ACQUIRE); }
int64_t pcap_capacity(void) { return k_cap; }
int64_t pcap_silent_frames(void) { return __atomic_load_n(&k_silent_run, __ATOMIC_RELAXED); }
int64_t pcap_clipped_frames(void) { return __atomic_load_n(&k_clip_frames, __ATOMIC_RELAXED); }
const char *pcap_error(void) { return k_err; }
/* Peak of each channel since the previous call (a UI meter). */
void pcap_take_peaks(float *l, float *r) {
    *l = bitsf(__atomic_exchange_n(&k_peak_l, 0, __ATOMIC_RELAXED)); *r = bitsf(__atomic_exchange_n(&k_peak_r, 0, __ATOMIC_RELAXED));
}
/* Copy `n` frames (interleaved stereo) starting at absolute frame `from`. Returns n, or -1 if the range is not (or no longer) in the ring. */
int32_t pcap_read(float *dst, int64_t from, int32_t n) {
    int64_t w = __atomic_load_n(&k_written, __ATOMIC_ACQUIRE);
    if (!k_ring || from < 0 || n <= 0 || from + n > w || w - from > k_cap) return -1;
    for (int32_t i = 0; i < n; i++) {
        int64_t p = ((from + i) % k_cap) * 2;
        dst[2 * i] = k_ring[p]; dst[2 * i + 1] = k_ring[p + 1];
    }
    return (__atomic_load_n(&k_written, __ATOMIC_ACQUIRE) - from <= k_cap) ? n : -1;   /* lapped while copying */
}
