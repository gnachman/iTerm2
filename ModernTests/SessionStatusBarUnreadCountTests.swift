//
//  SessionStatusBarUnreadCountTests.swift
//  ModernTests
//
//  The session method iterm2.set_status_bar_component_unread_count(identifier:count:) sets the
//  unread count of a status bar component in one session. The status bar cannot show a negative
//  count, so a negative count fails the call and leaves the count as it was.
//

import XCTest
@testable import iTerm2SharedARC

final class SessionStatusBarUnreadCountTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!
    private var session: PTYSession!

    override func setUp() {
        super.setUp()
        fixture = TerminalWindowTestFixture()
        session = fixture.terminal.currentSession()
        XCTAssertNotNil(session)
    }

    override func tearDown() {
        fixture.close()
        fixture = nil
        session = nil
        super.tearDown()
    }

    private struct Outcome {
        var called = 0
        var result: Any?
        var error: Error?
    }

    // Calls the session's method the way a script's call reaches it: through an
    // iTermBuiltInMethod that targets the session with the method's selector. The method is not
    // declared in a header, so the selector is built from its name. iTermCallMethodOnObject would
    // look the method up in the session's registry, but Swift sees its completion block's
    // parameters as nonnull, and the method completes with a nil result.
    private func setCount(_ count: Any, identifier: String) -> Outcome {
        var outcome = Outcome()
        let method = iTermBuiltInMethod(name: "set_status_bar_component_unread_count",
                                        defaultValues: [:],
                                        types: ["identifier": NSString.self, "count": NSNumber.self],
                                        optionalArguments: [],
                                        context: iTermVariablesSuggestionContext.session,
                                        sideEffectsPlaceholder: "[set_status_bar_component_unread_count]",
                                        target: session,
                                        action: NSSelectorFromString("setStatusBarComponentUnreadCountWithCompletion:identifier:count:"))
        method.call(withArguments: ["identifier": identifier, "count": count]) { result, error in
            outcome.called += 1
            outcome.result = result
            outcome.error = error
        }
        return outcome
    }

    private func unreadCount(_ identifier: String) -> Int {
        return iTermStatusBarUnreadCountController.sharedInstance().unreadCountForComponent(withIdentifier: identifier,
                                                                                            sessionID: session.guid)
    }

    func testPositiveCountIsSet() {
        let identifier = "com.iterm2.test.unread.\(UUID().uuidString)"
        let outcome = setCount(3, identifier: identifier)
        XCTAssertEqual(outcome.called, 1)
        XCTAssertNil(outcome.error)
        XCTAssertEqual(unreadCount(identifier), 3)
    }

    func testNegativeCountIsRejected() {
        let identifier = "com.iterm2.test.unread.\(UUID().uuidString)"
        XCTAssertNil(setCount(3, identifier: identifier).error)
        let outcome = setCount(-1, identifier: identifier)
        XCTAssertEqual(outcome.called, 1)
        XCTAssertNil(outcome.result)
        // The error's text is localized, so the domain and code identify it.
        XCTAssertEqual((outcome.error as NSError?)?.domain, "com.iterm2.set-status-bar-component-unread-count")
        XCTAssertEqual((outcome.error as NSError?)?.code, 1)
        XCTAssertEqual(unreadCount(identifier), 3)
    }
}
