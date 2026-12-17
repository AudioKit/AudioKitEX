// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

#pragma once

#include <CoreFoundation/CoreFoundation.h>

CF_EXTERN_C_BEGIN

/// Component subtype of a DSP that pulls twice as many input frames as it renders.
/// Outputs pulledFrameCount on channel 0 and the peak across all input samples on channel 1.
extern const char *const akFramesToPullTestDSPCode;

extern const char *const akShortPullTestDSPCode;
extern const char *const akNoInputTestDSPCode;
extern const char *const akInPlaceMixerTestDSPCode;

CF_EXTERN_C_END
