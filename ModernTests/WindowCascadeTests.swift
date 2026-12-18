//
//  WindowCascadeTests.swift
//  ModernTests
//
//  Window > Arrange Windows > Cascade Windows.
//

import XCTest
@testable import iTerm2SharedARC

final class WindowCascadeTests: XCTestCase {
    // Offset origin, as for a secondary display with the Dock at the bottom.
    private let area = NSRect(x: -2000, y: 70, width: 2000, height: 1000)
    private let minimumSize = NSSize(width: 200, height: 0)

    private func frames(count: Int, width: CGFloat, height: CGFloat) -> [NSRect] {
        return WindowCascade.frames(count: count,
                                    desiredSize: NSSize(width: width, height: height),
                                    minimumSize: minimumSize,
                                    area: area)
    }

    private func assertIsCascade(_ frames: [NSRect], file: StaticString = #filePath, line: UInt = #line) {
        for frame in frames {
            XCTAssertEqual(frame.size, frames[0].size, file: file, line: line)
            XCTAssertTrue(area.contains(frame), "\(frame) is not in \(area)", file: file, line: line)
        }
        for (previous, next) in zip(frames, frames.dropFirst()) {
            XCTAssertGreaterThan(next.minX, previous.minX, file: file, line: line)
            XCTAssertLessThan(next.maxY, previous.maxY, file: file, line: line)
        }
    }

    func testNoWindows() {
        XCTAssertEqual(frames(count: 0, width: 800, height: 500), [])
    }

    func testFirstWindowIsAtTopLeftAndKeepsItsSize() {
        XCTAssertEqual(frames(count: 1, width: 800, height: 500),
                       [NSRect(x: -2000, y: 570, width: 800, height: 500)])
    }

    func testWindowsThatFitKeepTheDesiredSizeAndStepDownAndRight() {
        let step = WindowCascade.preferredStep
        let actual = frames(count: 3, width: 800, height: 500)
        let expected = (0..<3).map { i in
            NSRect(x: -2000 + CGFloat(i) * step,
                   y: 570 - CGFloat(i) * step,
                   width: 800,
                   height: 500)
        }
        XCTAssertEqual(actual, expected)
        assertIsCascade(actual)
    }

    func testWindowsTheSizeOfTheScreenShrinkToFit() {
        let actual = frames(count: 4, width: 2000, height: 1000)
        let total = 3 * WindowCascade.preferredStep
        XCTAssertEqual(actual[0].size, NSSize(width: 2000 - total, height: 1000 - total))
        assertIsCascade(actual)
    }

    func testManyWindowsUseASmallerStepRatherThanBecomingTiny() {
        let actual = frames(count: 60, width: 2000, height: 1000)
        XCTAssertEqual(actual[0].size, NSSize(width: 1000, height: 500))
        assertIsCascade(actual)
    }

    func testMinimumWidthIsHonored() {
        let actual = WindowCascade.frames(count: 60,
                                          desiredSize: NSSize(width: 300, height: 400),
                                          minimumSize: NSSize(width: 1500, height: 0),
                                          area: area)
        XCTAssertEqual(actual[0].width, 1500)
        assertIsCascade(actual)
    }

    func testMinimumWiderThanTheScreenIsClamped() {
        let actual = WindowCascade.frames(count: 2,
                                          desiredSize: NSSize(width: 300, height: 400),
                                          minimumSize: NSSize(width: 5000, height: 0),
                                          area: area)
        XCTAssertEqual(actual.map(\.width), [2000, 2000])
        XCTAssertTrue(actual.allSatisfy { area.contains($0) })
    }

    func testFractionalMinimumIsRoundedUp() {
        let actual = WindowCascade.frames(count: 3,
                                          desiredSize: NSSize(width: 300, height: 200),
                                          minimumSize: NSSize(width: 500.5, height: 400.25),
                                          area: area)
        XCTAssertEqual(actual[0].size, NSSize(width: 501, height: 401))
        assertIsCascade(actual)
    }
}

/// Cascades real terminal windows.
final class CascadeWindowsCommandTests: XCTestCase {
    private var fixtures = [TerminalWindowTestFixture]()

    override func setUpWithError() throws {
        try super.setUpWithError()
        try OnscreenTestGate.skipUnlessEnabled()
        fixtures = (0..<4).map { _ in TerminalWindowTestFixture() }
        // The last one opened is in front.
        iTermController.sharedInstance()?.currentTerminal = fixtures[3].terminal
    }

    override func tearDown() {
        fixtures.forEach { $0.close() }
        fixtures = []
        super.tearDown()
    }

    @MainActor
    func testCascadesUnlockedWindowsFromBackToFront() throws {
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        let area = try XCTUnwrap(fixtures[3].window.screen).visibleFrame
        fixtures[3].window.setFrame(NSRect(x: area.midX - 250, y: area.midY - 150, width: 500, height: 300),
                                    display: false)
        fixtures[1].terminal.perform(NSSelectorFromString("toggleLocationLocked:"), with: nil)
        let lockedFrame = fixtures[1].window.frame
        let orderBefore = NSApp.orderedWindows.map(\.windowNumber)

        XCTAssertTrue(controller.canCascadeWindows)
        controller.cascadeWindows()

        let frames = [0, 2, 3].map { fixtures[$0].window.frame }
        XCTAssertEqual(frames.map(\.size), Array(repeating: frames[0].size, count: 3))
        XCTAssertEqual(frames[0].minX, area.minX)
        XCTAssertEqual(frames[0].maxY, area.maxY)
        for (back, front) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(front.minX - back.minX, WindowCascade.preferredStep)
            XCTAssertEqual(back.maxY - front.maxY, WindowCascade.preferredStep)
        }
        XCTAssertEqual(fixtures[1].window.frame, lockedFrame)
        XCTAssertEqual(NSApp.orderedWindows.map(\.windowNumber), orderBefore)
    }

    /// A window with many stacked panes must not be squeezed to the height of a short front window.
    @MainActor
    func testWindowsAreTallEnoughForTheirPanes() throws {
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        let area = try XCTUnwrap(fixtures[3].window.screen).visibleFrame
        let shortHeight = CGFloat(300)
        let terminal = fixtures[0].terminal
        fixtures[0].window.setFrame(area, display: false)
        let tab = try XCTUnwrap(terminal.currentTab())
        while tab.minSize().height <= shortHeight {
            let session = try XCTUnwrap(terminal.currentSession())
            let count = terminal.allSessions().count
            fixtures[0].split(session, vertically: false)
            try XCTSkipIf(terminal.allSessions().count == count, "The screen is too short for enough panes")
            tab.arrangeSplitPanesEvenly()
        }
        fixtures[3].window.setFrame(NSRect(x: area.midX - 250, y: area.midY, width: 500, height: shortHeight),
                                    display: false)

        controller.cascadeWindows()

        let available = fixtures[0].window.frame.height - terminal.windowDecorationSize().height
        XCTAssertGreaterThanOrEqual(available, tab.minSize().height)
        XCTAssertEqual(fixtures[0].window.frame.size, fixtures[3].window.frame.size)
    }

    /// The toolbelt takes width away from the panes.
    @MainActor
    func testWindowsAreWideEnoughForTheirPanesAndToolbelt() throws {
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        let area = try XCTUnwrap(fixtures[3].window.screen).visibleFrame
        let narrowWidth = CGFloat(450)
        let terminal = fixtures[0].terminal
        fixtures[0].window.setFrame(area, display: false)
        if !terminal.shouldShowToolbelt {
            terminal.toggleToolbeltVisibility(nil)
        }
        XCTAssertTrue(terminal.shouldShowToolbelt, "Precondition: the toolbelt is visible")
        let tab = try XCTUnwrap(terminal.currentTab())
        while tab.minSize().width <= narrowWidth {
            let session = try XCTUnwrap(terminal.currentSession())
            let count = terminal.allSessions().count
            fixtures[0].split(session, vertically: true)
            try XCTSkipIf(terminal.allSessions().count == count, "The screen is too narrow for enough panes")
            tab.arrangeSplitPanesEvenly()
        }
        fixtures[3].window.setFrame(NSRect(x: area.midX, y: area.midY - 150, width: narrowWidth, height: 300),
                                    display: false)

        controller.cascadeWindows()

        // Measure the space the tab really got.
        XCTAssertGreaterThanOrEqual(terminal.contentView.tabView.frame.width, tab.minSize().width)
        XCTAssertEqual(fixtures[0].window.frame.size, fixtures[3].window.frame.size)
    }

    /// Accessory windows are panels, which NSApp.orderedWindows leaves out.
    @MainActor
    func testAccessoryWindowsAreCascadedInStackingOrder() throws {
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        let accessory = TerminalWindowTestFixture(windowType: .WINDOW_TYPE_ACCESSORY)
        fixtures.append(accessory)
        XCTAssertTrue(accessory.window is NSPanel, "Precondition: accessory windows are panels")
        // The test host isn't the active app, so otherwise the panel would be hidden and have no
        // place in the stacking order.
        accessory.window.hidesOnDeactivate = false
        // Put it between the second and third windows.
        accessory.window.order(.below, relativeTo: fixtures[2].window.windowNumber)
        controller.currentTerminal = fixtures[3].terminal
        let area = try XCTUnwrap(fixtures[3].window.screen).visibleFrame

        controller.cascadeWindows()

        let frames = [0, 1, 4, 2, 3].map { fixtures[$0].window.frame }
        XCTAssertEqual(frames.map { $0.minX - area.minX },
                       (0..<5).map { CGFloat($0) * WindowCascade.preferredStep })
        XCTAssertEqual(frames.map(\.size), Array(repeating: frames[0].size, count: 5))
    }

    /// Index in the stacking order, front to back.
    private func depth(_ window: NSWindow) -> Int? {
        return (NSWindow.windowNumbers(options: []) ?? []).firstIndex(of: NSNumber(value: window.windowNumber))
    }

    /// A window that isn't cascaded must not hide the cascade.
    @MainActor
    func testWindowsLeftOutGoBehindTheCascadedWindowsTheyOverlap() throws {
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        let area = try XCTUnwrap(fixtures[3].window.screen).visibleFrame
        fixtures[3].window.setFrame(NSRect(x: area.midX - 250, y: area.midY - 150, width: 500, height: 300),
                                    display: false)
        let maximized = TerminalWindowTestFixture(windowType: .WINDOW_TYPE_MAXIMIZED)
        fixtures.append(maximized)
        // A size-locked window in the bottom right corner, clear of the cascade.
        let bystander = TerminalWindowTestFixture()
        fixtures.append(bystander)
        bystander.window.setFrame(NSRect(x: area.maxX - 300, y: area.minY, width: 300, height: 200), display: false)
        bystander.terminal.perform(NSSelectorFromString("toggleSizeLocked:"), with: nil)
        // Making a window current orders it front, so do it first.
        controller.currentTerminal = fixtures[3].terminal
        // In front of everything.
        maximized.window.orderFront(nil)
        bystander.window.orderFront(nil)

        controller.cascadeWindows()

        let cascaded = fixtures[0..<4].map(\.window)
        XCTAssertTrue(cascaded.allSatisfy { $0.frame.intersects(maximized.window.frame) },
                      "Precondition: the maximized window overlaps the cascade")
        XCTAssertFalse(cascaded.contains { $0.frame.intersects(bystander.window.frame) },
                       "Precondition: the bystander is clear of the cascade")
        let maximizedDepth = try XCTUnwrap(depth(maximized.window))
        let bystanderDepth = try XCTUnwrap(depth(bystander.window))
        for window in cascaded {
            let cascadedDepth = try XCTUnwrap(depth(window))
            XCTAssertLessThan(cascadedDepth, maximizedDepth)
            XCTAssertGreaterThan(cascadedDepth, bystanderDepth, "A window that doesn't overlap stays in front")
        }
        XCTAssertTrue(maximized.window.isVisible)
    }

    /// A centered window is re-centered whenever part of it enters or leaves a screen, so it can't
    /// keep a place in a cascade.
    @MainActor
    func testCenteredWindowsAreLeftAlone() throws {
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        for type in [iTermWindowType.WINDOW_TYPE_CENTERED,
                     .WINDOW_TYPE_COMPACT_CENTERED,
                     .WINDOW_TYPE_CENTERED_NO_TITLE_BAR] {
            let centered = TerminalWindowTestFixture(windowType: type)
            fixtures.append(centered)
            controller.currentTerminal = fixtures[3].terminal
            let frame = centered.window.frame

            controller.cascadeWindows()

            XCTAssertEqual(centered.window.frame, frame, "window type \(type.rawValue)")
        }
    }
}
