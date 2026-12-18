//
//  ProfilePreferencesTabViewWrapperViewTests.swift
//  ModernTests
//
//  The view that wraps the Profiles tab view in the Settings window. When its
//  superview resizes, it gives the wrapped tab view its own bounds, but never
//  narrower than 565 points, so the tab view's controls are not squeezed when
//  the window is narrow.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilePreferencesTabViewWrapperViewTests: XCTestCase {
    private static let minimumWidth: CGFloat = 565

    /// The class is not visible to Swift by name, so it is found at run time. The
    /// wrapped view is set and read by key-value coding with the key "_tabView",
    /// which is the key the settings nib uses for the same outlet.
    private func makeWrapper(frame: NSRect) throws -> NSView {
        let anyClass = try XCTUnwrap(NSClassFromString("iTermProfilePreferencesTabViewWrapperView"))
        let viewClass = try XCTUnwrap(anyClass as? NSView.Type)
        return viewClass.init(frame: frame)
    }

    /// A wrapper with a tab view connected to its outlet, inside a superview whose
    /// size is `superviewSize`.
    private func makeWrapperInSuperview(superviewSize: NSSize,
                                        wrapperFrame: NSRect) throws -> (superview: NSView,
                                                                         wrapper: NSView,
                                                                         tabView: NSView) {
        let superview = NSView(frame: NSRect(origin: .zero, size: superviewSize))
        let wrapper = try makeWrapper(frame: wrapperFrame)
        superview.addSubview(wrapper)
        let tabView = NSView(frame: NSRect(x: 1, y: 2, width: 3, height: 4))
        wrapper.addSubview(tabView)
        wrapper.setValue(tabView, forKey: "_tabView")
        XCTAssertTrue(wrapper.value(forKey: "_tabView") as? NSView === tabView)
        return (superview, wrapper, tabView)
    }

    /// Calls the override as AppKit does after a superview resize, passing the
    /// superview's current size as the old size, so the autoresizing mask leaves
    /// the wrapper's frame where it is.
    private func resizeInPlace(_ wrapper: NSView) throws {
        let superview = try XCTUnwrap(wrapper.superview)
        wrapper.resize(withOldSuperviewSize: superview.frame.size)
    }

    // MARK: - Width

    func testWideWrapperGivesTheTabViewItsBounds() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: 800, height: 400))
        try resizeInPlace(wrapper)
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: 800, height: 400))
        XCTAssertEqual(tabView.frame, wrapper.bounds)
    }

    func testNarrowWrapperWidensTheTabViewTo565() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: 300, height: 200))
        try resizeInPlace(wrapper)
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: Self.minimumWidth, height: 200))
        // The tab view overhangs the wrapper, whose own frame is unchanged.
        XCTAssertEqual(wrapper.frame, NSRect(x: 0, y: 0, width: 300, height: 200))
    }

    func testWrapperExactly565WideGivesTheTabViewItsBounds() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: 565, height: 300))
        try resizeInPlace(wrapper)
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: 565, height: 300))
    }

    func testWrapperJustOver565WideIsNotRoundedDown() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: 565.5, height: 300))
        try resizeInPlace(wrapper)
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: 565.5, height: 300))
    }

    func testZeroWidthWrapperWidensTheTabViewTo565() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: 0, height: 100))
        try resizeInPlace(wrapper)
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: Self.minimumWidth, height: 100))
    }

    /// A wrapper made with a negative width gives the tab view the minimum width,
    /// whether or not AppKit normalizes the frame to a positive width (it may store
    /// x 0, width -50 as x -50, width 50), since both -50 and 50 are below 565.
    func testNegativeWidthWrapperWidensTheTabViewTo565() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: -50, height: 100))
        try resizeInPlace(wrapper)
        XCTAssertEqual(tabView.frame.size.width, Self.minimumWidth)
        XCTAssertEqual(tabView.frame.size.height, 100)
        XCTAssertEqual(tabView.frame.origin, wrapper.bounds.origin)
    }

    // MARK: - Origin

    /// The tab view is placed in the wrapper's own coordinates (its bounds), not at
    /// the wrapper's position in its superview.
    func testTabViewTakesTheBoundsOriginNotTheFrameOrigin() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1200, height: 500),
            wrapperFrame: NSRect(x: 327, y: 0, width: 800, height: 400))
        wrapper.setBoundsOrigin(NSPoint(x: 10, y: 20))
        try resizeInPlace(wrapper)
        XCTAssertEqual(wrapper.frame.origin, NSPoint(x: 327, y: 0))
        XCTAssertEqual(tabView.frame, NSRect(x: 10, y: 20, width: 800, height: 400))
    }

    // MARK: - Autoresizing

    /// The wrapper applies its autoresizing mask before it reads its bounds, so the
    /// tab view gets the wrapper's new size, not the size it had before.
    func testWideningTheSuperviewGivesTheTabViewTheNewWidth() throws {
        let (superview, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 327, y: 0, width: 608, height: 454))
        wrapper.autoresizingMask = [.width, .height]
        superview.setFrameSize(NSSize(width: 1200, height: 550))
        XCTAssertEqual(wrapper.frame, NSRect(x: 327, y: 0, width: 808, height: 504))
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: 808, height: 504))
    }

    /// The same, with the override called directly after the superview changes
    /// size without telling its subviews.
    func testDirectCallAppliesTheAutoresizingMaskFirst() throws {
        let (superview, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 327, y: 0, width: 608, height: 454))
        wrapper.autoresizingMask = [.width, .height]
        superview.autoresizesSubviews = false
        superview.setFrameSize(NSSize(width: 1200, height: 550))
        XCTAssertEqual(wrapper.frame.width, 608, "The superview should not have resized the wrapper")
        wrapper.resize(withOldSuperviewSize: NSSize(width: 1000, height: 500))
        XCTAssertEqual(wrapper.frame, NSRect(x: 327, y: 0, width: 808, height: 504))
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: 808, height: 504))
    }

    /// A wrapper with no tab view connected still resizes itself.
    func testNilOutletStillAutoresizesTheWrapper() throws {
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 500))
        let wrapper = try makeWrapper(frame: NSRect(x: 327, y: 0, width: 608, height: 454))
        superview.addSubview(wrapper)
        XCTAssertNil(wrapper.value(forKey: "_tabView"))
        wrapper.autoresizingMask = [.width, .height]
        superview.setFrameSize(NSSize(width: 800, height: 450))
        XCTAssertEqual(wrapper.frame, NSRect(x: 327, y: 0, width: 408, height: 404))
    }

    /// Only the connected tab view is re-framed. Another subview keeps its frame.
    func testOtherSubviewKeepsItsFrame() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: 800, height: 400))
        let sibling = NSView(frame: NSRect(x: 5, y: 6, width: 70, height: 80))
        sibling.autoresizingMask = []
        wrapper.addSubview(sibling)
        try resizeInPlace(wrapper)
        XCTAssertEqual(tabView.frame, NSRect(x: 0, y: 0, width: 800, height: 400))
        XCTAssertEqual(sibling.frame, NSRect(x: 5, y: 6, width: 70, height: 80))
    }

    /// Setting the wrapper's frame directly, as the Profiles settings do in edit
    /// current session mode, does not re-frame the tab view.
    func testSettingTheWrapperFrameDoesNotReframeTheTabView() throws {
        let (_, wrapper, tabView) = try makeWrapperInSuperview(
            superviewSize: NSSize(width: 1000, height: 500),
            wrapperFrame: NSRect(x: 0, y: 0, width: 800, height: 400))
        tabView.autoresizingMask = []
        wrapper.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        XCTAssertEqual(tabView.frame, NSRect(x: 1, y: 2, width: 3, height: 4))
    }

    // MARK: - The settings nib

    /// The Settings window's nib makes a wrapper, connects its outlet to the
    /// Profiles tab view, and narrowing the wrapper's superview gives the tab
    /// view the minimum width.
    func testSettingsNibConnectsTheWrapperToTheProfilesTabView() throws {
        // The panel's body cannot throw, so the checks are wrapped in a Result.
        try SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            Result { try checkSettingsNibWrapper(panel) }
        }.get()
    }

    private func checkSettingsNibWrapper(_ panel: PreferencePanel) throws {
        let profiles = try XCTUnwrap(panel.value(forKey: "_profilesViewController") as? NSViewController)
        _ = profiles.view
        let wrapper = try XCTUnwrap(profiles.value(forKey: "_tabViewWrapperView") as? NSView)
        XCTAssertEqual(NSStringFromClass(type(of: wrapper)), "iTermProfilePreferencesTabViewWrapperView")
        let profilesTabView = try XCTUnwrap(profiles.value(forKey: "_tabView") as? NSTabView)
        let outlet = try XCTUnwrap(wrapper.value(forKey: "_tabView") as? NSView)
        XCTAssertTrue(outlet === profilesTabView)
        XCTAssertTrue(profilesTabView.superview === wrapper)

        // Turn off the superview's autoresizing so that changing its size moves
        // nothing. Then set the wrapper's frame and call the override directly.
        // In the loaded window, the Profiles view's subviews are placed by both
        // constraints and autoresizing, so it is not certain that AppKit would
        // call the override during a resize.
        let superview = try XCTUnwrap(wrapper.superview)
        let oldSize = superview.frame.size
        superview.autoresizesSubviews = false
        superview.setFrameSize(NSSize(width: 400, height: oldSize.height))
        wrapper.frame = NSRect(x: wrapper.frame.minX, y: wrapper.frame.minY,
                               width: 100, height: wrapper.frame.height)
        wrapper.autoresizingMask = []
        wrapper.resize(withOldSuperviewSize: oldSize)
        XCTAssertEqual(profilesTabView.frame.width, Self.minimumWidth)
        XCTAssertEqual(profilesTabView.frame.height, wrapper.bounds.height)
        XCTAssertEqual(profilesTabView.frame.origin, wrapper.bounds.origin)
    }
}
