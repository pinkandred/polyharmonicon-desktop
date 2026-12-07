#include "CPolyAudio.h"
#include <pipewire/pipewire.h>
#include <spa/param/audio/format-utils.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

static struct pw_thread_loop *g_loop;
static struct pw_stream *g_stream;
static pa_render_fn g_fn;
static void *g_user;
static int32_t g_rate = 48000;
static volatile int g_streaming;
static const char *g_err;
static int g_inited;

static void on_process(void *data) {
    (void)data;
    struct pw_buffer *b = pw_stream_dequeue_buffer(g_stream);
    if (!b) return;
    struct spa_buffer *buf = b->buffer;
    float *dst = buf->datas[0].data;
    if (!dst) { pw_stream_queue_buffer(g_stream, b); return; }
    int32_t stride = sizeof(float) * 2;
    int32_t n = (int32_t)(buf->datas[0].maxsize / stride);
    if (b->requested > 0 && (int32_t)b->requested < n) n = (int32_t)b->requested;
    if (g_fn) g_fn(g_user, dst, n); else memset(dst, 0, (size_t)n * stride);
    buf->datas[0].chunk->offset = 0;
    buf->datas[0].chunk->stride = stride;
    buf->datas[0].chunk->size = (uint32_t)(n * stride);
    pw_stream_queue_buffer(g_stream, b);
}

static void on_state(void *data, enum pw_stream_state old, enum pw_stream_state state, const char *error) {
    (void)data; (void)old;
    g_streaming = (state == PW_STREAM_STATE_STREAMING);
    if (state == PW_STREAM_STATE_ERROR) g_err = error ? "PipeWire stream error" : "PipeWire error";
}

static void on_param(void *data, uint32_t id, const struct spa_pod *param) {
    (void)data;
    if (!param || id != SPA_PARAM_Format) return;
    struct spa_audio_info_raw info;
    if (spa_format_audio_raw_parse(param, &info) >= 0 && info.rate > 0) g_rate = (int32_t)info.rate;
}

static const struct pw_stream_events events = {
    PW_VERSION_STREAM_EVENTS,
    .process = on_process,
    .state_changed = on_state,
    .param_changed = on_param,
};

int pa_start(pa_render_fn fn, void *user, int32_t rate, int32_t quantum) {
    if (g_loop) return 0;
    g_fn = fn; g_user = user; g_rate = rate; g_err = NULL;
    if (!g_inited) { pw_init(NULL, NULL); g_inited = 1; }
    g_loop = pw_thread_loop_new("polyharmonicon-audio", NULL);
    if (!g_loop) { g_err = "pw_thread_loop_new failed"; return -1; }

    char lat[32];
    snprintf(lat, sizeof lat, "%d/%d", quantum > 0 ? quantum : 256, rate);
    struct pw_properties *props = pw_properties_new(
        PW_KEY_MEDIA_TYPE, "Audio", PW_KEY_MEDIA_CATEGORY, "Playback", PW_KEY_MEDIA_ROLE, "Music",
        PW_KEY_APP_NAME, "Polyharmonicon", PW_KEY_NODE_NAME, "polyharmonicon",
        PW_KEY_NODE_LATENCY, lat, NULL);
    g_stream = pw_stream_new_simple(pw_thread_loop_get_loop(g_loop), "Polyharmonicon", props, &events, NULL);
    if (!g_stream) { g_err = "pw_stream_new_simple failed"; pw_thread_loop_destroy(g_loop); g_loop = NULL; return -2; }

    uint8_t pod_buf[1024];
    struct spa_pod_builder b = SPA_POD_BUILDER_INIT(pod_buf, sizeof pod_buf);
    const struct spa_pod *params[1];
    params[0] = spa_format_audio_raw_build(&b, SPA_PARAM_EnumFormat,
        &SPA_AUDIO_INFO_RAW_INIT(.format = SPA_AUDIO_FORMAT_F32, .channels = 2, .rate = (uint32_t)rate));

    if (pw_stream_connect(g_stream, PW_DIRECTION_OUTPUT, PW_ID_ANY,
            PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS | PW_STREAM_FLAG_RT_PROCESS,
            params, 1) < 0) {
        g_err = "pw_stream_connect failed";
        pw_stream_destroy(g_stream); g_stream = NULL; pw_thread_loop_destroy(g_loop); g_loop = NULL;
        return -3;
    }
    if (pw_thread_loop_start(g_loop) < 0) { g_err = "pw_thread_loop_start failed"; return -4; }
    return 0;
}

void pa_stop(void) {
    if (!g_loop) return;
    pw_thread_loop_stop(g_loop);
    if (g_stream) { pw_stream_destroy(g_stream); g_stream = NULL; }
    pw_thread_loop_destroy(g_loop); g_loop = NULL; g_streaming = 0;
}
int32_t pa_sample_rate(void) { return g_rate; }
int pa_streaming(void) { return g_streaming; }
const char *pa_last_error(void) { return g_err; }


/* ---------------- capture ---------------- */
static struct pw_thread_loop *c_loop;
static struct pw_stream *c_stream;
static pa_capture_fn c_fn;
static void *c_user;
static int32_t c_rate = 48000;

static void on_capture_process(void *data) {
    (void)data;
    struct pw_buffer *b = pw_stream_dequeue_buffer(c_stream);
    if (!b) return;
    struct spa_buffer *buf = b->buffer;
    const float *src = buf->datas[0].data;
    if (src && c_fn) {
        int32_t n = (int32_t)(buf->datas[0].chunk->size / sizeof(float));
        c_fn(c_user, src, n);
    }
    pw_stream_queue_buffer(c_stream, b);
}
static void on_capture_param(void *data, uint32_t id, const struct spa_pod *param) {
    (void)data;
    if (!param || id != SPA_PARAM_Format) return;
    struct spa_audio_info_raw info;
    if (spa_format_audio_raw_parse(param, &info) >= 0 && info.rate > 0) c_rate = (int32_t)info.rate;
}
static const struct pw_stream_events capture_events = {
    PW_VERSION_STREAM_EVENTS, .process = on_capture_process, .param_changed = on_capture_param,
};

int pa_capture_start(pa_capture_fn fn, void *user, int32_t rate) {
    if (c_loop) return 0;
    c_fn = fn; c_user = user; c_rate = rate;
    if (!g_inited) { pw_init(NULL, NULL); g_inited = 1; }
    c_loop = pw_thread_loop_new("polyharmonicon-capture", NULL);
    if (!c_loop) return -1;
    struct pw_properties *props = pw_properties_new(
        PW_KEY_MEDIA_TYPE, "Audio", PW_KEY_MEDIA_CATEGORY, "Capture", PW_KEY_MEDIA_ROLE, "Music",
        PW_KEY_APP_NAME, "Polyharmonicon", PW_KEY_NODE_NAME, "polyharmonicon-input", NULL);
    /* POLYHARMONICON_INPUT=<node name|serial> picks the source when the session has no default one. */
    if (getenv("POLYHARMONICON_INPUT")) pw_properties_set(props, PW_KEY_TARGET_OBJECT, getenv("POLYHARMONICON_INPUT"));
    c_stream = pw_stream_new_simple(pw_thread_loop_get_loop(c_loop), "Polyharmonicon input", props, &capture_events, NULL);
    if (!c_stream) { pw_thread_loop_destroy(c_loop); c_loop = NULL; return -2; }
    uint8_t pod_buf[1024];
    struct spa_pod_builder b = SPA_POD_BUILDER_INIT(pod_buf, sizeof pod_buf);
    const struct spa_pod *params[1];
    params[0] = spa_format_audio_raw_build(&b, SPA_PARAM_EnumFormat,
        &SPA_AUDIO_INFO_RAW_INIT(.format = SPA_AUDIO_FORMAT_F32, .channels = 1, .rate = (uint32_t)rate));
    if (pw_stream_connect(c_stream, PW_DIRECTION_INPUT, PW_ID_ANY,
            PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS | PW_STREAM_FLAG_RT_PROCESS, params, 1) < 0) {
        pw_stream_destroy(c_stream); c_stream = NULL; pw_thread_loop_destroy(c_loop); c_loop = NULL; return -3;
    }
    if (pw_thread_loop_start(c_loop) < 0) return -4;
    return 0;
}
void pa_capture_stop(void) {
    if (!c_loop) return;
    pw_thread_loop_stop(c_loop);
    if (c_stream) { pw_stream_destroy(c_stream); c_stream = NULL; }
    pw_thread_loop_destroy(c_loop); c_loop = NULL;
}
int32_t pa_capture_rate(void) { return c_rate; }
