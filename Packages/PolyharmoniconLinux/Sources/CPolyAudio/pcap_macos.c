#include "CPolyAudio.h"
/* External capture is deliberately unavailable in this first port. Internal resampling
 * uses the shared VoicePool tap and does not call this backend. */
static int state = PCAP_IDLE;
int pcap_start(int32_t mode, const char *target, int32_t rate, int32_t seconds) {
    (void)mode; (void)target; (void)rate; (void)seconds;
    state = PCAP_ERROR; return -1;
}
void pcap_stop(void) { state = PCAP_IDLE; }
int pcap_state(void) { return state; }
int32_t pcap_rate(void) { return 48000; }
int64_t pcap_written(void) { return 0; }
int64_t pcap_capacity(void) { return 0; }
int64_t pcap_silent_frames(void) { return 0; }
int64_t pcap_clipped_frames(void) { return 0; }
const char *pcap_error(void) { return "External capture unavailable on macOS"; }
void pcap_take_peaks(float *l, float *r) { if (l) *l = 0; if (r) *r = 0; }
int32_t pcap_read(float *dst, int64_t from, int32_t n) {
    (void)dst; (void)from; (void)n; return 0;
}
