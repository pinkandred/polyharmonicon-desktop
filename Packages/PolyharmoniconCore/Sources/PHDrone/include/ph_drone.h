#ifndef PH_DRONE_H
#define PH_DRONE_H
/*
 * DRONE — a chord-born drone voice for the Polyharmonicon.
 *
 * Self-contained: plain C99 + libm, no app, UI or platform dependencies, so the same core can
 * become a standalone plugin that takes its chords from MIDI. Our own implementation; ideas
 * credited in linux/DRONE_DSP_RESEARCH.md (Shepard/Risset, Rings-style sympathetic strings,
 * tanpura jawari, SOLARIUM-23A's swirl/drift, Drosera's noise-fed strings). No code copied.
 *
 * Real-time contract: every byte is allocated in ph_drone_create (call it off the audio thread).
 * ph_drone_set_* and ph_drone_render never allocate, lock or block, and are meant to be called
 * from the audio thread (set the chord / params / tempo, then render, once per block).
 */
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PHDrone PHDrone;

/* Every knob is 0…1 (the panel's 0…100 / 100). */
typedef struct {
    float spread;    /* close cluster → voices spread over three octaves                        */
    float detune;    /* stepped: OFF (pure) · 1/BAR · 1/2 BAR · 1/BEAT · 2/BEAT · 4/BEAT beating  */
    float drift;     /* slow random pitch walk, shared by each voice's pair so beats stay locked */
    float glide;     /* chord-change glide time, 0 = OFF (instant), else 0.02 … 8 s             */
    float swirl;     /* stereo orbit depth (one turn every four bars)                           */
    float strings;   /* sympathetic strings level                                               */
    float buzz;      /* jawari bridge on the strings                                            */
    float air;       /* breath noise into the strings (and a little straight out)               */
    float cut;       /* 12 dB filter cutoff, 40 Hz … 20 kHz                                      */
    float reso;      /* filter resonance                                                         */
    int32_t mode;    /* 0 = LP, 1 = BP                                                           */
    float drive;     /* saturating drive into the filter (loudness-compensated)                 */
    float rise;      /* level of the Shepard–Risset rise / fall on a climb                      */
    float airRate;   /* gust speed of the air, 0.05 … 3 Hz                                       */
    float attack;    /* 0.005 … 20 s                                                             */
    float release;   /* 0.05 … 30 s                                                              */
    float level;     /* output level (0.5 = unity)                                              */
    /* LEAD: a monophonic two-oscillator voice on top of the drone, through the same drive, filter and swirl. */
    float lead;      /* lead level (0 = off)                                                     */
    float leadWave;  /* both oscillators: sine → saw → square                                    */
    float leadGlide; /* portamento between lead notes, 0 (instant) … 2 s                         */
    float snarl;     /* 0 = A and B side by side; up = A hard-synced to B (windowed) + B FM'd by A */
} PHDroneParams;

void ph_drone_default_params(PHDroneParams *p);

PHDrone *ph_drone_create(double sampleRate);
void     ph_drone_destroy(PHDrone *d);
void     ph_drone_reset(PHDrone *d);            /* silence everything, keep params/tempo */
/* Change the host rate without allocating (silences the voice; buffers are sized for up to 96 kHz). */
void     ph_drone_set_sample_rate(PHDrone *d, double sampleRate);

void ph_drone_set_params(PHDrone *d, const PHDroneParams *p);
void ph_drone_set_tempo(PHDrone *d, double bpm);
/* The chord to hold: MIDI note numbers (fractional allowed), the chord's root pitch class
 * (0…11, or −1 = the lowest note's). n = 0 releases. Voices lead smoothly from the last chord. */
void ph_drone_set_chord(PHDrone *d, const float *midi, int n, int rootPC);
/* LEAD: play a note on top of the drone (MIDI, fractional allowed; vel 0…1). Legato: a new note while one sounds
 * glides there without retriggering. Lead notes are tuned pure against the held chord's root, like the drone. */
void ph_drone_lead_on(PHDrone *d, float midi, float vel);
void ph_drone_lead_off(PHDrone *d);

/* A climb happened: +1 = up a row (endless rise), −1 = down (endless fall). Call after set_chord. */
void ph_drone_climb(PHDrone *d, int dir);

/* ADDS n frames into mid and side (L = mid + side, R = mid − side). */
void ph_drone_render(PHDrone *d, float *mid, float *side, int n);

/* 1 while anything still sounds (gate, release tail, ringing strings, a rise). */
int  ph_drone_is_active(const PHDrone *d);

/* Knob → unit maps (readouts share them so the panel and the sound never disagree). */
float ph_drone_glide_seconds(float x);
float ph_drone_attack_seconds(float x);
float ph_drone_release_seconds(float x);
float ph_drone_cut_hz(float x);
float ph_drone_air_rate_hz(float x);
int   ph_drone_beat_step(float x);              /* 0 OFF, 1 1/BAR, 2 1/2 BAR, 3 1/BEAT, 4 2/BEAT, 5 4/BEAT */
float ph_drone_beat_hz(float x, double bpm);    /* beat rate between each voice's two oscillators */
float ph_drone_lead_glide_seconds(float x);      /* 0 = instant                                    */

/* Test / lab hooks (cheap reads, any thread, values may be one block stale). */
int   ph_drone_voice_count(void);
float ph_drone_debug_voice_hz(const PHDrone *d, int voice);    /* current (gliding) centre frequency */
float ph_drone_debug_target_hz(const PHDrone *d, int voice);   /* where it is gliding to             */
float ph_drone_debug_envelope(const PHDrone *d);
int   ph_drone_debug_rise_active(const PHDrone *d);
float ph_drone_debug_lead_hz(const PHDrone *d);                /* current (gliding) lead frequency    */
float ph_drone_debug_lead_env(const PHDrone *d);

#ifdef __cplusplus
}
#endif
#endif
