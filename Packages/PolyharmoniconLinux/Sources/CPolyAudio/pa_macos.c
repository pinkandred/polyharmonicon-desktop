#include "CPolyAudio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <stdio.h>
#include <string.h>

/* Device adapter only: the unchanged Swift callback renders all musical/DSP state.
 * DefaultOutput converts the fixed client rate to the current default device rate. */
static AudioUnit output;
static pa_render_fn render;
static void *render_user;
static int32_t client_rate = 48000;
static int32_t streaming;
static char error_text[128];

static OSStatus process(void *user, AudioUnitRenderActionFlags *flags,
                        const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                        AudioBufferList *buffers) {
    (void)user; (void)flags; (void)time; (void)bus;
    if (buffers->mNumberBuffers != 1 || !buffers->mBuffers[0].mData ||
        buffers->mBuffers[0].mDataByteSize < frames * 2 * sizeof(float))
        return kAudio_ParamError;
    render(render_user, buffers->mBuffers[0].mData, (int32_t)frames);
    pa_store_i32(&streaming, 1);
    return noErr;
}

int pa_start(pa_render_fn fn, void *user, int32_t rate, int32_t quantum) {
    (void)quantum; /* DefaultOutput owns the hardware quantum; never change global device settings. */
    if (output) return 0;
    error_text[0] = 0;
    if (!fn || rate <= 0) return -1;
    render = fn; render_user = user; client_rate = rate;
    AudioComponentDescription desc = {kAudioUnitType_Output, kAudioUnitSubType_DefaultOutput,
                                       kAudioUnitManufacturer_Apple, 0, 0};
    AudioComponent component = AudioComponentFindNext(NULL, &desc);
    OSStatus status = component ? AudioComponentInstanceNew(component, &output) : kAudio_ParamError;
    if (status == noErr) {
        AudioStreamBasicDescription format = {0};
        format.mSampleRate = rate;
        format.mFormatID = kAudioFormatLinearPCM;
        format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked;
        format.mBytesPerPacket = format.mBytesPerFrame = 2 * sizeof(float);
        format.mFramesPerPacket = 1; format.mChannelsPerFrame = 2; format.mBitsPerChannel = 32;
        status = AudioUnitSetProperty(output, kAudioUnitProperty_StreamFormat,
                                      kAudioUnitScope_Input, 0, &format, sizeof format);
    }
    if (status == noErr) {
        AURenderCallbackStruct callback = {process, NULL};
        status = AudioUnitSetProperty(output, kAudioUnitProperty_SetRenderCallback,
                                      kAudioUnitScope_Input, 0, &callback, sizeof callback);
    }
    if (status == noErr) status = AudioUnitInitialize(output);
    if (status == noErr) status = AudioOutputUnitStart(output);
    if (status != noErr) {
        snprintf(error_text, sizeof error_text, "Core Audio output failed (OSStatus %d)", (int)status);
        pa_stop();
        return (int)status;
    }
    return 0;
}

void pa_stop(void) {
    if (output) {
        AudioOutputUnitStop(output);
        AudioUnitUninitialize(output);
        AudioComponentInstanceDispose(output);
        output = NULL;
    }
    pa_store_i32(&streaming, 0);
}
int32_t pa_sample_rate(void) { return client_rate; }
int pa_streaming(void) { return pa_load_i32(&streaming); }
const char *pa_last_error(void) { return error_text[0] ? error_text : NULL; }

/* Explicit capability gap; no silent stream or pretend capture device. */
int pa_capture_start(pa_capture_fn fn, void *user, int32_t rate) {
    (void)fn; (void)user; (void)rate; return -1;
}
void pa_capture_stop(void) {}
int32_t pa_capture_rate(void) { return client_rate; }
