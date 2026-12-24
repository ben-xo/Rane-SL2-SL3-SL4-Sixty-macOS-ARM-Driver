/*
 * SixtyControlPanel-Bridging.h — what the control panel (SixtyControlPanel.swift) takes from the driver's
 * headers: the status packet (RaneStatus.h), the MIDI settings (SixtyMidiSettings.h) and the model table (SixtyModels.h,
 * with the driver's facts the models share). The table is a C array, which Swift can't count, so it is reached through
 * the two functions below. build-app.sh (its STATUS_HEADER) and test-control-panel.sh pass this file to swiftc with
 * -import-objc-header.
 */
#include "../../plugin/RaneStatus.h"
#include "../../plugin/SixtyMidiSettings.h"
#include "../../plugin/SixtyModels.h"

/* The number of models in the table, and the model at index i (0 to that number - 1). */
static inline size_t rane_model_count(void) { return RANE_NMODELS; }
static inline const RaneModel *rane_model_at(size_t i) { return i < RANE_NMODELS ? &kRaneModels[i] : NULL; }
/* The start of each model's device UID, as a string Swift can take (the macro is string literals joined). */
static const char *const kDeviceUIDPrefix = SIXTY_DEVICE_UID_PREFIX;
