/* SixtyMix.h: the mixers' sample format, for the shared plugin/engine/samples.h (their samples both ways, and what the
   driver does to the clients' mix). SixtyDevice.m and the mix test (tools/test-mix.c, make mixtest) include this, so
   the format is set here only. The mixers' samples are 32-bit floats, little-endian, full scale +-1.0, both ways
   [read: the AS descriptors' bmFormats 0x4]: Rane's driver clamps each playback sample to [-1, 1] and stores the float
   [read: clipOutputSamples, SIXTY-EIGHT.10.9.kext], and takes each captured one as it is [read: convertInputSamples,
   the same kext]. This driver also makes a NaN silence on playback, and any captured sample that isn't finite
   (docs/SIXTY-AUDIO-ENGINE.md, "Capture samples"). */
#pragma once
#define SAMPLE_FORMAT SAMPLE_F32
#include "engine/samples.h"
