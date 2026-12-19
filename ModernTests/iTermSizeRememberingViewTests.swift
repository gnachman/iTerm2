//
//  iTermSizeRememberingViewTests.swift
//  ModernTests
//
//  iTermSizeRememberingView is the root view of each pane of the classic
//  Settings window. It remembers the size it was made with, or the size it had
//  when its nib finished loading, so the window can be resized back to fit the
//  pane, and it tells a delegate when its effective appearance changes.
//  iTermPrefsProfilesGeneralView is a subclass that adds nothing; the nib
//  names it for the Profiles > General pane.
//

import XCTest
@testable import iTerm2SharedARC

/// Records every call of the delegate method.
private final class AppearanceRecorder: NSObject, iTermSizeRememberingViewDelegate {
    var calls: [(sender: iTermSizeRememberingView?, appearance: NSAppearance?)] = []

    func sizeRememberingView(_ sender: iTermSizeRememberingView?,
                             effectiveAppearanceDidChange effectiveAppearance: NSAppearance?) {
        calls.append((sender, effectiveAppearance))
    }
}

final class iTermSizeRememberingViewTests: XCTestCase {
    // MARK: - The original size

    func testInitWithFrameRecordsTheFrameSize() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 5, y: 7, width: 300, height: 200))
        XCTAssertEqual(view.originalSize, NSSize(width: 300, height: 200))
    }

    func testOriginalSizeDoesNotFollowLaterFrameChanges() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.setFrameSize(NSSize(width: 50, height: 60))
        XCTAssertEqual(view.originalSize, NSSize(width: 300, height: 200))
    }

    func testOriginalSizeCanBeSet() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.originalSize = NSSize(width: 410, height: 520)
        XCTAssertEqual(view.originalSize, NSSize(width: 410, height: 520))
        XCTAssertEqual(view.frame.size, NSSize(width: 300, height: 200), "setting it does not resize")
    }

    func testResetToOriginalSizeRestoresTheSizeAndKeepsTheOrigin() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 5, y: 7, width: 300, height: 200))
        view.setFrameSize(NSSize(width: 50, height: 60))
        view.resetToOriginalSize()
        XCTAssertEqual(view.frame, NSRect(x: 5, y: 7, width: 300, height: 200))
    }

    func testResetToOriginalSizeUsesASizeSetLater() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.originalSize = NSSize(width: 410, height: 520)
        view.resetToOriginalSize()
        XCTAssertEqual(view.frame.size, NSSize(width: 410, height: 520))
    }

    // MARK: - awakeFromNib

    func testAwakeFromNibRecordsTheFrameSizeWhenNoneIsRecorded() {
        let view = iTermSizeRememberingView(frame: .zero)
        view.setFrameSize(NSSize(width: 640, height: 480))
        XCTAssertEqual(view.originalSize, .zero, "precondition")
        view.awakeFromNib()
        XCTAssertEqual(view.originalSize, NSSize(width: 640, height: 480))
    }

    func testAwakeFromNibKeepsARecordedSize() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.setFrameSize(NSSize(width: 640, height: 480))
        view.awakeFromNib()
        XCTAssertEqual(view.originalSize, NSSize(width: 300, height: 200))
    }

    // Only a size of exactly zero by zero counts as not recorded.
    func testAwakeFromNibKeepsASizeWithOneZeroDimension() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 0, height: 200))
        view.setFrameSize(NSSize(width: 640, height: 480))
        view.awakeFromNib()
        XCTAssertEqual(view.originalSize, NSSize(width: 0, height: 200))
    }

    // MARK: - Compact control metrics

    func testInitWithFramePrefersCompactControlSizeMetrics() throws {
        guard #available(macOS 26, *) else {
            throw XCTSkip("The property exists from macOS 26.")
        }
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertTrue(view.prefersCompactControlSizeMetrics)
        XCTAssertFalse(NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)).prefersCompactControlSizeMetrics,
                       "a plain view does not prefer them, so the subclass is what sets it")
    }

    // MARK: - The delegate

    func testAppearanceChangeIsReportedToTheDelegate() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        let recorder = AppearanceRecorder()
        view.delegate = recorder
        view.appearance = NSAppearance(named: .darkAqua)
        recorder.calls.removeAll()
        view.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(recorder.calls.count, 1)
        XCTAssertTrue(recorder.calls.first?.sender === view)
        XCTAssertTrue(recorder.calls.first?.appearance === view.effectiveAppearance)
        XCTAssertEqual(recorder.calls.first?.appearance?.name, .darkAqua)
    }

    func testAppearanceChangeWithNoDelegateDoesNothing() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertNil(view.delegate)
        view.viewDidChangeEffectiveAppearance()
        XCTAssertNil(view.delegate)
        XCTAssertEqual(view.frame.size, NSSize(width: 10, height: 10))
    }

    func testTheDelegateIsWeak() {
        let view = iTermSizeRememberingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        weak var weakRecorder: AppearanceRecorder?
        autoreleasepool {
            let recorder = AppearanceRecorder()
            weakRecorder = recorder
            view.delegate = recorder
            XCTAssertTrue(view.delegate === recorder)
        }
        XCTAssertNil(weakRecorder, "the view does not keep its delegate alive")
        XCTAssertNil(view.delegate)
        view.viewDidChangeEffectiveAppearance()
    }

    // MARK: - The subclass

    func testProfilesGeneralViewIsASizeRememberingView() throws {
        let view = iTermPrefsProfilesGeneralView(frame: NSRect(x: 1, y: 2, width: 300, height: 200))
        XCTAssertEqual(NSStringFromClass(type(of: view)), "iTermPrefsProfilesGeneralView")
        XCTAssertTrue(iTermPrefsProfilesGeneralView.superclass() === iTermSizeRememberingView.self)
        XCTAssertEqual(view.originalSize, NSSize(width: 300, height: 200))
        view.setFrameSize(NSSize(width: 50, height: 60))
        view.resetToOriginalSize()
        XCTAssertEqual(view.frame, NSRect(x: 1, y: 2, width: 300, height: 200))
        let recorder = AppearanceRecorder()
        view.delegate = recorder
        view.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(recorder.calls.count, 1)
        XCTAssertTrue(recorder.calls.first?.sender === view)
    }

    // MARK: - The nibs

    func testClassNames() {
        XCTAssertEqual(NSStringFromClass(iTermSizeRememberingView.self), "iTermSizeRememberingView")
        XCTAssertEqual(NSStringFromClass(iTermPrefsProfilesGeneralView.self), "iTermPrefsProfilesGeneralView")
        XCTAssertTrue(NSClassFromString("iTermSizeRememberingView") === iTermSizeRememberingView.self)
        XCTAssertTrue(NSClassFromString("iTermPrefsProfilesGeneralView") === iTermPrefsProfilesGeneralView.self)
    }

    /// Checks that `view` was made by a nib as an object of the class named
    /// `className`, and that it has an original size. These nibs make a custom
    /// view with -initWithFrame:, not -initWithCoder:, so the view records its
    /// size and prefers compact control metrics as one made in code does.
    private func checkNibView(_ view: NSView?, className: String, _ label: String) {
        guard let view else {
            XCTFail("no view for \(label)")
            return
        }
        XCTAssertEqual(NSStringFromClass(type(of: view)), className, label)
        guard let sizeView = view as? iTermSizeRememberingView else {
            XCTFail("\(label) is not an iTermSizeRememberingView")
            return
        }
        XCTAssertNotEqual(sizeView.originalSize, .zero, label)
        if #available(macOS 26, *) {
            XCTAssertTrue(sizeView.prefersCompactControlSizeMetrics, label)
        }
    }

    /// The view outlet of the view controller in the ivar `key` of `owner`.
    private func paneView(_ owner: NSObject, _ key: String) -> NSView? {
        (owner.value(forKey: key) as? NSViewController)?.view
    }

    /// PreferencePanel.xib makes the root view of each pane of the classic
    /// Settings window as an iTermSizeRememberingView, the Profiles > General
    /// pane's as an iTermPrefsProfilesGeneralView, and the view shown in place
    /// of the profile list when editing a session's profile as an
    /// iTermSizeRememberingView. The Colors and Terminal panes make themselves
    /// their view's delegate.
    func testPreferencePanelNibMakesEachPaneView() throws {
        try SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            Result { try checkPreferencePanelNib(panel) }
        }.get()
    }

    private func checkPreferencePanelNib(_ panel: PreferencePanel) throws {
        let size = "iTermSizeRememberingView"
        for key in ["_generalPreferencesViewController",
                    "_appearancePreferencesViewController",
                    "_keysViewController",
                    "_pointerViewController",
                    "_shortcutsViewController",
                    "arrangements_"] {
            checkNibView(paneView(panel, key), className: size, key)
        }
        let profiles = try XCTUnwrap(panel.value(forKey: "_profilesViewController") as? NSViewController)
        _ = profiles.view
        for key in ["_colorsViewController",
                    "_textViewController",
                    "_webViewController",
                    "_windowViewController",
                    "_terminalViewController",
                    "_sessionViewController",
                    "_keysViewController",
                    "_advancedViewController"] {
            checkNibView(paneView(profiles, key), className: size, "profiles." + key)
        }
        let general = try XCTUnwrap(profiles.value(forKey: "_generalViewController") as? NSViewController)
        checkNibView(general.view, className: "iTermPrefsProfilesGeneralView", "profiles._generalViewController")
        checkNibView(general.value(forKey: "_editCurrentSessionView") as? NSView,
                     className: size,
                     "_editCurrentSessionView")

        for key in ["_colorsViewController", "_terminalViewController"] {
            let controller = try XCTUnwrap(profiles.value(forKey: key) as? NSViewController)
            let view = try XCTUnwrap(controller.view as? iTermSizeRememberingView)
            XCTAssertTrue(view.delegate === controller, key)
        }
    }

    /// iTermAdvancedSettingsViewController.xib makes the Advanced pane's root
    /// view as an iTermSizeRememberingView.
    func testAdvancedSettingsNibMakesTheView() {
        let controller = iTermAdvancedSettingsViewController()
        checkNibView(controller.view, className: "iTermSizeRememberingView", "Advanced")
        let view = controller.view as? iTermSizeRememberingView
        XCTAssertEqual(view?.originalSize, view?.frame.size, "the size the nib gave the view")
    }
}
