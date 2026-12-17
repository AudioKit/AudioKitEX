// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

import AudioKit
import AudioKitEX
import AVFoundation
import CAudioKitEX
import CAudioKitEXTestSupport
import XCTest

class FramesToPullTests: XCTestCase {
    let maximumFrames: AUAudioFrameCount = 512

    let fillByBus: AURenderPullInputBlock = { _, _, count, bus, data in
        for buffer in UnsafeMutableAudioBufferListPointer(data) {
            let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
            samples.update(repeating: Float(bus + 3), count: Int(min(count, 100)))
        }
        return noErr
    }

    struct RenderResult {
        var pullFrameCounts: [AUAudioFrameCount]
        var byteSizes: [[UInt32]]
        var output: AVAudioPCMBuffer

        var dspPulledFrameCount: Float { output.floatChannelData![0][0] }
        var dspInputPeak: Float { output.floatChannelData![1][0] }
    }

    func makeAU(
        _ description: AudioComponentDescription = .init(effect: String(cString: akFramesToPullTestDSPCode))
    ) throws -> AudioKitAU {
        let au = try AudioKitAU(componentDescription: description)
        au.maximumFramesToRender = maximumFrames
        if description.componentSubType == AudioComponentDescription(mixer: "dwmx").componentSubType {
            setParameterValueDSP(au.dsp, DryWetMixer.balanceDef.address, 0.5)
        }
        try au.allocateRenderResources()
        addTeardownBlock { au.deallocateRenderResources() }
        return au
    }

    func buffer(_ au: AudioKitAU, frames: AUAudioFrameCount, value: Float) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: au.outputBusses[0].format, frameCapacity: max(frames, maximumFrames))!
        buffer.frameLength = frames
        for channel in 0 ..< Int(buffer.format.channelCount) {
            buffer.floatChannelData![channel].update(repeating: value, count: Int(frames))
        }
        return buffer
    }

    func assertSamples(_ buffer: AVAudioPCMBuffer, equalTo value: Float, file: StaticString = #filePath, line: UInt = #line) {
        for channel in 0 ..< Int(buffer.format.channelCount) {
            let samples = UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength))
            XCTAssertTrue(samples.allSatisfy { $0 == value }, "Unexpected samples on channel \(channel)", file: file, line: line)
        }
    }

    func render(_ au: AudioKitAU,
                frameCount: AUAudioFrameCount,
                replacement: AVAudioPCMBuffer? = nil,
                failingBus: Int? = nil,
                withoutPull: Bool = false,
                events: UnsafePointer<AURenderEvent>? = nil,
                expectedStatus: OSStatus = noErr,
                onPull: (() -> Void)? = nil) -> RenderResult {
        let output = buffer(au, frames: frameCount, value: -1)
        var pullFrameCounts: [AUAudioFrameCount] = []
        var byteSizes: [[UInt32]] = []
        var timestamp = AudioTimeStamp()
        timestamp.mFlags = .sampleTimeValid
        var flags = AudioUnitRenderActionFlags()
        let capacity = maximumFrames
        let pull: AURenderPullInputBlock = { _, _, count, bus, data in
            onPull?()
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            pullFrameCounts.append(count)
            byteSizes.append(buffers.map(\.mDataByteSize))
            for channel in buffers.indices {
                if let replacement = replacement {
                    buffers[channel].mData = UnsafeMutableRawPointer(replacement.floatChannelData![channel])
                } else if bus != failingBus {
                    let samples = buffers[channel].mData!.assumingMemoryBound(to: Float.self)
                    samples.update(repeating: Float(bus + 1), count: Int(min(count, capacity)))
                }
            }
            return bus == failingBus ? kAudioUnitErr_NoConnection : noErr
        }
        let status = au.internalRenderBlock(&flags, &timestamp, frameCount, 0, output.mutableAudioBufferList,
                                            events, withoutPull ? nil : pull)
        XCTAssertEqual(status, expectedStatus)
        return RenderResult(pullFrameCounts: pullFrameCounts, byteSizes: byteSizes, output: output)
    }

    func testPullWithinMaximumFramesToRender() throws {
        let result = render(try makeAU(), frameCount: 100)
        XCTAssertEqual(result.pullFrameCounts, [200])
        XCTAssertEqual(result.byteSizes, [[800, 800]])
        XCTAssertEqual(result.dspPulledFrameCount, 200)
        XCTAssertEqual(result.dspInputPeak, 1)
    }

    func testPullCappedAtMaximumFramesToRender() throws {
        let result = render(try makeAU(), frameCount: 300)
        XCTAssertEqual(result.pullFrameCounts, [512])
        XCTAssertEqual(result.byteSizes, [[2048, 2048]])
        XCTAssertEqual(result.dspPulledFrameCount, 512)
        XCTAssertEqual(result.dspInputPeak, 1)
    }

    func testOversizedOutputIsRejectedBeforePull() throws {
        let result = render(try makeAU(), frameCount: 513, expectedStatus: kAudioUnitErr_TooManyFramesToProcess)
        XCTAssertTrue(result.pullFrameCounts.isEmpty)
        assertSamples(result.output, equalTo: -1)
    }

    func testFailedPullZeroesAllInputIncludingExtraFrames() throws {
        let au = try makeAU()
        XCTAssertEqual(render(au, frameCount: 100).dspInputPeak, 1)
        let result = render(au, frameCount: 100, failingBus: 0)
        XCTAssertEqual(result.dspPulledFrameCount, 200)
        XCTAssertEqual(result.dspInputPeak, 0)
        XCTAssertEqual(render(au, frameCount: 100, withoutPull: true).dspPulledFrameCount, 0)
    }

    func testNoInputBusesReportZeroFrames() throws {
        let au = try makeAU(.init(generator: String(cString: akNoInputTestDSPCode)))
        let result = render(au, frameCount: 100)
        XCTAssertTrue(result.pullFrameCounts.isEmpty)
        XCTAssertEqual(result.dspPulledFrameCount, 0)
    }

    func testLargerPullsLeavePreviouslyBorrowedSamplesUntouched() throws {
        let au = try makeAU()
        let borrowed = buffer(au, frames: maximumFrames, value: 3)
        XCTAssertEqual(render(au, frameCount: 100, replacement: borrowed).dspInputPeak, 3)
        XCTAssertEqual(render(au, frameCount: 200).dspInputPeak, 1)
        assertSamples(borrowed, equalTo: 3)

        XCTAssertEqual(render(au, frameCount: 100, replacement: borrowed).dspInputPeak, 3)
        let failed = render(au, frameCount: 200, failingBus: 0)
        XCTAssertEqual(failed.dspPulledFrameCount, 400)
        XCTAssertEqual(failed.dspInputPeak, 0)
        assertSamples(borrowed, equalTo: 3)
        XCTAssertEqual(render(au, frameCount: 200).dspInputPeak, 1)
        assertSamples(borrowed, equalTo: 3)
    }

    func testBypassPassesThroughEveryFrameAcrossEvents() throws {
        let au = try makeAU(.init(effect: String(cString: akShortPullTestDSPCode)))
        XCTAssertEqual(render(au, frameCount: 512).dspPulledFrameCount, 256)
        au.shouldBypassEffect = true
        let dry = buffer(au, frames: 256, value: 0)
        var event = AURenderEvent()
        event.head.eventType = .parameter
        event.head.eventSampleTime = 64
        for channel in 0 ..< 2 {
            for frame in 0 ..< 256 {
                dry.floatChannelData![channel][frame] = Float(frame + channel)
            }
        }
        let success = render(au, frameCount: 256, replacement: dry, events: &event) {
            au.shouldBypassEffect = false
        }
        XCTAssertEqual(success.pullFrameCounts, [256])
        for channel in 0 ..< 2 {
            let samples = UnsafeBufferPointer(start: success.output.floatChannelData![channel], count: 256)
            XCTAssertTrue(samples.indices.allSatisfy { samples[$0] == Float($0 + channel) })
        }
        XCTAssertEqual(render(au, frameCount: 256).dspPulledFrameCount, 128)
        au.shouldBypassEffect = true
        let failed = render(au, frameCount: 256, failingBus: 0)
        XCTAssertEqual(failed.pullFrameCounts, [256])
        assertSamples(failed.output, equalTo: 0)
    }

    func testDirectInPlaceRenderNeedsNoRegisteredInput() throws {
        let dsp = try XCTUnwrap(akCreateDSP(AudioComponentDescription(effect: "gain").componentSubType))
        allocateRenderResourcesDSP(dsp, 2, 44100, maximumFrames)
        defer {
            deallocateRenderResourcesDSP(dsp)
            deleteDSP(dsp)
        }
        let block = try XCTUnwrap(internalRenderBlockDSP(dsp))
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 100))
        output.frameLength = 100
        var timestamp = AudioTimeStamp()
        var flags = AudioUnitRenderActionFlags()
        let status = block(&flags, &timestamp, 100, 0, output.mutableAudioBufferList, nil, fillByBus)
        XCTAssertEqual(status, noErr)
        assertSamples(output, equalTo: 3)
    }

    func testInPlaceFailureIgnoresReplacementAndSilencesOutput() throws {
        let au = try makeAU(.init(effect: "gain"))
        let borrowed = buffer(au, frames: maximumFrames, value: 3)
        let failed = render(au, frameCount: 100, replacement: borrowed, failingBus: 0)
        assertSamples(failed.output, equalTo: 0)
        assertSamples(borrowed, equalTo: 3)
        au.shouldBypassEffect = true
        assertSamples(render(au, frameCount: 100, replacement: borrowed).output, equalTo: 3)
    }

    func testInPlaceFailureProvidesStorageForNullOutput() throws {
        let au = try makeAU(.init(effect: "gain"))
        try assertNullOutput(au, equalTo: 0) { _, _, _, _, _ in kAudioUnitErr_NoConnection }
    }

    func testMultiInputBypassProvidesStorageForNullOutput() throws {
        let au = try makeAU(.init(mixer: String(cString: akInPlaceMixerTestDSPCode)))
        au.shouldBypassEffect = true
        try assertNullOutput(au, equalTo: 3, pull: fillByBus)
        au.shouldBypassEffect = false
        try assertNullOutput(au, equalTo: 7, pull: fillByBus)
    }

    func assertNullOutput(_ au: AudioKitAU, equalTo value: Float, pull: @escaping AURenderPullInputBlock) throws {
        var timestamp = AudioTimeStamp()
        var flags = AudioUnitRenderActionFlags()
        let output = AudioBufferList.allocate(maximumBuffers: 2)
        defer { output.unsafeMutablePointer.deallocate() }
        output.unsafeMutablePointer.pointee.mNumberBuffers = 2
        for channel in output.indices {
            output[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 400, mData: nil)
        }
        let status = au.internalRenderBlock(&flags, &timestamp, 100, 0, output.unsafeMutablePointer, nil, pull)
        XCTAssertEqual(status, noErr)
        for buffer in output {
            let data = try XCTUnwrap(buffer.mData)
            XCTAssertEqual(buffer.mDataByteSize, 400)
            let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: 100)
            XCTAssertTrue(samples.allSatisfy { $0 == value })
        }
    }

    func testFailedWetPullPreservesDryContribution() throws {
        let au = try makeAU(.init(mixer: "dwmx"))
        assertSamples(render(au, frameCount: 100).output, equalTo: 1.5)
        let failed = render(au, frameCount: 100, failingBus: 1)
        XCTAssertEqual(failed.pullFrameCounts, [100, 100])
        assertSamples(failed.output, equalTo: 0.5)
        assertSamples(render(au, frameCount: 100).output, equalTo: 1.5)
        assertSamples(render(au, frameCount: 100, withoutPull: true).output, equalTo: 0)
    }

    func testMixerRejectsMonoWetBusWithStereoOutput() throws {
        let au = try AudioKitAU(componentDescription: .init(mixer: "dwmx"))
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        try au.inputBusses[1].setFormat(mono)
        defer { au.deallocateRenderResources() }
        XCTAssertThrowsError(try au.allocateRenderResources()) { error in
            XCTAssertEqual((error as NSError).code, Int(kAudioUnitErr_FormatNotSupported))
        }
        XCTAssertFalse(au.renderResourcesAllocated)
        try au.inputBusses[1].setFormat(au.outputBusses[0].format)
        try au.allocateRenderResources()
        XCTAssertTrue(au.renderResourcesAllocated)
    }
}
