// test-api-core.m — SixtyApi against the shared Api core test (tools/test-api-core.inc.m, which says what it covers), and
// its own cases (make apicoretest), built for each model (SIXTY_API_MODEL). Needs no mixer and no driver. SixtyApi asks
// the mixer 0x13 at connect, as Rane's.
#define API_SOURCE "SixtyApi.m"
#define STATUS_FILL(st, on) ((st) = (RaneStatusPacket){ .connected = (uint32_t)(on), .model_pid = PID })
#define EXTRA_LISTENERS 1   /* SixtyApi's own listener on the device: the MIDI settings' (midi_settings_listen) */
#define TEST_REPORT SIXTY_REPORT_HIDI, 0, 0, 0, 0, 3, 0xB0, 0x01, 0x40   /* a control message, as the mixer reports it */
static void box_cases(void);
#include "test-api-core.inc.m"

static void box_cases(void) {}
