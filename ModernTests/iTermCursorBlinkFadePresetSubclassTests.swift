//
//  iTermCursorBlinkFadePresetSubclassTests.swift
//  ModernTests
//
//  The lookup by tag asks the receiving class for its presets, so a subclass
//  that offers a shorter list is looked up in that list and not in the base
//  class's.
//

import XCTest
@testable import iTerm2SharedARC

// A subclass that offers only the first two of the base class's presets.
private class iTermTwoCursorBlinkFadePresets: iTermCursorBlinkFadePreset {
    override class func presets() -> [iTermCursorBlinkFadePreset] {
        Array(super.presets().prefix(2))
    }
}

final class iTermCursorBlinkFadePresetSubclassTests: XCTestCase {
    func testLookupByTagUsesTheReceiversPresets() {
        let base = iTermCursorBlinkFadePreset.presets()
        XCTAssertNil(iTermTwoCursorBlinkFadePresets.preset(withTag: 3))
        XCTAssertNil(iTermTwoCursorBlinkFadePresets.preset(withTag: 2))
        XCTAssertTrue(iTermTwoCursorBlinkFadePresets.preset(withTag: 1) === base[1])
        XCTAssertTrue(iTermCursorBlinkFadePreset.preset(withTag: 3) === base[3])
    }
}
