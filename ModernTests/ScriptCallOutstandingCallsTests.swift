//
//  ScriptCallOutstandingCallsTests.swift
//  ModernTests
//
//  iTermScriptFunctionCall keeps a call alive until it finishes. Restoring many sessions starts many calls
//  that look the same, such as each session evaluating its title, and letting go of one must not compare it
//  against every other outstanding call.
//

import XCTest
@testable import iTerm2SharedARC

@objc(iTermScriptCallOutstandingCallsTestTarget)
final class ScriptCallOutstandingCallsTestTarget: NSObject, iTermObject {
    private let scope = iTermVariableScope()
    private var registry: iTermBuiltInFunctions?
    private(set) var variables: iTermVariables!

    // The completions of calls that haven't finished, oldest first.
    var heldCompletions = [(Any?, Error?) -> Void]()
    var onHold: (() -> Void)?

    override init() {
        super.init()
        variables = iTermVariables(context: [], owner: self)
        scope.add(variables, toScopeNamed: nil)
        let registry = iTermBuiltInFunctions()
        let method = iTermBuiltInMethod(name: "hold",
                                        defaultValues: [:],
                                        types: [:],
                                        optionalArguments: Set(),
                                        context: [],
                                        sideEffectsPlaceholder: nil,
                                        target: self,
                                        action: #selector(hold(withCompletion:)))
        registry.register(method, namespace: "test")
        self.registry = registry
    }

    @objc func hold(withCompletion completion: @escaping (Any?, Error?) -> Void) {
        heldCompletions.append(completion)
        onHold?()
    }

    // MARK: - iTermObject

    func objectMethodRegistry() -> iTermBuiltInFunctions? { registry }
    func objectScope() -> iTermVariableScope? { scope }
}

final class ScriptCallOutstandingCallsTests: XCTestCase {
    // The variables index holds its values weakly, so the entry goes away with the target.
    private let receiver = "ScriptCallOutstandingCallsTests-" + UUID().uuidString
    private var target: ScriptCallOutstandingCallsTestTarget!

    override func setUp() {
        super.setUp()
        target = ScriptCallOutstandingCallsTestTarget()
        _ = target.variables.setValue(receiver, forVariableNamed: "id")
        target.variables.primaryKey = "id"
    }

    override func tearDown() {
        target = nil
        super.tearDown()
    }

    func testIdenticalCallsEachFinishWithoutComparingCalls() throws {
        let count = 20
        var results = [Int: String]()
        let finished = (0..<count).map { expectation(description: "call \($0) finished") }
        let held = expectation(description: "every call is waiting")
        held.expectedFulfillmentCount = count
        target.onHold = { held.fulfill() }
        var calls = [WeakCall]()
        let comparisons = try iTermScriptFunctionCall.countingComparisons {
            calls = startCalls(count: count, results: { results[$0] = $1 }, finished: finished)
            wait(for: [held], timeout: 30)
            XCTAssertEqual(target.heldCompletions.count, count)
            // Nothing in the test holds the calls, so they are alive only because they haven't finished.
            XCTAssertTrue(calls.allSatisfy { $0.call != nil })
            for (i, completion) in target.heldCompletions.enumerated() {
                completion("result \(i)", nil)
                wait(for: [finished[i]], timeout: 30)
            }
        }
        XCTAssertEqual(results, Dictionary(uniqueKeysWithValues: (0..<count).map { ($0, "result \($0)") }))
        XCTAssertEqual(comparisons, 0)

        // The finished calls are let go once nothing else holds them.
        autoreleasepool {
            target.heldCompletions.removeAll()
        }
        XCTAssertTrue(calls.allSatisfy { $0.call == nil })
    }

    private struct WeakCall {
        weak var call: iTermParsedExpression?
    }

    private func startCalls(count: Int,
                            results: @escaping (Int, String?) -> Void,
                            finished: [XCTestExpectation]) -> [WeakCall] {
        return (0..<count).map { i in
            autoreleasepool {
                let call = iTermScriptFunctionCall.callMethod("test.hold()",
                                                              receiver: receiver,
                                                              timeout: 30,
                                                              sideEffectsAllowed: true,
                                                              retainSelf: true) { value, error, _ in
                    XCTAssertNil(error)
                    results(i, value as? String)
                    finished[i].fulfill()
                }
                return WeakCall(call: call)
            }
        }
    }
}

private extension iTermScriptFunctionCall {
    private static var numberOfComparisons = 0

    /// Runs `body` and returns how many times any iTermScriptFunctionCall was compared with -isEqual:.
    static func countingComparisons(_ body: () -> Void) throws -> Int {
        numberOfComparisons = 0
        try withExchangedMethod(iTermScriptFunctionCall.self,
                                #selector(iTermScriptFunctionCall.isEqual(_:)),
                                #selector(iTermScriptFunctionCall.outstandingCallsTests_isEqual(_:)),
                                body)
        return numberOfComparisons
    }

    @objc dynamic func outstandingCallsTests_isEqual(_ object: Any?) -> Bool {
        Self.numberOfComparisons += 1
        // The implementations are exchanged while this runs, so this calls the original method.
        return outstandingCallsTests_isEqual(object)
    }
}
