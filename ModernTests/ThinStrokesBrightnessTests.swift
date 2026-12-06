//
//  ThinStrokesBrightnessTests.swift
//  ModernTests
//
//  With the thin strokes settings for dark backgrounds, text is drawn with thin strokes when its
//  background is darker than the text. Both renderers measure the darkness of each color by its
//  perceived brightness, 0.30 R + 0.59 G + 0.11 B, so on a saturated background they make the
//  same decision. Pure red, green, blue and yellow have perceived brightnesses of 0.30, 0.59,
//  0.11 and 0.89, while the largest of their components is 1 for each of them.
//

import XCTest
import AppKit
import simd
@testable import iTerm2SharedARC

// One color of text over one background and whether it is drawn with thin strokes.
private struct ThinStrokesCase {
    var name: String
    var foreground: (Float, Float, Float)
    var background: (Float, Float, Float)
    var thin: Bool
}

private let white: (Float, Float, Float) = (1, 1, 1)
private let gray: (Float, Float, Float) = (0.5, 0.5, 0.5)
private let black: (Float, Float, Float) = (0, 0, 0)

private let thinStrokesCases = [
    ThinStrokesCase(name: "white on red", foreground: white, background: (1, 0, 0), thin: true),
    ThinStrokesCase(name: "white on green", foreground: white, background: (0, 1, 0), thin: true),
    ThinStrokesCase(name: "white on blue", foreground: white, background: (0, 0, 1), thin: true),
    ThinStrokesCase(name: "white on yellow", foreground: white, background: (1, 1, 0), thin: true),
    ThinStrokesCase(name: "white on magenta", foreground: white, background: (1, 0, 1), thin: true),
    ThinStrokesCase(name: "gray on red", foreground: gray, background: (1, 0, 0), thin: true),
    ThinStrokesCase(name: "gray on blue", foreground: gray, background: (0, 0, 1), thin: true),
    ThinStrokesCase(name: "gray on green", foreground: gray, background: (0, 1, 0), thin: false),
    ThinStrokesCase(name: "gray on yellow", foreground: gray, background: (1, 1, 0), thin: false),
    ThinStrokesCase(name: "black on red", foreground: black, background: (1, 0, 0), thin: false),
    ThinStrokesCase(name: "white on dark gray", foreground: white, background: (0.25, 0.25, 0.25), thin: true),
    ThinStrokesCase(name: "black on light gray", foreground: black, background: (0.75, 0.75, 0.75), thin: false),
]

private let darkBackgroundsOnly = iTermThinStrokesSetting.darkBackgroundsOnly
private let retinaDarkBackgroundsOnly = iTermThinStrokesSetting.retinaDarkBackgroundsOnly

private func vector(_ c: (Float, Float, Float)) -> vector_float4 {
    return simd_make_float4(c.0, c.1, c.2, 1)
}

// The decision shared by both renderers.
final class ThinStrokesBrightnessSharedTests: XCTestCase {
    func testDarkBackgroundsOnly() {
        for testCase in thinStrokesCases {
            XCTAssertEqual(BoxCursorThinStrokes.useThinStrokes(setting: darkBackgroundsOnly,
                                                               isRetina: false,
                                                               background: vector(testCase.background),
                                                               foreground: vector(testCase.foreground)),
                           testCase.thin,
                           testCase.name)
        }
    }

    func testRetinaDarkBackgroundsOnlyOnRetina() {
        for testCase in thinStrokesCases {
            XCTAssertEqual(BoxCursorThinStrokes.useThinStrokes(setting: retinaDarkBackgroundsOnly,
                                                               isRetina: true,
                                                               background: vector(testCase.background),
                                                               foreground: vector(testCase.foreground)),
                           testCase.thin,
                           testCase.name)
        }
    }

    func testRetinaDarkBackgroundsOnlyWithoutRetinaIsNeverThin() {
        for testCase in thinStrokesCases {
            XCTAssertFalse(BoxCursorThinStrokes.useThinStrokes(setting: retinaDarkBackgroundsOnly,
                                                               isRetina: false,
                                                               background: vector(testCase.background),
                                                               foreground: vector(testCase.foreground)),
                           testCase.name)
        }
    }
}

// The legacy renderer's text pass.
final class ThinStrokesBrightnessLegacyTests: XCTestCase {
    private func useThinStrokes(_ testCase: ThinStrokesCase,
                                setting: iTermThinStrokesSetting,
                                isRetina: Bool) -> Bool {
        let helper = iTermTextDrawingHelper()
        helper.thinStrokes = setting
        helper.isRetina = isRetina
        let b = testCase.background
        let f = testCase.foreground
        let background = NSColor(srgbRed: CGFloat(b.0), green: CGFloat(b.1), blue: CGFloat(b.2), alpha: 1)
        let foreground = NSColor(srgbRed: CGFloat(f.0), green: CGFloat(f.1), blue: CGFloat(f.2), alpha: 1)
        return helper.useThinStrokesAgainstBackgroundColor(background,
                                                           foregroundColor: foreground.cgColor)
    }

    func testDarkBackgroundsOnly() {
        for testCase in thinStrokesCases {
            XCTAssertEqual(useThinStrokes(testCase, setting: darkBackgroundsOnly, isRetina: false),
                           testCase.thin,
                           testCase.name)
        }
    }

    func testRetinaDarkBackgroundsOnlyOnRetina() {
        for testCase in thinStrokesCases {
            XCTAssertEqual(useThinStrokes(testCase, setting: retinaDarkBackgroundsOnly, isRetina: true),
                           testCase.thin,
                           testCase.name)
        }
    }

    func testRetinaDarkBackgroundsOnlyWithoutRetinaIsNeverThin() {
        for testCase in thinStrokesCases {
            XCTAssertFalse(useThinStrokes(testCase, setting: retinaDarkBackgroundsOnly, isRetina: false),
                           testCase.name)
        }
    }
}

// The GPU renderer's glyphs, through its real per-frame state.
final class ThinStrokesBrightnessMetalTests: MetalPerFrameStateTestCase {
    private func component(_ value: Float) -> Int {
        return Int((value * 255).rounded())
    }

    private func sgr(_ testCase: ThinStrokesCase) -> String {
        let f = testCase.foreground
        let b = testCase.background
        return "\u{1b}[38;2;\(component(f.0));\(component(f.1));\(component(f.2))m" +
            "\u{1b}[48;2;\(component(b.0));\(component(b.1));\(component(b.2))m"
    }

    // A letter in each case's colors, two columns right of the cursor so that the cursor does not
    // change its colors, gets the case's thin strokes under thin strokes for dark backgrounds only.
    func testDarkBackgroundsOnly() {
        let row = Int(Self.cursorCoord.y)
        let column = Int(Self.cursorCoord.x) + 2
        for testCase in thinStrokesCases {
            let screen = makeScreen()
            feed(screen, goto(row + 1, column + 1) + sgr(testCase) + "x\u{1b}[m")
            feed(screen, gotoCursor)
            let view = makeView(screen)
            view.textView.thinStrokes = darkBackgroundsOnly
            let state = perFrameState(view, screen: screen)
            let glyphs = state.thinStrokesOfGlyphs(inRow: Int32(row))
            XCTAssertEqual(glyphs[NSNumber(value: column)]?.boolValue,
                           testCase.thin,
                           testCase.name)
        }
    }
}
