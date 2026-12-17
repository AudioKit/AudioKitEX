// Copyright AudioKit. All Rights Reserved. Revision History at http://github.com/AudioKit/AudioKit/

import AudioKit
import AudioKitEX
import AVFoundation
import XCTest

class AudioKitAULifecycleTests: XCTestCase {

    func makeAU() throws -> AudioKitAU {
        try AudioKitAU(componentDescription: AudioComponentDescription(effect: "gain"))
    }

    func testReleaseWithRenderResourcesAllocated() throws {
        try autoreleasepool {
            let au = try makeAU()
            try au.allocateRenderResources()
        }
    }

    func testReleaseAfterRenderResourcesDeallocated() throws {
        try autoreleasepool {
            let au = try makeAU()
            try au.allocateRenderResources()
            au.deallocateRenderResources()
        }
    }

    func testRepeatedDeallocateRenderResources() throws {
        let au = try makeAU()
        try au.allocateRenderResources()
        au.deallocateRenderResources()
        au.deallocateRenderResources()
        XCTAssertFalse(au.renderResourcesAllocated)
    }

    func testReallocateRenderResources() throws {
        let au = try makeAU()
        try au.allocateRenderResources()
        au.deallocateRenderResources()
        try au.allocateRenderResources()
        XCTAssertTrue(au.renderResourcesAllocated)
    }
}
