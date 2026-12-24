/*
 * SixtyControlPanel-Bridging.h — what the control panel (SixtyControlPanel.swift) takes from the driver's
 * headers: the status packet (RaneStatus.h), the MIDI settings (SixtyMidiSettings.h) and the model table (SixtyModels.h). The
 * table is a C array, which Swift can't count, so it is reached through the two functions below.
 * build-app.sh passes this file to swiftc with -import-objc-header.
 */
#include "../../plugin/RaneStatus.h"
#include "../../plugin/SixtyMidiSettings.h"
#include "../../plugin/SixtyModels.h"

/* The number of models in the table, and the model at index i (0 to that number - 1). */
static inline size_t sixty_model_count(void) { return SIXTY_NMODELS; }
static inline const SixtyModel *sixty_model_at(size_t i) { return i < SIXTY_NMODELS ? &kSixtyModels[i] : NULL; }
