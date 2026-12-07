#include "CPolyMIDI.h"
#include <CoreMIDI/CoreMIDI.h>
#include <mach/mach_time.h>
#include <time.h>
#include <string.h>
#include <pthread.h>

/* The desktop clock is CLOCK_MONOTONIC nanoseconds on both platforms. CoreMIDI
 * timestamps are mach ticks, so translate only at this device boundary. */
static MIDIClientRef client;
static MIDIPortRef input, output;
static MIDIEndpointRef virtual_in, virtual_out;
static pm_event_fn event;
static mach_timebase_info_data_t timebase;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
typedef struct {
    MIDIEndpointRef endpoint;
    unsigned char status, data[2], used;
    int sysex;
} Source;
static Source sources[128], virtual_parser;
static int source_count, dest_count;
static MIDIEndpointRef dests[128];

static uint64_t now_ns(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec;
}
static uint64_t ticks_to_ns(uint64_t ticks) {
    uint64_t current = mach_absolute_time(), ns = now_ns();
    uint64_t delta = (uint64_t)((long double)(ticks > current ? ticks - current : current - ticks)
                               * timebase.numer / timebase.denom);
    return ticks > current ? ns + delta : (ns > delta ? ns - delta : 0);
}
static uint64_t ns_to_ticks(uint64_t ns) {
    uint64_t current = now_ns();
    return !ns || ns <= current ? 0 : mach_absolute_time() +
        (uint64_t)((long double)(ns - current) * timebase.denom / timebase.numer);
}
static void read_packets(const MIDIPacketList *list, void *user, void *connection) {
    (void)user;
    Source *src = connection ? connection : &virtual_parser;
    const MIDIPacket *packet = &list->packet[0];
    for (UInt32 p = 0; p < list->numPackets; p++, packet = MIDIPacketNext(packet)) {
        uint64_t ns = packet->timeStamp ? ticks_to_ns(packet->timeStamp) : now_ns();
        for (UInt16 i = 0; i < packet->length; i++) {
            unsigned char b = packet->data[i];
            if (b >= 0xf8) {
                int kind = b == 0xf8 ? PM_CLOCK : b == 0xfa ? PM_START :
                           b == 0xfb ? PM_CONTINUE : b == 0xfc ? PM_STOP : 0;
                if (kind && event) event(kind, 0, 0, ns);
                continue;
            }
            if (b & 0x80) {
                src->used = 0; src->sysex = b == 0xf0;
                src->status = b < 0xf0 ? b : 0;
                continue;
            }
            if (src->sysex || !src->status) continue;
            src->data[src->used++] = b;
            int count = (src->status & 0xe0) == 0xc0 ? 1 : 2;
            if (src->used < count) continue;
            int kind = (src->status & 0xf0) == 0x90 && src->data[1] ? PM_NOTE_ON :
                       (src->status & 0xf0) == 0x80 || (src->status & 0xf0) == 0x90 ? PM_NOTE_OFF : 0;
            if (kind && event) event(kind, src->data[0], src->data[1], ns);
            src->used = 0;
        }
    }
}
static void rescan(void) {
    pthread_mutex_lock(&lock);
    /* Keep connection contexts stable when devices come and go. */
    source_count = 0;
    for (int slot = 0; slot < 128; slot++) {
        MIDIEndpointRef ep = sources[slot].endpoint;
        if (!ep) continue;
        int found = 0;
        for (ItemCount i = 0; i < MIDIGetNumberOfSources(); i++)
            if (MIDIGetSource(i) == ep) found = 1;
        if (!found) {
            MIDIPortDisconnectSource(input, ep);
            sources[slot].endpoint = 0;
        }
    }
    for (ItemCount i = 0; i < MIDIGetNumberOfSources(); i++) {
        MIDIEndpointRef ep = MIDIGetSource(i);
        if (ep == virtual_out) continue;
        int found = 0, free_slot = -1;
        for (int s = 0; s < 128; s++) {
            if (sources[s].endpoint == ep) found = 1;
            if (!sources[s].endpoint && free_slot < 0) free_slot = s;
        }
        if (found) { source_count++; continue; }
        if (free_slot >= 0) {
            Source *s = &sources[free_slot];
            memset(s, 0, sizeof *s); s->endpoint = ep;
            if (MIDIPortConnectSource(input, ep, s) == noErr) source_count++;
            else s->endpoint = 0;
        }
    }
    dest_count = 0;
    for (ItemCount i = 0; i < MIDIGetNumberOfDestinations() && dest_count < 128; i++) {
        MIDIEndpointRef ep = MIDIGetDestination(i);
        if (ep != virtual_in) dests[dest_count++] = ep;
    }
    pthread_mutex_unlock(&lock);
}
static void notify(const MIDINotification *notification, void *user) {
    (void)user;
    if (notification->messageID == kMIDIMsgSetupChanged && input && output) {
        rescan();
        if (event) event(PM_SETUP, 0, 0, now_ns());
    }
}
int pm_start(pm_event_fn fn) {
    if (client) return 0;
    event = fn; mach_timebase_info(&timebase);
    OSStatus rc = MIDIClientCreate(CFSTR("Polyharmonicon"), notify, NULL, &client);
    if (!rc) rc = MIDIInputPortCreate(client, CFSTR("Polyharmonicon In"), read_packets, NULL, &input);
    if (!rc) rc = MIDIOutputPortCreate(client, CFSTR("Polyharmonicon Out"), &output);
    if (!rc) rc = MIDIDestinationCreate(client, CFSTR("Polyharmonicon In"), read_packets, NULL, &virtual_in);
    if (!rc) rc = MIDISourceCreate(client, CFSTR("Polyharmonicon Out"), &virtual_out);
    if (rc) { pm_stop(); return (int)rc; }
    rescan(); return 0;
}
void pm_stop(void) {
    if (input) MIDIPortDispose(input);
    if (output) MIDIPortDispose(output);
    input = output = 0;
    if (virtual_in) MIDIEndpointDispose(virtual_in);
    if (virtual_out) MIDIEndpointDispose(virtual_out);
    virtual_in = virtual_out = 0;
    if (client) MIDIClientDispose(client);
    client = 0; event = NULL; source_count = dest_count = 0;
    memset(sources, 0, sizeof sources); memset(&virtual_parser, 0, sizeof virtual_parser);
}
int pm_source_count(void) { pthread_mutex_lock(&lock); int n = source_count; pthread_mutex_unlock(&lock); return n; }
int pm_dest_count(void) { pthread_mutex_lock(&lock); int n = dest_count; pthread_mutex_unlock(&lock); return n; }
const char *pm_dest_name(int i) {
    static char name[256]; CFStringRef text = NULL;
    pthread_mutex_lock(&lock);
    if (i >= 0 && i < dest_count) MIDIObjectGetStringProperty(dests[i], kMIDIPropertyDisplayName, &text);
    pthread_mutex_unlock(&lock);
    strcpy(name, "—");
    if (text) { CFStringGetCString(text, name, sizeof name, kCFStringEncodingUTF8); CFRelease(text); }
    return name;
}
static void send_bytes(const UInt8 *bytes, int length, int dest, uint64_t ns) {
    if (!output) return;
    MIDIPacketList list;
    MIDIPacket *packet = MIDIPacketListInit(&list);
    MIDIPacketListAdd(&list, sizeof list, packet, ns_to_ticks(ns), length, bytes);
    pthread_mutex_lock(&lock);
    if (dest > 0 && dest <= dest_count) MIDISend(output, dests[dest - 1], &list);
    else if (dest == 0) {
        for (int i = 0; i < dest_count; i++) MIDISend(output, dests[i], &list);
        if (virtual_out) MIDIReceived(virtual_out, &list);
    }
    pthread_mutex_unlock(&lock);
}
void pm_send(int status, int d1, int d2, int dest, uint64_t ns) {
    int type = status & 0xf0;
    if (type != 0x80 && type != 0x90 && type != 0xb0 && type != 0xc0) return;
    UInt8 bytes[] = {(UInt8)status, (UInt8)(d1 & 127), (UInt8)(d2 & 127)};
    send_bytes(bytes, type == 0xc0 ? 2 : 3, dest, ns);
}
void pm_send_realtime(int status, uint64_t ns) {
    UInt8 byte = (UInt8)status;
    if (status == 0xf8 || status == 0xfa || status == 0xfb || status == 0xfc) send_bytes(&byte, 1, 0, ns);
}
