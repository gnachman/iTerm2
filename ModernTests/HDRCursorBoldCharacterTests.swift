//
//  HDRCursorBoldCharacterTests.swift
//  ModernTests
//
//  The character on an HDR block cursor is drawn bold so that it stays legible over a block
//  brighter than white. With Smooth Blink the cursor is drawn at a fade alpha, and once the faded
//  cursor is no brighter than white the character is drawn at its own weight. Both renderers ask
//  iTermHDRCursorBoldCharacter, so they switch on the same frame; the legacy tests below check
//  the drawing at the same alphas the function is checked at.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

// The display the switching point is checked on, shared by the function's tests and the legacy
// renderer's, so that both hold the renderers to the same alpha.
enum HDRCursorBoldSwitch {
    // The potential headroom of the display, with the HDR cursor at its default brightness, the
    // maximum. The cursor's white is then the component value 1.8248, which faded to alpha a is
    // drawn as a times that over the cell's background, so it falls to white at 1 / 1.8248.
    static let headroom: CGFloat = 4
    static let componentValue: CGFloat = 1.8248
    static let switchingAlpha: CGFloat = 0.548
    static let justAbove: CGFloat = 0.56
    static let justBelow: CGFloat = 0.54
}

final class HDRCursorBoldCharacterTests: XCTestCase {
    private func componentValue(headroom: CGFloat, brightness: CGFloat = iTermHDRCursorMaximumBrightness) -> CGFloat {
        return iTermCursor.hdrCursorComponentValue(forRequestedBrightness: brightness, headroom: headroom)
    }

    // A cursor that does not fade, brighter than white, keeps its bold character.
    func testSteadyCursorBrighterThanWhiteIsBold() {
        XCTAssertTrue(HDRCursorBoldCharacter.isBold(componentValue: componentValue(headroom: 4), fadeAlpha: 1))
        XCTAssertTrue(HDRCursorBoldCharacter.isBold(componentValue: componentValue(headroom: 16), fadeAlpha: 1))
        XCTAssertTrue(HDRCursorBoldCharacter.isBold(componentValue: 1.01, fadeAlpha: 1))
    }

    // A cursor whose white is not above white, as with a requested brightness of 1, is never bold.
    func testCursorAtWhiteIsNotBold() {
        let atWhite = componentValue(headroom: 4, brightness: 1)
        XCTAssertEqual(atWhite, 1, accuracy: 1e-9)
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: atWhite, fadeAlpha: 1))
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: 1, fadeAlpha: 1))
    }

    // The character stops being bold when the faded cursor drops to white: at alpha 1 / value.
    func testSwitchesWhenTheFadedCursorDropsToWhite() {
        let value = componentValue(headroom: HDRCursorBoldSwitch.headroom)
        XCTAssertEqual(value, HDRCursorBoldSwitch.componentValue, accuracy: 1e-3)
        XCTAssertEqual(1 / value, HDRCursorBoldSwitch.switchingAlpha, accuracy: 1e-3)
        XCTAssertTrue(HDRCursorBoldCharacter.isBold(componentValue: value, fadeAlpha: HDRCursorBoldSwitch.justAbove))
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: value, fadeAlpha: HDRCursorBoldSwitch.justBelow))

        // On a display with the most headroom the cursor uses, white is reached at about 0.30.
        let brightest = componentValue(headroom: 16)
        XCTAssertEqual(brightest, 3.2944, accuracy: 1e-3)
        XCTAssertTrue(HDRCursorBoldCharacter.isBold(componentValue: brightest, fadeAlpha: 0.31))
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: brightest, fadeAlpha: 0.30))
    }

    // Near the end of a fade the cursor is far dimmer than white, so the character is not bold.
    func testNearlyFadedCursorIsNotBold() {
        let value = componentValue(headroom: 16)
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: value, fadeAlpha: 0.05))
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: value, fadeAlpha: 0.001))
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: value, fadeAlpha: 0))
    }

    // An alpha outside 0 to 1 is taken as the nearest end.
    func testAlphaIsClamped() {
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: 1, fadeAlpha: 1.5))
        XCTAssertFalse(HDRCursorBoldCharacter.isBold(componentValue: 3, fadeAlpha: -1))
    }
}

// The same in the legacy renderer, by drawing. The character on the cursor is bold when the
// cursor's cell looks as it does with the letter bold itself, and drawn at its own weight when
// the two differ.
final class LegacyHDRCursorBoldCharacterTests: LegacyCursorDrawingTestCase {
    private enum Weight {
        case bold
        case regular
    }

    // The weight of the character on an HDR block cursor at `fadeAlpha` (nil for a cursor that
    // does not fade), with the HDR cursor's requested `brightness` (nil for the default).
    private func weight(fadeAlpha: CGFloat?,
                        brightness: CGFloat? = nil,
                        hdr: Bool = true,
                        file: StaticString = #filePath,
                        line: UInt = #line) -> Weight? {
        let plain = screen(withTextAtCursor: "x")
        let bold = screen(withTextAtCursor: "\u{1b}[1mx\u{1b}[m")
        var options = Options(fadeAlpha: fadeAlpha, boldAllowed: true)
        if hdr {
            options.hdrHeadroom = HDRCursorBoldSwitch.headroom
        }
        options.hdrCursorBrightness = brightness
        let cell = cursorCell()

        // Bold must look different in this font, or the comparison proves nothing.
        var hidden = options
        hidden.cursorVisible = false
        let plainWithoutCursor = render(plain, cursor: .block, options: hidden)
        let boldWithoutCursor = render(bold, cursor: .block, options: hidden)
        guard cell.contains(where: { difference(Self.components(plainWithoutCursor, $0),
                                                Self.components(boldWithoutCursor, $0)) > 0.1 }) else {
            XCTFail("bold text is not drawn differently", file: file, line: line)
            return nil
        }

        let actual = render(plain, cursor: .block, options: options)
        let expectedIfBold = render(bold, cursor: .block, options: options)
        let worst = cell.map { difference(Self.components(actual, $0), Self.components(expectedIfBold, $0)) }.max() ?? 0
        if worst < 0.02 {
            return .bold
        }
        if worst > 0.1 {
            return .regular
        }
        XCTFail("the character is neither clearly bold nor clearly regular: \(worst)", file: file, line: line)
        return nil
    }

    // A steady HDR cursor brighter than white draws its character bold, as before.
    func testSteadyHDRCursorBoldsItsCharacter() {
        XCTAssertEqual(weight(fadeAlpha: nil), .bold)
        XCTAssertEqual(weight(fadeAlpha: 1), .bold)
    }

    // Near the end of a fade the cursor is far dimmer than white, and the character has the
    // weight it has without the cursor.
    func testNearlyFadedHDRCursorDoesNotBoldItsCharacter() {
        XCTAssertEqual(weight(fadeAlpha: 0.05), .regular)
        XCTAssertEqual(weight(fadeAlpha: 0.25), .regular)
    }

    // The character switches to its own weight when the faded cursor drops to white, at the
    // alpha iTermHDRCursorBoldCharacter switches at.
    func testSwitchesWhenTheFadedCursorDropsToWhite() {
        XCTAssertEqual(weight(fadeAlpha: HDRCursorBoldSwitch.justAbove), .bold)
        XCTAssertEqual(weight(fadeAlpha: HDRCursorBoldSwitch.justBelow), .regular)
    }

    // An HDR cursor whose white is not above white, with a requested brightness of 1, does not
    // bold its character.
    func testHDRCursorAtWhiteDoesNotBoldItsCharacter() {
        XCTAssertEqual(weight(fadeAlpha: nil, brightness: 1), .regular)
    }

    // A cursor that is not HDR never bolded its character, and still does not.
    func testCursorThatIsNotHDRDoesNotBoldItsCharacter() {
        XCTAssertEqual(weight(fadeAlpha: nil, hdr: false), .regular)
    }
}

// The largest difference between two colors in any component.
private func difference(_ a: LegacyCursorDrawingTestCase.RGB, _ b: LegacyCursorDrawingTestCase.RGB) -> CGFloat {
    return max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
}
