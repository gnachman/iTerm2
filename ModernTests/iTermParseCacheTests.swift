//
//  iTermParseCacheTests.swift
//  ModernTests
//
//  The expression parser stores variable values in the tree it returns, so a
//  cached parse is only correct while the variables it read are unchanged. These
//  tests pin that down: a cached parse is reused when the inputs match, never when
//  they differ, and a cache hit records the same dependencies a parse would.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermParseCacheTests: XCTestCase, iTermObject {
    private var savedBIFs: Any?
    private var scope: iTermVariableScope!
    private var cache: iTermParseCache!

    override func setUp() {
        super.setUp()
        savedBIFs = iTermBuiltInFunctions.sharedInstance().savedState()
        let echo = iTermBuiltInFunction(
            name: "echo",
            arguments: ["x": NSString.self],
            optionalArguments: [],
            defaultValues: [:],
            context: [],
            sideEffectsPlaceholder: nil
        ) { parameters, completion in
            completion(parameters["x"] as? NSString, nil)
        }
        iTermBuiltInFunctions.sharedInstance().register(echo, namespace: nil)

        scope = iTermVariableScope()
        scope.add(iTermVariables(context: [], owner: self), toScopeNamed: nil)
        cache = iTermParseCache(maxEntriesPerInvocation: 8)
    }

    override func tearDown() {
        if let saved = savedBIFs {
            iTermBuiltInFunctions.sharedInstance().restoreState(saved)
        }
        super.tearDown()
    }

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    /// Evaluates the cached parse of `invocation` synchronously and returns its value.
    private func evaluate(_ invocation: String, in scope: iTermVariableScope) -> String? {
        guard let expression = cache.parsedFunctionCall(invocation: invocation, scope: scope) else {
            XCTFail("expected a cacheable function call")
            return nil
        }
        XCTAssertEqual(expression.expressionType, .functionCall)
        var result: String?
        let evaluator = iTermExpressionEvaluator(parsedExpression: expression,
                                                 invocation: invocation,
                                                 scope: scope)
        evaluator.evaluate(withTimeout: 0, sideEffectsAllowed: false) { evaluator in
            result = evaluator.value as? String
        }
        return result
    }

    func testReusedParseSeesCurrentValue() {
        scope.setValue("one", forVariableNamed: "name")
        XCTAssertEqual(evaluate("echo(x: name)", in: scope), "one")

        scope.setValue("two", forVariableNamed: "name")
        XCTAssertEqual(evaluate("echo(x: name)", in: scope), "two",
                       "a parse holding the old value must not be reused")

        scope.setValue("one", forVariableNamed: "name")
        XCTAssertEqual(evaluate("echo(x: name)", in: scope), "one")
    }

    func testCacheHitReturnsAFreshCall() {
        scope.setValue("one", forVariableNamed: "name")
        let first = cache.parsedFunctionCall(invocation: "echo(x: name)", scope: scope)
        let second = cache.parsedFunctionCall(invocation: "echo(x: name)", scope: scope)
        XCTAssertNotNil(first?.functionCall)
        XCTAssertNotNil(second?.functionCall)
        XCTAssertFalse(first?.functionCall === second?.functionCall,
                       "each use gets its own call object, so evaluation state is not shared")
    }

    func testTwoScopesWithDifferentValuesGetTheirOwnParse() {
        let other = iTermVariableScope()
        other.add(iTermVariables(context: [], owner: self), toScopeNamed: nil)
        scope.setValue("a", forVariableNamed: "name")
        other.setValue("b", forVariableNamed: "name")

        XCTAssertEqual(evaluate("echo(x: name)", in: scope), "a")
        XCTAssertEqual(evaluate("echo(x: name)", in: other), "b")
        XCTAssertEqual(evaluate("echo(x: name)", in: scope), "a")
    }

    func testCacheHitRecordsDependencies() {
        scope.setValue("one", forVariableNamed: "name")
        _ = cache.parsedFunctionCall(invocation: "echo(x: name)", scope: scope)

        let recorder = scope.recordingCopy()
        _ = cache.parsedFunctionCall(invocation: "echo(x: name)", scope: recorder)
        let paths = (recorder.recordedReferences ?? []).map { $0.path }
        XCTAssertEqual(paths, ["name"],
                       "a hit must leave the same dependencies on a recording scope as a parse")
    }

    func testPlaceholderScopeIsNotCached() {
        XCTAssertNil(cache.parsedFunctionCall(invocation: "echo(x: name)",
                                              scope: iTermVariablePlaceholderScope()))
    }

    func testNestedCallIsParsedEveryTime() {
        scope.setValue("one", forVariableNamed: "name")
        let first = cache.parsedFunctionCall(invocation: "echo(x: echo(x: name))", scope: scope)
        let second = cache.parsedFunctionCall(invocation: "echo(x: echo(x: name))", scope: scope)
        XCTAssertNotNil(first)
        XCTAssertFalse(first?.functionCall === second?.functionCall)
        XCTAssertEqual(evaluate("echo(x: echo(x: name))", in: scope), "one")
    }
}
