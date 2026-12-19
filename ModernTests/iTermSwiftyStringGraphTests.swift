//
//  iTermSwiftyStringGraphTests.swift
//  iTerm2 ModernTests
//
//  Characterization tests for iTermSwiftyStringGraph, the graph a session builds to find out
//  whether its interpolated strings (auto name, badge, tab title, window title) depend on each
//  other in a cycle. A vertex is a variable, identified by the frame of variables that holds it
//  and its name within that frame, so the same variable reached through two scopes is one vertex.
//  An edge runs from a variable to a variable whose value is computed from it.
//
//  The tests use only the Objective-C interface, so they run unchanged against any
//  reimplementation of the class.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSwiftyStringGraphTests: XCTestCase, iTermObject {
    // Every swifty string a test makes, so that tearDown can stop it observing variables.
    private var evaluators = [iTermGenericEvaluator]()

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    override func tearDown() {
        for evaluator in evaluators {
            evaluator.invalidate()
        }
        evaluators = []
        super.tearDown()
    }

    // MARK: - Helpers

    // A scope with one unnamed frame. A one-part name such as "x" then always resolves to that
    // frame, whether or not the variable has a value.
    private func makeScope() -> (scope: iTermVariableScope, frame: iTermVariables) {
        let frame = iTermVariables(context: [], owner: self)
        let scope = iTermVariableScope()
        scope.add(frame, toScopeNamed: nil)
        return (scope, frame)
    }

    // A swifty string evaluated in `scope`. Creating it evaluates it at once, which records the
    // variables it refers to in its `refs`.
    private func makeSwiftyString(_ string: String, scope: iTermVariableScope) -> iTermSwiftyString {
        let swiftyString = iTermSwiftyString(string: string,
                                             scope: scope,
                                             sideEffectsAllowed: false,
                                             observer: nil)
        evaluators.append(swiftyString)
        return swiftyString
    }

    private func refPaths(_ swiftyString: iTermSwiftyString) -> [String] {
        return swiftyString.refs.map { $0.path }
    }

    // MARK: - A new graph

    func test_newGraphHasNoCycle() {
        let graph = iTermSwiftyStringGraph()
        XCTAssertFalse(graph.containsCycle())
    }

    func test_scopePropertyIsNilBecauseNothingSetsIt() {
        // The class declares a scope property that it never assigns, so it always reads nil.
        // The test reads it through key-value coding, as Objective-C callers would, so that it
        // does not depend on whether Swift sees the property as optional.
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        graph.addEdge(fromPath: "a", toPath: "b", scope: scope)
        XCTAssertNil(graph.value(forKey: "scope"))
    }

    // MARK: - addEdgeFromPath:toPath:scope:

    func test_edgesBothWaysBetweenTwoPathsFormACycle() {
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        graph.addEdge(fromPath: "a", toPath: "b", scope: scope)
        XCTAssertFalse(graph.containsCycle())
        graph.addEdge(fromPath: "b", toPath: "a", scope: scope)
        XCTAssertTrue(graph.containsCycle())
    }

    func test_edgeFromAPathToItselfIsACycle() {
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        graph.addEdge(fromPath: "a", toPath: "a", scope: scope)
        XCTAssertTrue(graph.containsCycle())
    }

    func test_chainIsACycleOnlyOnceItCloses() {
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        graph.addEdge(fromPath: "a", toPath: "b", scope: scope)
        graph.addEdge(fromPath: "b", toPath: "c", scope: scope)
        XCTAssertFalse(graph.containsCycle())
        graph.addEdge(fromPath: "c", toPath: "a", scope: scope)
        XCTAssertTrue(graph.containsCycle())
        // Asking again gives the same answer.
        XCTAssertTrue(graph.containsCycle())
    }

    func test_diamondHasNoCycle() {
        // Two routes from a to d are not a cycle.
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        graph.addEdge(fromPath: "a", toPath: "b", scope: scope)
        graph.addEdge(fromPath: "a", toPath: "c", scope: scope)
        graph.addEdge(fromPath: "b", toPath: "d", scope: scope)
        graph.addEdge(fromPath: "c", toPath: "d", scope: scope)
        XCTAssertFalse(graph.containsCycle())
    }

    func test_cycleInOneOfTwoSeparateComponentsIsFound() {
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        graph.addEdge(fromPath: "a", toPath: "b", scope: scope)
        graph.addEdge(fromPath: "c", toPath: "d", scope: scope)
        graph.addEdge(fromPath: "d", toPath: "c", scope: scope)
        XCTAssertTrue(graph.containsCycle())
    }

    func test_pathsResolveInTheScopePassedWithThem() {
        // The same name in two scopes with different frames is two different variables.
        let graph = iTermSwiftyStringGraph()
        let (first, _) = makeScope()
        let (second, _) = makeScope()
        graph.addEdge(fromPath: "a", toPath: "b", scope: first)
        graph.addEdge(fromPath: "b", toPath: "a", scope: second)
        XCTAssertFalse(graph.containsCycle())
    }

    // MARK: - addSwiftyString:withFormatPath:evaluationPath:scope:

    func test_formatPathEqualToEvaluationPathIsACycle() {
        // The format edge runs from the format path to the evaluation path.
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        let swiftyString = makeSwiftyString("constant", scope: scope)
        XCTAssertEqual(refPaths(swiftyString), [])
        graph.add(swiftyString, withFormatPath: "x", evaluationPath: "x", scope: scope)
        XCTAssertTrue(graph.containsCycle())
    }

    func test_formatEdgeRunsFromFormatPathToEvaluationPath() {
        // An edge in the same direction as the format edge adds no cycle; one in the opposite
        // direction does.
        let (scope, _) = makeScope()
        let swiftyString = makeSwiftyString("constant", scope: scope)

        let sameWay = iTermSwiftyStringGraph()
        sameWay.add(swiftyString, withFormatPath: "f", evaluationPath: "e", scope: scope)
        sameWay.addEdge(fromPath: "f", toPath: "e", scope: scope)
        XCTAssertFalse(sameWay.containsCycle())

        let otherWay = iTermSwiftyStringGraph()
        otherWay.add(swiftyString, withFormatPath: "f", evaluationPath: "e", scope: scope)
        otherWay.addEdge(fromPath: "e", toPath: "f", scope: scope)
        XCTAssertTrue(otherWay.containsCycle())
    }

    func test_nilFormatPathAddsNoFormatEdge() {
        // With no format path only the references add edges, and a string with no references
        // adds none. The evaluation path is not used in place of a missing format path.
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        let swiftyString = makeSwiftyString("constant", scope: scope)
        graph.add(swiftyString, withFormatPath: nil, evaluationPath: "x", scope: scope)
        XCTAssertFalse(graph.containsCycle())
    }

    func test_referenceToTheEvaluatedVariableIsACycle() {
        // A string that refers to the variable its value is stored in depends on itself.
        let graph = iTermSwiftyStringGraph()
        let (scope, _) = makeScope()
        let swiftyString = makeSwiftyString(#"[\(x)]"#, scope: scope)
        XCTAssertEqual(refPaths(swiftyString), ["x"])
        graph.add(swiftyString, withFormatPath: nil, evaluationPath: "x", scope: scope)
        XCTAssertTrue(graph.containsCycle())
    }

    func test_referenceEdgeRunsFromReferenceToEvaluationPath() {
        let (scope, _) = makeScope()
        let swiftyString = makeSwiftyString(#"\(r)"#, scope: scope)
        XCTAssertEqual(refPaths(swiftyString), ["r"])

        let sameWay = iTermSwiftyStringGraph()
        sameWay.add(swiftyString, withFormatPath: nil, evaluationPath: "e", scope: scope)
        sameWay.addEdge(fromPath: "r", toPath: "e", scope: scope)
        XCTAssertFalse(sameWay.containsCycle())

        let otherWay = iTermSwiftyStringGraph()
        otherWay.add(swiftyString, withFormatPath: nil, evaluationPath: "e", scope: scope)
        otherWay.addEdge(fromPath: "e", toPath: "r", scope: scope)
        XCTAssertTrue(otherWay.containsCycle())
    }

    func test_everyReferenceAddsAnEdge() {
        let (scope, _) = makeScope()
        let swiftyString = makeSwiftyString(#"\(a)-\(b)"#, scope: scope)
        XCTAssertEqual(Set(refPaths(swiftyString)), Set(["a", "b"]))

        for name in ["a", "b"] {
            let graph = iTermSwiftyStringGraph()
            graph.add(swiftyString, withFormatPath: nil, evaluationPath: "e", scope: scope)
            graph.addEdge(fromPath: "e", toPath: name, scope: scope)
            XCTAssertTrue(graph.containsCycle(), "No edge from \(name)")
        }
    }

    func test_referencesResolveInTheStringsScopeAndEvaluationPathInTheGivenScope() {
        // The string refers to x in its own scope; its value goes to x in another scope with a
        // different frame. Those are different variables, so there is no cycle.
        let graph = iTermSwiftyStringGraph()
        let (stringScope, _) = makeScope()
        let (otherScope, _) = makeScope()
        let swiftyString = makeSwiftyString(#"\(x)"#, scope: stringScope)
        XCTAssertEqual(refPaths(swiftyString), ["x"])
        graph.add(swiftyString, withFormatPath: nil, evaluationPath: "x", scope: otherScope)
        XCTAssertFalse(graph.containsCycle())
    }

    func test_scopesThatShareAFrameDesignateTheSameVariable() {
        // The second scope also holds the string scope's frame, where x has a value, so x in
        // either scope is the same variable and the string depends on itself. This is how a
        // session's, tab's and window's strings, each in its own scope, are found to form a
        // cycle.
        let graph = iTermSwiftyStringGraph()
        let (stringScope, frame) = makeScope()
        stringScope.setValue("1", forVariableNamed: "x")
        let (otherScope, _) = makeScope()
        otherScope.add(frame, toScopeNamed: nil)
        let swiftyString = makeSwiftyString(#"\(x)"#, scope: stringScope)
        XCTAssertEqual(refPaths(swiftyString), ["x"])
        graph.add(swiftyString, withFormatPath: nil, evaluationPath: "x", scope: otherScope)
        XCTAssertTrue(graph.containsCycle())
    }

    func test_formatEdgeResolvesBothPathsInTheGivenScope() {
        // The format path and the evaluation path are both looked up in the scope passed in, not
        // in the string's own scope.
        let graph = iTermSwiftyStringGraph()
        let (stringScope, _) = makeScope()
        let (otherScope, _) = makeScope()
        let swiftyString = makeSwiftyString("constant", scope: stringScope)
        graph.add(swiftyString, withFormatPath: "f", evaluationPath: "e", scope: otherScope)
        graph.addEdge(fromPath: "e", toPath: "f", scope: otherScope)
        XCTAssertTrue(graph.containsCycle())
    }
}
