// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

#include "DSPBase.h"
#include "CAudioKitEXTestSupport.h"
#include <cmath>

const char *const akFramesToPullTestDSPCode = "ftpl";
const char *const akShortPullTestDSPCode = "shpl";
const char *const akNoInputTestDSPCode = "nopl";
const char *const akInPlaceMixerTestDSPCode = "ipmx";

struct FramesToPullTestDSP : DSPBase {
    FramesToPullTestDSP(int buses = 1) : DSPBase(buses, false) {}

    AUAudioFrameCount framesToPull(AUAudioFrameCount requestedOutputFrameCount) override {
        return requestedOutputFrameCount * 2;
    }

    void process(FrameRange range) override {
        float peak = 0;
        if (!inputBufferLists.empty()) {
            for (int channel = 0; channel < channelCount; ++channel) {
                for (AUAudioFrameCount i = 0; i < std::min(pulledFrameCount, maximumFramesToRender); ++i) {
                    peak = std::max(peak, std::abs(inputSample(channel, i)));
                }
            }
        }
        for (auto i : range) {
            outputSample(0, i) = pulledFrameCount;
            outputSample(1, i) = peak;
        }
    }
};

struct ShortPullTestDSP : FramesToPullTestDSP {
    AUAudioFrameCount framesToPull(AUAudioFrameCount requestedOutputFrameCount) override {
        return requestedOutputFrameCount / 2;
    }
};

struct NoInputTestDSP : FramesToPullTestDSP {
    NoInputTestDSP() : FramesToPullTestDSP(0) {}
};

struct InPlaceMixerTestDSP : DSPBase {
    InPlaceMixerTestDSP() : DSPBase(2, true) {}

    void process(FrameRange range) override {
        for (auto i : range) {
            for (int channel = 0; channel < channelCount; ++channel) {
                outputSample(channel, i) = inputSample(channel, i) + input2Sample(channel, i);
            }
        }
    }
};

AK_REGISTER_DSP(FramesToPullTestDSP, akFramesToPullTestDSPCode)
AK_REGISTER_DSP(ShortPullTestDSP, akShortPullTestDSPCode)
AK_REGISTER_DSP(NoInputTestDSP, akNoInputTestDSPCode)
AK_REGISTER_DSP(InPlaceMixerTestDSP, akInPlaceMixerTestDSPCode)
