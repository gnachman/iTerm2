//
//  PopoverHelpButtonTests.swift
//  ModernTests
//
//  A help button whose text is costly to make (such as text naming a place in Settings, which
//  may load the classic Settings window) makes it only when it's needed.
//

import XCTest
@testable import iTerm2SharedARC

final class PopoverHelpButtonTests: XCTestCase {
    func testTextIsMadeOnlyWhenNeeded() {
        var made = 0
        let button = PopoverHelpButton(makeHelpText: {
            made += 1
            return "Help"
        })
        XCTAssertEqual(made, 0)
        XCTAssertEqual(button.currentHelpText, "Help")
        XCTAssertEqual(made, 1)
    }

    func testFixedText() {
        XCTAssertEqual(PopoverHelpButton(helpText: "Fixed").currentHelpText, "Fixed")
    }
}
