//
//  iTermWindowHacksTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

final class iTermWindowHacksTests: XCTestCase {
    private let characterViewer = "Emoji & Symbols"

    // MARK: - The decision over a window list

    func testNoWindows() throws {
        XCTAssertFalse(try isOpen([]))
    }

    func testCharacterViewerOnItsPanelLayer() throws {
        XCTAssertTrue(try isOpen([window("Dock", 20), window(characterViewer, 20), window("Finder", 0)]))
    }

    func testCharacterViewerOnAnotherLayer() throws {
        XCTAssertFalse(try isOpen([window(characterViewer, 0)]))
        XCTAssertFalse(try isOpen([window(characterViewer, 19)]))
        XCTAssertFalse(try isOpen([window(characterViewer, 21)]))
        XCTAssertFalse(try isOpen([window(characterViewer, -20)]))
    }

    func testOtherOwnersAreIgnored() throws {
        XCTAssertFalse(try isOpen([window("Dock", 20),
                                   window("emoji & symbols", 20),
                                   window("Emoji & Symbols 2", 20),
                                   window("", 20)]))
    }

    func testWindowWithoutAnOwnerNameIsIgnored() throws {
        XCTAssertFalse(try isOpen([window(nil, 20)]))
    }

    func testMissingLayerIsNotThePanelLayer() throws {
        XCTAssertFalse(try isOpen([window(characterViewer, nil)]))
    }

    func testLastCharacterViewerWindowDecides() throws {
        XCTAssertFalse(try isOpen([window(characterViewer, 20), window(characterViewer, 0)]))
        XCTAssertFalse(try isOpen([window(characterViewer, 20), window(characterViewer, nil)]))
        XCTAssertTrue(try isOpen([window(characterViewer, 0), window(characterViewer, 20)]))
    }

    /// The name of the window's owner is translated, so in German it is “Emoji & Symbole”. The process of
    /// this test plays the viewer, so that the test does not depend on whether the viewer is running.
    func testCharacterViewerWithATranslatedName() throws {
        let open = try withRunningApplications(["com.apple.CharacterPaletteIM": [.current]]) {
            try isOpen([window("Dock", 20, pid: getpid() + 1),
                        window("Emoji & Symbole", 20, pid: getpid()),
                        window("Finder", 0, pid: getpid() + 2)])
        }
        XCTAssertTrue(open)
    }

    func testViewerProcessIsRecognizedWhateverItsName() throws {
        XCTAssertTrue(isOpen([window("Emoji et symboles", 20, pid: 7)], viewers: [7]))
        XCTAssertTrue(isOpen([window(nil, 20, pid: 7)], viewers: [6, 7]))
        XCTAssertFalse(isOpen([window("Emoji et symboles", 0, pid: 7)], viewers: [7]))
        XCTAssertFalse(isOpen([window("Emoji et symboles", nil, pid: 7)], viewers: [7]))
    }

    func testLastWindowOfTheViewerProcessDecides() throws {
        let panel = window("Emoji & Symbole", 20, pid: 7)
        let other = window("Emoji & Symbole", 0, pid: 7)
        XCTAssertFalse(isOpen([panel, other], viewers: [7]))
        XCTAssertTrue(isOpen([other, panel], viewers: [7]))
    }

    func testOtherProcessesAreIgnored() throws {
        XCTAssertFalse(isOpen([window("Dock", 20, pid: 8), window("Finder", 20)], viewers: [7]))
        XCTAssertFalse(isOpen([window("Dock", 20, pid: 8)], viewers: []))
    }

    func testEnglishNameIsRecognizedWhateverTheProcess() throws {
        XCTAssertTrue(isOpen([window(characterViewer, 20, pid: 8)], viewers: []))
        XCTAssertTrue(isOpen([window(characterViewer, 20, pid: 8)], viewers: [7]))
    }

    /// Reads the real window list. The answer is compared with the decision over a list copied just
    /// before and one copied just after, so the test does not depend on whether the Character Viewer
    /// is open, nor on whether it opens or closes during the test.
    func testIsCharacterPanelOpenReadsTheWindowsOnScreen() throws {
        let before = try isOpen(windowsOnScreen())
        let actual = try askWhetherCharacterPanelIsOpen()
        let after = try isOpen(windowsOnScreen())
        XCTAssertTrue(actual == before || actual == after)
    }

    // MARK: - Polling

    func testPollSchedulesARepeatingOneSecondTimerInTheDefaultMode() throws {
        let start = Date()
        var calls = 0
        let timer = try poll { _ in
            calls += 1
            return true
        }
        defer { timer.invalidate() }
        let end = Date()

        XCTAssertEqual(calls, 0)
        XCTAssertTrue(timer.isValid)
        XCTAssertEqual(timer.timeInterval, 1)
        // The slack allows for rounding when the fire date is converted between clocks.
        XCTAssertGreaterThanOrEqual(timer.fireDate, start.addingTimeInterval(0.9))
        XCTAssertLessThanOrEqual(timer.fireDate, end.addingTimeInterval(1.1))
        let defaultMode = try XCTUnwrap(CFRunLoopMode.defaultMode)
        XCTAssertTrue(isScheduled(timer, defaultMode))
        XCTAssertFalse(isScheduled(timer, CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString)))
        XCTAssertFalse(isScheduled(timer, CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString)))
    }

    func testEachTickPassesTheCurrentState() throws {
        var answers = [false, true, true, false]
        var received = [Bool]()
        try withCharacterPanelOpen({ answers.removeFirst() }) {
            let timer = try poll { open in
                received.append(open)
                return true
            }
            defer { timer.invalidate() }
            for _ in 0..<4 {
                timer.fire()
            }
            XCTAssertTrue(timer.isValid)
        }
        XCTAssertEqual(received, [false, true, true, false])
    }

    func testPollingStopsWhenTheBlockReturnsFalse() throws {
        for open in [true, false] {
            var results = [true, false]
            var calls = 0
            try withCharacterPanelOpen({ open }) {
                let timer = try poll { _ in
                    calls += 1
                    return results.isEmpty ? true : results.removeFirst()
                }
                defer { timer.invalidate() }
                timer.fire()
                XCTAssertTrue(timer.isValid)
                timer.fire()
                XCTAssertFalse(timer.isValid)
                let defaultMode = try XCTUnwrap(CFRunLoopMode.defaultMode)
                XCTAssertFalse(isScheduled(timer, defaultMode))
                timer.fire()
            }
            XCTAssertEqual(calls, 2)
        }
    }

    // MARK: - Helpers

    private func window(_ owner: String?, _ layer: Int?, pid: pid_t? = nil) -> [CFString: Any] {
        var result: [CFString: Any] = [kCGWindowNumber: 1]
        result[kCGWindowOwnerName] = owner
        result[kCGWindowOwnerPID] = pid
        result[kCGWindowLayer] = layer
        return result
    }

    private func isOpen(_ windows: [[CFString: Any]]) throws -> Bool {
        return iTermWindowHacks.isCharacterPanelOpen(in: windows)
    }

    private func isOpen(_ windows: [[CFString: Any]], viewers: Set<pid_t>) -> Bool {
        return iTermWindowHacks.isCharacterPanelOpen(in: windows, viewerProcessIdentifiers: viewers)
    }

    private func windowsOnScreen() throws -> [[CFString: Any]] {
        return try XCTUnwrap(CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]])
    }

    private func isScheduled(_ timer: Timer, _ mode: CFRunLoopMode) -> Bool {
        return CFRunLoopContainsTimer(CFRunLoopGetCurrent(), timer as CFRunLoopTimer, mode)
    }

    private func isCharacterPanelOpenMethod() throws -> Method {
        return try XCTUnwrap(class_getClassMethod(iTermWindowHacks.self, NSSelectorFromString("isCharacterPanelOpen")))
    }

    private func askWhetherCharacterPanelIsOpen() throws -> Bool {
        // Key-value coding on the class object calls the class method of that name.
        let answer = (iTermWindowHacks.self as AnyObject).value?(forKey: "isCharacterPanelOpen")
        return try XCTUnwrap(answer as? NSNumber).boolValue
    }

    /// Runs `body` while the system's list of running applications is `applications`, which is keyed by
    /// bundle identifier.
    private func withRunningApplications<T>(_ applications: [String: [NSRunningApplication]],
                                            _ body: () throws -> T) throws -> T {
        let method = try XCTUnwrap(class_getClassMethod(
            NSRunningApplication.self, #selector(NSRunningApplication.runningApplications(withBundleIdentifier:))))
        let replacement: @convention(block) (AnyObject, NSString) -> NSArray = { _, identifier in
            return (applications[identifier as String] ?? []) as NSArray
        }
        let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
        defer { method_setImplementation(method, original) }
        return try body()
    }

    /// Runs `body` while +isCharacterPanelOpen answers with `isOpen`.
    private func withCharacterPanelOpen(_ isOpen: @escaping () -> Bool, _ body: () throws -> Void) throws {
        let method = try isCharacterPanelOpenMethod()
        let replacement: @convention(block) (AnyObject) -> ObjCBool = { _ in ObjCBool(isOpen()) }
        let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
        defer { method_setImplementation(method, original) }
        try body()
    }

    /// Starts polling and returns the timer it scheduled, so that a test can fire the timer by hand.
    private func poll(_ completion: @escaping (Bool) -> Bool) throws -> Timer {
        let timers = try Timer.recordingScheduledTimers {
            iTermWindowHacks.pollForCharacterPanelToOpenOrClose(completion: completion)
        }
        XCTAssertEqual(timers.count, 1)
        return try XCTUnwrap(timers.first)
    }
}

private extension Timer {
    private static var recordedTimers = [Timer]()

    /// Runs `body` and returns the timers it scheduled on the main thread with a block.
    static func recordingScheduledTimers(_ body: () -> Void) throws -> [Timer] {
        let original = try XCTUnwrap(class_getClassMethod(
            Timer.self, #selector(Timer.scheduledTimer(withTimeInterval:repeats:block:))))
        let recorder = try XCTUnwrap(class_getClassMethod(
            Timer.self, #selector(Timer.windowHacksTests_scheduledTimer(withTimeInterval:repeats:block:))))
        recordedTimers = []
        method_exchangeImplementations(original, recorder)
        defer {
            method_exchangeImplementations(original, recorder)
            recordedTimers = []
        }
        body()
        return recordedTimers
    }

    @objc dynamic class func windowHacksTests_scheduledTimer(withTimeInterval interval: TimeInterval,
                                                            repeats: Bool,
                                                            block: @escaping (Timer) -> Void) -> Timer {
        // The implementations are exchanged while this runs, so this calls the original method.
        let timer = windowHacksTests_scheduledTimer(withTimeInterval: interval, repeats: repeats, block: block)
        // Other threads may schedule timers of their own meanwhile.
        if Thread.isMainThread {
            recordedTimers.append(timer)
        }
        return timer
    }
}
