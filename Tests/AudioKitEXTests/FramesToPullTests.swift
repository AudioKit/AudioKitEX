// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

import AudioKit
import AudioKitEX
import AVFoundation
import CAudioKitEX
import CAudioKitEXTestSupport
import XCTest

class FramesToPullTests: XCTestCase {
    let maximumFrames: AUAudioFrameCount = 512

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
        if description.componentType == kAudioUnitType_Mixer {
            setParameterValueDSP(au.dsp, DryWetMixer.balanceDef.address, 0.5)
        }
        try au.allocateRenderResources()
        addTeardownBlock { au.deallocateRenderResources() }
        return au
    }

    func buffer(_ au: AudioKitAU, frames: AUAudioFrameCount, value: Float) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: au.outputBusses[0].format, frameCapacity: maximumFrames)!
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
                withoutPull: Bool = false) -> RenderResult {
        let output = buffer(au, frames: frameCount, value: -1)
        var pullFrameCounts: [AUAudioFrameCount] = []
        var byteSizes: [[UInt32]] = []
        var timestamp = AudioTimeStamp()
        timestamp.mFlags = .sampleTimeValid
        var flags = AudioUnitRenderActionFlags()
        let capacity = maximumFrames
        let pull: AURenderPullInputBlock = { _, _, count, bus, data in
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
                                            nil, withoutPull ? nil : pull)
        XCTAssertEqual(status, noErr)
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

    func testLargerFailedPullLeavesPreviouslyBorrowedSamplesUntouched() throws {
        let au = try makeAU()
        let borrowed = buffer(au, frames: maximumFrames, value: 3)
        XCTAssertEqual(render(au, frameCount: 100, replacement: borrowed).dspInputPeak, 3)
        let failed = render(au, frameCount: 200, failingBus: 0)
        XCTAssertEqual(failed.dspPulledFrameCount, 400)
        XCTAssertEqual(failed.dspInputPeak, 0)
        assertSamples(borrowed, equalTo: 3)
        XCTAssertEqual(render(au, frameCount: 200).dspInputPeak, 1)
        assertSamples(borrowed, equalTo: 3)
    }

    func testShortPullBypassSilencesMissingFrames() throws {
        let au = try makeAU(.init(effect: String(cString: akShortPullTestDSPCode)))
        XCTAssertEqual(render(au, frameCount: 512).dspPulledFrameCount, 256)
        au.shouldBypassEffect = true
        let success = render(au, frameCount: 256)
        for channel in 0 ..< 2 {
            let samples = UnsafeBufferPointer(start: success.output.floatChannelData![channel], count: 256)
            XCTAssertTrue(samples.prefix(128).allSatisfy { $0 == 1 })
            XCTAssertTrue(samples.suffix(128).allSatisfy { $0 == 0 })
        }
        let failed = render(au, frameCount: 256, failingBus: 0)
        XCTAssertEqual(failed.pullFrameCounts, [128])
        assertSamples(failed.output, equalTo: 0)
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
        var timestamp = AudioTimeStamp()
        var flags = AudioUnitRenderActionFlags()
        let output = AudioBufferList.allocate(maximumBuffers: 2)
        defer { output.unsafeMutablePointer.deallocate() }
        output.unsafeMutablePointer.pointee.mNumberBuffers = 2
        for channel in output.indices {
            output[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 400, mData: nil)
        }
        let status = au.internalRenderBlock(&flags, &timestamp, 100, 0, output.unsafeMutablePointer, nil) {
            _, _, _, _, _ in kAudioUnitErr_NoConnection
        }
        XCTAssertEqual(status, noErr)
        for buffer in output {
            let data = try XCTUnwrap(buffer.mData)
            XCTAssertEqual(buffer.mDataByteSize, 400)
            let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: 100)
            XCTAssertTrue(samples.allSatisfy { $0 == 0 })
        }
    }

    func testFailedWetPullPreservesDryContribution() throws {
        let au = try makeAU(.init(mixer: "dwmx"))
        assertSamples(render(au, frameCount: 100).output, equalTo: 1.5)
        let failed = render(au, frameCount: 100, failingBus: 1)
        XCTAssertEqual(failed.pullFrameCounts, [100, 100])
        assertSamples(failed.output, equalTo: 0.5)
    }
}
