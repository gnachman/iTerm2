//
//  ToolStatusCellViewJobExitTests.swift
//  ModernTests
//
//  QA finding F-065: a Session Status row's name label kept the name of
//  the job that was running when the row was last configured (for
//  example “sleep”) after the job exited, while the tab title showed
//  “-zsh”. The row is configured only when the session's status
//  changes, so between configurations the label must follow the
//  session's “name” variable on its own. Fixed by 5b2327dd0.
//

import XCTest
@testable import iTerm2SharedARC

final class ToolStatusCellViewJobExitTests: XCTestCase, iTermObject {
    private var scopes = [iTermVariableScope]()
    private var frames = [iTermVariables]()

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { scopes.first }

    override func tearDown() {
        scopes.removeAll()
        frames.removeAll()
        super.tearDown()
    }

    private func makeSessionScope(id: String, name: String) -> iTermVariableScope {
        let scope = iTermVariableScope()
        let variables = iTermVariables(context: [.session], owner: self)
        scope.add(variables, toScopeNamed: nil)
        scope.setValue(id, forVariableNamed: iTermVariableKeySessionID)
        scope.setValue(name, forVariableNamed: iTermVariableKeySessionName)
        scopes.append(scope)
        frames.append(variables)
        return scope
    }

    // Configures the row inside its own autorelease pool, as a table
    // reload in the app does, so nothing left in the test method's pool
    // keeps the first evaluation's observers alive.
    private func configure(_ cell: ToolStatusCellView, scope: iTermVariableScope, status: String) {
        autoreleasepool {
            cell.configure(scope: scope,
                           dotImage: nil,
                           peerLabel: nil,
                           shortcut: nil,
                           statusText: status,
                           statusColor: nil,
                           detail: nil,
                           armed: false)
        }
    }

    // Runs the main run loop until `condition` holds, checking it after
    // every pass, and returns whether it held within `timeout` seconds.
    // XCTNSPredicateExpectation checks its predicate only about once a
    // second, which made each wait cost up to a second after the update
    // had already happened.
    private func spinMainRunLoop(timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            if Date() >= deadline {
                return false
            }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    // The predicate is the update itself, not a delay; the timeout only
    // bounds a failure.
    private func waitUntil(_ cell: ToolStatusCellView,
                           shows value: String,
                           file: StaticString = #filePath,
                           line: UInt = #line) {
        let held = spinMainRunLoop(timeout: 10) { cell.nameLabel.stringValue == value }
        XCTAssertTrue(held,
                      "Row shows “\(cell.nameLabel.stringValue)”, expected “\(value)”",
                      file: file, line: line)
    }

    // Waits for the label's evaluator to observe the session's “name”
    // variable, so the change that follows cannot race an evaluation
    // that is still in flight.
    private func waitUntilObservingName(_ cell: ToolStatusCellView,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        let held = spinMainRunLoop(timeout: 10) {
            (cell.nameLabel.swiftyString?.refs ?? []).contains { $0.path == iTermVariableKeySessionName }
        }
        XCTAssertTrue(held,
                      "Label observes only \((cell.nameLabel.swiftyString?.refs ?? []).map(\.path))",
                      file: file, line: line)
    }

    // The status changes while “sleep” runs, which configures the row.
    // When the job exits the session's name goes back to “-zsh” with no
    // further status change, so no reconfigure happens.
    func test_jobExitWithoutStatusChangeUpdatesTheRow() {
        let scope = makeSessionScope(id: "S1", name: "sleep")
        let cell = ToolStatusCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 44))
        configure(cell, scope: scope, status: "yy")
        waitUntil(cell, shows: "sleep")
        waitUntilObservingName(cell)

        scope.setValue("-zsh", forVariableNamed: iTermVariableKeySessionName)
        waitUntil(cell, shows: "-zsh")
    }

    // A reload that reconfigures the row with the same scope reuses the
    // label's evaluator; a later job exit must still reach the label.
    func test_jobExitAfterReconfigureUpdatesTheRow() {
        let scope = makeSessionScope(id: "S1", name: "-zsh")
        let cell = ToolStatusCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 44))
        configure(cell, scope: scope, status: "idle")
        waitUntil(cell, shows: "-zsh")
        waitUntilObservingName(cell)

        scope.setValue("sleep", forVariableNamed: iTermVariableKeySessionName)
        configure(cell, scope: scope, status: "yy")
        waitUntil(cell, shows: "sleep")
        waitUntilObservingName(cell)

        scope.setValue("-zsh", forVariableNamed: iTermVariableKeySessionName)
        waitUntil(cell, shows: "-zsh")
    }
    // A measuring cell shows the current name without building an
    // evaluator, so measuring each row doesn't tear one down and build
    // another.
    func test_measuringConfigureSetsNameWithoutEvaluator() {
        let cell = ToolStatusCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 44))
        let first = makeSessionScope(id: "s1", name: "vim")
        cell.configure(scope: first, dotImage: nil, peerLabel: nil, shortcut: nil,
                       statusText: "Working", statusColor: nil, detail: nil,
                       armed: false, liveName: false)
        XCTAssertEqual(cell.nameLabel.stringValue, "vim")
        XCTAssertNil(cell.nameLabel.swiftyString)

        let second = makeSessionScope(id: "s2", name: "make")
        cell.configure(scope: second, dotImage: nil, peerLabel: nil, shortcut: nil,
                       statusText: "Working", statusColor: nil, detail: nil,
                       armed: false, liveName: false)
        XCTAssertEqual(cell.nameLabel.stringValue, "make")
        XCTAssertNil(cell.nameLabel.swiftyString)
    }

    // A cell that was live and is then used for measuring stops following
    // its old session, so a later rename can't overwrite the measured name.
    func test_measuringConfigureDropsPreviousEvaluator() {
        let cell = ToolStatusCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 44))
        let live = makeSessionScope(id: "s1", name: "vim")
        configure(cell, scope: live, status: "Working")
        XCTAssertNotNil(cell.nameLabel.swiftyString)

        let measured = makeSessionScope(id: "s2", name: "make")
        cell.configure(scope: measured, dotImage: nil, peerLabel: nil, shortcut: nil,
                       statusText: "Working", statusColor: nil, detail: nil,
                       armed: false, liveName: false)
        XCTAssertNil(cell.nameLabel.swiftyString)
        XCTAssertEqual(cell.nameLabel.stringValue, "make")
    }

    // Matches session_name(): the profile name stands in when the session
    // has no name.
    func test_sessionNameFallsBackToProfileName() {
        let scope = iTermVariableScope()
        let variables = iTermVariables(context: [.session], owner: self)
        scope.add(variables, toScopeNamed: nil)
        scopes.append(scope)
        frames.append(variables)
        XCTAssertEqual(SessionNameBuiltInFunction.sessionName(in: scope), "Untitled")
        scope.setValue("Default", forVariableNamed: iTermVariableKeySessionProfileName)
        XCTAssertEqual(SessionNameBuiltInFunction.sessionName(in: scope), "Default")
        scope.setValue("vim", forVariableNamed: iTermVariableKeySessionName)
        XCTAssertEqual(SessionNameBuiltInFunction.sessionName(in: scope), "vim")
    }
}
