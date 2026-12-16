// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

import AudioKit
import AudioKitEX
import AVFoundation
import CAudioKitEXTestSupport
import XCTest

class FramesToPullTests: XCTestCase {

    let maximumFrames: AUAudioFrameCount = 512

    struct RenderResult {
        var status: AUAudioUnitStatus
        var pullFrameCounts: [AUAudioFrameCount]
        var output: AVAudioPCMBuffer

        var dspPulledFrameCount: Float { output.floatChannelData![0][0] }
        var dspInput: Float { output.floatChannelData![1][0] }
    }

    func makeAU() throws -> AudioKitAU {
        let code = String(cString: akFramesToPullTestDSPCode)
        let au = try AudioKitAU(componentDescription: AudioComponentDescription(effect: code))
        au.maximumFramesToRender = maximumFrames
        try au.allocateRenderResources()
        addTeardownBlock { au.deallocateRenderResources() }
        return au
    }

    func render(_ au: AudioKitAU,
                frameCount: AUAudioFrameCount,
                inputValue: Float = 1,
                pullStatus: AUAudioUnitStatus = noErr) -> RenderResult {
        let output = AVAudioPCMBuffer(pcmFormat: au.outputBusses[0].format, frameCapacity: maximumFrames)!
        output.frameLength = frameCount
        var pullFrameCounts: [AUAudioFrameCount] = []
        var timestamp = AudioTimeStamp()
        timestamp.mFlags = .sampleTimeValid
        var flags = AudioUnitRenderActionFlags()

        let status = au.internalRenderBlock(&flags, &timestamp, frameCount, 0, output.mutableAudioBufferList, nil) {
            _, _, pullFrameCount, _, inputData in
            pullFrameCounts.append(pullFrameCount)
            guard pullStatus == noErr else { return pullStatus }
            for buffer in UnsafeMutableAudioBufferListPointer(inputData) {
                let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
                samples.update(repeating: inputValue, count: Int(pullFrameCount))
            }
            return noErr
        }
        return RenderResult(status: status, pullFrameCounts: pullFrameCounts, output: output)
    }

    func testPullWithinMaximumFramesToRender() throws {
        let result = render(try makeAU(), frameCount: 100)
        XCTAssertEqual(result.status, noErr)
        XCTAssertEqual(result.pullFrameCounts, [200])
        XCTAssertEqual(result.dspPulledFrameCount, 200)
        XCTAssertEqual(result.dspInput, 1)
    }

    func testPullCappedAtMaximumFramesToRender() throws {
        let result = render(try makeAU(), frameCount: maximumFrames)
        XCTAssertEqual(result.status, noErr)
        XCTAssertEqual(result.pullFrameCounts, [maximumFrames])
        XCTAssertEqual(result.dspPulledFrameCount, Float(maximumFrames))
    }

    func testFailedPullZeroesStaleInput() throws {
        let au = try makeAU()
        _ = render(au, frameCount: 100, inputValue: 1)
        let result = render(au, frameCount: 100, pullStatus: kAudioUnitErr_NoConnection)
        XCTAssertEqual(result.status, noErr)
        XCTAssertEqual(result.dspInput, 0)
    }
}
