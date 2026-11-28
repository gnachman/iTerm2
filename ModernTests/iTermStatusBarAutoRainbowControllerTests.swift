//
//  iTermStatusBarAutoRainbowControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarAutoRainbowController, which
//  picks the colors of a status bar's components when the status bar's
//  “auto-rainbow” setting is on. The status bar view controller and the
//  status bar setup's preview make one with -initWithStyle:, tell it whether
//  the background is dark, and ask it for one color per component. The
//  colors step through the hues from red toward magenta at a saturation and
//  brightness that depend on the style: pale for a light style, deep for a
//  dark one, and for the automatic style pale on a dark background and deep
//  on a light one. Changing the style or the background tells the delegate
//  that the colors are out of date.
//
//  The class is checked by name for its runtime interface; it is created
//  with init(style:), and its other members are sent by selector. Colors are compared with colors the test makes from the
//  same hue, saturation and brightness values, so nothing depends on the
//  machine's appearance or color settings.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The controller's selectors, sent by name through AnyObject.
@objc private protocol AutoRainbowControllerSelectors {
    @objc(delegate)
    func delegateBySelector() -> AnyObject?

    @objc(setDelegate:)
    func setDelegateBySelector(_ delegate: AnyObject?)

    @objc(style)
    func styleBySelector() -> UInt

    @objc(setStyle:)
    func setStyleBySelector(_ style: UInt)

    @objc(darkBackground)
    func darkBackgroundBySelector() -> Bool

    @objc(setDarkBackground:)
    func setDarkBackgroundBySelector(_ darkBackground: Bool)

    @objc(enumerateColorsWithCount:block:)
    func enumerateColorsBySelector(_ count: Int, block: (Int, NSColor) -> Void)
}

// A delegate that records each controller it is told about and the style
// and background the controller reports at that moment.
private final class AutoRainbowControllerRecorder: NSObject {
    struct Call {
        var controller: AnyObject
        var style: UInt
        var darkBackground: Bool
    }
    var calls: [Call] = []

    @objc(autoRainbowControllerDidInvalidateColors:)
    func didInvalidateColors(_ controller: AnyObject) {
        calls.append(Call(controller: controller,
                          style: (controller as AnyObject).styleBySelector(),
                          darkBackground: (controller as AnyObject).darkBackgroundBySelector()))
    }
}

final class iTermStatusBarAutoRainbowControllerTests: XCTestCase {
    private let unitClassName = "iTermStatusBarAutoRainbowController"
    private let delegateProtocolName = "iTermStatusBarAutoRainbowControllerDelegate"

    private let lightSaturation: CGFloat = 0.3
    private let lightBrightness: CGFloat = 0.9
    private let darkSaturation: CGFloat = 0.5
    private let darkBrightness: CGFloat = 0.5

    private func makeController(_ style: iTermStatusBarAutoRainbowStyle) -> NSObject {
        return iTermStatusBarAutoRainbowController(style: style)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func propertyAttributes(_ cls: AnyClass, _ name: String) throws -> [String] {
        let property = try XCTUnwrap(class_getProperty(cls, name))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    private func colors(_ controller: NSObject, count: Int) -> [(Int, NSColor)] {
        var result: [(Int, NSColor)] = []
        (controller as AnyObject).enumerateColorsBySelector(count) { i, color in
            result.append((i, color))
        }
        return result
    }

    // Checks that the colors are numbered from 0 and that their hues start
    // at 0 and grow by 0.91 / (count - 1), added up one step at a time, with
    // the given saturation and brightness and full opacity.
    private func assertRainbow(_ actual: [(Int, NSColor)],
                               count: Int,
                               saturation: CGFloat,
                               brightness: CGFloat,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        XCTAssertEqual(actual.map { $0.0 }, Array(0..<count), file: file, line: line)
        let step = 0.91 / CGFloat(count - 1)
        var hue: CGFloat = 0
        for (_, color) in actual {
            let expected = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
            XCTAssertEqual(color, expected, file: file, line: line)
            XCTAssertEqual(color.colorSpace, expected.colorSpace, file: file, line: line)
            // A hue of 0 and a hue of 1 are both red, and AppKit may report
            // either, so the hues are compared around the color circle.
            let hueDistance = abs(color.hueComponent - hue)
            XCTAssertLessThan(min(hueDistance, 1 - hueDistance), 1e-6, file: file, line: line)
            XCTAssertEqual(color.saturationComponent, saturation, accuracy: 1e-6, file: file, line: line)
            XCTAssertEqual(color.brightnessComponent, brightness, accuracy: 1e-6, file: file, line: line)
            XCTAssertEqual(color.alphaComponent, 1, file: file, line: line)
            hue += step
        }
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(instanceMethodEncoding(cls, "initWithStyle:"), "@24@0:8Q16")
        XCTAssertEqual(instanceMethodEncoding(cls, "delegate"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setDelegate:"), "v24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "style"), "Q16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setStyle:"), "v24@0:8Q16")
        XCTAssertEqual(instanceMethodEncoding(cls, "darkBackground"), "B16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setDarkBackground:"), "v20@0:8B16")
        XCTAssertEqual(instanceMethodEncoding(cls, "enumerateColorsWithCount:block:"), "v32@0:8q16@?24")
    }

    func testPropertyAttributes() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))

        let delegate = try propertyAttributes(cls, "delegate")
        XCTAssertEqual(delegate.first, "T@\"<\(delegateProtocolName)>\"")
        XCTAssertTrue(delegate.contains("W"), delegate.joined(separator: ","))
        XCTAssertTrue(delegate.contains("N"), delegate.joined(separator: ","))

        let style = try propertyAttributes(cls, "style")
        XCTAssertEqual(style.first, "TQ")
        XCTAssertTrue(style.contains("N"), style.joined(separator: ","))
        XCTAssertFalse(style.contains("R"), style.joined(separator: ","))

        let darkBackground = try propertyAttributes(cls, "darkBackground")
        XCTAssertEqual(darkBackground.first, "TB")
        XCTAssertTrue(darkBackground.contains("N"), darkBackground.joined(separator: ","))
        XCTAssertFalse(darkBackground.contains("R"), darkBackground.joined(separator: ","))
    }

    // The delegate protocol has one required instance method taking the
    // controller, and the status bar view controller adopts it.
    func testDelegateProtocol() throws {
        let proto = try XCTUnwrap(objc_getProtocol(delegateProtocolName))
        let description = protocol_getMethodDescription(
            proto,
            NSSelectorFromString("autoRainbowControllerDidInvalidateColors:"),
            true,
            true)
        let types = try XCTUnwrap(description.types)
        XCTAssertEqual(String(cString: types), "v24@0:8@16")
        let nsObjectProtocol = try XCTUnwrap(objc_getProtocol("NSObject"))
        XCTAssertTrue(protocol_conformsToProtocol(proto, nsObjectProtocol))
        let viewController: AnyClass = try XCTUnwrap(NSClassFromString("iTermStatusBarViewController"))
        XCTAssertTrue(class_conformsToProtocol(viewController, proto))
    }

    // MARK: - State

    func testInitialState() {
        for style in [iTermStatusBarAutoRainbowStyle.disabled, .light, .dark, .automatic] {
            let controller = makeController(style)
            XCTAssertEqual((controller as AnyObject).styleBySelector(), style.rawValue)
            XCTAssertFalse((controller as AnyObject).darkBackgroundBySelector())
            XCTAssertNil((controller as AnyObject).delegateBySelector())
        }
    }

    // Each change of style or background is reported once, even when the
    // value does not change, and the new value is in place when the delegate
    // hears about it.
    func testChangesAreReportedToTheDelegate() {
        let controller = makeController(.light)
        let recorder = AutoRainbowControllerRecorder()
        (controller as AnyObject).setDelegateBySelector(recorder)
        XCTAssertTrue((controller as AnyObject).delegateBySelector() === recorder)
        XCTAssertEqual(recorder.calls.count, 0)

        (controller as AnyObject).setStyleBySelector(iTermStatusBarAutoRainbowStyle.dark.rawValue)
        (controller as AnyObject).setStyleBySelector(iTermStatusBarAutoRainbowStyle.dark.rawValue)
        (controller as AnyObject).setDarkBackgroundBySelector(true)
        (controller as AnyObject).setDarkBackgroundBySelector(true)
        (controller as AnyObject).setDarkBackgroundBySelector(false)

        XCTAssertEqual(recorder.calls.count, 5)
        XCTAssertTrue(recorder.calls.allSatisfy { $0.controller === controller })
        XCTAssertEqual(recorder.calls.map { $0.style }, [2, 2, 2, 2, 2])
        XCTAssertEqual(recorder.calls.map { $0.darkBackground }, [false, false, true, true, false])
        XCTAssertEqual((controller as AnyObject).styleBySelector(), 2)
        XCTAssertFalse((controller as AnyObject).darkBackgroundBySelector())
    }

    func testChangesWithoutADelegateAreKept() {
        let controller = makeController(.disabled)
        (controller as AnyObject).setStyleBySelector(iTermStatusBarAutoRainbowStyle.automatic.rawValue)
        (controller as AnyObject).setDarkBackgroundBySelector(true)
        XCTAssertEqual((controller as AnyObject).styleBySelector(), 3)
        XCTAssertTrue((controller as AnyObject).darkBackgroundBySelector())
    }

    // The controller does not keep its delegate alive, and reads it as nil
    // once it is deallocated.
    func testDelegateIsWeak() {
        let controller = makeController(.light)
        weak var weakRecorder: AutoRainbowControllerRecorder?
        autoreleasepool {
            let recorder = AutoRainbowControllerRecorder()
            weakRecorder = recorder
            (controller as AnyObject).setDelegateBySelector(recorder)
        }
        XCTAssertNil(weakRecorder)
        XCTAssertNil((controller as AnyObject).delegateBySelector())
        (controller as AnyObject).setStyleBySelector(iTermStatusBarAutoRainbowStyle.dark.rawValue)
        XCTAssertEqual((controller as AnyObject).styleBySelector(), 2)
    }

    // MARK: - Colors

    func testDisabledGivesNoColors() {
        let controller = makeController(.disabled)
        XCTAssertEqual(colors(controller, count: 5).count, 0)
        (controller as AnyObject).setDarkBackgroundBySelector(true)
        XCTAssertEqual(colors(controller, count: 5).count, 0)
    }

    func testLightStyle() {
        let controller = makeController(.light)
        assertRainbow(colors(controller, count: 5), count: 5,
                      saturation: lightSaturation, brightness: lightBrightness)
        (controller as AnyObject).setDarkBackgroundBySelector(true)
        assertRainbow(colors(controller, count: 5), count: 5,
                      saturation: lightSaturation, brightness: lightBrightness)
    }

    func testDarkStyle() {
        let controller = makeController(.dark)
        assertRainbow(colors(controller, count: 7), count: 7,
                      saturation: darkSaturation, brightness: darkBrightness)
        (controller as AnyObject).setDarkBackgroundBySelector(true)
        assertRainbow(colors(controller, count: 7), count: 7,
                      saturation: darkSaturation, brightness: darkBrightness)
    }

    // The automatic style is pale on a dark background and deep on a light
    // one.
    func testAutomaticStyleFollowsTheBackground() {
        let controller = makeController(.automatic)
        assertRainbow(colors(controller, count: 4), count: 4,
                      saturation: darkSaturation, brightness: darkBrightness)
        (controller as AnyObject).setDarkBackgroundBySelector(true)
        assertRainbow(colors(controller, count: 4), count: 4,
                      saturation: lightSaturation, brightness: lightBrightness)
        (controller as AnyObject).setDarkBackgroundBySelector(false)
        assertRainbow(colors(controller, count: 4), count: 4,
                      saturation: darkSaturation, brightness: darkBrightness)
    }

    // A style changed after creation is the one used.
    func testChangedStyleIsUsed() {
        let controller = makeController(.disabled)
        (controller as AnyObject).setStyleBySelector(iTermStatusBarAutoRainbowStyle.light.rawValue)
        assertRainbow(colors(controller, count: 3), count: 3,
                      saturation: lightSaturation, brightness: lightBrightness)
        (controller as AnyObject).setStyleBySelector(iTermStatusBarAutoRainbowStyle.disabled.rawValue)
        XCTAssertEqual(colors(controller, count: 3).count, 0)
    }

    // The last of many colors has a hue of 0.91, short of wrapping around to
    // red again.
    func testLastHueIsJustShortOfRed() throws {
        let result = colors(makeController(.dark), count: 12)
        XCTAssertEqual(result.count, 12)
        let last = try XCTUnwrap(result.last?.1)
        XCTAssertEqual(last.hueComponent, 0.91, accuracy: 1e-6)
    }

    // A single color has hue 0, although the step between hues is then a
    // division by zero.
    func testOneColor() throws {
        let result = colors(makeController(.light), count: 1)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.0, 0)
        let color = try XCTUnwrap(result.first?.1)
        XCTAssertEqual(color, NSColor(hue: 0, saturation: lightSaturation, brightness: lightBrightness, alpha: 1))
    }

    // Five colors have these hues, written out rather than computed.
    func testHuesOfFiveColors() {
        let result = colors(makeController(.light), count: 5)
        let expectedHues: [CGFloat] = [0, 0.2275, 0.455, 0.6825, 0.91]
        XCTAssertEqual(result.count, expectedHues.count)
        for ((_, color), expected) in zip(result, expectedHues) {
            let hueDistance = abs(color.hueComponent - expected)
            XCTAssertLessThan(min(hueDistance, 1 - hueDistance), 1e-6)
        }
    }

    func testTwoColors() {
        let result = colors(makeController(.dark), count: 2)
        assertRainbow(result, count: 2, saturation: darkSaturation, brightness: darkBrightness)
        XCTAssertEqual(result.last?.1.hueComponent ?? 0, 0.91, accuracy: 1e-6)
    }

    func testZeroAndNegativeCountsGiveNoColors() {
        for style in [iTermStatusBarAutoRainbowStyle.light, .dark, .automatic] {
            let controller = makeController(style)
            XCTAssertEqual(colors(controller, count: 0).count, 0)
            XCTAssertEqual(colors(controller, count: -1).count, 0)
            XCTAssertEqual(colors(controller, count: -5).count, 0)
        }
    }
}
