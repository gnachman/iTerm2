//
//  iTermRemoteGitStateObserverTests.swift
//  iTerm2 ModernTests
//
//  On a remote host without SSH Integration, the it2git script reports git state in user variables
//  such as user.gitBranch. These tests cover building an iTermGitState from those variables, and
//  iTermRemoteGitStateObserver, which runs a block when one of them changes.
//

import XCTest
@testable import iTerm2SharedARC

private let requiredVariables: KeyValuePairs<String, String> = [
    "user.gitBranch": "main",
    "user.gitPushCount": "3",
    "user.gitPullCount": "4",
    "user.gitDirty": "dirty",
    "user.gitAdds": "5",
    "user.gitDeletes": "6"
]

private let optionalVariables: KeyValuePairs<String, String> = [
    "user.gitLinesInserted": "7",
    "user.gitLinesDeleted": "8",
    "user.gitFilesAdded": "9",
    "user.gitFilesModified": "10",
    "user.gitFilesDeleted": "11"
]

// A session scope whose user frame can be written, as a session's is.
private func makeScope(owner: iTermObject) -> iTermVariableScope {
    let scope = iTermVariableScope()
    scope.add(iTermVariables(context: .session, owner: owner), toScopeNamed: nil)
    let user = iTermVariables(context: [], owner: owner)
    user.isUserWritable = true
    scope.setValue(user, forVariableNamed: "user")
    return scope
}

private func set(_ variables: KeyValuePairs<String, String>, in scope: iTermVariableScope) {
    for (name, value) in variables {
        XCTAssertTrue(scope.setValue(value, forVariableNamed: name), name)
    }
}

final class iTermGitStateFromScopeTests: XCTestCase, iTermObject {
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    // A state made from the required variables, after `overrides` replace some of them or add others.
    private func state(_ overrides: [String: Any] = [:]) throws -> iTermGitState {
        let scope = makeScope(owner: self)
        set(requiredVariables, in: scope)
        for (name, value) in overrides {
            scope.setValue(value, forVariableNamed: name)
        }
        return try XCTUnwrap(iTermGitState(scope: scope))
    }

    func testEachVariableFillsItsOwnField() throws {
        let scope = makeScope(owner: self)
        set(requiredVariables, in: scope)
        set(optionalVariables, in: scope)
        let state = try XCTUnwrap(iTermGitState(scope: scope))
        XCTAssertEqual(state.branch, "main")
        XCTAssertEqual(state.ahead, "3")
        XCTAssertEqual(state.behind, "4")
        XCTAssertTrue(state.dirty)
        XCTAssertEqual(state.adds, 5)
        XCTAssertEqual(state.deletes, 6)
        XCTAssertEqual(state.linesInserted, 7)
        XCTAssertEqual(state.linesDeleted, 8)
        XCTAssertEqual(state.filesAdded, 9)
        XCTAssertEqual(state.filesModified, 10)
        XCTAssertEqual(state.filesDeleted, 11)
        XCTAssertNil(state.xcode)
        XCTAssertNil(state.fileStatuses)
        XCTAssertEqual(state.repoState, .none)
    }

    func testMissingOptionalVariablesLeaveZeros() throws {
        let state = try state()
        XCTAssertEqual(state.linesInserted, 0)
        XCTAssertEqual(state.linesDeleted, 0)
        XCTAssertEqual(state.filesAdded, 0)
        XCTAssertEqual(state.filesModified, 0)
        XCTAssertEqual(state.filesDeleted, 0)
    }

    func testAnyMissingRequiredVariableGivesNil() {
        for (missing, _) in requiredVariables {
            let scope = makeScope(owner: self)
            set(requiredVariables, in: scope)
            set(optionalVariables, in: scope)
            XCTAssertNotNil(iTermGitState(scope: scope))
            scope.setValue(nil, forVariableNamed: missing)
            XCTAssertNil(iTermGitState(scope: scope), missing)
        }
    }

    func testDirty() throws {
        let expected: KeyValuePairs<String, Bool> = [
            "dirty": true,
            "clean": false,
            "": false,
            "1": true,
            "0": false,
            "true": true,
            "yes": true,
            "no": false,
            "-3": true,
            " 1": true,
            "Dirty": false,
            "dirty ": false,
            "dirty\u{301}": false
        ]
        for (value, dirty) in expected {
            XCTAssertEqual(try state(["user.gitDirty": value]).dirty, dirty, "“\(value)”")
        }
    }

    func testCountsAreReadFromStrings() throws {
        let expected: KeyValuePairs<String, Int> = [
            "": 0,
            "error": 0,
            "12abc": 12,
            "  7": 7,
            "-4": -4,
            "3.9": 3,
            "99999999999999999999": Int.max
        ]
        for (value, count) in expected {
            let state = try state(["user.gitAdds": value, "user.gitFilesModified": value])
            XCTAssertEqual(state.adds, count, "“\(value)”")
            XCTAssertEqual(state.filesModified, count, "“\(value)”")
        }
    }

    // A script can set a user variable to a JSON number or boolean through the Python API.
    func testCountsAreReadFromNumbers() throws {
        let state = try state(["user.gitAdds": 5,
                               "user.gitDeletes": 3.7,
                               "user.gitLinesInserted": true,
                               "user.gitLinesDeleted": -2])
        XCTAssertEqual(state.adds, 5)
        XCTAssertEqual(state.deletes, 3)
        XCTAssertEqual(state.linesInserted, 1)
        XCTAssertEqual(state.linesDeleted, -2)
    }

    // A value of a type that a field cannot use leaves the field nil, 0 or false. The state is
    // still made.
    func testValuesOfUnusableTypesAreIgnored() throws {
        let state = try state(["user.gitBranch": 1,
                               "user.gitPushCount": 2,
                               "user.gitPullCount": [3],
                               "user.gitDirty": true,
                               "user.gitAdds": [4],
                               "user.gitDeletes": ["a": 5]])
        XCTAssertNil(state.branch)
        XCTAssertNil(state.ahead)
        XCTAssertNil(state.behind)
        XCTAssertFalse(state.dirty)
        XCTAssertEqual(state.adds, 0)
        XCTAssertEqual(state.deletes, 0)
    }

    func testPushAndPullCountsAndBranchAreKeptVerbatim() throws {
        // Canonically equivalent to “café” but not the same UTF-16 code units, plus an unpaired
        // surrogate, which a Swift string cannot hold.
        let original = NSString(format: "cafe\u{301} %C", unichar(0xd83d))
        XCTAssertEqual(original.length, 7)
        XCTAssertEqual(original.character(at: 6), 0xd83d)
        let state = try state(["user.gitBranch": "cafe\u{301}",
                               "user.gitPushCount": "error",
                               "user.gitPullCount": ""])
        XCTAssertEqual(state.branch.map { Array($0.utf16) }, Array("cafe\u{301}".utf16))
        XCTAssertEqual(state.ahead, "error")
        XCTAssertEqual(state.behind, "")

        let odd = try self.state(["user.gitBranch": original])
        XCTAssertTrue((odd.value(forKey: "branch") as? NSString)?.isEqual(to: original as String) ?? false)
        XCTAssertEqual((odd.value(forKey: "branch") as? NSString)?.length, original.length)
    }

    func testDirectoryIsTheSessionID() throws {
        XCTAssertEqual(try state().directory, "(null)")
        XCTAssertEqual(try state([iTermVariableKeySessionID: "session-1"]).directory, "session-1")
    }

    func testCreationTimeIsNow() throws {
        let before = NSDate.it_timeSinceBoot()
        let state = try state()
        let after = NSDate.it_timeSinceBoot()
        XCTAssertGreaterThanOrEqual(state.creationTime, before)
        XCTAssertLessThanOrEqual(state.creationTime, after)
    }

    func testAgeIsTheTimeSinceCreation() {
        let state = iTermGitState()
        for offset in [100.0, 0.0, -100.0] {
            let before = NSDate.it_timeSinceBoot()
            state.creationTime = before - offset
            let age = state.age
            let after = NSDate.it_timeSinceBoot()
            // Allow for the rounding of the two subtractions.
            XCTAssertGreaterThanOrEqual(age, offset - 0.001)
            XCTAssertLessThanOrEqual(age, after - before + offset + 0.001)
        }
    }
}

final class iTermRemoteGitStateObserverTests: XCTestCase, iTermObject {
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    private final class Counter {
        var count = 0
    }

    func testBlockRunsOnceForAChangeOfEachVariable() {
        let scope = makeScope(owner: self)
        let counter = Counter()
        let observer = iTermRemoteGitStateObserver(scope: scope) {
            counter.count += 1
        }
        XCTAssertEqual(counter.count, 0)
        var expected = 0
        for (name, value) in Array(requiredVariables) + Array(optionalVariables) {
            // Being set, changed and unset are each a change.
            for newValue in [value, value + "0", nil] {
                scope.setValue(newValue, forVariableNamed: name)
                expected += 1
                XCTAssertEqual(counter.count, expected, "\(name) = \(newValue ?? "nil")")
            }
        }
        withExtendedLifetime(observer) {}
    }

    func testOtherVariablesAreNotObserved() {
        let scope = makeScope(owner: self)
        let counter = Counter()
        let observer = iTermRemoteGitStateObserver(scope: scope) {
            counter.count += 1
        }
        scope.setValue("x", forVariableNamed: "user.gitSomethingElse")
        scope.setValue("x", forVariableNamed: iTermVariableKeySessionID)
        XCTAssertEqual(counter.count, 0)
        scope.setValue("x", forVariableNamed: "user.gitBranch")
        XCTAssertEqual(counter.count, 1)
        withExtendedLifetime(observer) {}
    }

    func testReleasingTheObserverStopsCallsAndReleasesTheBlock() {
        let scope = makeScope(owner: self)
        var counter: Counter? = Counter()
        weak var weakCounter = counter
        var calls = 0
        weak var weakObserver: iTermRemoteGitStateObserver?
        autoreleasepool {
            var observer: iTermRemoteGitStateObserver?
            observer = iTermRemoteGitStateObserver(scope: scope) { [counter] in
                counter?.count += 1
                calls += 1
            }
            weakObserver = observer
            counter = nil
            autoreleasepool {
                _ = scope.setValue("a", forVariableNamed: "user.gitBranch")
            }
            XCTAssertEqual(calls, 1)
            XCTAssertNotNil(weakCounter, "The observer keeps its block while it lives")
            withExtendedLifetime(observer) {}
            observer = nil
        }
        XCTAssertNil(weakObserver)
        XCTAssertNil(weakCounter)
        scope.setValue("b", forVariableNamed: "user.gitBranch")
        XCTAssertEqual(calls, 1)
    }
}
