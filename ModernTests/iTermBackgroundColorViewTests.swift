//
//  iTermBackgroundColorViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermBackgroundColorView and its two
//  subclasses, iTermSessionBackgroundColorView and
//  iTermScrollerBackgroundColorView. Each is a view that paints its layer with
//  a background color whose alpha comes from the view's transparency and
//  blend settings. In a full screen window the transparency is ignored, and
//  with no blend the color is opaque. The view recomputes the layer's color
//  when the color, the blend or the transparency changes, when it moves to a
//  window, and when any window enters or leaves full screen. The windows
//  these tests make are never put on screen.
//

import XCTest
@testable import iTerm2SharedARC

// Declares the view's methods that its header does not, under names of their
// own, so that a test can send them through Swift's dynamic lookup on
// AnyObject.
@objc private protocol BackgroundColorViewMethods {
    @objc(desiredAlphaValue) func probeDesiredAlphaValue() -> CGFloat
    @objc(inFullScreenWindow) func probeInFullScreenWindow() -> Bool
    @objc(updateBackgroundColor) func probeUpdateBackgroundColor()
    @objc(fullScreenDidChange:) func probeFullScreenDidChange(_ notification: Notification)
}

// A window that can claim to be in full screen without the transition, which
// a window that is never put on screen cannot make.
private final class FullScreenClaimingWindow: NSWindow {
    var claimsFullScreen = false

    override var styleMask: NSWindow.StyleMask {
        get {
            if claimsFullScreen {
                return super.styleMask.union(.fullScreen)
            }
            return super.styleMask
        }
        set {
            super.styleMask = newValue
        }
    }
}

final class iTermBackgroundColorViewTests: XCTestCase {
    // MARK: - Helpers

    private let accuracy: CGFloat = 1e-9

    // The three classes. Views are made through each class's own -init, as
    // SessionView makes them, or through -initWithFrame:.
    private enum ViewClass: CaseIterable {
        case base
        case session
        case scroller

        func make() -> iTermBackgroundColorView {
            switch self {
            case .base:
                return iTermBackgroundColorView()
            case .session:
                return iTermSessionBackgroundColorView()
            case .scroller:
                return iTermScrollerBackgroundColorView()
            }
        }

        func make(frame: NSRect) -> iTermBackgroundColorView {
            switch self {
            case .base:
                return iTermBackgroundColorView(frame: frame)
            case .session:
                return iTermSessionBackgroundColorView(frame: frame)
            case .scroller:
                return iTermScrollerBackgroundColorView(frame: frame)
            }
        }

        var runtimeName: String {
            switch self {
            case .base:
                return "iTermBackgroundColorView"
            case .session:
                return "iTermSessionBackgroundColorView"
            case .scroller:
                return "iTermScrollerBackgroundColorView"
            }
        }
    }

    private let viewClasses = ViewClass.allCases

    // Makes a view backed by its own layer, as SessionView makes them.
    private func makeLayerBackedView(_ viewClass: ViewClass = .base) -> iTermBackgroundColorView {
        let view = viewClass.make()
        view.layer = CALayer()
        view.wantsLayer = true
        return view
    }

    private func makeWindow() -> FullScreenClaimingWindow {
        let window = FullScreenClaimingWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                              styleMask: [.titled, .resizable],
                                              backing: .buffered,
                                              defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    // Puts the view in a window's content view.
    private func makeWindow(holding view: NSView) -> FullScreenClaimingWindow {
        let window = makeWindow()
        window.contentView?.addSubview(view)
        return window
    }

    private func desiredAlphaValue(_ view: iTermBackgroundColorView) throws -> CGFloat {
        return try XCTUnwrap((view as AnyObject).probeDesiredAlphaValue?())
    }

    private func inFullScreenWindow(_ view: iTermBackgroundColorView) throws -> Bool {
        return try XCTUnwrap((view as AnyObject).probeInFullScreenWindow?())
    }

    private func layerAlpha(_ view: NSView) throws -> CGFloat {
        let color = try XCTUnwrap(view.layer?.backgroundColor)
        return color.alpha
    }

    private func layerRGB(_ view: NSView) throws -> [CGFloat] {
        let cgColor = try XCTUnwrap(view.layer?.backgroundColor)
        let color = try XCTUnwrap(NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB))
        return [color.redComponent, color.greenComponent, color.blueComponent]
    }

    // Posts a full screen transition's two notifications, as AppKit does,
    // for another window. Other observers in the app count transitions by
    // pairing each "will" notification with its "did" notification, so both
    // are posted to keep their count balanced.
    private func postFullScreenTransition(entering: Bool) {
        let otherWindow = makeWindow()
        let center = NotificationCenter.default
        if entering {
            center.post(name: NSWindow.willEnterFullScreenNotification, object: otherWindow)
            center.post(name: NSWindow.didEnterFullScreenNotification, object: otherWindow)
        } else {
            center.post(name: NSWindow.willExitFullScreenNotification, object: otherWindow)
            center.post(name: NSWindow.didExitFullScreenNotification, object: otherWindow)
        }
    }

    // MARK: - Classes

    func testClassesAreFoundByTheirNames() {
        XCTAssertTrue(NSClassFromString("iTermBackgroundColorView") === iTermBackgroundColorView.self)
        XCTAssertTrue(NSClassFromString("iTermSessionBackgroundColorView") === iTermSessionBackgroundColorView.self)
        XCTAssertTrue(NSClassFromString("iTermScrollerBackgroundColorView") === iTermScrollerBackgroundColorView.self)
    }

    func testSubclassesDescendFromTheBaseClass() {
        XCTAssertTrue(iTermBackgroundColorView.superclass() === NSView.self)
        XCTAssertTrue(iTermSessionBackgroundColorView.superclass() === iTermBackgroundColorView.self)
        XCTAssertTrue(iTermScrollerBackgroundColorView.superclass() === iTermBackgroundColorView.self)
    }

    // MARK: - init

    func testInitMakesAnEmptyViewWithNoBlendOrTransparency() {
        for viewClass in viewClasses {
            let view = viewClass.make()
            XCTAssertEqual(view.frame, .zero, "\(viewClass)")
            XCTAssertEqual(view.blend, 0, "\(viewClass)")
            XCTAssertEqual(view.transparency, 0, "\(viewClass)")
            XCTAssertNil(view.layer, "\(viewClass)")
        }
    }

    func testAViewThatIsLetGoIsFreedDespiteItsObservers() {
        weak var weakView: iTermBackgroundColorView?
        autoreleasepool {
            let view = makeLayerBackedView(.session)
            view.backgroundColor = .red
            weakView = view
        }
        XCTAssertNil(weakView)
        // A notification after the view is gone must reach no observer of it.
        postFullScreenTransition(entering: true)
        postFullScreenTransition(entering: false)
    }

    // MARK: - Full screen notifications

    func testAnyWindowEnteringFullScreenRecomputesTheColor() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            let window = makeWindow(holding: view)
            view.transparency = 0.5
            view.backgroundColor = .red
            XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy, "\(viewClass)")

            window.claimsFullScreen = true
            XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy, "\(viewClass)")
            postFullScreenTransition(entering: true)
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")
        }
    }

    func testAnyWindowExitingFullScreenRecomputesTheColor() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            let window = makeWindow(holding: view)
            window.claimsFullScreen = true
            view.transparency = 0.5
            view.backgroundColor = .red
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")

            window.claimsFullScreen = false
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")
            postFullScreenTransition(entering: false)
            XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy, "\(viewClass)")
        }
    }

    func testOtherNotificationsDoNotRecomputeTheColor() throws {
        let view = makeLayerBackedView()
        let window = makeWindow(holding: view)
        view.transparency = 0.5
        view.backgroundColor = .red
        window.claimsFullScreen = true
        let center = NotificationCenter.default
        center.post(name: NSWindow.didBecomeKeyNotification, object: window)
        center.post(name: NSWindow.didResizeNotification, object: window)
        XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy)
    }

    func testFullScreenDidChangeRecomputesTheColor() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            let window = makeWindow(holding: view)
            view.transparency = 0.5
            view.backgroundColor = .red
            window.claimsFullScreen = true
            (view as AnyObject).probeFullScreenDidChange?(Notification(name: NSWindow.didEnterFullScreenNotification))
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")
        }
    }

    // MARK: - description

    // The address in a description is formatted by %p.
    private func address(_ view: NSView) -> String {
        return String(format: "%p", view)
    }

    func testDescriptionOfAFreshViewOfEachClass() {
        for viewClass in viewClasses {
            let view = viewClass.make(frame: NSRect(x: 1, y: 2, width: 3, height: 4))
            let expected = "<\(viewClass.runtimeName): \(address(view)) frame={{1, 2}, {3, 4}} hidden=no alpha=1 backgroundColor=(null)>"
            XCTAssertEqual(view.description, expected)
        }
    }

    func testDescriptionNamesTheRuntimeClass() {
        XCTAssertTrue(iTermSessionBackgroundColorView().description.hasPrefix("<iTermSessionBackgroundColorView: 0x"))
        XCTAssertTrue(iTermScrollerBackgroundColorView().description.hasPrefix("<iTermScrollerBackgroundColorView: 0x"))
        XCTAssertTrue(iTermBackgroundColorView().description.hasPrefix("<iTermBackgroundColorView: 0x"))
    }

    func testDescriptionShowsHiddenAlphaAndColor() {
        let view = iTermSessionBackgroundColorView(frame: NSRect(x: 0.5, y: 0, width: 10, height: 20))
        view.isHidden = true
        (view as NSView).alphaValue = 0.25
        let color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        view.backgroundColor = color
        let expected = "<iTermSessionBackgroundColorView: \(address(view)) frame={{0.5, 0}, {10, 20}} hidden=YES alpha=0.25 backgroundColor=\(color.description)>"
        XCTAssertEqual(view.description, expected)
    }

    // MARK: - backgroundColor

    func testBackgroundColorReturnsTheColorSet() {
        for viewClass in viewClasses {
            let view = viewClass.make()
            let color = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
            view.backgroundColor = color
            XCTAssertTrue(view.backgroundColor === color, "\(viewClass)")
        }
    }

    func testSettingBackgroundColorPaintsTheLayerWithTheDesiredAlpha() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            view.transparency = 0.25
            view.blend = 0.5
            view.backgroundColor = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
            // (1 - 0.25) / (1 / (1 - 0.5) - 1 + 1)
            XCTAssertEqual(try layerAlpha(view), 0.375, accuracy: accuracy, "\(viewClass)")
            let rgb = try layerRGB(view)
            XCTAssertEqual(rgb[0], 0.25, accuracy: 1e-6)
            XCTAssertEqual(rgb[1], 0.5, accuracy: 1e-6)
            XCTAssertEqual(rgb[2], 0.75, accuracy: 1e-6)
        }
    }

    func testSettingBackgroundColorReplacesTheColorsOwnAlpha() throws {
        let view = makeLayerBackedView()
        view.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 0.1)
        XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy)
    }

    func testSettingNilBackgroundColorClearsTheLayer() {
        let view = makeLayerBackedView()
        view.backgroundColor = .red
        XCTAssertNotNil(view.layer?.backgroundColor)
        view.perform(#selector(setter: iTermBackgroundColorView.backgroundColor), with: nil)
        XCTAssertNil(view.layer?.backgroundColor)
        XCTAssertTrue(view.description.hasSuffix("backgroundColor=(null)>"))
    }

    func testSettingBackgroundColorWithoutALayerMakesNone() {
        let view = iTermBackgroundColorView()
        view.backgroundColor = .red
        XCTAssertNil(view.layer)
    }

    // MARK: - inFullScreenWindow

    func testInFullScreenWindowFollowsTheWindowsStyleMask() throws {
        for viewClass in viewClasses {
            let view = viewClass.make()
            XCTAssertFalse(try inFullScreenWindow(view), "\(viewClass)")
            let window = makeWindow(holding: view)
            XCTAssertFalse(try inFullScreenWindow(view), "\(viewClass)")
            window.claimsFullScreen = true
            XCTAssertTrue(try inFullScreenWindow(view), "\(viewClass)")
        }
    }

    // MARK: - viewDidMoveToWindow

    func testMovingToAndFromAFullScreenWindowRecomputesTheColor() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            view.transparency = 0.5
            view.backgroundColor = .red
            XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy, "\(viewClass)")

            let window = makeWindow()
            window.claimsFullScreen = true
            window.contentView?.addSubview(view)
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")

            view.removeFromSuperview()
            XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy, "\(viewClass)")
        }
    }

    // MARK: - desiredAlphaValue

    private struct AlphaCase {
        var transparency: CGFloat
        var blend: CGFloat
        var fullScreen: Bool
        var expected: CGFloat
    }

    // The expected values are those of iTermAlphaValueForTopView: zero when
    // the blend is within a thousandth of 1, and otherwise
    // (1 - transparency) / (1 / (1 - blend)), with the transparency taken as
    // zero in a full screen window, and 1 in a full screen window when the
    // blend is zero.
    private let alphaCases: [AlphaCase] = [
        AlphaCase(transparency: 0, blend: 0, fullScreen: false, expected: 1),
        AlphaCase(transparency: 0.5, blend: 0, fullScreen: false, expected: 0.5),
        AlphaCase(transparency: 0.25, blend: 0.5, fullScreen: false, expected: 0.375),
        AlphaCase(transparency: 0.3, blend: 1, fullScreen: false, expected: 0),
        AlphaCase(transparency: 0.5, blend: 0, fullScreen: true, expected: 1),
        AlphaCase(transparency: 0.5, blend: 0.5, fullScreen: true, expected: 0.5),
        AlphaCase(transparency: 0.5, blend: 0.75, fullScreen: true, expected: 0.25),
        AlphaCase(transparency: 0.3, blend: 1, fullScreen: true, expected: 0),
    ]

    private func checkDesiredAlphaValue(_ viewClass: ViewClass,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) throws {
        for alphaCase in alphaCases {
            let view = viewClass.make()
            let window = makeWindow(holding: view)
            window.claimsFullScreen = alphaCase.fullScreen
            view.transparency = alphaCase.transparency
            view.blend = alphaCase.blend
            XCTAssertEqual(try desiredAlphaValue(view),
                           alphaCase.expected,
                           accuracy: accuracy,
                           "\(viewClass) \(alphaCase)",
                           file: file,
                           line: line)
        }
    }

    func testDesiredAlphaValueOfTheBaseClass() throws {
        try checkDesiredAlphaValue(.base)
    }

    func testDesiredAlphaValueOfTheSessionView() throws {
        try checkDesiredAlphaValue(.session)
    }

    func testDesiredAlphaValueOfTheScrollerView() throws {
        try checkDesiredAlphaValue(.scroller)
    }

    func testDesiredAlphaValueWithoutAWindowIgnoresFullScreen() throws {
        for viewClass in viewClasses {
            let view = viewClass.make()
            view.transparency = 0.5
            view.blend = 0.5
            XCTAssertEqual(try desiredAlphaValue(view), 0.25, accuracy: accuracy, "\(viewClass)")
        }
    }

    // The base class paints the layer with the alpha that the view's own class
    // computes, so a subclass's override decides the layer's alpha.
    func testTheSessionViewsLayerTakesItsOwnDesiredAlpha() throws {
        let view = makeLayerBackedView(.session)
        view.transparency = 0.25
        view.blend = 0.5
        view.backgroundColor = .red
        XCTAssertEqual(try layerAlpha(view), try desiredAlphaValue(view), accuracy: accuracy)
        XCTAssertEqual(try layerAlpha(view), 0.375, accuracy: accuracy)
    }

    // MARK: - updateBackgroundColor

    func testUpdateBackgroundColorRecomputesTheLayersColor() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            let window = makeWindow(holding: view)
            view.transparency = 0.5
            view.backgroundColor = .red
            window.claimsFullScreen = true
            XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy, "\(viewClass)")
            (view as AnyObject).probeUpdateBackgroundColor?()
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")
        }
    }

    func testUpdateBackgroundColorKeepsTheColorsComponents() throws {
        let view = makeLayerBackedView()
        view.transparency = 0.5
        view.backgroundColor = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        (view as AnyObject).probeUpdateBackgroundColor?()
        let rgb = try layerRGB(view)
        XCTAssertEqual(rgb[0], 0.25, accuracy: 1e-6)
        XCTAssertEqual(rgb[1], 0.5, accuracy: 1e-6)
        XCTAssertEqual(rgb[2], 0.75, accuracy: 1e-6)
        XCTAssertEqual(try layerAlpha(view), 0.5, accuracy: accuracy)
    }

    // MARK: - blend and transparency

    func testSettingBlendStoresItAndRecomputesTheColor() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            view.backgroundColor = .red
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")
            view.blend = 0.75
            XCTAssertEqual(view.blend, 0.75, "\(viewClass)")
            // 1 / (1 / (1 - 0.75))
            XCTAssertEqual(try layerAlpha(view), 0.25, accuracy: accuracy, "\(viewClass)")
        }
    }

    func testSettingTransparencyStoresItAndRecomputesTheColor() throws {
        for viewClass in viewClasses {
            let view = makeLayerBackedView(viewClass)
            view.backgroundColor = .red
            XCTAssertEqual(try layerAlpha(view), 1, accuracy: accuracy, "\(viewClass)")
            view.transparency = 0.625
            XCTAssertEqual(view.transparency, 0.625, "\(viewClass)")
            XCTAssertEqual(try layerAlpha(view), 0.375, accuracy: accuracy, "\(viewClass)")
        }
    }
}
