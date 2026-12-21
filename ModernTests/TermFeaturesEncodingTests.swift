//
//  TermFeaturesEncodingTests.swift
//  ModernTests
//
//  The capabilities string sent in reply to OSC 1337;Capabilities and put in TERM_FEATURES. Each
//  feature needs its own code, or a reader can't tell which one a code means.
//

import XCTest
@testable import iTerm2SharedARC

final class TermFeaturesEncodingTests: XCTestCase {
    func testFocusReportingAndFileHaveDistinctCodes() {
        var focusOnly = VT100Capabilities()
        focusOnly.focusReporting = true
        var fileOnly = VT100Capabilities()
        fileOnly.file = true
        let focus = VT100Output.encodedTermFeatures(for: focusOnly)
        let file = VT100Output.encodedTermFeatures(for: fileOnly)
        XCTAssertFalse(focus?.isEmpty ?? true)
        XCTAssertFalse(file?.isEmpty ?? true)
        XCTAssertNotEqual(focus, file)
    }
}
