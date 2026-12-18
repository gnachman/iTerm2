//
//  iTermSwiftyStringTests.swift
//  iTerm2 ModernTests
//
//  Characterization tests for iTermSwiftyString and the evaluators declared beside it:
//  iTermAnnotatingSwiftyString, iTermStrictSwiftyString, iTermExpressionObserver and
//  iTermSwiftyStringPlaceholder. They use
//  only the Objective-C interface, so they run unchanged against any reimplementation of these
//  classes.
//
//  The app uses these classes in a few distinct ways, and each has a test here: an evaluator made
//  with a format and an observer (badges, titles, background images, tab content), one whose format
//  changes after creation (session subtitles), one whose format lives in a variable (the session's
//  auto name), one that is evaluated again with a different scope each time a trigger matches
//  (SwiftyStringWithBackreferencesEvaluator), and reevaluation after a variable it read changes.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSwiftyStringTests: XCTestCase, iTermObject {
    private var variables: iTermVariables!
    private var scope: iTermVariableScope!
    // Every evaluator a test makes, so that tearDown can stop it observing variables.
    private var evaluators = [iTermGenericEvaluator]()

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    override func setUp() {
        super.setUp()
        variables = iTermVariables(context: [], owner: self)
        scope = iTermVariableScope()
        scope.add(variables, toScopeNamed: nil)
    }

    override func tearDown() {
        for evaluator in evaluators {
            evaluator.invalidate()
        }
        evaluators = []
        scope = nil
        variables = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func keep<T: iTermGenericEvaluator>(_ evaluator: T) -> T {
        evaluators.append(evaluator)
        return evaluator
    }

    private func makeScope(_ values: [String: Any]) -> (iTermVariableScope, iTermVariables) {
        let frame = iTermVariables(context: [], owner: self)
        let newScope = iTermVariableScope()
        newScope.add(frame, toScopeNamed: nil)
        for (name, value) in values {
            newScope.setValue(value, forVariableNamed: name)
        }
        return (newScope, frame)
    }

    // Runs the main run loop until `condition` holds, checking after every pass, and returns
    // whether it held within `timeout` seconds. Reevaluation after a change is scheduled on the
    // main queue, so the run loop must turn for it to happen. The timeout only bounds a failure.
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

    // Calls evaluateSynchronously(_:sideEffectsAllowed:with:completion:) and returns what the
    // completion received, or nil if the completion was not called before the method returned.
    // The completion's result is typed Any? so that this compiles whether the method declares its
    // result as a string or as any object.
    private func evaluateNow(_ swiftyString: iTermSwiftyString,
                             scope evaluationScope: iTermVariableScope?)
    -> (result: Any?, error: Error?, missing: Set<String>?)? {
        var received: (result: Any?, error: Error?, missing: Set<String>?)?
        let completion: (Any?, Error?, Set<String>?) -> Void = { result, error, missing in
            received = (result, error, missing)
        }
        swiftyString.evaluateSynchronously(true,
                                           sideEffectsAllowed: false,
                                           with: evaluationScope,
                                           completion: completion)
        return received
    }

    // MARK: - iTermSwiftyString

    func test_swiftyStringIsTheStringToEvaluate() {
        let swiftyString = keep(iTermSwiftyString(string: "a",
                                                  scope: scope,
                                                  sideEffectsAllowed: false,
                                                  observer: nil))
        XCTAssertEqual(swiftyString.swiftyString, "a")

        swiftyString.swiftyString = "b"
        XCTAssertEqual(swiftyString.stringToEvaluate, "b")
        XCTAssertEqual(swiftyString.swiftyString, "b")

        swiftyString.stringToEvaluate = "c"
        XCTAssertEqual(swiftyString.swiftyString, "c")
    }

    func test_initEvaluatesInterpolationSynchronously() {
        scope.setValue("1", forVariableNamed: "x")
        var observed = [String?]()
        let swiftyString = keep(iTermSwiftyString(string: #"a\(x)b"#,
                                                  scope: scope,
                                                  sideEffectsAllowed: false,
                                                  observer: { newValue, error in
            XCTAssertNil(error)
            observed.append(newValue as? String)
            return newValue
        }))
        // Nothing has turned the run loop, so this was computed during init.
        XCTAssertEqual(swiftyString.evaluatedString, "a1b")
        XCTAssertEqual(swiftyString.evaluationResult as? String, "a1b")
        XCTAssertEqual(observed, ["a1b"])
    }

    func test_undefinedVariableIsEmptyWithTheDefaultSetting() {
        // An undefined variable renders as an empty string only while this advanced setting has
        // its default value, which is true.
        XCTAssertTrue(iTermAdvancedSettingsModel.laxNilPolicyInInterpolatedStrings())
        var errors = [Error]()
        let swiftyString = keep(iTermSwiftyString(string: #"[\(bogus)]"#,
                                                  scope: scope,
                                                  sideEffectsAllowed: false,
                                                  observer: { newValue, error in
            if let error {
                errors.append(error)
            }
            return newValue
        }))
        XCTAssertEqual(swiftyString.evaluatedString, "[]")
        XCTAssertTrue(errors.isEmpty, "Unexpected errors: \(errors)")
    }

    func test_evaluateWithScopeCompletesSynchronouslyForALiteral() {
        let swiftyString = keep(iTermSwiftyString(string: "abc",
                                                  scope: nil,
                                                  sideEffectsAllowed: false,
                                                  observer: nil))
        let received = evaluateNow(swiftyString, scope: nil)
        XCTAssertNotNil(received, "The completion was not called synchronously")
        XCTAssertEqual(received?.result as? String, "abc")
        XCTAssertNil(received?.error)
        XCTAssertNil(received?.missing ?? nil)
    }

    // A trigger evaluates one cached evaluator again on every match, each time in a scope that
    // holds that match's capture groups; the scope given to the call is the one used.
    func test_evaluateWithScopeUsesTheGivenScope() {
        let swiftyString = keep(iTermSwiftyString(string: #"<\(y)>"#,
                                                  scope: scope,
                                                  sideEffectsAllowed: false,
                                                  observer: nil))
        let (otherScope, otherFrame) = makeScope(["y": "Z"])
        let received = evaluateNow(swiftyString, scope: otherScope)
        XCTAssertEqual(received?.result as? String, "<Z>")
        XCTAssertNil(received?.error)
        withExtendedLifetime(otherFrame) {}
    }

    func test_triggerBackreferencesEvaluateThroughSwiftyString() throws {
        let evaluator = SwiftyStringWithBackreferencesEvaluator(#"\(matches[1])!"#)
        let first = try evaluator.evaluate(additionalContext: ["matches": ["whole", "first"] as NSArray],
                                           scope: scope,
                                           owner: self,
                                           sideEffectsAllowed: false)
        XCTAssertEqual(first, "first!")
        let second = try evaluator.evaluate(additionalContext: ["matches": ["whole", "second"] as NSArray],
                                            scope: scope,
                                            owner: self,
                                            sideEffectsAllowed: false)
        XCTAssertEqual(second, "second!")
    }

    func test_variableChangeReevaluatesAndNotifiesTheObserver() {
        scope.setValue("1", forVariableNamed: "x")
        var observed = [String?]()
        let swiftyString = keep(iTermSwiftyString(string: #"<\(x)>"#,
                                                  scope: scope,
                                                  sideEffectsAllowed: false,
                                                  observer: { newValue, _ in
            observed.append(newValue as? String)
            return newValue
        }))
        XCTAssertEqual(swiftyString.evaluatedString, "<1>")

        scope.setValue("2", forVariableNamed: "x")
        XCTAssertTrue(spinMainRunLoop(timeout: 10) { swiftyString.evaluatedString == "<2>" },
                      "Evaluated string is \(String(describing: swiftyString.evaluatedString))")
        XCTAssertEqual(observed.last, "<2>")
    }

    // A session's subtitle evaluator is made with an empty format, which is then replaced.
    func test_settingSwiftyStringReevaluates() {
        scope.setValue("1", forVariableNamed: "x")
        var observed = [String?]()
        let swiftyString = keep(iTermSwiftyString(string: "",
                                                  scope: scope,
                                                  sideEffectsAllowed: false,
                                                  observer: { newValue, _ in
            observed.append(newValue as? String)
            return newValue
        }))
        XCTAssertEqual(swiftyString.evaluatedString, "")

        swiftyString.swiftyString = #"<\(x)>"#
        XCTAssertTrue(spinMainRunLoop(timeout: 10) { swiftyString.evaluatedString == "<1>" },
                      "Evaluated string is \(String(describing: swiftyString.evaluatedString))")
        XCTAssertEqual(observed.last, "<1>")
    }

    // A session's auto name is evaluated this way: the format is read from one variable and the
    // result is written to another.
    func test_sourcePathInitializerWritesTheDestination() {
        scope.setValue("1", forVariableNamed: "x")
        scope.setValue(#"a\(x)"#, forVariableNamed: "source")
        let swiftyString = keep(iTermSwiftyString(scope: scope,
                                                  sourcePath: "source",
                                                  destinationPath: "destination",
                                                  sideEffectsAllowed: false))
        XCTAssertEqual(swiftyString.swiftyString, #"a\(x)"#)
        XCTAssertEqual(swiftyString.evaluatedString, "a1")
        XCTAssertEqual(scope.value(forVariableName: "destination") as? String, "a1")

        scope.setValue(#"b\(x)"#, forVariableNamed: "source")
        XCTAssertTrue(spinMainRunLoop(timeout: 10) {
            scope.value(forVariableName: "destination") as? String == "b1"
        })
        XCTAssertEqual(swiftyString.swiftyString, #"b\(x)"#)
    }

    // MARK: - iTermAnnotatingSwiftyString

    func test_annotatingRendersUndefinedReferences() {
        scope.setValue("1", forVariableNamed: "x")
        let swiftyString = keep(iTermAnnotatingSwiftyString(string: #"\(x)[\(bogus)]"#,
                                                            scope: scope,
                                                            sideEffectsAllowed: false,
                                                            observer: nil))
        XCTAssertEqual(swiftyString.evaluatedString, "1[[undef: bogus]]")
    }

    // MARK: - iTermStrictSwiftyString

    func test_strictTreatsAnUndefinedReferenceAsAnError() {
        var errors = [Error]()
        let swiftyString = keep(iTermStrictSwiftyString(string: #"[\(bogus)]"#,
                                                        scope: scope,
                                                        sideEffectsAllowed: false,
                                                        observer: { newValue, error in
            if let error {
                errors.append(error)
            }
            return newValue
        }))
        XCTAssertNil(swiftyString.evaluatedString)
        XCTAssertNil(swiftyString.evaluationResult)
        XCTAssertFalse(errors.isEmpty)
    }

    func test_strictAllowsAnOptionalUndefinedReference() {
        var errors = [Error]()
        let swiftyString = keep(iTermStrictSwiftyString(string: #"[\(bogus?)]"#,
                                                        scope: scope,
                                                        sideEffectsAllowed: false,
                                                        observer: { newValue, error in
            if let error {
                errors.append(error)
            }
            return newValue
        }))
        XCTAssertEqual(swiftyString.evaluatedString, "[]")
        XCTAssertTrue(errors.isEmpty, "Unexpected errors: \(errors)")
    }

    // MARK: - iTermExpressionObserver

    func test_expressionObserverEvaluatesAnExpressionNotAnInterpolatedString() {
        scope.setValue(NSNumber(value: 3), forVariableNamed: "x")
        let observer = keep(iTermExpressionObserver(string: "x",
                                                    scope: scope,
                                                    sideEffectsAllowed: false,
                                                    observer: nil))
        XCTAssertEqual(observer.evaluationResult as? NSNumber, NSNumber(value: 3))
    }

    // MARK: - iTermSwiftyStringPlaceholder

    // The placeholder evaluates while its superclass initializes, before it has stored its string,
    // so it evaluates nothing.
    func test_placeholderStoresItsStringAndEvaluatesNothing() {
        let placeholder = keep(iTermSwiftyStringPlaceholder(string: #"x\(y)"#))
        XCTAssertEqual(placeholder.swiftyString, #"x\(y)"#)
        XCTAssertEqual(placeholder.stringToEvaluate, "")
        XCTAssertNil(placeholder.evaluationResult)
        XCTAssertNil(placeholder.evaluatedString)
    }

    func test_settingAPlaceholdersSwiftyStringChangesOnlyStringToEvaluate() {
        let placeholder = keep(iTermSwiftyStringPlaceholder(string: "original"))
        placeholder.swiftyString = "replacement"
        XCTAssertEqual(placeholder.stringToEvaluate, "replacement")
        XCTAssertEqual(placeholder.swiftyString, "original")
    }
}
