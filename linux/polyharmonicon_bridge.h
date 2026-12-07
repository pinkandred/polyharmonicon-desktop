#ifndef POLYHARMONICON_BRIDGE_H
#define POLYHARMONICON_BRIDGE_H
#ifdef __cplusplus
extern "C" {
#endif
/* Instrument lifecycle */
int ph_init(void);
void ph_shutdown(void);
void ph_pump(void);
long long ph_revision(void);
/* JSON in / out. Returned strings are malloc'd: free with ph_free. */
char *ph_state(void);
char *ph_call(const char *name, const char *args_json);
void ph_free(char *p);
/* Level meters for the UI: JSON array [track1…track8 post-fader peaks, master L, master R, tape seconds recorded] */
char *ph_meters(void);
/* Audio */
int ph_audio_streaming(void);
char *ph_audio_error(void);
void ph_render(float *out, int frames);   /* PH_OFFLINE=1 only */
#ifdef __cplusplus
}
#endif
#endif
