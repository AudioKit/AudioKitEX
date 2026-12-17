// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

#import "DSPBase.h"
#import "ParameterRamper.h"
#import <algorithm>
#import <map>
#import <string>

AUInternalRenderBlock internalRenderBlockDSP(DSPRef pDSP)
{
    return pDSP->internalRenderBlock();
}

size_t inputBusCountDSP(DSPRef pDSP)
{
    return pDSP->getInputBusCount();
}

bool canProcessInPlaceDSP(DSPRef pDSP)
{
    return pDSP->bCanProcessInPlace;
}

void setBufferDSP(DSPRef pDSP, AudioBufferList* buffer, size_t busIndex)
{
    pDSP->setBuffer(buffer, busIndex);
}

void allocateRenderResourcesDSP(DSPRef pDSP, uint32_t channelCount, double sampleRate, AUAudioFrameCount maxFramesToRender)
{
    pDSP->setMaximumFramesToRender(maxFramesToRender);
    pDSP->init(channelCount, sampleRate);
}

void deallocateRenderResourcesDSP(DSPRef pDSP)
{
    pDSP->deinit();
}

void resetDSP(DSPRef pDSP)
{
    pDSP->reset();
}

void setParameterValueDSP(DSPRef pDSP, AUParameterAddress address, AUValue value)
{
    pDSP->setParameter(address, value, /* immediate */ false);
}

AUValue getParameterValueDSP(DSPRef pDSP, AUParameterAddress address)
{
    return pDSP->getParameter(address);
}

void setBypassDSP(DSPRef pDSP, bool bypass)
{
    pDSP->isStarted = !bypass;
}

bool getBypassDSP(DSPRef pDSP)
{
    return !pDSP->isStarted;
}

void setWavetableDSP(DSPRef pDSP, const float* table, size_t length, int index)
{
    pDSP->setWavetable(table, length, index);
}

void deleteDSP(DSPRef pDSP)
{
    delete pDSP;
}

DSPBase::DSPBase(int inputBusCount, bool canProcessInPlace)
: channelCount(2)   // best guess
, sampleRate(44100) // best guess
, inputBufferLists(inputBusCount)
, bCanProcessInPlace(canProcessInPlace)
{
    std::fill(parameters, parameters+maxParameters, nullptr);
}

void DSPBase::setBuffer(AudioBufferList* buffer, size_t busIndex)
{
    if (busIndex >= inputBufferLists.size()) return;
    allocatedInputBuffers.resize(inputBufferLists.size());
    inputBufferLists[busIndex] = buffer;
    if (!buffer) return;
    allocatedInputBuffers[busIndex].assign(buffer->mBuffers, buffer->mBuffers + buffer->mNumberBuffers);
}

void DSPBase::pullInput(AURenderPullInputBlock __unsafe_unretained pullInputBlock,
                        const AudioTimeStamp *timestamp,
                        AUAudioFrameCount frameCount,
                        size_t busIndex)
{
    auto input = inputBufferLists[busIndex];
    const auto& allocated = allocatedInputBuffers[busIndex];
    const bool inPlace = bCanProcessInPlace && inputBufferLists.size() == 1;
    const UInt32 byteSize = frameCount * sizeof(float);

    // Upstream may replace the data pointers for one cycle, even on a failed pull.
    auto prepareBuffers = [&] {
        input->mNumberBuffers = static_cast<UInt32>(allocated.size());
        for (UInt32 ch = 0; ch < input->mNumberBuffers; ++ch) {
            auto& buffer = input->mBuffers[ch];
            buffer = inPlace ? outputBufferList->mBuffers[ch] : allocated[ch];
            buffer.mDataByteSize = byteSize;
        }
    };

    prepareBuffers();
    AudioUnitRenderActionFlags inputFlags = 0;
    if (pullInputBlock && pullInputBlock(&inputFlags, timestamp, frameCount, busIndex, input) == noErr) return;

    prepareBuffers();
    for (UInt32 ch = 0; ch < input->mNumberBuffers; ++ch) {
        memset(input->mBuffers[ch].mData, 0, byteSize);
    }
}

AUInternalRenderBlock DSPBase::internalRenderBlock()
{
    return ^AUAudioUnitStatus(
        AudioUnitRenderActionFlags *actionFlags,
        const AudioTimeStamp       *timestamp,
        AUAudioFrameCount           frameCount,
        NSInteger                   outputBusNumber,
        AudioBufferList            *outputData,
        const AURenderEvent        *realtimeEventListHead,
        AURenderPullInputBlock __unsafe_unretained pullInputBlock)
    {

        assert( (outputBusNumber == 0) && "We don't yet support multiple output busses" );

        pulledFrameCount = 0;
        if (frameCount > maximumFramesToRender) return kAudioUnitErr_TooManyFramesToProcess;
        if (!outputStorage) return kAudioUnitErr_Uninitialized;
        if (outputData->mNumberBuffers != static_cast<UInt32>(channelCount)) return kAudioUnitErr_FormatNotSupported;
        for (size_t i = 0; i < inputBufferLists.size(); ++i) {
            if (!inputBufferLists[i]) return kAudioUnitErr_Uninitialized;
            if (allocatedInputBuffers[i].size() != outputData->mNumberBuffers) return kAudioUnitErr_FormatNotSupported;
        }

        const bool bypass = !isStarted.load();
        outputBufferList = outputData;
        for (size_t channel = 0; channel < outputData->mNumberBuffers; ++channel) {
            auto& output = outputData->mBuffers[channel];
            if (!output.mData) {
                output.mData = outputStorage.get() + channel * maximumFramesToRender;
                output.mNumberChannels = 1;
                output.mDataByteSize = frameCount * sizeof(float);
            }
        }

        const auto requested = bypass ? frameCount : framesToPull(frameCount);
        assert(!(bCanProcessInPlace && requested != frameCount) && "In-place processing requires equal frame counts");

        const auto inputFrameCount = bCanProcessInPlace ? frameCount : std::min(requested, maximumFramesToRender);
        for (size_t i = 0; i < inputBufferLists.size(); ++i) {
            pullInput(pullInputBlock, timestamp, inputFrameCount, i);
        }
        if (pullInputBlock && !inputBufferLists.empty()) pulledFrameCount = inputFrameCount;

        processWithEvents(timestamp, frameCount, realtimeEventListHead, bypass);
        
        return noErr;
    };
}

void DSPBase::setParameter(AUParameterAddress address, float value, bool immediate)
{
    if (address < maxParameters) {
        if (auto parameter = parameters[address]) {
            if (immediate || !isInitialized) {
                parameter->startRamp(value, 0);
            }
            else {
                parameter->setUIValue(value);
            }
        }
    } else {
        return;
    }
}

float DSPBase::getParameter(AUParameterAddress address)
{
    if (address < maxParameters) {
        if (auto parameter = parameters[address]) {
            return parameter->getUIValue();
        }
    } else {
        return 0.0f;
    }
    return 0.0f;
}

void DSPBase::init(int channelCount, double sampleRate)
{
    this->channelCount = channelCount;
    this->sampleRate = sampleRate;
    outputStorage = std::make_unique<float[]>(size_t(channelCount) * maximumFramesToRender);
    if (bCanProcessInPlace && inputBufferLists.size() == 1 &&
        (!inputBufferLists[0] || inputBufferLists[0] == inPlaceInput.get())) {
        const auto bytes = offsetof(AudioBufferList, mBuffers) + channelCount * sizeof(AudioBuffer);
        inPlaceInput.reset(static_cast<AudioBufferList *>(std::calloc(1, bytes)));
        if (inPlaceInput) inPlaceInput->mNumberBuffers = channelCount;
        setBuffer(inPlaceInput.get(), 0);
    }
    isInitialized = true;
}

void DSPBase::deinit()
{
    isInitialized = false;
    outputStorage.reset();
    inPlaceInput.reset();
    std::fill(inputBufferLists.begin(), inputBufferLists.end(), nullptr);
    allocatedInputBuffers.clear();
}
DSPBase::~DSPBase() {}

void DSPBase::processWithEvents(AudioTimeStamp const *timestamp, AUAudioFrameCount frameCount,
                                AURenderEvent const *events, bool bypass)
{
    now = timestamp->mSampleTime;

    // Chceck for parameter updates from the UI.
    for (int index = 0; index < maxParameters; ++index) {
        if (parameters[index]) {
            parameters[index]->dezipperCheck(sampleRate * 0.02f);
        } else {
            break;
        }
    }

    AUAudioFrameCount framesRemaining = frameCount;
    AURenderEvent const *event = events;

    while (framesRemaining > 0) {
        // If there are no more events, we can process the entire remaining segment and exit.
        if (event == nullptr) {
            AUAudioFrameCount const bufferOffset = frameCount - framesRemaining;
            processOrBypass(framesRemaining, bufferOffset, bypass);
            break;
        }

        // start late events late.
        auto timeZero = AUEventSampleTime(0);
        auto headEventTime = event->head.eventSampleTime;
        AUAudioFrameCount const framesThisSegment = AUAudioFrameCount(std::max(timeZero, headEventTime - now));

        // Compute everything before the next event.
        if (framesThisSegment > 0) {
            AUAudioFrameCount const bufferOffset = frameCount - framesRemaining;
            processOrBypass(framesThisSegment, bufferOffset, bypass);

            // Advance frames.
            framesRemaining -= framesThisSegment;
            // Advance time.
            now += framesThisSegment;
        }
        performAllSimultaneousEvents(now, event);
    }
}

void DSPBase::processOrBypass(AUAudioFrameCount frameCount, AUAudioFrameCount bufferOffset, bool bypass) {
    if (!bypass) {
        process(FrameRange{bufferOffset, frameCount});
        return;
    }

    stepRampsBy(frameCount);
    if (!pulledFrameCount) {
        zeroOutput(frameCount, bufferOffset);
        return;
    }

    for (int channel = 0; channel < channelCount; ++channel) {
        auto input = static_cast<const float *>(inputBufferLists[0]->mBuffers[channel].mData) + bufferOffset;
        auto output = static_cast<float *>(outputBufferList->mBuffers[channel].mData) + bufferOffset;
        if (input != output) std::copy_n(input, frameCount, output);
    }
}

/** From Apple Example code */
void DSPBase::performAllSimultaneousEvents(AUEventSampleTime now, AURenderEvent const *&event)
{
    do {
        handleOneEvent(event);
        event = event->head.next;

        // While event is not null and is simultaneous (or late).
    } while (event && event->head.eventSampleTime <= now);
}

/** From Apple Example code */
void DSPBase::handleOneEvent(AURenderEvent const *event)
{
    switch (event->head.eventType) {
        case AURenderEventParameter:
        case AURenderEventParameterRamp: {
            startRamp(event->parameter);
            break;
        }
        case AURenderEventMIDI:
            handleMIDIEvent(event->MIDI);
            break;
        default:
            break;
    }
}

void DSPBase::startRamp(const AUParameterEvent& event)
{
    auto address = event.parameterAddress;
    if (address < maxParameters) {
        auto ramper = parameters[address];
        if (ramper == nullptr) return;
        ramper->startRamp(event.value, event.rampDurationSampleFrames);
    } else {
        return;
    }
}

using DSPFactoryMap = std::map<std::string, DSPBase::CreateFunction>;

void DSPBase::stepRampsBy(AUAudioFrameCount frames) {

    for (int index=0;index<maxParameters;++index) {
        if (parameters[index]) {
            parameters[index]->stepBy(frames);
        }
    }
}

void DSPBase::zeroOutput(AUAudioFrameCount frames, AUAudioFrameCount bufferOffset) {

    for (int channel = 0; channel < channelCount; ++channel) {
        float* start = ((float *)outputBufferList->mBuffers[channel].mData) + bufferOffset;
        std::fill(start, start+frames, 0.0);
    }

}

void DSPBase::cloneFirstChannel(FrameRange range) {

    float* firstChannel = ((float *)outputBufferList->mBuffers[0].mData) + range.start;

    for (int channel = 1; channel < channelCount; ++channel) {
        float* output = ((float *)outputBufferList->mBuffers[channel].mData) + range.start;
        std::copy(firstChannel, firstChannel+range.count, output);
    }
}

// A registry of creation functions.
//
// Note that this is a pointer because we can't guarantee the
// order of initialization code. So we lazily init.
static DSPFactoryMap* factoryMap = nullptr;

void DSPBase::addCreateFunction(const char* name, CreateFunction func) {

    if (factoryMap == nullptr) {
        factoryMap = new DSPFactoryMap;
    }

    assert(factoryMap->count(name) == 0 && "redundant DSP kernel registration");

    (*factoryMap)[std::string(name)] = func;
}

DSPRef DSPBase::create(const char* name) {

    assert(factoryMap && "Fatal error: node factory not initialized.");

    auto iter = factoryMap->find(name);

    if (iter == factoryMap->end()) {
        printf("Unknown DSPBase subclass: %s\n", name);
        return nullptr;
    }

    return iter->second();

}

DSPRef akCreateDSP(OSType code) {
    char name[5] = {0};
    name[0] = (code >> 24) & 0xff;
    name[1] = (code >> 16)  & 0xff;
    name[2] = (code >> 8) & 0xff;
    name[3] = code & 0xff;
    return DSPBase::create(name);
}

using DSPParameterMap = std::map< std::string, AUParameterAddress >;

static DSPParameterMap* paramMap = nullptr;

AUParameterAddress akGetParameterAddress(const char* name) {

    assert(paramMap && "akGetParameterAddress: Fatal error: parameter map not initialized.");

    auto iter = paramMap->find(name);

    if (iter == paramMap->end()) {
        printf("akGetParameterAddress: Unknown parameter name: %s\n", name);
        return 0;
    }

    return iter->second;
}

void DSPBase::addParameter(const char* name, AUParameterAddress address) {

    if (paramMap == nullptr) {
        paramMap = new DSPParameterMap;
    }

    assert(paramMap->count(name) == 0 && "Parameter already registered.");

    (*paramMap)[name] = address;

}

void akSetSeed(unsigned int seed) {
    srand(seed);
}
