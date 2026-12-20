//
//  TestHostActivationTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class TestHostActivationTests: XCTestCase {
    func testSuppressedInATestHostByDefault() {
        XCTAssertTrue(TestHostActivation.shouldSuppress(isRunningUnitTests: true, environment: [:]))
    }

    func testOnscreenTestsAllowActivation() {
        XCTAssertFalse(TestHostActivation.shouldSuppress(isRunningUnitTests: true,
                                                         environment: ["ITERM2_ONSCREEN_TESTS": "1"]))
    }

    func testNeverSuppressedOutsideATestHost() {
        XCTAssertFalse(TestHostActivation.shouldSuppress(isRunningUnitTests: false, environment: [:]))
    }

    func testThisTestHostDoesNotActivate() throws {
        try XCTSkipIf(OnscreenTestGate.enabled, "Activation is allowed with ITERM2_ONSCREEN_TESTS=1")
        XCTAssertTrue(TestHostActivation.suppressed)
        let wasActive = NSApp.isActive
        NSApp.activate(ignoringOtherApps: true)
        XCTAssertFalse(NSRunningApplication.current.it_activate(options: .activateIgnoringOtherApps))
        if !wasActive {
            XCTAssertFalse(NSApp.isActive)
        }
    }

    func testActivateAppWithCompletionStillRunsTheCompletion() {
        let done = expectation(description: "completion")
        iTermApplication.shared().activateApp {
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }
}
