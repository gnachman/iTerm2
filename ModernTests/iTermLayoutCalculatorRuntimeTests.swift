//
//  iTermLayoutCalculatorRuntimeTests.swift
//  ModernTests
//
//  More characterization tests for iTermLayoutCalculator, beside
//  iTermLayoutCalculatorTest: that the runtime lists each class method with
//  its Objective-C type encoding, the layout an unknown tab position gets, and layouts that combine a
//  flashing tab bar, a status bar, the toolbelt, the notch and the division
//  view. Expected frames are literal values worked out by hand from the
//  inputs. One test pins that widths and minimum x coordinates are read from
//  standardized rectangles, so a rectangle of negative width still gives a
//  positive width and its left edge.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermLayoutCalculatorRuntimeTests: XCTestCase {
    private func inputs() -> iTermLayoutInputs {
        var inputs = iTermLayoutInputs()
        inputs.contentViewWidth = 800
        inputs.contentViewHeight = 600
        inputs.tabBarHeight = 28
        inputs.leftTabBarWidth = 200
        inputs.toolbeltWidth = 150
        inputs.statusBarHeight = 21
        inputs.divisionViewHeight = 1
        inputs.tabBarVisible = true
        inputs.tabPosition = kLayoutTabPositionTop
        return inputs
    }

    private func assertRect(_ rect: CGRect,
                            _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.origin.x, x, "x", file: file, line: line)
        XCTAssertEqual(rect.origin.y, y, "y", file: file, line: line)
        XCTAssertEqual(rect.size.width, width, "width", file: file, line: line)
        XCTAssertEqual(rect.size.height, height, "height", file: file, line: line)
    }

    func testClassMethodsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermLayoutCalculator"))
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
        let inputsEncoding = "{?=dddddBdBBBBBBBBBiBddBBd}"
        let rectEncoding = "{CGRect={CGPoint=dd}{CGSize=dd}}"
        let outputsEncoding = "{?=\(rectEncoding)\(rectEncoding)\(rectEncoding)\(rectEncoding)dd}"
        var expected = [
            "tabViewFrameByShrinkingForFullScreenTabBar:withInputs:": "\(rectEncoding)160@0:8\(rectEncoding)16\(inputsEncoding)48",
            "toolbeltFrameWithInputs:": "\(rectEncoding)128@0:8\(inputsEncoding)16",
        ]
        for name in ["calculateLayoutWithInputs:",
                     "calculateLayoutWithHiddenTabBarInputs:",
                     "calculateLayoutWithVisibleTopTabBarInputs:",
                     "calculateLayoutWithVisibleBottomTabBarInputs:",
                     "calculateLayoutWithVisibleLeftTabBarInputs:",
                     "calculateLayoutWithVisibleRightTabBarInputs:"] {
            expected[name] = "\(outputsEncoding)128@0:8\(inputsEncoding)16"
        }
        for (name, encoding) in expected {
            let method = try XCTUnwrap(class_getClassMethod(cls, NSSelectorFromString(name)), name)
            XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method), name)), encoding, name)
        }
    }

    func testTabPositionConstants() {
        XCTAssertEqual(kLayoutTabPositionTop, 0)
        XCTAssertEqual(kLayoutTabPositionBottom, 1)
        XCTAssertEqual(kLayoutTabPositionLeft, 2)
        XCTAssertEqual(kLayoutTabPositionRight, 3)
    }

    func testAnUnknownTabPositionIsLaidOutAsATopTabBar() {
        var unknown = inputs()
        unknown.tabPosition = 7
        unknown.hasStatusBar = true
        unknown.statusBarOnTop = true
        let outputs = iTermLayoutCalculator.calculateLayout(with: unknown)
        assertRect(outputs.tabBarFrame, 0, 572, 800, 28)
        assertRect(outputs.statusBarFrame, 0, 551, 800, 21)
        assertRect(outputs.tabViewFrame, 0, 0, 800, 551)
        XCTAssertEqual(outputs.decorationHeightTop, 49)
        XCTAssertEqual(outputs.decorationHeightBottom, 0)
    }

    func testAFlashingTopTabBarNotOnLoanSitsJustBelowTheTop() {
        var flashing = inputs()
        flashing.tabBarFlashing = true
        let outputs = iTermLayoutCalculator.calculateLayout(withVisibleTopTabBarInputs: flashing)
        assertRect(outputs.tabViewFrame, 0, 0, 800, 600)
        assertRect(outputs.tabBarFrame, 0, 572, 800, 28)
        XCTAssertEqual(outputs.decorationHeightTop, 0)
    }

    func testAFlashingLeftTabBarWithToolbeltBottomStatusBarNotchAndDivision() {
        var left = inputs()
        left.tabPosition = kLayoutTabPositionLeft
        left.tabBarFlashing = true
        left.shouldShowToolbelt = true
        left.hasStatusBar = true
        left.statusBarOnTop = false
        left.notchInset = 10
        left.divisionViewVisible = true
        let outputs = iTermLayoutCalculator.calculateLayout(with: left)
        assertRect(outputs.tabBarFrame, 0, 0, 200, 589)
        assertRect(outputs.statusBarFrame, 0, 0, 650, 21)
        assertRect(outputs.tabViewFrame, 0, 21, 650, 568)
        assertRect(outputs.toolbeltFrame, 650, 0, 150, 590)
        XCTAssertEqual(outputs.decorationHeightTop, 11)
        XCTAssertEqual(outputs.decorationHeightBottom, 21)
    }

    func testAFlashingBottomTabBarWithATopStatusBar() {
        var bottom = inputs()
        bottom.tabPosition = kLayoutTabPositionBottom
        bottom.tabBarFlashing = true
        bottom.hasStatusBar = true
        bottom.statusBarOnTop = true
        let outputs = iTermLayoutCalculator.calculateLayout(with: bottom)
        assertRect(outputs.tabBarFrame, 0, 0, 800, 28)
        assertRect(outputs.statusBarFrame, 0, 579, 800, 21)
        assertRect(outputs.tabViewFrame, 0, 0, 800, 579)
        XCTAssertEqual(outputs.decorationHeightTop, 21)
        XCTAssertEqual(outputs.decorationHeightBottom, 0)
    }

    func testARightTabBarWithToolbeltBottomStatusBarAndDivision() {
        var right = inputs()
        right.tabPosition = kLayoutTabPositionRight
        right.shouldShowToolbelt = true
        right.hasStatusBar = true
        right.statusBarOnTop = false
        right.divisionViewVisible = true
        let outputs = iTermLayoutCalculator.calculateLayout(with: right)
        assertRect(outputs.tabBarFrame, 450, 0, 200, 599)
        assertRect(outputs.statusBarFrame, 0, 0, 450, 21)
        assertRect(outputs.tabViewFrame, 0, 21, 450, 578)
        assertRect(outputs.toolbeltFrame, 650, 0, 150, 600)
        XCTAssertEqual(outputs.decorationHeightTop, 1)
        XCTAssertEqual(outputs.decorationHeightBottom, 21)
    }

    // The status bar is placed in the tab view frame already shrunk for the
    // tab bar accessory, and the final tab view frame is shrunk again.
    func testAHiddenTabBarShrinksForTheAccessoryBeforeAndAfterTheStatusBar() {
        var hidden = inputs()
        hidden.tabBarVisible = false
        hidden.tabBarOnLoan = true
        hidden.tabBarShouldBeAccessory = true
        hidden.tabBarAccessoryOverlapsContent = true
        hidden.inFullscreen = true
        hidden.hasStatusBar = true
        hidden.statusBarOnTop = true
        let outputs = iTermLayoutCalculator.calculateLayout(with: hidden)
        assertRect(outputs.statusBarFrame, 0, 551, 800, 21)
        assertRect(outputs.tabViewFrame, 0, 0, 800, 551)
        assertRect(outputs.tabBarFrame, 0, 0, 0, 0)
        assertRect(outputs.toolbeltFrame, 0, 0, 0, 0)
        XCTAssertEqual(outputs.decorationHeightTop, 21)
        XCTAssertEqual(outputs.decorationHeightBottom, 0)
    }

    // When the toolbelt is wider than the window, the bottom tab bar's width
    // is negative. The tab view takes the tab bar's standardized left edge
    // and width, and the tab bar frame itself keeps its negative width.
    func testANegativeWidthTabBarIsReadAsAStandardizedRectangle() {
        var bottom = inputs()
        bottom.tabPosition = kLayoutTabPositionBottom
        bottom.contentViewWidth = 100
        bottom.shouldShowToolbelt = true
        bottom.toolbeltWidth = 200
        let outputs = iTermLayoutCalculator.calculateLayout(with: bottom)
        assertRect(outputs.tabBarFrame, 0, 0, -100, 28)
        assertRect(outputs.tabViewFrame, -100, 28, 100, 572)
        assertRect(outputs.toolbeltFrame, -100, 0, 200, 600)
    }

    func testTheToolbeltIsShrunkForTheAccessoryWhenNoEmptyAreaIsLeft() {
        var shown = inputs()
        shown.shouldShowToolbelt = true
        shown.tabBarOnLoan = true
        shown.tabBarShouldBeAccessory = true
        shown.tabBarAccessoryOverlapsContent = true
        shown.enteringFullscreen = true
        shown.notchInset = 5
        assertRect(iTermLayoutCalculator.toolbeltFrame(with: shown), 650, 0, 150, 567)
    }
}
