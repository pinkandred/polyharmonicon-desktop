/* Focused native backend smoke test: real default output callbacks and a CoreMIDI loopback.
 * No MIDI hardware is needed; test endpoints are disposed before exit. */
#include "CPolyAudio.h"
#include "CPolyMIDI.h"
#include <CoreMIDI/CoreMIDI.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <assert.h>
#include <string.h>
#include <stdio.h>
#include <time.h>

static atomic_int frames_rendered, note_on, note_off, clocks, starts, stops, outbound;
static atomic_uint_fast64_t received_time;
static void render(void *user, float *samples, int32_t frames) {
    (void)user; memset(samples, 0, frames * 2 * sizeof(float));
    atomic_fetch_add(&frames_rendered, frames);
}
static void event(int kind, int a, int b, uint64_t ns) {
    if (kind == PM_NOTE_ON) { assert(a == 60 || a == 64); assert(b == 90); note_on++; }
    if (kind == PM_NOTE_OFF) { assert(a == 60 || a == 64); note_off++; }
    if (kind == PM_CLOCK) clocks++;
    if (kind == PM_START) starts++;
    if (kind == PM_STOP) stops++;
    if (kind != PM_SETUP) atomic_store(&received_time, ns);
}
static void read_output(const MIDIPacketList *list, void *user, void *connection) {
    (void)user; (void)connection;
    const MIDIPacket *p = &list->packet[0];
    for (UInt32 i = 0; i < list->numPackets; i++, p = MIDIPacketNext(p))
        if (p->length == 3 && p->data[0] == 0x90 && p->data[1] == 67 && p->data[2] == 80) outbound++;
}
static uint64_t ns_now(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000ull + t.tv_nsec;
}
static void pump(double seconds) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
}
int main(void) {
    assert(pa_start(render, NULL, 48000, 256) == 0);
    pump(0.5);
    assert(pa_streaming() && pa_sample_rate() == 48000 && frames_rendered > 0);
    assert(pa_last_error() == NULL);
    pa_stop(); assert(!pa_streaming());
    assert(pa_start(render, NULL, 48000, 256) == 0); pump(0.1); pa_stop();
    puts("PASS Core Audio: real callbacks, fixed client rate, stop/restart");

    MIDIClientRef test_client; MIDIEndpointRef source, destination;
    assert(MIDIClientCreate(CFSTR("PH port smoke"), NULL, NULL, &test_client) == noErr);
    assert(MIDISourceCreate(test_client, CFSTR("PH smoke source"), &source) == noErr);
    assert(MIDIDestinationCreate(test_client, CFSTR("PH smoke destination"), read_output, NULL, &destination) == noErr);
    assert(pm_start(event) == 0); pump(0.2);
    assert(pm_source_count() >= 1 && pm_dest_count() >= 1);
    int dest = -1;
    for (int i = 0; i < pm_dest_count(); i++)
        if (strstr(pm_dest_name(i), "PH smoke destination")) dest = i + 1;
    assert(dest > 0);
    /* Running status, clock between notes, velocity-zero note-off. */
    UInt8 bytes[] = {0xfa, 0xf8, 0x90, 60, 90, 64, 90, 60, 0, 0x80, 64, 0, 0xfc};
    MIDIPacketList list;
    MIDIPacketListAdd(&list, sizeof list, MIDIPacketListInit(&list), mach_absolute_time(), sizeof bytes, bytes);
    assert(MIDIReceived(source, &list) == noErr); pump(0.2);
    assert(note_on == 2 && note_off == 2 && clocks == 1 && starts == 1 && stops == 1);
    uint64_t ns = received_time, now = ns_now();
    assert(ns <= now && now - ns < 1000000000ull);
    pm_send(0x90, 67, 80, dest, ns_now() + 50000000ull); pump(0.2);
    assert(outbound == 1);
    MIDIEndpointDispose(source); MIDIEndpointDispose(destination); pump(0.2);
    for (int i = 0; i < pm_dest_count(); i++) assert(!strstr(pm_dest_name(i), "PH smoke destination"));
    pm_stop(); MIDIClientDispose(test_client);
    puts("PASS CoreMIDI: input, running status, clock/transport, timestamp conversion, scheduled output, hotplug removal");
    return 0;
}
