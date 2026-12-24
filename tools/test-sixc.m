// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixctest: host-side checks of the driver's MIDI settings property, 'sixc' (make sixctest), with no
 * mixer and no coreaudiod: the driver's own source, with a stand-in for the HAL's host interface.
 *
 * It checks:
 *   - each model starts with Rane's defaults, and keeps its own settings: a change made with one model
 *     attached isn't seen with another;
 *   - a write changes only the fields it names; writers of different fields, interleaved from two
 *     threads, both keep their changes;
 *   - a write for another model, one naming no field or an unknown one, and one of the wrong size are
 *     refused and change nothing;
 *   - every accepted write is stored under its model's key and counted as a set of its kind (channels
 *     or beat clock), even when it sets the value already there; a refused write isn't counted;
 *   - writes are announced (PropertiesChanged) as the driver's other changes are (prop_notify): two made
 *     before the HAL is told share one call, none is announced while the device is out of the HAL's list,
 *     and a refused write announces nothing;
 *   - settings stored earlier are loaded back, per model.
 * Prints PASS or FAIL and exits 0 or 1.
 */
#include "../plugin/SixtyDevice.m"
#include <stdio.h>

static int g_fails;
#define CHECK(cond, ...) do { if (!(cond)) { if (g_fails++ < 20) { printf("FAIL: " __VA_ARGS__); printf("\n"); } } } while (0)

/* The stand-in host: storage in a dictionary, and a count of PropertiesChanged for 'sixc'. A call telling of the status
   can be held (g_hold) until the test lets it go, keeping prop_notify's queue busy meanwhile; g_held says it has begun. */
static CFMutableDictionaryRef g_store;
static _Atomic int g_changed;
static dispatch_semaphore_t g_hold, g_held;
static OSStatus h_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    for (UInt32 i = 0; i < n; i++) {
        if (a[i].mSelector == kSixtyPropMidiSettings) g_changed++;
        if (a[i].mSelector == kSixtyPropStatus && g_hold) { dispatch_semaphore_signal(g_held); dispatch_semaphore_wait(g_hold, DISPATCH_TIME_FOREVER); }
    }
    return 0;
}
/* prop_notify tells the HAL from a queue of its own: long enough for what was asked of it to be told. */
static void told(void) { usleep(100 * 1000); }
/* The stand-in's storage is a CFMutableDictionary, which isn't safe to change from two threads, and the
   test's writer threads store at once: a lock keeps it whole. */
static pthread_mutex_t g_store_lock = PTHREAD_MUTEX_INITIALIZER;
static OSStatus h_copy(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *v) {
    pthread_mutex_lock(&g_store_lock);
    CFPropertyListRef x = CFDictionaryGetValue(g_store, k);
    *v = x ? CFRetain(x) : NULL;
    pthread_mutex_unlock(&g_store_lock);
    return *v ? 0 : kAudioHardwareUnknownPropertyError;
}
static OSStatus h_write(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef v) {
    pthread_mutex_lock(&g_store_lock);
    CFDictionarySetValue(g_store, k, v);
    pthread_mutex_unlock(&g_store_lock);
    return 0;
}
static OSStatus h_delete(AudioServerPlugInHostRef h, CFStringRef k) {
    pthread_mutex_lock(&g_store_lock);
    CFDictionaryRemoveValue(g_store, k);
    pthread_mutex_unlock(&g_store_lock);
    return 0;
}
static OSStatus h_config(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void *i) { return 0; }
static AudioServerPlugInHostInterface g_stub = { h_changed, h_copy, h_write, h_delete, h_config };

static const AudioObjectPropertyAddress kSixc = { kSixtyPropMidiSettings, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };

static bool read_block(SixtyMidiSettingsBlock *b) {
    CFDataRef d = NULL; UInt32 sz = sizeof d;
    if (SIXTY_GetPropertyData(NULL, kObjDevice, 0, &kSixc, 0, NULL, sizeof d, &sz, &d) != 0 || !d) return false;
    bool ok = CFDataGetLength(d) == (CFIndex)sizeof *b;
    if (ok) memcpy(b, CFDataGetBytePtr(d), sizeof *b);
    CFRelease(d);
    return ok;
}
static OSStatus write_raw(const void *p, size_t n) {
    CFDataRef d = CFDataCreate(NULL, p, (CFIndex)n);
    OSStatus st = SIXTY_SetPropertyData(NULL, kObjDevice, 0, &kSixc, 0, NULL, sizeof d, &d);
    CFRelease(d);
    return st;
}
static OSStatus write_fields(uint16_t pid, uint32_t fields, SixtyMidiSettings s) {
    SixtyMidiSettingsWrite w = { .model_pid = pid, .fields = fields, .s = s };
    return write_raw(&w, sizeof w);
}
static bool same(SixtyMidiSettings a, SixtyMidiSettings b) { return !memcmp(&a, &b, sizeof a); }

/* Two threads writing different fields of the attached model, interleaved. */
static void *writer(void *arg) {
    uintptr_t which = (uintptr_t)arg;
    uint16_t pid = sixty_model()->pid;
    for (int i = 1; i <= 2000; i++) {
        SixtyMidiSettings s = { .in_channel = i % 16 + 1, .out_channel = i % 16 + 1, .clock_send = i & 1, .clock_receive = i & 1 };
        if (which == 0) write_fields(pid, SIXTY_MIDI_FIELD_IN_CHANNEL | SIXTY_MIDI_FIELD_OUT_CHANNEL, s);
        else            write_fields(pid, SIXTY_MIDI_FIELD_CLOCK_SEND | SIXTY_MIDI_FIELD_CLOCK_RECEIVE, s);
    }
    return NULL;
}

int main(void) {
    g_store = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    g_host = &g_stub;
    atomic_store(&g_hal_listed, true);   /* the device is in the HAL's list, as when a client writes 'sixc' */
    midi_settings_load();
    const SixtyMidiSettings def = SIXTY_MIDI_SETTINGS_DEFAULT;
    SixtyMidiSettingsBlock b;

    /* Defaults, and the block names the attached model. */
    for (size_t i = 0; i < SIXTY_NMODELS; i++) {
        usb_set_model(&kSixtyModels[i]);
        CHECK(read_block(&b) && b.model_pid == kSixtyModels[i].pid && same(b.s, def), "%s: not Rane's defaults", kSixtyModels[i].name);
    }

    /* Per field: the channels, then the beat clock, each leaving the other alone. */
    const SixtyModel *m62 = sixty_model_for_pid(0x0009), *m68 = sixty_model_for_pid(0x0004);
    usb_set_model(m62);
    CHECK(write_fields(m62->pid, SIXTY_MIDI_FIELD_IN_CHANNEL | SIXTY_MIDI_FIELD_OUT_CHANNEL,
                       (SixtyMidiSettings){ .in_channel = 5, .out_channel = 6, .clock_send = 9, .clock_receive = 9 }) == 0, "channel write refused");
    CHECK(read_block(&b) && b.s.in_channel == 5 && b.s.out_channel == 6 && b.s.clock_send == def.clock_send &&
          b.s.clock_receive == def.clock_receive, "a channel write changed the beat clock");
    CHECK(write_fields(m62->pid, SIXTY_MIDI_FIELD_CLOCK_SEND, (SixtyMidiSettings){ .in_channel = 9, .clock_send = 1 }) == 0, "clock write refused");
    CHECK(read_block(&b) && b.s.in_channel == 5 && b.s.out_channel == 6 && b.s.clock_send == 1 && b.s.clock_receive == def.clock_receive,
          "a beat-clock write changed another field");

    /* Announced: two writes made while prop_notify's queue is busy (a call telling of the status held) share one call. */
    told();
    g_hold = dispatch_semaphore_create(0); g_held = dispatch_semaphore_create(0);
    prop_notify(PROP_NOTIFY_STATUS);
    dispatch_semaphore_wait(g_held, DISPATCH_TIME_FOREVER);
    int before = g_changed;
    write_fields(m62->pid, SIXTY_MIDI_FIELD_IN_CHANNEL, (SixtyMidiSettings){ .in_channel = 5 });
    write_fields(m62->pid, SIXTY_MIDI_FIELD_CLOCK_SEND, (SixtyMidiSettings){ .clock_send = 1 });
    dispatch_semaphore_t let_go = g_hold;
    g_hold = NULL;
    dispatch_semaphore_signal(let_go);
    told();
    CHECK(g_changed == before + 1, "two writes while the HAL is being told: PropertiesChanged %d, not 1", g_changed - before);
    /* One on its own: one call. While the device is out of the HAL's list: none. */
    before = g_changed;
    write_fields(m62->pid, SIXTY_MIDI_FIELD_IN_CHANNEL, (SixtyMidiSettings){ .in_channel = 5 });
    told();
    CHECK(g_changed == before + 1, "one write: PropertiesChanged %d, not 1", g_changed - before);
    atomic_store(&g_hal_listed, false);
    before = g_changed;
    write_fields(m62->pid, SIXTY_MIDI_FIELD_IN_CHANNEL, (SixtyMidiSettings){ .in_channel = 5 });
    told();
    atomic_store(&g_hal_listed, true);
    CHECK(g_changed == before, "a write while the device is out of the HAL's list: PropertiesChanged %d, not 0", g_changed - before);

    /* Per model: the Sixty-Eight still has the defaults, and the Sixty-Two its own. */
    usb_set_model(m68);
    CHECK(read_block(&b) && b.model_pid == m68->pid && same(b.s, def), "the Sixty-Two's change reached the Sixty-Eight");
    usb_set_model(m62);
    CHECK(read_block(&b) && b.s.in_channel == 5 && b.s.clock_send == 1, "the Sixty-Two lost its settings");

    /* Refused, and nothing changes. */
    SixtyMidiSettingsBlock was; read_block(&was);
    before = g_changed;
    CHECK(write_fields(m68->pid, SIXTY_MIDI_FIELD_IN_CHANNEL, (SixtyMidiSettings){ .in_channel = 3 }) != 0, "a write for another model was accepted");
    CHECK(write_fields(m62->pid, 0, (SixtyMidiSettings){ .in_channel = 3 }) != 0, "a write naming no field was accepted");
    CHECK(write_fields(m62->pid, 0x10, (SixtyMidiSettings){ .in_channel = 3 }) != 0, "a write naming an unknown field was accepted");
    SixtyMidiSettings old = def;
    CHECK(write_raw(&old, sizeof old) != 0, "a write of the wrong size was accepted");
    told();
    CHECK(read_block(&b) && same(b.s, was.s) && g_changed == before, "a refused write changed something");

    /* Every write counts as a set of its kind, the same value included; refused ones don't count. */
    SixtyMidiSettingsBlock c0, c1;
    read_block(&c0);
    write_fields(m62->pid, SIXTY_MIDI_FIELD_IN_CHANNEL, c0.s);                     /* the value already there */
    read_block(&c1);
    CHECK(c1.channel_sets == c0.channel_sets + 1 && c1.clock_sets == c0.clock_sets, "a same-value channel set wasn't counted once");
    write_fields(m62->pid, SIXTY_MIDI_FIELD_CLOCK_RECEIVE, c1.s);
    write_fields(m62->pid, SIXTY_MIDI_FIELD_CLOCK_RECEIVE, c1.s);
    read_block(&c0);
    CHECK(c0.clock_sets == c1.clock_sets + 2 && c0.channel_sets == c1.channel_sets, "two beat-clock sets weren't counted twice");
    write_fields(m62->pid, SIXTY_MIDI_FIELDS_ALL, c0.s);
    read_block(&c1);
    CHECK(c1.channel_sets == c0.channel_sets + 1 && c1.clock_sets == c0.clock_sets + 1, "a write of both kinds wasn't counted as one of each");
    write_fields(m68->pid, SIXTY_MIDI_FIELD_IN_CHANNEL, c1.s);                     /* refused: another model */
    read_block(&c0);
    CHECK(c0.channel_sets == c1.channel_sets && c0.clock_sets == c1.clock_sets, "a refused write was counted");
    usb_set_model(m68);
    CHECK(read_block(&c0) && c0.channel_sets == 0 && c0.clock_sets == 0, "the Sixty-Two's sets were counted for the Sixty-Eight");
    usb_set_model(m62);

    /* Two writers of different fields at once: both keep their last change. */
    pthread_t t0, t1;
    pthread_create(&t0, NULL, writer, (void *)0);
    pthread_create(&t1, NULL, writer, (void *)1);
    pthread_join(t0, NULL); pthread_join(t1, NULL);
    CHECK(read_block(&b) && b.s.in_channel == 2000 % 16 + 1 && b.s.out_channel == 2000 % 16 + 1 &&
          b.s.clock_send == 0 && b.s.clock_receive == 0, "concurrent writers lost a change: {%d, %d, %d, %d}",
          b.s.in_channel, b.s.out_channel, b.s.clock_send, b.s.clock_receive);

    /* Stored per model, and loaded back. */
    CFStringRef k62 = midi_settings_key(m62), k68 = midi_settings_key(m68);
    CHECK(CFDictionaryContainsKey(g_store, k62) && !CFDictionaryContainsKey(g_store, k68), "storage keys aren't per model");
    CFRelease(k62); CFRelease(k68);
    SixtyMidiSettingsBlock saved; read_block(&saved);
    usb_set_model(m68);
    midi_settings_load();
    usb_set_model(m62);
    CHECK(read_block(&b) && same(b.s, saved.s), "the Sixty-Two's settings didn't load back");
    usb_set_model(m68);
    CHECK(read_block(&b) && same(b.s, def), "the Sixty-Eight didn't load back its defaults");

    printf(g_fails ? "sixctest: FAIL (%d)\n" : "sixctest: PASS (%d failures)\n", g_fails);
    return g_fails ? 1 : 0;
}
