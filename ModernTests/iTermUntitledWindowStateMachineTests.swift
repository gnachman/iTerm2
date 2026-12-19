//
//  iTermUntitledWindowStateMachineTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

// The state machine decides whether launching (or macOS asking to open an untitled file)
// should create a window. It never asks its delegate while the app is a unit test host, so
// the tests that count the delegate's calls make -[NSApplication isRunningUnitTests] answer
// NO on the main thread for the duration of the test. The machine's state is read from its
// description, which prints every flag.
final class iTermUntitledWindowStateMachineTests: XCTestCase {
    private final class Recorder: NSObject, iTermUntitledWindowStateMachineDelegate {
        var senders: [iTermUntitledWindowStateMachine] = []

        func untitledWindowStateMachineCreateNewWindow(_ sender: iTermUntitledWindowStateMachine) {
            senders.append(sender)
        }
    }

    private struct State: Equatable, CustomStringConvertible {
        var restored = false
        var disabled = false
        var initialized = false
        var wants = false

        var description: String {
            "restored=\(restored) disabled=\(disabled) initialized=\(initialized) wants=\(wants)"
        }
    }

    private var machine: iTermUntitledWindowStateMachine!
    private var recorder: Recorder!
    private var originalIsRunningUnitTests: IMP?

    override func setUp() {
        super.setUp()
        machine = iTermUntitledWindowStateMachine()
        recorder = Recorder()
        machine.delegate = recorder
    }

    override func tearDown() {
        restoreIsRunningUnitTests()
        machine = nil
        recorder = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private static let isRunningUnitTestsSelector = NSSelectorFromString("isRunningUnitTests")

    private static func hostAnswersRunningUnitTests() -> Bool? {
        // Key-value coding finds the getter -isRunningUnitTests for the key runningUnitTests.
        return NSApplication.shared.value(forKey: "runningUnitTests") as? Bool
    }

    // Makes -[NSApplication isRunningUnitTests] answer NO when it is called on the main thread,
    // where the tests run, and leaves its answer on other threads alone. tearDown restores it.
    private func pretendNotRunningUnitTests() {
        guard let method = class_getInstanceMethod(NSApplication.self,
                                                   Self.isRunningUnitTestsSelector) else {
            XCTFail("NSApplication has no -isRunningUnitTests")
            return
        }
        let realAnswer = Self.hostAnswersRunningUnitTests() ?? true
        let replacement: @convention(block) (AnyObject) -> Bool = { _ in
            Thread.isMainThread ? false : realAnswer
        }
        originalIsRunningUnitTests = method_setImplementation(method,
                                                              imp_implementationWithBlock(replacement))
    }

    private func restoreIsRunningUnitTests() {
        guard let original = originalIsRunningUnitTests,
              let method = class_getInstanceMethod(NSApplication.self,
                                                   Self.isRunningUnitTestsSelector) else {
            return
        }
        let replacement = method_setImplementation(method, original)
        imp_removeBlock(replacement)
        originalIsRunningUnitTests = nil
    }

    // Reads the four flags from the description, which prints each as name=0 or name=1.
    private func state(_ machine: iTermUntitledWindowStateMachine) -> State {
        let text = machine.description
        func flag(_ name: String) -> Bool {
            guard let range = text.range(of: " \(name)=") else {
                XCTFail("No \(name) in \(text)")
                return false
            }
            return text[range.upperBound...].hasPrefix("1")
        }
        return State(restored: flag("windowRestorationComplete"),
                     disabled: flag("disableInitialWindow"),
                     initialized: flag("initializationComplete"),
                     wants: flag("wantsWindow"))
    }

    private func assertWindowsCreated(_ count: Int,
                                      file: StaticString = #filePath,
                                      line: UInt = #line) {
        XCTAssertEqual(recorder.senders.count, count, file: file, line: line)
        for sender in recorder.senders {
            XCTAssertTrue(sender === machine, "The sender should be the machine", file: file, line: line)
        }
    }

    // MARK: - Description and delegate

    func testDescriptionOfANewMachine() {
        let expected = String(format: "<iTermUntitledWindowStateMachine: %p windowRestorationComplete=0 disableInitialWindow=0 initializationComplete=0 wantsWindow=0>",
                              machine)
        XCTAssertEqual(machine.description, expected)
    }

    func testDescriptionPrintsEachFlagAsOne() {
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        machine.maybeOpenUntitledFile()
        machine.disableInitialUntitledWindow()
        machine.maybeOpenUntitledFile()
        let expected = String(format: "<iTermUntitledWindowStateMachine: %p windowRestorationComplete=1 disableInitialWindow=1 initializationComplete=1 wantsWindow=1>",
                              machine)
        XCTAssertEqual(machine.description, expected)
    }

    func testANewMachineHasNoFlagsSet() {
        XCTAssertEqual(state(machine), State())
    }

    func testDelegateIsReadAndWrittenByKeyValueCoding() {
        XCTAssertTrue((machine.value(forKey: "delegate") as AnyObject?) === recorder)
        let other = Recorder()
        machine.setValue(other, forKey: "delegate")
        XCTAssertTrue(machine.delegate === other)
    }

    func testDelegateIsWeak() {
        let machine = iTermUntitledWindowStateMachine()
        autoreleasepool {
            let shortLived = Recorder()
            machine.delegate = shortLived
            XCTAssertNotNil(machine.delegate)
        }
        XCTAssertNil(machine.delegate)
    }

    // MARK: - Each event alone

    func testDidFinishRestoringWindowsSetsOnlyItsFlag() {
        machine.didFinishRestoringWindows()
        XCTAssertEqual(state(machine), State(restored: true))
    }

    func testDidFinishInitializationSetsOnlyItsFlag() {
        machine.didFinishInitialization()
        XCTAssertEqual(state(machine), State(initialized: true))
    }

    func testMaybeOpenUntitledFileWantsAWindow() {
        machine.maybeOpenUntitledFile()
        XCTAssertEqual(state(machine), State(wants: true))
    }

    func testDidRestoreSomeWindowsDisablesTheInitialWindow() {
        machine.didRestoreSomeWindows()
        XCTAssertEqual(state(machine), State(disabled: true))
    }

    func testDisableInitialUntitledWindowDisablesTheInitialWindow() {
        machine.disableInitialUntitledWindow()
        XCTAssertEqual(state(machine), State(disabled: true))
    }

    func testDidRestoreSomeWindowsForgetsAWantedWindow() {
        machine.maybeOpenUntitledFile()
        machine.didRestoreSomeWindows()
        XCTAssertEqual(state(machine), State(disabled: true))
    }

    func testDisableInitialUntitledWindowForgetsAWantedWindow() {
        machine.maybeOpenUntitledFile()
        machine.disableInitialUntitledWindow()
        XCTAssertEqual(state(machine), State(disabled: true))
    }

    // MARK: - Launch orders the app delegate sends

    // No restorable state controller: restoration finishes in applicationWillFinishLaunching,
    // then performStartupActivities wants a window and finishes initialization.
    func testLaunchWithoutRestorationOpensOneWindowWhenInitializationFinishes() {
        pretendNotRunningUnitTests()
        machine.didFinishRestoringWindows()
        machine.maybeOpenUntitledFile()
        assertWindowsCreated(0)
        machine.didFinishInitialization()
        assertWindowsCreated(1)
        XCTAssertEqual(state(machine), State(restored: true, initialized: true, wants: true))
    }

    // Restoration runs asynchronously and finishes after initialization, restoring nothing.
    func testLaunchWithLateRestorationOpensOneWindowWhenRestorationFinishes() {
        pretendNotRunningUnitTests()
        machine.maybeOpenUntitledFile()
        machine.didFinishInitialization()
        assertWindowsCreated(0)
        machine.didFinishRestoringWindows()
        assertWindowsCreated(1)
    }

    // Restoration brings back a window before startup activities run, so the initial window is
    // not wanted.
    func testLaunchThatRestoresWindowsOpensNoWindow() {
        pretendNotRunningUnitTests()
        machine.didRestoreSomeWindows()
        machine.maybeOpenUntitledFile()
        machine.didFinishInitialization()
        machine.didFinishRestoringWindows()
        assertWindowsCreated(0)
        XCTAssertEqual(state(machine), State(restored: true, disabled: true, initialized: true))
    }

    // macOS asked for an untitled file first, and then a window was restored.
    func testRestoringAWindowAfterTheRequestCancelsIt() {
        pretendNotRunningUnitTests()
        machine.maybeOpenUntitledFile()
        machine.didRestoreSomeWindows()
        machine.didFinishInitialization()
        machine.didFinishRestoringWindows()
        assertWindowsCreated(0)
    }

    // The settings say to open an arrangement or no windows at startup.
    func testDisabledLaunchOpensNoWindow() {
        pretendNotRunningUnitTests()
        machine.disableInitialUntitledWindow()
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        assertWindowsCreated(0)
    }

    // With the initial window disabled, a request before initialization finishes is the
    // initial window and is dropped, even when restoration already finished.
    func testDisabledRequestBeforeInitializationIsDropped() {
        pretendNotRunningUnitTests()
        machine.disableInitialUntitledWindow()
        machine.didFinishRestoringWindows()
        machine.maybeOpenUntitledFile()
        XCTAssertEqual(state(machine), State(restored: true, disabled: true))
        machine.didFinishInitialization()
        assertWindowsCreated(0)
    }

    // With the initial window disabled, a request after initialization but while restoration
    // is still running is dropped too.
    func testDisabledRequestDuringRestorationIsDropped() {
        pretendNotRunningUnitTests()
        machine.didRestoreSomeWindows()
        machine.didFinishInitialization()
        machine.maybeOpenUntitledFile()
        XCTAssertEqual(state(machine), State(disabled: true, initialized: true))
        machine.didFinishRestoringWindows()
        assertWindowsCreated(0)
    }

    // Clicking the Dock icon with no windows open after launch finished opens a window even
    // when the initial window was disabled.
    func testDisabledRequestAfterLaunchOpensAWindow() {
        pretendNotRunningUnitTests()
        machine.disableInitialUntitledWindow()
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        assertWindowsCreated(0)
        machine.maybeOpenUntitledFile()
        assertWindowsCreated(1)
    }

    // The wanted flag is never cleared by opening a window, so each later request opens
    // another one.
    func testEachRequestAfterLaunchOpensAnotherWindow() {
        pretendNotRunningUnitTests()
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        assertWindowsCreated(0)
        machine.maybeOpenUntitledFile()
        machine.maybeOpenUntitledFile()
        assertWindowsCreated(2)
    }

    // A second completion event repeats the window while one is still wanted.
    func testRepeatedCompletionEventsOpenAWindowEachTime() {
        pretendNotRunningUnitTests()
        machine.maybeOpenUntitledFile()
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        assertWindowsCreated(1)
        machine.didFinishRestoringWindows()
        assertWindowsCreated(2)
        machine.didFinishInitialization()
        assertWindowsCreated(3)
    }

    // Completion events with no request open nothing.
    func testCompletionWithoutARequestOpensNoWindow() {
        pretendNotRunningUnitTests()
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        assertWindowsCreated(0)
        XCTAssertEqual(state(machine), State(restored: true, initialized: true))
    }

    // A window restored after launch finished (a hotkey window, say) forgets the request.
    func testRestoringAWindowAfterLaunchStopsLaterCompletionEvents() {
        pretendNotRunningUnitTests()
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        machine.maybeOpenUntitledFile()
        assertWindowsCreated(1)
        machine.didRestoreSomeWindows()
        machine.didFinishRestoringWindows()
        assertWindowsCreated(1)
    }

    // MARK: - No window when nobody can or may create one

    func testNoDelegateDoesNothingButKeepsTheRequest() {
        pretendNotRunningUnitTests()
        machine.delegate = nil
        machine.didFinishRestoringWindows()
        machine.didFinishInitialization()
        machine.maybeOpenUntitledFile()
        XCTAssertEqual(state(machine), State(restored: true, initialized: true, wants: true))
        assertWindowsCreated(0)
    }

    // The test host answers YES to -isRunningUnitTests unless a test pretends otherwise, and
    // the machine then never asks its delegate for a window, although it wants one.
    func testRunningUnitTestsOpensNoWindow() {
        XCTAssertEqual(Self.hostAnswersRunningUnitTests(), true)
        machine.didFinishRestoringWindows()
        machine.maybeOpenUntitledFile()
        machine.didFinishInitialization()
        machine.maybeOpenUntitledFile()
        assertWindowsCreated(0)
        XCTAssertEqual(state(machine), State(restored: true, initialized: true, wants: true))
    }
}
