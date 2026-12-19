//
//  iTermShellIntegrationSecondPageViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermShellIntegrationSecondPageViewController,
//  the shell integration installer's second page, where the user picks
//  “Download and Run Installer” or “Internet-Free Install”.
//  iTermShellIntegrationWindowController.xib instantiates it by its
//  Objective-C name, connects its view and its shellInstallerDelegate outlet
//  (to the window controller), and points the two choice buttons at its
//  downloadAndRun: and sendShellCommands: actions. When the nib wakes it, the
//  page widens its buttons to fit translated titles.
//
//  The actions and the fitting method are sent by selector, as the buttons
//  and the layout tests send them, so the same tests run against an
//  implementation in either language. Nothing is put on screen.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// Records each message the page sends to its installer delegate.
private final class InstallerDelegateRecorder: NSObject, iTermShellIntegrationInstallerDelegate {
    var calls: [String] = []

    func shellIntegrationInstallerContinue() {
        calls.append("continue")
    }

    func shellIntegrationInstallerSetInstallUtilities(_ installUtilities: Bool) {
        calls.append("setInstallUtilities:\(installUtilities)")
    }

    func shellIntegrationInstallerBack() {
        calls.append("back")
    }

    func shellIntegrationInstallerCancel() {
        calls.append("cancel")
    }

    func shellIntegrationInstallerConfirmDownloadAndRun() {
        calls.append("confirmDownloadAndRun")
    }

    func shellIntegrationInstallerReallyDownloadAndRun() {
        calls.append("reallyDownloadAndRun")
    }

    func shellIntegrationInstallerSendShellCommands(_ stage: Int32) {
        calls.append("sendShellCommands:\(stage)")
    }

    func shellIntegrationInstallerSkipStage() {
        calls.append("skipStage")
    }

    func shellIntegrationInstallerNextCommandForSendShellCommands() -> String {
        calls.append("nextCommand")
        return ""
    }

    func shellIntegrationInstallerCancelExpectations() {
        calls.append("cancelExpectations")
    }

    func shellIntegrationInstallerContentSizeDidChange() {
        calls.append("contentSizeDidChange")
    }
}

final class iTermShellIntegrationSecondPageViewControllerTests: XCTestCase {
    private let pageClassName = "iTermShellIntegrationSecondPageViewController"
    private let downloadAndRun = NSSelectorFromString("downloadAndRun:")
    private let sendShellCommands = NSSelectorFromString("sendShellCommands:")
    private let fitChoiceButtonsToTitles = NSSelectorFromString("fitChoiceButtonsToTitles")

    // MARK: - Helpers

    private func newPage() -> iTermShellIntegrationSecondPageViewController {
        return iTermShellIntegrationSecondPageViewController(nibName: nil, bundle: nil)
    }

    // A push button with the given title and action, a fixed frame and the
    // given autoresizing mask.
    private func button(_ title: String,
                        action: String?,
                        frame: NSRect,
                        mask: NSView.AutoresizingMask = []) -> NSButton {
        let button = NSButton(title: title, target: nil, action: action.map { NSSelectorFromString($0) })
        button.autoresizingMask = mask
        button.frame = frame
        return button
    }

    private func label(_ text: String, frame: NSRect, mask: NSView.AutoresizingMask = []) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.autoresizingMask = mask
        field.frame = frame
        return field
    }

    private func neededWidth(_ button: NSButton) -> CGFloat {
        return ceil(button.cell?.cellSize.width ?? 0)
    }

    // A page whose view is the given view, not loaded from the nib.
    private func makePage(with view: NSView) -> iTermShellIntegrationSecondPageViewController {
        let page = newPage()
        page.view = view
        return page
    }

    private struct LoadedNib {
        var owner: iTermShellIntegrationWindowController
        var page: iTermShellIntegrationSecondPageViewController
        var topLevelObjects: [Any]
    }

    // Loads the installer's xib with the real window controller as its owner,
    // as the app does, and returns the second page it made.
    private func loadNib() throws -> LoadedNib {
        let nib = try XCTUnwrap(NSNib(nibNamed: "iTermShellIntegrationWindowController",
                                      bundle: Bundle(for: iTermShellIntegrationWindowController.self)))
        let owner = iTermShellIntegrationWindowController(window: nil)
        var topLevelObjects: NSArray?
        // SWIFT-MIGRATION-UNSAFE(system): NSNib's instantiate(withOwner:topLevelObjects:) returns the top-level objects only through this out-parameter, and they are kept here so that the nib's objects outlive the call.
        XCTAssertTrue(nib.instantiate(withOwner: owner, topLevelObjects: &topLevelObjects))
        let objects = (topLevelObjects as? [Any]) ?? []
        let pages = objects.filter { NSStringFromClass(type(of: $0 as AnyObject)) == pageClassName }
        XCTAssertEqual(pages.count, 1)
        let page = try XCTUnwrap(pages.first as? iTermShellIntegrationSecondPageViewController)
        return LoadedNib(owner: owner, page: page, topLevelObjects: objects)
    }

    private func choiceButton(withAction action: Selector, in view: NSView) -> NSButton? {
        return view.subviews.compactMap { $0 as? NSButton }.first { $0.action == action }
    }

    // MARK: - Nib loading

    // The xib makes one object of the class, connects its view (the page with
    // the two choice buttons) and its delegate (the window controller, which
    // also holds the page in its secondPageViewController outlet), and both
    // choice buttons target the page, which responds to their actions.
    func testNibLoadsThePageWithEveryOutletAndAction() throws {
        let loaded = try loadNib()
        defer { loaded.owner.window?.orderOut(nil) }
        let page = loaded.page
        let pageClass: AnyClass = try XCTUnwrap(object_getClass(page))
        XCTAssertEqual(NSStringFromClass(pageClass), pageClassName)

        XCTAssertTrue(page.isViewLoaded)
        XCTAssertTrue(page.shellInstallerDelegate === loaded.owner)
        XCTAssertTrue(loaded.owner.value(forKey: "secondPageViewController") as AnyObject === page)

        for action in [downloadAndRun, sendShellCommands] {
            let button = try XCTUnwrap(choiceButton(withAction: action, in: page.view), "\(action)")
            XCTAssertTrue(button.target === page, "\(action)")
            XCTAssertTrue(page.responds(to: action), "\(action)")
        }
    }

    // MARK: - The delegate

    // The delegate is held weakly: it is nil once its last owner lets it go.
    func testDelegateIsHeldWeakly() {
        let page = newPage()
        autoreleasepool {
            let recorder = InstallerDelegateRecorder()
            page.shellInstallerDelegate = recorder
            XCTAssertTrue(page.shellInstallerDelegate === recorder)
        }
        XCTAssertNil(page.shellInstallerDelegate)
    }

    // MARK: - Actions

    // “Download and Run Installer” asks the delegate to confirm downloading
    // and running the installer, and does nothing else.
    func testDownloadAndRunAsksTheDelegateToConfirm() {
        let page = newPage()
        let recorder = InstallerDelegateRecorder()
        page.shellInstallerDelegate = recorder
        _ = page.perform(downloadAndRun, with: NSButton(title: "sender", target: nil, action: nil))
        XCTAssertEqual(recorder.calls, ["confirmDownloadAndRun"])
        XCTAssertFalse(page.isViewLoaded)
    }

    // “Internet-Free Install” asks the delegate to send the shell commands,
    // with -1 for the stage.
    func testSendShellCommandsAsksTheDelegateForStageMinusOne() {
        let page = newPage()
        let recorder = InstallerDelegateRecorder()
        page.shellInstallerDelegate = recorder
        _ = page.perform(sendShellCommands, with: nil)
        XCTAssertEqual(recorder.calls, ["sendShellCommands:-1"])
        XCTAssertFalse(page.isViewLoaded)
    }

    // With no delegate, both actions do nothing at all.
    func testActionsWithNoDelegateDoNothing() {
        let page = newPage()
        _ = page.perform(downloadAndRun, with: nil)
        _ = page.perform(sendShellCommands, with: nil)
        XCTAssertNil(page.title)
        XCTAssertFalse(page.isViewLoaded)
    }

    // MARK: - setBusy:

    // -setBusy: does nothing: it neither loads the view nor changes the page.
    func testSetBusyDoesNothing() {
        let page = newPage()
        page.setBusy(true)
        page.setBusy(false)
        XCTAssertFalse(page.isViewLoaded)
        XCTAssertNil(page.title)
    }

    // MARK: - awakeFromNib

    // Waking from the nib fits the choice buttons: a title made longer than
    // its button widens both choice buttons to fit it.
    func testAwakeFromNibFitsTheChoiceButtons() throws {
        let loaded = try loadNib()
        defer { loaded.owner.window?.orderOut(nil) }
        let page = loaded.page
        let download = try XCTUnwrap(choiceButton(withAction: downloadAndRun, in: page.view))
        let send = try XCTUnwrap(choiceButton(withAction: sendShellCommands, in: page.view))
        download.title = "Download and Run the Shell Integration Installer Right Now"
        let needed = neededWidth(download)
        XCTAssertGreaterThan(needed, download.frame.size.width)

        page.awakeFromNib()

        XCTAssertEqual(download.frame.size.width, needed)
        XCTAssertEqual(send.frame.size.width, needed)
    }

    // MARK: - fitChoiceButtonsToTitles

    // When a choice button's title is wider than the widest choice button,
    // both choice buttons take the needed width, the page widens by the
    // difference, and only text fields that start at or right of the
    // buttons' right edge move right by the same amount. Other views and
    // other buttons stay where they are.
    func testFitWidensChoiceButtonsAndPageAndMovesDescriptions() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 250))
        let download = button("Download and Run the Shell Integration Installer",
                              action: "downloadAndRun:",
                              frame: NSRect(x: 14, y: 102, width: 100, height: 32))
        let send = button("Short",
                          action: "sendShellCommands:",
                          frame: NSRect(x: 14, y: 72, width: 120, height: 32))
        // The buttons' right edge is 14 + 120 = 134.
        let fieldAtEdge = label("at the edge", frame: NSRect(x: 134, y: 112, width: 100, height: 16))
        let fieldInside = label("inside", frame: NSRect(x: 133, y: 82, width: 100, height: 16))
        let plainView = NSView(frame: NSRect(x: 300, y: 150, width: 50, height: 20))
        let otherButton = button("Another Button With an Even Longer Title Than Every Choice Button",
                                 action: "back:",
                                 frame: NSRect(x: 300, y: 10, width: 40, height: 32))
        for subview in [download, send, fieldAtEdge, fieldInside, plainView, otherButton] {
            view.addSubview(subview)
        }
        let needed = neededWidth(download)
        XCTAssertGreaterThan(needed, 120)
        XCTAssertLessThan(neededWidth(send), needed)
        let delta = needed - 120
        let page = makePage(with: view)

        _ = page.perform(fitChoiceButtonsToTitles)

        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 600 + delta, height: 250))
        XCTAssertEqual(download.frame, NSRect(x: 14, y: 102, width: needed, height: 32))
        XCTAssertEqual(send.frame, NSRect(x: 14, y: 72, width: needed, height: 32))
        XCTAssertEqual(fieldAtEdge.frame, NSRect(x: 134 + delta, y: 112, width: 100, height: 16))
        XCTAssertEqual(fieldInside.frame, NSRect(x: 133, y: 82, width: 100, height: 16))
        XCTAssertEqual(plainView.frame, NSRect(x: 300, y: 150, width: 50, height: 20))
        XCTAssertEqual(otherButton.frame, NSRect(x: 300, y: 10, width: 40, height: 32))
    }

    // When the choice buttons are already wide enough, nothing changes:
    // wider buttons are not narrowed and the page keeps its width.
    func testFitLeavesEverythingWhenTheTitlesFit() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 250))
        let download = button("Download",
                              action: "downloadAndRun:",
                              frame: NSRect(x: 14, y: 102, width: 300, height: 32))
        let send = button("Send",
                          action: "sendShellCommands:",
                          frame: NSRect(x: 14, y: 72, width: 250, height: 32))
        let field = label("description", frame: NSRect(x: 320, y: 112, width: 100, height: 16))
        for subview in [download, send, field] {
            view.addSubview(subview)
        }
        let page = makePage(with: view)

        _ = page.perform(fitChoiceButtonsToTitles)

        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 600, height: 250))
        XCTAssertEqual(download.frame, NSRect(x: 14, y: 102, width: 300, height: 32))
        XCTAssertEqual(send.frame, NSRect(x: 14, y: 72, width: 250, height: 32))
        XCTAssertEqual(field.frame, NSRect(x: 320, y: 112, width: 100, height: 16))
    }

    // A right-aligned button (one whose left margin is flexible) whose title
    // does not fit is widened to its title, keeping its right edge. A
    // right-aligned button that is wide enough, a button that is not
    // right-aligned, and a right-aligned text field are left alone.
    func testFitWidensRightAlignedButtonsKeepingTheirRightEdge() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 250))
        let longTitle = "A Much Longer Title Than the Button Has Room For"
        let rightNarrow = button(longTitle,
                                 action: "cancel:",
                                 frame: NSRect(x: 500, y: 13, width: 40, height: 32),
                                 mask: [.minXMargin])
        let rightWide = button("OK",
                               action: "ok:",
                               frame: NSRect(x: 300, y: 13, width: 190, height: 32),
                               mask: [.minXMargin])
        let leftNarrow = button(longTitle,
                                action: "back:",
                                frame: NSRect(x: 14, y: 13, width: 40, height: 32),
                                mask: [.maxXMargin])
        let rightField = label(longTitle,
                               frame: NSRect(x: 300, y: 60, width: 20, height: 16),
                               mask: [.minXMargin])
        for subview in [rightNarrow, rightWide, leftNarrow, rightField] {
            view.addSubview(subview)
        }
        let needed = neededWidth(rightNarrow)
        XCTAssertGreaterThan(needed, 40)
        XCTAssertLessThan(neededWidth(rightWide), 190)
        let page = makePage(with: view)

        _ = page.perform(fitChoiceButtonsToTitles)

        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 600, height: 250))
        XCTAssertEqual(rightNarrow.frame, NSRect(x: 540 - needed, y: 13, width: needed, height: 32))
        XCTAssertEqual(rightWide.frame, NSRect(x: 300, y: 13, width: 190, height: 32))
        XCTAssertEqual(leftNarrow.frame, NSRect(x: 14, y: 13, width: 40, height: 32))
        XCTAssertEqual(rightField.frame, NSRect(x: 300, y: 60, width: 20, height: 16))
    }
}
