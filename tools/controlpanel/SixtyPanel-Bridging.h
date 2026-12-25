/*
 * SixtyPanel-Bridging.h — the C the Sixty-series' Control Panel imports (build-app.sh's STATUS_HEADER): the driver's
 * status layout, the models' rows (plugin/SixtyModels.h) and the MIDI settings (plugin/SixtyMidiSettings.h), with what
 * Swift needs to read the rows.
 */
#include "../../plugin/RaneStatus.h"
#include "../../plugin/SixtyMidiSettings.h"
#include "../../plugin/SixtyModels.h"

/* The table's rows, which Swift can't count itself in a C array. */
static inline size_t rane_model_count(void) { return RANE_NMODELS; }
static inline const RaneModel *rane_model_at(size_t i) { return &kRaneModels[i]; }
/* The driver's ID, which its models' device UIDs start with (rane_device_uid). */
static const char *const kDriverID = SIXTY_DRIVER_ID;
