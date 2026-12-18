//
//  iTermTipAttributedStringTests.swift
//  ModernTests
//
//  Tests that the text shared from a tip of the day holds its title and body
//  as written. -[iTermTip attributedString], which the tip window hands to the
//  sharing picker, builds HTML from them, so characters that HTML treats
//  specially must be escaped exactly once.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermTipAttributedStringTests: XCTestCase {
    private func sharedText(title: String, body: String) -> String {
        let tip: iTermTip? = iTermTip(dictionary: [kTipTitleKey: title, kTipBodyKey: body],
                                      identifier: "test")
        return tip?.attributedString?.string ?? ""
    }

    func testLessThanIsSharedAsWritten() {
        let text = sharedText(title: "Redirect with <", body: "Press <Tab> when a < b")
        XCTAssertTrue(text.contains("Redirect with <"), text)
        XCTAssertTrue(text.contains("Press <Tab> when a < b"), text)
        XCTAssertFalse(text.contains("&lt;"), text)
    }

    func testAmpersandIsSharedAsWritten() {
        let text = sharedText(title: "LastPass & 1Password", body: "Tom & Jerry")
        XCTAssertTrue(text.contains("LastPass & 1Password"), text)
        XCTAssertTrue(text.contains("Tom & Jerry"), text)
        XCTAssertFalse(text.contains("&amp;"), text)
    }

    func testLessThanNextToAmpersandIsSharedAsWritten() {
        let text = sharedText(title: "&<", body: "a &< b <& c")
        XCTAssertTrue(text.contains("&<"), text)
        XCTAssertTrue(text.contains("a &< b <& c"), text)
    }

    // An & that begins something HTML reads as a character reference must be
    // escaped too, or the reference would be decoded.
    func testCharacterReferenceIsSharedAsWritten() {
        let text = sharedText(title: "Entities", body: "Type &lt; for <")
        XCTAssertTrue(text.contains("Type &lt; for <"), text)
    }
}
