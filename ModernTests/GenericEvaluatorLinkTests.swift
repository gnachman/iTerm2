//
//  GenericEvaluatorLinkTests.swift
//  ModernTests
//
//  An evaluator replaces its variable references on every reevaluation. The
//  references it drops must leave the variables' link tables, or every change
//  to a variable walks an ever-growing table (issue 13266).
//

import XCTest
@testable import iTerm2SharedARC

final class GenericEvaluatorLinkTests: XCTestCase, iTermObject {
    private var variables: iTermVariables!
    private var scope: iTermVariableScope!
    private var swiftyString: iTermSwiftyString?
    private var pending: (expected: String, expectation: XCTestExpectation)?

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    override func setUp() {
        super.setUp()
        variables = iTermVariables(context: .session, owner: self)
        scope = iTermVariableScope()
        scope.add(variables, toScopeNamed: nil)
    }

    override func tearDown() {
        swiftyString?.invalidate()
        swiftyString = nil
        scope = nil
        variables = nil
        super.tearDown()
    }

    private func makeSwiftyString(_ format: String) {
        swiftyString = iTermSwiftyString(string: format,
                                         scope: scope,
                                         sideEffectsAllowed: false) { [weak self] newValue, _ in
            if let pending = self?.pending, (newValue as? String) == pending.expected {
                self?.pending = nil
                pending.expectation.fulfill()
            }
            return newValue
        }
    }

    // Sets x and waits until the evaluator has reevaluated with the new value.
    private func setX(_ value: Int, expected: String) {
        let done = expectation(description: "evaluated \(expected)")
        pending = (expected, done)
        scope.setValue("\(value)", forVariableNamed: "x")
        // Generous, so a slow machine doesn't fail the test.
        wait(for: [done], timeout: 30)
    }

    func testReevaluationDoesNotAccumulateResolvedLinks() {
        scope.setValue("start", forVariableNamed: "x")
        makeSwiftyString("\\(x)")
        for i in 0..<50 {
            setX(i, expected: "\(i)")
        }
        XCTAssertEqual(variables.numberOfLinkSlotsForName(forTesting: "x"), 1)
    }

    func testReevaluationDoesNotAccumulateUnresolvedLinks() {
        scope.setValue("start", forVariableNamed: "x")
        makeSwiftyString("\\(x)\\(missing)")
        for i in 0..<50 {
            setX(i, expected: "\(i)")
        }
        XCTAssertEqual(variables.numberOfLinkSlotsForName(forTesting: "missing"), 1)
    }

    func testInvalidateRemovesLinks() {
        scope.setValue("start", forVariableNamed: "x")
        makeSwiftyString("\\(x)\\(missing)")
        setX(1, expected: "1")
        swiftyString?.invalidate()
        XCTAssertEqual(variables.numberOfLinkSlotsForName(forTesting: "x"), 0)
        XCTAssertEqual(variables.numberOfLinkSlotsForName(forTesting: "missing"), 0)
    }

    func testStillUpdatesAfterManyChanges() {
        scope.setValue("start", forVariableNamed: "x")
        makeSwiftyString("<\\(x)>")
        for i in 0..<20 {
            setX(i, expected: "<\(i)>")
        }
        setX(999, expected: "<999>")
        XCTAssertEqual(swiftyString?.evaluationResult as? String, "<999>")
    }

    func testDefiningAPreviouslyMissingVariableUpdates() {
        scope.setValue("start", forVariableNamed: "x")
        makeSwiftyString("\\(x)/\\(later)")
        setX(1, expected: "1/")
        let done = expectation(description: "later defined")
        pending = ("1/now", done)
        scope.setValue("now", forVariableNamed: "later")
        wait(for: [done], timeout: 30)
        XCTAssertEqual(variables.numberOfLinkSlotsForName(forTesting: "later"), 1)
    }
}
