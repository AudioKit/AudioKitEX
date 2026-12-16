// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

#include "DSPBase.h"
#include "CAudioKitEXTestSupport.h"

const char *const akFramesToPullTestDSPCode = "ftpl";

struct FramesToPullTestDSP : DSPBase {
    FramesToPullTestDSP() : DSPBase(1, false) {}

    AUAudioFrameCount framesToPull(AUAudioFrameCount requestedOutputFrameCount) override {
        return requestedOutputFrameCount * 2;
    }

    void process(FrameRange range) override {
        for (auto i : range) {
            outputSample(0, i) = pulledFrameCount;
            outputSample(1, i) = inputSample(0, i);
        }
    }
};

AK_REGISTER_DSP(FramesToPullTestDSP, akFramesToPullTestDSPCode)
