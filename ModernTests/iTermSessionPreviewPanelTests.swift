//
//  iTermSessionPreviewPanelTests.swift
//  ModernTests
//
//  The floating preview beside Open Quickly, AI Chat's session picker and the
//  Control-Tab Switcher. The panel shows a picture of a session or a tab with
//  a title and a detail line above it, sits beside its parent's frame on the
//  side that fits on the screen, and takes its height from the picture.
//  The sessions and tabs here hand the panel pictures chosen by the test, so
//  the tests decide when each picture arrives.
//

import XCTest
@testable import iTerm2SharedARC

// A session whose picture is chosen by the test and arrives either before the
// request returns, as a terminal session's does, or when the test delivers it,
// as a browser session's does.
private final class PreviewTestSession: PTYSession {
    var requestCount = 0
    var imageToAnswer: NSImage?
    var answersImmediately = true
    var pendingCompletions = [(NSImage?) -> Void]()

    override func requestPreviewSnapshot(_ completion: @escaping (NSImage?) -> Void) {
        requestCount += 1
        if answersImmediately {
            completion(imageToAnswer)
        } else {
            pendingCompletions.append(completion)
        }
    }

    func deliver(_ image: NSImage?) {
        let completions = pendingCompletions
        pendingCompletions.removeAll()
        for completion in completions {
            completion(image)
        }
    }
}

// A tab whose picture is chosen by the test and arrives before the request
// returns.
private final class PreviewTestTab: PTYTab {
    var requestCount = 0
    var imageToAnswer: NSImage?

    override func requestContentSnapshot(_ completion: ((NSImage?) -> Void)?) {
        requestCount += 1
        completion?(imageToAnswer)
    }
}

final class iTermSessionPreviewPanelTests: XCTestCase {
    // The panel is 400 points wide, with a 12 point inset, so the picture is
    // 376 points wide. Above the picture are an 18 point title, a 2 point gap,
    // a 14 point detail line and an 8 point gap: 42 points. A picture of
    // 376 by 200 therefore makes the panel 12 + 42 + 200 + 12 = 266 points tall.
    private static let mediumImageSize = NSSize(width: 376, height: 200)
    private static let mediumImageHeight: CGFloat = 266

    private var parentWindow: NSWindow?
    private var panels = [iTermSessionPreviewPanel]()
    private var tabViewItems = [NSTabViewItem]()

    override func tearDown() {
        for panel in panels {
            panel.teardown()
        }
        panels.removeAll()
        parentWindow?.close()
        parentWindow = nil
        tabViewItems.removeAll()
        super.tearDown()
    }

    // MARK: - Helpers

    private func makePanel() -> iTermSessionPreviewPanel {
        let panel = iTermSessionPreviewPanel()
        panels.append(panel)
        return panel
    }

    // A borderless window that is never ordered in, to be the panel's parent.
    private func makeParentWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 300),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        parentWindow = window
        return window
    }

    // The visible frame of the screen the panel positions itself on: its
    // parent's screen, or the main screen when the parent is on none.
    private func visibleFrame(for parent: NSWindow) throws -> NSRect {
        let screen = try XCTUnwrap(parent.screen ?? NSScreen.main, "The test needs a screen")
        return screen.visibleFrame
    }

    private func makeSession(image: NSImage? = NSImage(size: mediumImageSize),
                             immediately: Bool = true) throws -> PreviewTestSession {
        let session = try XCTUnwrap(PreviewTestSession(synthetic: false))
        session.imageToAnswer = image
        session.answersImmediately = immediately
        return session
    }

    private func makeTab(image: NSImage? = NSImage(size: mediumImageSize)) throws -> PreviewTestTab {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        // A tab puts its session's view in its root view, so the session needs one.
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let tab = try XCTUnwrap(PreviewTestTab(session: session, parentWindow: nil))
        let item = NSTabViewItem(identifier: tab)
        tabViewItems.append(item)
        tab.tabViewItem = item
        tab.imageToAnswer = image
        return tab
    }

    // The panel is the parent's only child window while it is attached.
    private func previewWindow(of parent: NSWindow) throws -> NSPanel {
        let children = parent.childWindows ?? []
        XCTAssertEqual(children.count, 1)
        return try XCTUnwrap(children.first as? NSPanel)
    }

    // The content view's subviews, in the order the panel adds them: the
    // blurred background, the title, the detail line and the picture.
    private struct UnexpectedContent: Error {}

    private struct Parts {
        var contentView: NSView
        var background: NSVisualEffectView
        var title: NSTextField
        var detail: NSTextField
        var image: NSImageView
    }

    private func parts(of preview: NSPanel) throws -> Parts {
        let contentView = try XCTUnwrap(preview.contentView)
        let subviews = contentView.subviews
        XCTAssertEqual(subviews.count, 4)
        guard subviews.count == 4 else {
            throw UnexpectedContent()
        }
        return Parts(contentView: contentView,
                     background: try XCTUnwrap(subviews[0] as? NSVisualEffectView),
                     title: try XCTUnwrap(subviews[1] as? NSTextField),
                     detail: try XCTUnwrap(subviews[2] as? NSTextField),
                     image: try XCTUnwrap(subviews[3] as? NSImageView))
    }

    // A parent frame near the top left of the visible frame, with room for the
    // panel on its right.
    private func parentFrameWithRoomOnTheRight(in visible: NSRect) -> NSRect {
        return NSRect(x: visible.minX + 20, y: visible.maxY - 320, width: 300, height: 300)
    }

    // MARK: - Class members

    func testHorizontalSpaceBesideParentIsTheGapPlusTheWidth() {
        XCTAssertEqual(iTermSessionPreviewPanel.horizontalSpaceBesideParent, 408)
    }

    func testHeightFollowsThePicturesAspectRatio() throws {
        let screen = try XCTUnwrap(NSScreen.main, "The test needs a screen")
        XCTAssertEqual(iTermSessionPreviewPanel.height(forImageSize: Self.mediumImageSize, screen: screen),
                       Self.mediumImageHeight)
    }

    func testHeightOfAWidePictureIsAtLeast200() throws {
        // A picture of 400 by 100 is 94 points tall at 376 points wide, which
        // makes 160, below the least height.
        let screen = try XCTUnwrap(NSScreen.main, "The test needs a screen")
        XCTAssertEqual(iTermSessionPreviewPanel.height(forImageSize: NSSize(width: 400, height: 100), screen: screen),
                       200)
    }

    func testHeightWithNoPictureUsesA240PointPicture() throws {
        // 12 + 42 + 240 + 12 = 306, unless the screen is too short for that.
        let screen = try XCTUnwrap(NSScreen.main, "The test needs a screen")
        let cap = max(screen.visibleFrame.height - 24, 300)
        XCTAssertEqual(iTermSessionPreviewPanel.height(forImageSize: .zero, screen: screen),
                       min(306, cap))
    }

    func testHeightOfATallPictureIsCappedBelowTheScreensHeight() throws {
        let screen = try XCTUnwrap(NSScreen.main, "The test needs a screen")
        let cap = max(screen.visibleFrame.height - 24, 300)
        XCTAssertEqual(iTermSessionPreviewPanel.height(forImageSize: NSSize(width: 100, height: 1000), screen: screen),
                       cap)
    }

    func testHeightWithNoScreenUsesTheMainScreen() throws {
        let screen = try XCTUnwrap(NSScreen.main, "The test needs a screen")
        let tall = NSSize(width: 100, height: 1000)
        XCTAssertEqual(iTermSessionPreviewPanel.height(forImageSize: tall, screen: nil),
                       iTermSessionPreviewPanel.height(forImageSize: tall, screen: screen))
        XCTAssertEqual(iTermSessionPreviewPanel.height(forImageSize: tall, screen: nil),
                       max(screen.visibleFrame.height - 24, 300))
    }

    // MARK: - Showing

    func testANewPanelIsNotVisible() {
        XCTAssertFalse(makePanel().visible)
    }

    func testShowAttachesThePanelBesideTheParentWithTheTitleDetailAndPicture() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let visible = try visibleFrame(for: parent)
        let parentFrame = parentFrameWithRoomOnTheRight(in: visible)
        let picture = NSImage(size: Self.mediumImageSize)
        let session = try makeSession(image: picture)

        panel.show(for: session, title: "The title", detail: "The detail", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertTrue(panel.visible)
        let preview = try previewWindow(of: parent)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(preview.frame, NSRect(x: parentFrame.maxX + 8,
                                             y: parentFrame.maxY - Self.mediumImageHeight,
                                             width: 400,
                                             height: Self.mediumImageHeight))
        let parts = try parts(of: preview)
        XCTAssertEqual(parts.title.stringValue, "The title")
        XCTAssertEqual(parts.detail.stringValue, "The detail")
        XCTAssertTrue(parts.image.image === picture)
        XCTAssertEqual(session.requestCount, 1)
    }

    func testTheContentIsLaidOutFromTheTop() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        panel.show(for: try makeSession(), title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        let parts = try parts(of: try previewWindow(of: parent))
        XCTAssertTrue(parts.contentView.isFlipped)
        XCTAssertEqual(NSStringFromClass(type(of: parts.contentView)), "iTermSessionPreviewContentView")
        XCTAssertEqual(parts.contentView.bounds.size, NSSize(width: 400, height: Self.mediumImageHeight))
        XCTAssertEqual(parts.background.frame, parts.contentView.bounds)
        XCTAssertEqual(parts.title.frame, NSRect(x: 12, y: 12, width: 376, height: 18))
        XCTAssertEqual(parts.detail.frame, NSRect(x: 12, y: 32, width: 376, height: 14))
        XCTAssertEqual(parts.image.frame, NSRect(x: 12, y: 54, width: 376, height: Self.mediumImageHeight - 66))
    }

    func testThePanelAndItsViewsAreConfiguredForAFloatingPreview() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        panel.show(for: try makeSession(), title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        let preview = try previewWindow(of: parent)
        XCTAssertEqual(preview.styleMask, [.borderless, .nonactivatingPanel])
        XCTAssertFalse(preview.isOpaque)
        XCTAssertEqual(preview.backgroundColor, NSColor.clear)
        XCTAssertTrue(preview.hasShadow)
        XCTAssertFalse(preview.isReleasedWhenClosed)
        XCTAssertFalse(preview.isMovableByWindowBackground)
        XCTAssertTrue(preview.becomesKeyOnlyIfNeeded)

        let parts = try parts(of: preview)
        XCTAssertTrue(parts.contentView.wantsLayer)
        XCTAssertEqual(parts.contentView.layer?.cornerRadius, 10)
        XCTAssertEqual(parts.contentView.layer?.masksToBounds, true)

        XCTAssertEqual(parts.background.blendingMode, .behindWindow)
        XCTAssertEqual(parts.background.material, .menu)
        XCTAssertEqual(parts.background.state, .active)
        XCTAssertEqual(parts.background.autoresizingMask, [.width, .height])

        XCTAssertEqual(parts.title.font, NSFont.boldSystemFont(ofSize: 13))
        XCTAssertEqual(parts.title.textColor, NSColor.labelColor)
        XCTAssertEqual(parts.title.lineBreakMode, .byTruncatingTail)
        XCTAssertFalse(parts.title.drawsBackground)
        XCTAssertEqual(parts.title.backgroundColor, NSColor.clear)
        XCTAssertTrue(parts.title.translatesAutoresizingMaskIntoConstraints)

        XCTAssertEqual(parts.detail.font, NSFont.systemFont(ofSize: 11))
        XCTAssertEqual(parts.detail.textColor, NSColor.secondaryLabelColor)
        XCTAssertEqual(parts.detail.lineBreakMode, .byTruncatingTail)
        XCTAssertFalse(parts.detail.drawsBackground)
        XCTAssertEqual(parts.detail.backgroundColor, NSColor.clear)
        XCTAssertTrue(parts.detail.translatesAutoresizingMaskIntoConstraints)

        XCTAssertEqual(parts.image.imageScaling, .scaleProportionallyUpOrDown)
        XCTAssertEqual(parts.image.imageAlignment, .alignTop)
        XCTAssertTrue(parts.image.wantsLayer)
        XCTAssertEqual(parts.image.layer?.cornerRadius, 4)
        XCTAssertEqual(parts.image.layer?.masksToBounds, true)
        XCTAssertEqual(parts.image.layer?.borderWidth, 0.5)
        XCTAssertNotNil(parts.image.layer?.borderColor)
    }

    func testThePanelFlipsToTheLeftWhenTheRightSideIsOffScreen() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let visible = try visibleFrame(for: parent)
        let parentFrame = NSRect(x: visible.maxX - 320, y: visible.maxY - 320, width: 300, height: 300)
        panel.show(for: try makeSession(), title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(try previewWindow(of: parent).frame.origin.x, parentFrame.minX - 408)
    }

    func testThePanelHugsTheRightEdgeWhenNeitherSideFits() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let visible = try visibleFrame(for: parent)
        let parentFrame = NSRect(x: visible.minX + 100, y: visible.maxY - 320, width: visible.width - 200, height: 300)
        panel.show(for: try makeSession(), title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(try previewWindow(of: parent).frame.origin.x, visible.maxX - 400)
    }

    func testThePanelStaysAboveTheBottomOfTheVisibleFrame() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let visible = try visibleFrame(for: parent)
        let parentFrame = NSRect(x: visible.minX + 20, y: visible.minY + 10, width: 300, height: 100)
        panel.show(for: try makeSession(), title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(try previewWindow(of: parent).frame.origin.y, visible.minY)
    }

    func testThePanelStaysBelowTheTopOfTheVisibleFrame() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let visible = try visibleFrame(for: parent)
        let parentFrame = NSRect(x: visible.minX + 20, y: visible.maxY - 100, width: 300, height: 300)
        panel.show(for: try makeSession(), title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(try previewWindow(of: parent).frame.origin.y, visible.maxY - Self.mediumImageHeight)
    }

    func testRepositionMovesThePanelWithoutAskingForAnotherPicture() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let visible = try visibleFrame(for: parent)
        let session = try makeSession()
        panel.show(for: session, title: "T", detail: "D",
                   parentFrame: parentFrameWithRoomOnTheRight(in: visible), parentWindow: parent)

        let moved = NSRect(x: visible.minX + 40, y: visible.maxY - 340, width: 300, height: 300)
        panel.reposition(forParentFrame: moved)

        let preview = try previewWindow(of: parent)
        XCTAssertEqual(preview.frame, NSRect(x: moved.maxX + 8,
                                             y: moved.maxY - Self.mediumImageHeight,
                                             width: 400,
                                             height: Self.mediumImageHeight))
        XCTAssertEqual(session.requestCount, 1)
        XCTAssertEqual(try parts(of: preview).title.stringValue, "T")
    }

    func testRepositionBeforeAnyShowDoesNothing() {
        let panel = makePanel()
        panel.reposition(forParentFrame: NSRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertFalse(panel.visible)
    }

    // MARK: - The picture

    func testShowingTheSameSessionAgainDoesNotAskForAnotherPicture() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let session = try makeSession()

        panel.show(for: session, title: "One", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: session, title: "Two", detail: "E", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(session.requestCount, 1)
        let parts = try parts(of: try previewWindow(of: parent))
        XCTAssertEqual(parts.title.stringValue, "Two")
        XCTAssertEqual(parts.detail.stringValue, "E")
    }

    func testShowingAnotherSessionAsksForItsPicture() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let first = try makeSession()
        let secondPicture = NSImage(size: NSSize(width: 376, height: 300))
        let second = try makeSession(image: secondPicture)

        panel.show(for: first, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: second, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(first.requestCount, 1)
        XCTAssertEqual(second.requestCount, 1)
        let preview = try previewWindow(of: parent)
        XCTAssertTrue(try parts(of: preview).image.image === secondPicture)
        XCTAssertEqual(preview.frame.height, 366)
    }

    func testGoingBackToAnEarlierSessionAsksForItsPictureAgain() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let first = try makeSession()
        let second = try makeSession()

        panel.show(for: first, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: second, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: first, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(first.requestCount, 2)
        XCTAssertEqual(second.requestCount, 1)
    }

    // The first session's picture arrived and was remembered; the second's is
    // still pending when the first is shown again, so the first is asked for
    // again rather than taken as still on display.
    func testGoingBackWhileTheNextPictureIsPendingAsksAgain() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let first = try makeSession()
        let second = try makeSession(immediately: false)

        panel.show(for: first, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: second, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: first, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(first.requestCount, 2)
        XCTAssertNotNil(try parts(of: try previewWindow(of: parent)).image.image)
    }

    func testThePreviousPictureIsClearedWhileTheNextIsPending() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let first = try makeSession()
        let second = try makeSession(immediately: false)

        panel.show(for: first, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: second, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertNil(try parts(of: try previewWindow(of: parent)).image.image)
    }

    func testShowingTheSessionWhosePictureIsPendingDoesNotAskAgain() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let session = try makeSession(immediately: false)

        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(session.requestCount, 1)
    }

    func testAPictureThatArrivesLateIsShownAndSetsTheHeight() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let session = try makeSession(immediately: false)

        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        let preview = try previewWindow(of: parent)
        // With no picture yet the panel is as tall as for a 240 point picture.
        XCTAssertEqual(preview.frame.height, 306)

        let picture = NSImage(size: Self.mediumImageSize)
        session.deliver(picture)

        XCTAssertTrue(try parts(of: preview).image.image === picture)
        XCTAssertEqual(preview.frame, NSRect(x: parentFrame.maxX + 8,
                                             y: parentFrame.maxY - Self.mediumImageHeight,
                                             width: 400,
                                             height: Self.mediumImageHeight))
        XCTAssertEqual(try parts(of: preview).image.frame.height, Self.mediumImageHeight - 66)
    }

    func testAPictureThatArrivesWhileHiddenDoesNotMoveThePanel() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let session = try makeSession(immediately: false)

        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        let preview = try previewWindow(of: parent)
        let frameBefore = preview.frame
        panel.hide()
        let picture = NSImage(size: Self.mediumImageSize)
        session.deliver(picture)

        XCTAssertTrue(try parts(of: preview).image.image === picture)
        XCTAssertEqual(preview.frame, frameBefore)
    }

    func testAPictureForAnEarlierSessionThatArrivesLateIsIgnored() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let first = try makeSession(immediately: false)
        let second = try makeSession(immediately: false)

        panel.show(for: first, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: second, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        first.deliver(NSImage(size: Self.mediumImageSize))

        let preview = try previewWindow(of: parent)
        XCTAssertNil(try parts(of: preview).image.image)

        let secondPicture = NSImage(size: Self.mediumImageSize)
        second.deliver(secondPicture)
        XCTAssertTrue(try parts(of: preview).image.image === secondPicture)
    }

    func testNoPictureIsNotRememberedSoTheNextShowAsksAgain() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let session = try makeSession(image: nil)

        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        XCTAssertNil(try parts(of: try previewWindow(of: parent)).image.image)
        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)

        XCTAssertEqual(session.requestCount, 2)
    }

    func testATabsPictureIsAskedForOncePerTab() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let firstPicture = NSImage(size: Self.mediumImageSize)
        let first = try makeTab(image: firstPicture)
        let second = try makeTab()
        XCTAssertNotEqual(first.uniqueId, second.uniqueId)

        panel.show(for: first, title: "Tab", detail: "Window", parentFrame: parentFrame, parentWindow: parent)
        panel.show(for: first, title: "Tab", detail: "Window", parentFrame: parentFrame, parentWindow: parent)
        XCTAssertEqual(first.requestCount, 1)
        let parts = try parts(of: try previewWindow(of: parent))
        XCTAssertTrue(parts.image.image === firstPicture)
        XCTAssertEqual(parts.title.stringValue, "Tab")
        XCTAssertEqual(parts.detail.stringValue, "Window")

        panel.show(for: second, title: "Tab", detail: "Window", parentFrame: parentFrame, parentWindow: parent)
        XCTAssertEqual(second.requestCount, 1)
    }

    // MARK: - Hiding and tearing down

    func testHideOrdersThePanelOutAndShowBringsItBack() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let session = try makeSession()
        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        let preview = try previewWindow(of: parent)

        panel.hide()
        XCTAssertFalse(panel.visible)
        XCTAssertFalse(preview.isVisible)

        panel.hide()
        XCTAssertFalse(panel.visible)

        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        XCTAssertTrue(panel.visible)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(session.requestCount, 1)
    }

    func testTeardownDetachesThePanelAndForgetsThePicture() throws {
        let panel = makePanel()
        let parent = makeParentWindow()
        let parentFrame = parentFrameWithRoomOnTheRight(in: try visibleFrame(for: parent))
        let session = try makeSession()
        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        let firstPreview = try previewWindow(of: parent)

        panel.teardown()
        XCTAssertFalse(panel.visible)
        XCTAssertEqual(parent.childWindows?.count ?? 0, 0)
        XCTAssertFalse(firstPreview.isVisible)

        panel.show(for: session, title: "T", detail: "D", parentFrame: parentFrame, parentWindow: parent)
        XCTAssertEqual(session.requestCount, 2)
        let secondPreview = try previewWindow(of: parent)
        XCTAssertFalse(secondPreview === firstPreview)
        XCTAssertTrue(panel.visible)
    }

    func testTeardownOfAPanelNeverShownDoesNothing() {
        let panel = makePanel()
        panel.teardown()
        panel.hide()
        XCTAssertFalse(panel.visible)
    }
}
