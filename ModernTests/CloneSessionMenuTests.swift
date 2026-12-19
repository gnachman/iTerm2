//
//  CloneSessionMenuTests.swift
//  ModernTests
//
//  What Session > Clone Session says and does when it can't clone yet: asking to turn on
//  tracking, and offering Duplicate Session.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class CloneSessionMenuTests: XCTestCase, iTermWarningHandler {
    private var session: PTYSession!
    private var savedTracking = false
    private var warnings = [String]()
    /// Answers to the warnings shown, in order. Once they run out, the second button.
    private var answers = [NSApplication.ModalResponse]()
    private var duplicates = 0

    override func setUp() {
        super.setUp()
        savedTracking = iTermPreferences.bool(forKey: kPreferenceKeyTrackShellStateForCloning)
        session = PTYSession(synthetic: false)
        iTermWarning.setWarningHandler(self)
    }

    override func tearDown() {
        // nil goes back to real alerts.
        iTermWarning.setWarningHandler(nil)
        iTermPreferences.setBool(savedTracking, forKey: kPreferenceKeyTrackShellStateForCloning)
        session = nil
        super.tearDown()
    }

    private var buttons = [[String]]()

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warnings.append(alert.informativeText)
        buttons.append(alert.buttons.map(\.title))
        return answers.isEmpty ? .alertSecondButtonReturn : answers.removeFirst()
    }

    private func choose() {
        CloneSessionMenu.clone(session, placement: .tab, window: nil) { [weak self] in
            self?.duplicates += 1
        }
    }

    /// Where Duplicate Session can't run (a locked layout), it isn't offered.
    func testNoDuplicateWhereItCantRun() {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyTrackShellStateForCloning)
        answers = [.alertFirstButtonReturn]
        CloneSessionMenu.clone(session, placement: .window, window: nil, duplicate: nil)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(buttons, [[iTermLocalizedOK()]])
    }

    /// Declining leaves tracking off and does nothing else.
    func testDecliningConsentLeavesTrackingOff() {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyTrackShellStateForCloning)
        answers = [.alertSecondButtonReturn]
        choose()
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].contains("environment variables"), "It says what it would collect")
        XCTAssertFalse(iTermPreferences.bool(forKey: kPreferenceKeyTrackShellStateForCloning))
        XCTAssertEqual(duplicates, 0)
    }

    /// Agreeing turns tracking on, then explains that this shell started too early and offers
    /// Duplicate Session.
    func testAgreeingTurnsTrackingOnAndOffersDuplicate() {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyTrackShellStateForCloning)
        answers = [.alertFirstButtonReturn, .alertFirstButtonReturn]
        choose()
        XCTAssertTrue(iTermPreferences.bool(forKey: kPreferenceKeyTrackShellStateForCloning))
        XCTAssertEqual(warnings.count, 2)
        XCTAssertTrue(warnings[1].contains("started before"))
        XCTAssertEqual(duplicates, 1)
    }

    /// With tracking on, a shell that never reported can't be cloned; Cancel does nothing.
    func testNoStateOffersDuplicate() {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyTrackShellStateForCloning)
        answers = [.alertSecondButtonReturn]
        choose()
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].contains("hasn’t told iTerm2"))
        XCTAssertEqual(duplicates, 0)

        answers = [.alertFirstButtonReturn]
        choose()
        XCTAssertEqual(duplicates, 1)
    }
}
