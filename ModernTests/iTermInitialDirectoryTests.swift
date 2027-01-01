//
//  iTermInitialDirectoryTests.swift
//  ModernTests
//
//  Characterization tests for iTermInitialDirectory, which decides the directory a new session
//  starts in (the home directory, the previous session's directory, or a custom directory given
//  as an interpolated string), and for its tmux methods, which turn that decision into the
//  new-window and split-window commands sent to tmux. The profile reads are tested in
//  iTermInitialDirectoryProfileTests.swift.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermInitialDirectoryTests: XCTestCase, iTermObject {
    private static let functionName = "iTermInitialDirectoryTestsValue"
    private var scope = iTermVariableScope()
    private var savedFunctions: Any?

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { scope }

    override func setUp() {
        super.setUp()
        scope = iTermVariableScope()
        scope.add(iTermVariables(context: [], owner: self), toScopeNamed: nil)

        // A function with side effects: when side effects are not allowed, the evaluator gives
        // its placeholder instead of calling it.
        savedFunctions = iTermBuiltInFunctions.sharedInstance().savedState()
        let function = iTermBuiltInFunction(name: Self.functionName,
                                            arguments: [:],
                                            optionalArguments: [],
                                            defaultValues: [:],
                                            context: [],
                                            sideEffectsPlaceholder: "placeholder") { _, completion in
            completion("called" as NSString, nil)
        }
        iTermBuiltInFunctions.sharedInstance().register(function, namespace: nil)
    }

    override func tearDown() {
        if let savedFunctions {
            iTermBuiltInFunctions.sharedInstance().restoreState(savedFunctions)
        }
        super.tearDown()
    }

    private func makeDirectory(_ mode: iTermInitialDirectoryMode, format: String? = nil) -> iTermInitialDirectory {
        let directory = iTermInitialDirectory()
        directory.mode = mode
        directory.customDirectoryFormat = format
        return directory
    }

    private struct Evaluation {
        var value: String?
        // Whether the completion ran before the method returned.
        var synchronous: Bool
    }

    private func evaluate(_ directory: iTermInitialDirectory,
                          oldPWD: String?,
                          substitutions: [String: String]? = nil) -> Evaluation {
        var returned = false
        var result: Evaluation?
        let done = expectation(description: "evaluated")
        directory.evaluate(withOldPWD: oldPWD, scope: scope, substitutions: substitutions) { value in
            XCTAssertNil(result, "The completion ran twice")
            result = Evaluation(value: value, synchronous: !returned)
            done.fulfill()
        }
        returned = true
        wait(for: [done], timeout: 60)
        return result ?? Evaluation(value: "no result", synchronous: false)
    }

    private func evaluateFormat(_ format: String?, escapingFunction: ((String?) -> String?)?) -> String? {
        var result: String?
        let done = expectation(description: "evaluated")
        iTermInitialDirectory.evaluateCustomDirectoryFormat(format,
                                                            scope: scope,
                                                            escapingFunction: escapingFunction) { value in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return result
    }

    // Runs one of the tmux methods, which calls `start` with a completion, and returns the command.
    private func tmuxCommand(_ start: (@escaping (String) -> Void) -> Void) -> String? {
        var result: String?
        let done = expectation(description: "command")
        start { command in
            result = command
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return result
    }

    private func newWindowCommand(_ directory: iTermInitialDirectory,
                                  session: NSNumber? = nil,
                                  recyclingSupported: Bool = true) -> String? {
        tmuxCommand { completion in
            directory.tmuxNewWindowCommand(inSessionNumber: session,
                                           recyclingSupported: recyclingSupported,
                                           scope: scope,
                                           completion: completion)
        }
    }

    private func newWindowDirectoryArgument(format: String?) -> String? {
        let command = newWindowCommand(makeDirectory(.custom, format: format))
        let prefix = "new-window -PF '#{window_id}'"
        guard let command, command.hasPrefix(prefix) else {
            XCTFail("Unexpected command \(String(describing: command))")
            return nil
        }
        return String(command.dropFirst(prefix.count))
    }

    // MARK: - evaluateWithOldPWD:scope:substitutions:completion:

    func testHomeIsHomeDirectorySynchronously() {
        let evaluation = evaluate(makeDirectory(.home, format: "/ignored"), oldPWD: "/old")
        XCTAssertEqual(evaluation.value, NSHomeDirectory())
        XCTAssertTrue(evaluation.synchronous)
    }

    func testRecycleIsOldPWDSynchronously() {
        let evaluation = evaluate(makeDirectory(.recycle, format: "/ignored"), oldPWD: "~/old dir/")
        XCTAssertEqual(evaluation.value, "~/old dir/")
        XCTAssertTrue(evaluation.synchronous)
    }

    func testRecycleKeepsEmptyOldPWD() {
        XCTAssertEqual(evaluate(makeDirectory(.recycle, format: "/fallback"), oldPWD: "").value, "")
    }

    // With no previous directory, Recycle goes on to evaluate the custom directory format.
    func testRecycleWithoutOldPWDEvaluatesCustomFormat() {
        XCTAssertEqual(evaluate(makeDirectory(.recycle, format: "/fallback/$$X$$"),
                                oldPWD: nil,
                                substitutions: ["$$X$$": "y"]).value,
                       "/fallback/y")
        XCTAssertNil(evaluate(makeDirectory(.recycle), oldPWD: nil).value)
    }

    func testCustomLiteralIsUnchanged() {
        let path = "~/a b/e\u{0301}/#S/"
        let evaluation = evaluate(makeDirectory(.custom, format: path), oldPWD: "/old")
        XCTAssertEqual(evaluation.value.map { Array($0.utf16) }, Array(path.utf16))
    }

    func testCustomEmptyFormatIsEmpty() {
        XCTAssertEqual(evaluate(makeDirectory(.custom, format: ""), oldPWD: "/old").value, "")
    }

    func testCustomWithoutFormatIsNil() {
        XCTAssertNil(evaluate(makeDirectory(.custom), oldPWD: "/old").value)
    }

    // Values of expressions are not escaped for evaluateWithOldPWD.
    func testCustomExpressionIsEvaluatedInScope() {
        scope.setValue("a#(b)'c", forVariableNamed: "mypath")
        XCTAssertEqual(evaluate(makeDirectory(.custom, format: #"/x/\(mypath)/"#), oldPWD: "/old").value,
                       "/x/a#(b)'c/")
    }

    func testCustomExpressionErrorIsNil() {
        XCTAssertNil(evaluate(makeDirectory(.custom, format: #"/x/\(1 +)"#), oldPWD: "/old").value)
    }

    // Substitutions are made in the format before it is evaluated, with their values escaped so
    // that they are taken literally even inside an expression's string literal.
    func testSubstitutionsAreMadeBeforeEvaluation() {
        XCTAssertEqual(evaluate(makeDirectory(.custom, format: #"/h/$$USER$$/\("q$$USER$$")"#),
                                oldPWD: nil,
                                substitutions: ["$$USER$$": #"b"o\(b)"#]).value,
                       #"/h/b"o\(b)/qb"o\(b)"#)
    }

    func testEvaluationCanHaveSideEffects() {
        XCTAssertEqual(evaluate(makeDirectory(.custom, format: #"/d/\(\#(Self.functionName)())"#),
                                oldPWD: nil).value,
                       "/d/called")
    }

    // The first result is kept and given again, synchronously, whatever changed since.
    func testRecycleResultIsKept() {
        let directory = makeDirectory(.recycle)
        XCTAssertEqual(evaluate(directory, oldPWD: "/first").value, "/first")
        directory.mode = .home
        let second = evaluate(directory, oldPWD: "/second")
        XCTAssertEqual(second.value, "/first")
        XCTAssertTrue(second.synchronous)
    }

    func testCustomResultIsKept() {
        scope.setValue("a", forVariableNamed: "mypath")
        let directory = makeDirectory(.custom, format: #"/\(mypath)"#)
        XCTAssertEqual(evaluate(directory, oldPWD: nil).value, "/a")
        scope.setValue("b", forVariableNamed: "mypath")
        let second = evaluate(directory, oldPWD: nil)
        XCTAssertEqual(second.value, "/a")
        XCTAssertTrue(second.synchronous)
    }

    func testNilResultIsNotKept() {
        let directory = makeDirectory(.custom)
        XCTAssertNil(evaluate(directory, oldPWD: nil).value)
        directory.customDirectoryFormat = "/later"
        XCTAssertEqual(evaluate(directory, oldPWD: nil).value, "/later")
    }

    // MARK: - evaluateCustomDirectoryFormat:scope:escapingFunction:completion:

    func testEscapingFunctionAppliesToExpressionValuesOnly() {
        scope.setValue("v", forVariableNamed: "mypath")
        let bracket: (String?) -> String? = { value in value.map { "[" + $0 + "]" } }
        XCTAssertEqual(evaluateFormat(#"#lit/\(mypath)/\("s")/\(1 == 1 ? mypath : mypath)"#, escapingFunction: bracket),
                       "#lit/[v]/[s]/[v]")
    }

    func testWithoutEscapingFunctionValuesAreUnchanged() {
        scope.setValue("#(id)", forVariableNamed: "mypath")
        XCTAssertEqual(evaluateFormat(#"#lit/\(mypath)"#, escapingFunction: nil), "#lit/#(id)")
    }

    func testFormatEvaluationCanHaveSideEffects() {
        XCTAssertEqual(evaluateFormat(#"/\(\#(Self.functionName)())"#, escapingFunction: nil), "/called")
    }

    func testNilFormatIsNil() {
        XCTAssertNil(evaluateFormat(nil, escapingFunction: { $0 }))
    }

    // MARK: - tmux commands

    func testNewWindowForHomeHasNoDirectory() {
        XCTAssertEqual(newWindowCommand(makeDirectory(.home, format: "/ignored")), "new-window -PF '#{window_id}'")
    }

    func testNewWindowInSessionTargetsIt() {
        XCTAssertEqual(newWindowCommand(makeDirectory(.home), session: 7),
                       #"new-window -PF '#{window_id}' -a -t "$7:+""#)
    }

    // The session number is read as a C int, which keeps its low 32 bits.
    func testSessionNumberKeepsLow32Bits() {
        XCTAssertEqual(newWindowCommand(makeDirectory(.home), session: NSNumber(value: 4_294_967_301 as Int64)),
                       #"new-window -PF '#{window_id}' -a -t "$5:+""#)
    }

    func testRecycleUsesPaneCurrentPathWhenSupported() {
        XCTAssertEqual(newWindowCommand(makeDirectory(.recycle), recyclingSupported: true),
                       "new-window -PF '#{window_id}' -c '#{pane_current_path}'")
        XCTAssertEqual(newWindowCommand(makeDirectory(.recycle), recyclingSupported: false),
                       "new-window -PF '#{window_id}'")
    }

    func testNewWindowWithoutSessionQuotesCustomDirectory() {
        let directory = makeDirectory(.custom, format: "/a'b c")
        let command = tmuxCommand { completion in
            directory.tmuxNewWindowCommandRecyclingSupported(true, scope: scope, completion: completion)
        }
        XCTAssertEqual(command, #"new-window -PF '#{window_id}' -c '/a'"'"'b c'"#)
    }

    func testSplitVertically() {
        let directory = makeDirectory(.custom, format: "/x y")
        let command = tmuxCommand { completion in
            directory.tmuxSplitWindowCommand(3, vertically: true, recyclingSupported: true, scope: scope, completion: completion)
        }
        XCTAssertEqual(command, #"split-window -h -t "%3" -c '/x y'"#)
    }

    func testSplitHorizontally() {
        let command = tmuxCommand { completion in
            makeDirectory(.home).tmuxSplitWindowCommand(-1, vertically: false, recyclingSupported: true, scope: scope, completion: completion)
        }
        XCTAssertEqual(command, #"split-window -v -t "%-1""#)
    }

    // tmux expands formats in the directory. Those written in the setting are kept, but an
    // expression's value is escaped so that tmux takes it literally.
    func testExpressionValuesInDirectoryEscapeTmuxFormats() {
        scope.setValue("#(id)", forVariableNamed: "mypath")
        XCTAssertEqual(newWindowDirectoryArgument(format: #"#S/\(mypath)"#), " -c '#S/##(id)'")
    }

    // A # just before an expression is paired so that it cannot join the value to make a format.
    func testHashBeforeExpressionIsPaired() {
        scope.setValue("(id)", forVariableNamed: "mypath")
        XCTAssertEqual(newWindowDirectoryArgument(format: #"#S/issue#\(mypath)"#), " -c '#S/issue##(id)'")
        XCTAssertEqual(newWindowDirectoryArgument(format: #"#S/issue##\(mypath)"#), " -c '#S/issue##(id)'")
        XCTAssertEqual(newWindowDirectoryArgument(format: #"#\(mypath)"#), " -c '##(id)'")
    }

    // A directory that may not call functions is not trusted, so even its literal formats are escaped.
    func testUntrustedDirectoryIsEscapedWhole() {
        scope.setValue("x", forVariableNamed: "mypath")
        let format = iTermExpressionParser.untrustedDirectory(#"#{pane_current_path}/\(mypath)"#)
        XCTAssertEqual(newWindowDirectoryArgument(format: format), " -c '##{pane_current_path}/x'")
    }

    func testUntrustedDirectoryThatFailsHasNoDirectory() {
        let format = iTermExpressionParser.untrustedDirectory(#"#S/\(1 +)"#)
        XCTAssertEqual(newWindowDirectoryArgument(format: format), "")
    }

    func testCustomDirectoryThatFailsHasNoDirectory() {
        XCTAssertEqual(newWindowDirectoryArgument(format: #"/\(1 +)"#), "")
    }

    func testTmuxDirectoryCanHaveSideEffects() {
        XCTAssertEqual(newWindowDirectoryArgument(format: #"/d/\(\#(Self.functionName)())"#), " -c '/d/called'")
    }
}
