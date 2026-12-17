// SPDX-License-Identifier: GPL-3.0-or-later
// sixtyapitest: check an Api framework the way Serato DJ Pro 2.5.5 uses it. Serato loads the mixer's
// framework from the path below and looks up its functions by the framework's handle: five in the
// Sixty-One's and Sixty-Two's (RH61_* / RH62_*), seven in the Sixty-Eight's (RH_*). This loads it the
// same way, makes the same calls with Rane's signatures, and prints PASS or FAIL for each check.
//
//   make api apitest
//   ./sixtyapitest 61|62|68 [path]               the arm64 slice of the framework at Serato's path,
//                                                or of another build (e.g. ./SixtyOneApi)
//   arch -x86_64 ./sixtyapitest 61|62|68 [path]  Serato 2.5.5 is Intel-only, so this is the slice it loads
//
// With no mixer of that model attached (or no driver), it checks that the framework still behaves as
// Serato needs: open gives a handle, a second handle opens and closes beside it, NULL callbacks are
// accepted, and driver_timer and get_usb_port_status report no device (12) and leave their results
// alone. With the mixer attached and the driver installed, it checks the connected path instead: the
// port status, the port-status callback at open and the 0x37 challenge (the Sixty-Two and Sixty-Eight
// also send one bridge packet, which a Serato on the other computer ignores). Either way it checks get_api_version and
// get_firmware_embedded_version against Rane's constants.
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { RH_OK = 0, RH_ERR_BAD_ARG = 8, RH_ERR_WRONG_REPLY = 11, RH_ERR_NOT_CONNECTED = 12 };

typedef struct { uint8_t data[59]; } RH_bridgepacket_data_t;
typedef struct { int this_port, other_port; } RH_usb_port_status_t;
typedef struct { int major, minor, sub, build; } RH_version_t;

// The three frameworks: Serato's path, the prefix of their own names, the firmware version Rane's
// embeds, whether Serato uses the bridge calls (and keeps one handle open: the Sixty-Eight), and
// whether the framework's own set has the bridge pair.
typedef struct {
    int model;
    const char *path;
    const char *prefix;
    int fw_major, fw_minor;
    int serato_bridge;
    int has_bridge;
} Framework;

static const Framework kFrameworks[] = {
    { 61, "/Library/Frameworks/SixtyOneApi.framework/SixtyOneApi",       "RH61_", 1, 20, 0, 0 },
    { 62, "/Library/Frameworks/SixtyTwoApi.framework/SixtyTwoApi",       "RH62_", 2, 53, 0, 1 },
    { 68, "/Library/Frameworks/SIXTY-EIGHTApi.framework/SIXTY-EIGHTApi", "RH_",   1, 40, 1, 1 },
};

static void *(*API_open)(void);
static void (*API_close)(void *);
static int (*API_driver_timer)(void *, const uint8_t *, int, uint8_t *, int);
static int (*API_get_usb_port_status)(void *, RH_usb_port_status_t *);
static int (*API_get_driver_version)(void *, RH_version_t *);
static int (*API_send_bridge_packet)(void *, const RH_bridgepacket_data_t *);
static int (*API_set_bridgepacket_callback)(void *, void (*)(RH_bridgepacket_data_t *));
static int (*API_set_usb_port_status_callback)(void *, void (*)(RH_usb_port_status_t *));
static int (*API_get_api_version)(RH_version_t *);
static int (*API_get_firmware_embedded_version)(void *, RH_version_t *);

// What the port-status callback delivered.
static pthread_mutex_t g_mtx = PTHREAD_MUTEX_INITIALIZER;
static int g_port_calls;
static RH_usb_port_status_t g_last_port;

static int g_failed;
static void check(int ok, const char *what) {
    printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    fflush(stdout);
    if (!ok) g_failed = 1;
}

static void on_port_status(RH_usb_port_status_t *ps) {
    pthread_mutex_lock(&g_mtx);
    g_port_calls++;
    g_last_port = *ps;
    pthread_mutex_unlock(&g_mtx);
}

static void on_bridge(RH_bridgepacket_data_t *b) { (void)b; }

// The framework's own name for a function: its prefix, then the name.
static void *lookup(void *lib, const Framework *fw, const char *name) {
    char sym[96];
    snprintf(sym, sizeof sym, "%s%s", fw->prefix, name);
    void *p = dlsym(lib, sym);
    if (!p) printf("      not exported: %s\n", sym);
    return p;
}

// With no mixer: what Serato does before and between connections.
static void check_no_mixer(const Framework *fw, void *h) {
    char what[200];
    // Serato's presence check: get_usb_port_status leaves its pre-zeroed result alone, so
    // thisPort != 0 is false.
    RH_usb_port_status_t ps = { 0, 0 };
    int e = API_get_usb_port_status(h, &ps);
    snprintf(what, sizeof what, "%sget_usb_port_status -> %d {%d, %d} (expect 12 {0, 0}: no device)",
             fw->prefix, e, ps.this_port, ps.other_port);
    check(e == RH_ERR_NOT_CONNECTED && ps.this_port == 0 && ps.other_port == 0, what);

    // Serato's handshake: driver_timer reports no device and leaves the answer zeroed, which Serato
    // reads as a mismatch.
    uint8_t c[8] = { 0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF }, a[8] = {0}, zero[8] = {0};
    e = API_driver_timer(h, c, 8, a, 8);
    snprintf(what, sizeof what, "%sdriver_timer -> %d (expect 12: no device), answer left zeroed", fw->prefix, e);
    check(e == RH_ERR_NOT_CONNECTED && memcmp(a, zero, 8) == 0, what);

    // The Sixty-One's and Sixty-Two's handshake and presence check each open a fresh handle, call
    // at once and close it: no device each time.
    if (!fw->serato_bridge) {
        int ok = 1;
        for (int i = 0; i < 3; i++) {
            void *t = API_open();
            RH_usb_port_status_t tp = { 0, 0 };
            ok = ok && t != NULL && t != h && API_driver_timer(t, c, 8, a, 8) == RH_ERR_NOT_CONNECTED &&
                 API_get_usb_port_status(t, &tp) == RH_ERR_NOT_CONNECTED && memcmp(a, zero, 8) == 0;
            API_close(t);
        }
        snprintf(what, sizeof what, "%sopen, driver_timer, get_usb_port_status, close, three times: no device each time", fw->prefix);
        check(ok, what);
    }

    // No port-status callback: there was no mixer to report.
    usleep(100000);
    pthread_mutex_lock(&g_mtx);
    int calls = g_port_calls;
    pthread_mutex_unlock(&g_mtx);
    snprintf(what, sizeof what, "no port-status callback without a mixer (%d calls)", calls);
    check(calls == 0, what);
}

// With the mixer attached: the callback at open, the challenge and the bridge.
static void check_mixer(const Framework *fw, void *h, RH_usb_port_status_t ps) {
    char what[200];
    // The port-status callback was called at open with the same status.
    usleep(200000);
    pthread_mutex_lock(&g_mtx);
    int calls = g_port_calls;
    RH_usb_port_status_t cb = g_last_port;
    pthread_mutex_unlock(&g_mtx);
    snprintf(what, sizeof what, "the port-status callback was called at open (%d calls, last {%d, %d})", calls, cb.this_port, cb.other_port);
    check(calls >= 1 && cb.this_port == ps.this_port && cb.other_port == ps.other_port, what);

    // The genuine-hardware check: the mixer's 8-byte answer is a function of the 8-byte challenge.
    uint8_t c1[8] = { 0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF }, c2[8] = { 0xFE, 0xDC, 0xBA, 0x98, 0x76, 0x54, 0x32, 0x10 };
    uint8_t a1[8] = {0}, a1b[8] = {0}, a2[8] = {0}, zero[8] = {0};
    int e1 = API_driver_timer(h, c1, 8, a1, 8), e1b = API_driver_timer(h, c1, 8, a1b, 8), e2 = API_driver_timer(h, c2, 8, a2, 8);
    snprintf(what, sizeof what, "%sdriver_timer (0x37) -> %d, %d, %d; answer %02x%02x%02x%02x%02x%02x%02x%02x", fw->prefix, e1, e1b, e2,
             a1[0], a1[1], a1[2], a1[3], a1[4], a1[5], a1[6], a1[7]);
    check(e1 == RH_OK && e1b == RH_OK && e2 == RH_OK, what);
    check(memcmp(a1, zero, 8) != 0 && memcmp(a1, c1, 8) != 0, "driver_timer: the answer is non-zero and not the challenge echoed");
    check(memcmp(a1, a1b, 8) == 0, "driver_timer: the same challenge gives the same answer");
    check(memcmp(a1, a2, 8) != 0, "driver_timer: a different challenge gives a different answer");

    // The Sixty-One's and Sixty-Two's pattern: a fresh handle answers at once.
    void *t = API_open();
    uint8_t a3[8] = {0};
    int e3 = API_driver_timer(t, c1, 8, a3, 8);
    API_close(t);
    snprintf(what, sizeof what, "a fresh handle answers the challenge at once (%d), with the same answer", e3);
    check(e3 == RH_OK && memcmp(a3, a1, 8) == 0, what);

    // A bridge packet, which reaches the computer on the other port. It starts with FF, as none of Serato DJ Pro 2.5.5's
    // own does, so a Serato there ignores it: an empty one is its hello, and would start a changeover
    // (docs/SIXTY-COMMANDS.md, "Two computers on one mixer"). With nobody there the Sixty-Two refuses it (11); the
    // Sixty-Eight's main firmware takes it and drops it [read], so either answer passes.
    if (fw->has_bridge) {
        RH_bridgepacket_data_t bp = { { 0xFF } };
        int eb = API_send_bridge_packet(h, &bp);
        int drops = fw->serato_bridge && !ps.other_port;
        snprintf(what, sizeof what, "%ssend_bridge_packet -> %d (expect %s: %s)", fw->prefix, eb, ps.other_port ? "0" : drops ? "11 or 0" : "11",
                 ps.other_port ? "a computer on the other port" : "no computer on the other port");
        check(eb == (ps.other_port ? RH_OK : RH_ERR_WRONG_REPLY) || (drops && eb == RH_OK), what);
    }
}

int main(int argc, char **argv) {
    // Which framework, and from where.
    const Framework *fw = NULL;
    int model = argc > 1 ? atoi(argv[1]) : 0;
    for (size_t i = 0; i < sizeof kFrameworks / sizeof kFrameworks[0]; i++)
        if (kFrameworks[i].model == model) fw = &kFrameworks[i];
    if (!fw) { fprintf(stderr, "usage: sixtyapitest 61|62|68 [path]\n"); return 2; }
    const char *path = argc > 2 ? argv[2] : fw->path;
#if defined(__x86_64__)
    printf("loading %s (x86_64)\n", path);
#else
    printf("loading %s (arm64)\n", path);
#endif

    // Load the framework as Serato does and look up the functions it uses, then those this test
    // also calls.
    void *lib = dlopen(path, RTLD_NOW);
    if (!lib) { printf("FAIL  dlopen: %s\n", dlerror()); return 1; }
    API_open = lookup(lib, fw, "open");
    API_close = lookup(lib, fw, "close");
    API_driver_timer = lookup(lib, fw, "driver_timer");
    API_get_usb_port_status = lookup(lib, fw, "get_usb_port_status");
    API_set_usb_port_status_callback = lookup(lib, fw, "set_usb_port_status_callback");
    if (fw->has_bridge) {
        API_send_bridge_packet = lookup(lib, fw, "send_bridge_packet");
        API_set_bridgepacket_callback = lookup(lib, fw, "set_bridgepacket_callback");
    }
    if (!fw->serato_bridge) API_get_driver_version = lookup(lib, fw, "get_driver_version");
    int serato_ok = API_open && API_close && API_driver_timer && API_get_usb_port_status &&
        (fw->serato_bridge ? API_send_bridge_packet && API_set_bridgepacket_callback && API_set_usb_port_status_callback
                           : API_get_driver_version != NULL);
    check(serato_ok, fw->serato_bridge ? "all seven functions Serato uses are exported" : "all five functions Serato uses are exported");
    API_get_api_version = lookup(lib, fw, "get_api_version");
    API_get_firmware_embedded_version = lookup(lib, fw, "get_firmware_embedded_version");
    check(API_set_usb_port_status_callback && API_get_api_version && API_get_firmware_embedded_version &&
          (!fw->has_bridge || (API_send_bridge_packet && API_set_bridgepacket_callback)),
          "the other functions this test calls are exported");
    if (g_failed) return 1;

    // Open, as Serato does when the framework loads (it keeps the Sixty-Eight's handle for the
    // session), and set the callbacks.
    char what[200];
    void *h = API_open();
    snprintf(what, sizeof what, "%sopen returns a handle (%p)", fw->prefix, h);
    check(h != NULL, what);
    if (!h) return 1;
    int e_p = API_set_usb_port_status_callback(h, on_port_status);
    int e_b = fw->has_bridge ? API_set_bridgepacket_callback(h, on_bridge) : RH_OK;
    snprintf(what, sizeof what, "%sset_usb_port_status_callback / set_bridgepacket_callback (%d, %d)", fw->prefix, e_p, e_b);
    check(e_p == RH_OK && e_b == RH_OK, what);
    check(API_set_usb_port_status_callback((void *)0x7777, on_port_status) == RH_ERR_BAD_ARG, "a handle never opened is refused (8)");

    // Rane's constants: the API version {2, 0, 0, 3}, and the embedded firmware version, of which
    // only {major, minor} is written.
    RH_version_t av = { -1, -1, -1, -1 };
    int e = API_get_api_version(&av);
    snprintf(what, sizeof what, "%sget_api_version -> %d {%d, %d, %d, %d} (expect 0 {2, 0, 0, 3})", fw->prefix, e, av.major, av.minor, av.sub, av.build);
    check(e == RH_OK && av.major == 2 && av.minor == 0 && av.sub == 0 && av.build == 3, what);
    RH_version_t fv = { -1, -1, -1, -1 };
    e = API_get_firmware_embedded_version(h, &fv);
    snprintf(what, sizeof what, "%sget_firmware_embedded_version -> %d {%d, %d, %d, %d} (expect 0 {%d, %d, -1, -1}: 8 bytes written)",
             fw->prefix, e, fv.major, fv.minor, fv.sub, fv.build, fw->fw_major, fw->fw_minor);
    check(e == RH_OK && fv.major == fw->fw_major && fv.minor == fw->fw_minor && fv.sub == -1 && fv.build == -1, what);

    // A second handle opens and closes while the first stays open (Serato's presence check on the
    // Sixty-Eight); the first keeps working.
    void *h2 = API_open();
    snprintf(what, sizeof what, "a second %sopen returns another handle (%p)", fw->prefix, h2);
    check(h2 != NULL && h2 != h, what);
    RH_usb_port_status_t ps2 = { 0, 0 };
    int e2 = API_get_usb_port_status(h2, &ps2);
    API_close(h2);
    check(API_set_usb_port_status_callback(h2, on_port_status) == RH_ERR_BAD_ARG, "the closed second handle is refused (8)");
    check(API_set_usb_port_status_callback(h, on_port_status) == RH_OK, "the first handle is still accepted after the second closes");

    // NULL callbacks unregister (Serato removes its port listener with NULL); then the callbacks go
    // back. A challenge of the wrong length is refused.
    int n_p = API_set_usb_port_status_callback(h, NULL);
    int n_b = fw->has_bridge ? API_set_bridgepacket_callback(h, NULL) : RH_OK;
    snprintf(what, sizeof what, "NULL callbacks are accepted (%d, %d)", n_p, n_b);
    check(n_p == RH_OK && n_b == RH_OK, what);
    API_set_usb_port_status_callback(h, on_port_status);
    if (fw->has_bridge) API_set_bridgepacket_callback(h, on_bridge);
    uint8_t c[8] = {0}, a[8] = {0};
    check(API_driver_timer(h, c, 7, a, 8) == RH_ERR_BAD_ARG, "driver_timer: a 7-byte challenge is refused (8)");

    // The mixer: this port 1 or 2 and the other 0 or the other number; or no device.
    RH_usb_port_status_t ps = { 0, 0 };
    e = API_get_usb_port_status(h, &ps);
    if (e == RH_ERR_NOT_CONNECTED) {
        printf("no Sixty-%s attached, or no driver: checking the calls without a mixer\n",
               fw->model == 61 ? "One" : fw->model == 62 ? "Two" : "Eight");
        snprintf(what, sizeof what, "the second handle's get_usb_port_status gave no device too (%d)", e2);
        check(e2 == RH_ERR_NOT_CONNECTED, what);
        check_no_mixer(fw, h);
    } else {
        snprintf(what, sizeof what, "%sget_usb_port_status -> %d {%d, %d} (expect 0 {1 or 2, 0 or the other})", fw->prefix, e, ps.this_port, ps.other_port);
        check(e == RH_OK && (ps.this_port == 1 || ps.this_port == 2) &&
              (ps.other_port == 0 || ps.other_port == 3 - ps.this_port), what);
        snprintf(what, sizeof what, "the second handle's get_usb_port_status agreed (%d {%d, %d})", e2, ps2.this_port, ps2.other_port);
        check(e2 == e && ps2.this_port == ps.this_port && ps2.other_port == ps.other_port, what);
        if (e == RH_OK) check_mixer(fw, h, ps);
    }

    // Close; the handle is then refused.
    API_close(h);
    check(API_set_usb_port_status_callback(h, on_port_status) == RH_ERR_BAD_ARG &&
          API_get_firmware_embedded_version(h, &fv) == RH_ERR_BAD_ARG,
          "close: the handle is no longer accepted (8)");
    printf("%s\n", g_failed ? "FAIL" : "PASS: all checks");
    return g_failed;
}
