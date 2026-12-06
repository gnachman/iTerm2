//
//  RetrospectiveLogPrivacyTests.swift
//  ModernTests
//
//  The retrospective log is an always-on in-memory ring that is saved with
//  Save Retrospective Debug Logs, typically to send to the developer. When
//  debug logging is off it must not collect private values such as the
//  directories, hosts and user names a user works with. These tests make
//  each code path that reports such a value log it once and check that the
//  value does not reach the ring.
//

import XCTest
@testable import iTerm2SharedARC

final class RetrospectiveLogPrivacyTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        // The redacting form of RLog logs the full value when debug logging is
        // on, so these tests are only meaningful with it off.
        XCTAssertFalse(gDebugLogging.boolValue)
    }

    // A unique value, so that a match in the ring can only come from this test.
    private func uniqueValue(_ prefix: String) -> String {
        return "\(prefix)-\(UUID().uuidString)"
    }

    // A Report Directory trigger that fires logs that it ran, but not the directory it reports.
    func testSetDirectoryTriggerDoesNotLogDirectory() throws {
        let directory = "/Users/" + uniqueValue("private-directory")
        let trigger = try TriggerTestSupport.trigger(action: "SetDirectoryTrigger", parameter: directory)
        let session = TriggerTestSession()
        _ = TriggerTestSupport.perform(trigger,
                                       strings: ["george@mac"],
                                       ranges: [NSRange(location: 0, length: 10)],
                                       stringLine: iTermStringLine(string: "george@mac"),
                                       session: session)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "setCurrentDirectory:\(directory)"])

        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(directory))
        XCTAssertTrue(log.contains("SetDirectoryTrigger completed substitution with [redacted]"))
    }

    // An event trigger evaluator told of a directory change logs the change, but not the path.
    func testEventTriggerEvaluatorDoesNotLogDirectory() {
        let directory = "/Users/" + uniqueValue("private-directory")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.directoryChanged(to: directory)
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(directory))
    }

    // An event trigger evaluator told of a host change logs the change, but not the host name.
    func testEventTriggerEvaluatorDoesNotLogHost() {
        let host = uniqueValue("private-host") + ".example.com"
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.hostChanged(to: host)
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(host))
    }

    // An event trigger evaluator told of a user change logs the change, but not the user name.
    func testEventTriggerEvaluatorDoesNotLogUser() {
        let user = uniqueValue("private-user")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.userChanged(to: user)
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(user))
    }

    // The title and body of a notification a program posts with a control sequence are terminal
    // contents, so they stay out of the ring.
    func testEventTriggerEvaluatorDoesNotLogNotificationText() {
        let title = uniqueValue("private-title")
        let body = uniqueValue("private-body")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.notificationPosted(messages: [title, body])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(title))
        XCTAssertFalse(log.contains(body))
    }

    // A trigger dictionary that cannot be loaded holds text the user wrote, such as its parameter,
    // so it stays out of the ring.
    func testEventTriggerEvaluatorDoesNotLogUnloadableTriggerDictionary() {
        let parameter = uniqueValue("private-parameter")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.loadFromProfileArray([
            [
                "action": "NoSuchTriggerClass",
                "regex": "",
                "parameter": parameter,
                "matchType": NSNumber(value: iTermTriggerMatchType.eventBellReceived.rawValue)
            ],
            [
                "regex": "",
                "parameter": parameter,
                "matchType": NSNumber(value: iTermTriggerMatchType.eventBellReceived.rawValue)
            ]
        ])
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(parameter))
    }

    // A job-ended trigger without a job name filter is skipped. The name of the job that ended is
    // the name of a program the user ran, so it stays out of the ring.
    func testEventTriggerEvaluatorDoesNotLogJobName() {
        let job = uniqueValue("private-job")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.loadFromProfileArray([
            [
                "action": "AlertTrigger",
                "regex": "",
                "parameter": "test",
                "matchType": NSNumber(value: iTermTriggerMatchType.eventJobEnded.rawValue)
            ]
        ])
        evaluator.reconcileRestoredBaseline([job], currentAncestry: [])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("because no jobName filter is set"))
        XCTAssertFalse(log.contains(job))
    }

    // A directory-changed trigger whose filter is not a valid regular expression falls back to a
    // substring match. The filter is text the user wrote, so it stays out of the ring.
    func testEventTriggerEvaluatorDoesNotLogInvalidFilterRegex() {
        let pattern = "(" + uniqueValue("private-pattern")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.loadFromProfileArray([
            [
                "action": "AlertTrigger",
                "regex": "",
                "parameter": "test",
                "matchType": NSNumber(value: iTermTriggerMatchType.eventDirectoryChanged.rawValue),
                "eventParams": ["directoryRegex": pattern]
            ]
        ])
        evaluator.directoryChanged(to: "/tmp")
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("Invalid regex"))
        XCTAssertFalse(log.contains(pattern))
    }
}

// MARK: - Paths and typed text

extension RetrospectiveLogPrivacyTests {
    // An undo-close archive that cannot be read is logged without its path,
    // which is under the user's home directory.
    func testUndoCloseArchivesDoNotLogAnUnreadableArchivesPath() {
        let path = "/Users/" + uniqueValue("private-archive") + "/archive.plist"
        let guid = uniqueValue("session")
        _ = iTermUndoCloseArchives(pathsBySessionGUID: [guid: path])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(path))
        XCTAssertTrue(log.contains("Could not read archive"), "The failure is still logged")
    }

    // An undo-close archive that does not hold the session is logged without
    // its path.
    func testUndoCloseArchivesDoNotLogThePathOfAnArchiveWithoutTheSession() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(uniqueValue("private-archive-directory"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let url = directory.appendingPathComponent("archive.plist")
        XCTAssertTrue(NSDictionary(dictionary: [TERMINAL_ARRANGEMENT_TABS: []]).write(to: url, atomically: true))
        let guid = uniqueValue("session")
        _ = iTermUndoCloseArchives(pathsBySessionGUID: [guid: url.path])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(directory.lastPathComponent))
        XCTAssertTrue(log.contains("does not contain session"), "The failure is still logged")
    }

    // Cancelling an expectation logs the cancellation but not the regular
    // expression, which can be built from text the user pasted.
    func testCancellingAnExpectationDoesNotLogItsRegularExpression() {
        let regex = uniqueValue("private-pasted-text")
        let expect = iTermExpect(dry: true)
        let expectation = expect.expectRegularExpression(regex,
                                                         after: nil,
                                                         deadline: nil,
                                                         willExpect: nil,
                                                         completion: nil)
        expect.cancelExpectation(expectation)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(regex))
        // The cancellation is still logged with the expectation's address and
        // the length of its regular expression.
        let address = String(format: "%p", unsafeBitCast(expectation, to: Int.self))
        XCTAssertTrue(log.contains("cancel \(address) regexLength=\(regex.count)"),
                      "The cancellation is still logged")
    }
}

// MARK: - Notification clicks

extension RetrospectiveLogPrivacyTests {
    // A click on a notification logs the keys of its user info but not the
    // values, which can hold a URL or a web page's origin.
    @MainActor
    func testANotificationClickDoesNotLogItsUserInfo() throws {
        let controller = try XCTUnwrap(iTermNotificationController.sharedInstance())
        let origin = "https://" + uniqueValue("private-origin") + ".example"
        let userInfo: [AnyHashable: Any] = [
            "origin": origin,
            iTermBrowserNotificationHandler.webNotificationUserInfoKey: true,
            iTermBrowserNotificationHandler.notificationIDUserInfoKey: "iterm_notification_test_1",
            // No session has this ID, so the click reveals nothing.
            iTermNotificationController.sessionStableIDUserInfoKey: uniqueValue("no-such-session")
        ]
        controller.notificationWasClicked(userInfo)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(origin))
        XCTAssertTrue(log.contains("notificationWasClicked:[keys: "), "The click is still logged")
    }
}

// MARK: - URLs, commands and titles

extension RetrospectiveLogPrivacyTests {
    // Asking a terminal session to open a URL, which only a browser session
    // can do, logs the refusal but not the URL.
    func testOpeningAURLInATerminalSessionDoesNotLogTheURL() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let host = uniqueValue("private-host").lowercased() + ".example.com"
        let url = try XCTUnwrap(URL(string: "https://\(host)/page"))
        XCTAssertFalse(session.open(url: url))
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(host))
        XCTAssertTrue(log.contains("Can't open https URL, not a browser"), "The refusal is still logged")
    }

    // A line from tmux that looks like a notification but is not one is logged
    // without its text, which can hold a command or a pane's contents.
    func testAnUnrecognizedTmuxNotificationDoesNotLogItsText() {
        let text = uniqueValue("private-command")
        let gateway = TmuxGateway(delegate: nil, dcsID: "dcs")!
        let line = "%no-such-notification " + text
        let token = VT100Token()
        token.type = TMUX_LINE
        token.string = line
        token.savedData = line.data(using: .utf8)
        gateway.execute(token)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(text))
        XCTAssertTrue(log.contains("Unrecognized notification: [\(line.count) characters]"),
                      "The notification is still logged")
    }

    // A tab whose title changes logs the change without the new title. The
    // message also includes the tab's description, which shows the label the
    // tab had before the change, so only the new title is checked.
    func testATabTitleChangeDoesNotLogTheNewTitle() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let tab = try XCTUnwrap(PTYTab(session: session, parentWindow: nil))
        let item = NSTabViewItem(identifier: tab)
        tab.tabViewItem = item
        let firstTitle = uniqueValue("private-first-title")
        let secondTitle = uniqueValue("private-second-title")
        tab.name(of: session, didChangeTo: firstTitle)
        tab.name(of: session, didChangeTo: secondTitle)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(secondTitle))
        XCTAssertTrue(log.contains("tab title changes from [title] to [title]"), "The change is still logged")
    }
}

// MARK: - File paths

extension RetrospectiveLogPrivacyTests {
    // A file that cannot be monitored is logged without its path.
    func testMonitoringAMissingFileDoesNotLogItsPath() {
        let path = "/Users/" + uniqueValue("private-monitored-file") + "/file.txt"
        let monitor = FileManager.default.monitorFile(path) { _ in }
        XCTAssertNil(monitor)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(path))
        XCTAssertTrue(log.contains("Failed to open [path]"), "The failure is still logged")
    }

    // A file that cannot be quarantined is logged with a placeholder for its
    // path. The error that follows is logged in full, and its text can name
    // the file.
    func testAFailedQuarantineLogsAPlaceholderForThePath() {
        let directoryName = uniqueValue("private-quarantine-directory")
        let path = NSTemporaryDirectory() + directoryName + "/file.txt"
        let file = TransferrableFile()
        XCTAssertFalse(file.quarantine(path, sourceURL: nil))
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("quarantine of [path] failed: Error Domain=NSCocoaErrorDomain"),
                      "The failure is still logged with the full error")
    }
}
