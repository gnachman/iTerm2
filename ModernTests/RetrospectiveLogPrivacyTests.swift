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
