// driver-facts.m — what the Sixty-series' driver says of a mixer that its Control Panel's BoxModel (SixtyPanel.swift)
// repeats, one fact a line, as controlpaneltest prints the BoxModel's (--facts): test-control-panel.sh compares the two, so
// the panel's copy can't drift from the driver. Built with the driver's source and run on the host: no mixer, no CoreAudio
// server.
// The model is the first row's (plugin/SixtyModels.h), attached as the driver attaches a mixer, as --facts prints the
// BoxModel the panel shows until it finds one: the first. The other rows' facts reach the driver and the panel through the
// same row and the same code as the first's, so a row of their own would check nothing more; what is copied, the
// driver's names and IDs that aren't in a row, is the same for every model.
#include "SixtyDevice.m"

// A string the driver's device answers with, from its own property getter.
static void device_string(const char *what, AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef s = NULL;
    UInt32 size = sizeof s;
    char buf[256] = "";
    if (SIXTY_GetPropertyData(NULL, kObjDevice, 0, &a, 0, NULL, size, &size, &s) == 0 && s) {
        CFStringGetCString(s, buf, sizeof buf, kCFStringEncodingUTF8);
        CFRelease(s);
    }
    printf("%s %s\n", what, buf);
}

// The length of a CFData the driver's device answers with, from its own property getter; -1 if it has none.
static long device_data_length(AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 size = sizeof d;
    long n = -1;
    if (SIXTY_GetPropertyData(NULL, kObjDevice, 0, &a, 0, NULL, size, &size, &d) == 0 && d) {
        n = CFDataGetLength(d);
        CFRelease(d);
    }
    return n;
}

int main(void) {
    // The first model attached.
    usb_set_model(&kRaneModels[0]);
    const RaneModel *m = sixty_model();
    // Its names: the panel's are the row's title, and "Rane" before it, which the driver's tools use too. The device's
    // own names are Rane's (the row's name and product), as Serato DJ Pro matches them, so they aren't the panel's.
    printf("name %s\n", m->title);
    printf("full name Rane %s\n", m->title);
    // The device's UID, from its own property getter.
    device_string("device uid", kAudioDevicePropertyDeviceUID);
    // Its custom properties' prefix: the status's selector without its last letter.
    printf("property prefix %c%c%c\n", (char)(kSixtyPropStatus >> 24), (char)(kSixtyPropStatus >> 16), (char)(kSixtyPropStatus >> 8));
    // The USB IDs: the vendor's, and the model's product ID.
    printf("vendor 0x%04x\n", VID);
    printf("products 0x%04x\n", box_model()->pid);
    // ... and the one it reconnects with after HID 0x1a, which the driver doesn't open (plugin/SixtyModels.h), if any.
    printf("alt products");
    if (m->alt_pid) printf(" 0x%04x", m->alt_pid);
    printf("\n");
    // The decks with thru and their notes: none on any Sixty-series mixer (thru_pairs 0).
    printf("decks %d\n", m->thru_pairs);
    printf("thru notes");
    for (int d = 0; d < m->thru_pairs; d++) printf(" 0x%02x", m->thru_base + d * m->thru_stride);
    printf("\n");
    // The channels metered ('sixm': each input, then each output), as the driver serves them, and the rates.
    printf("meter channels %ld\n", device_data_length(kSixtyPropMeters) / (long)sizeof(Float32));
    static const Float64 rates[] = { RATES };
    printf("rates");
    for (size_t i = 0; i < sizeof rates / sizeof *rates; i++) printf(" %d", (int)rates[i]);
    printf("\n");
    return 0;
}
