//
//  iTermSwiftyString.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/12/18.
//

import Foundation

/// Represents a string with interpolated components like `foo\(f())bar`. Nested interpolation is
/// supported.
@objc(iTermSwiftyString)
class iTermSwiftyString: iTermGenericEvaluator {
    /// The interpolated string. It is stored by the superclass as `stringToEvaluate`. Setting it
    /// to a different string schedules a reevaluation.
    @objc var swiftyString: String {
        get {
            stringToEvaluate
        }
        set {
            it_betaAssert(Thread.isMainThread, "A swifty string's state belongs to the main thread")
            stringToEvaluate = newValue
        }
    }

    /// The most recent result of evaluation, or nil when there has been none or it failed. An
    /// interpolated string always evaluates to a string, so no result of another type reaches
    /// this.
    @objc var evaluatedString: String? {
        evaluationResult as? String
    }

    /// The interpolated string that `expressionEvaluator(using:)` evaluates. It is nil only while
    /// an `iTermSwiftyStringPlaceholder` is initializing, because the superclass evaluates during
    /// its initializer, before the placeholder has stored its string; nil evaluates to nothing.
    var interpolatedStringForEvaluation: String? {
        swiftyString
    }

    override func expressionEvaluator(using scope: iTermVariableScope?) -> iTermExpressionEvaluator {
        it_betaAssert(Thread.isMainThread, "A swifty string is evaluated on the main thread")
        return iTermExpressionEvaluator(interpolatedString: interpolatedStringForEvaluation,
                                        scope: scope)
    }

    /// The result passed to the completion is a string or nil, because this class and its
    /// subclasses evaluate an interpolated string. It is typed `Any?` because an override must
    /// take exactly the closure type of the method it overrides.
    override func evaluateSynchronously(_ synchronously: Bool,
                                        sideEffectsAllowed: Bool,
                                        with scope: iTermVariableScope?,
                                        completion: @escaping (Any?, Error?, Set<String>?) -> Void) {
        it_betaAssert(Thread.isMainThread, "A swifty string is evaluated on the main thread")
        super.evaluateSynchronously(synchronously,
                                    sideEffectsAllowed: sideEffectsAllowed,
                                    with: scope,
                                    completion: completion)
    }
}

/// Like `iTermSwiftyString`, but references to undefined variables render inline as
/// “[undef: <path>]” rather than silently evaluating to an empty string. This makes typos and
/// unavailable variables obvious when authoring interpolated strings (for example in the
/// Interpolated String status bar component).
@objc(iTermAnnotatingSwiftyString)
class iTermAnnotatingSwiftyString: iTermSwiftyString {
    override func expressionEvaluator(using scope: iTermVariableScope?) -> iTermExpressionEvaluator {
        it_betaAssert(Thread.isMainThread, "A swifty string is evaluated on the main thread")
        return iTermExpressionEvaluator(interpolatedString: swiftyString,
                                        scope: scope,
                                        annotateUndefinedVariables: true)
    }
}

/// Like `iTermSwiftyString`, but a reference to an undefined variable is an evaluation error
/// regardless of the laxNilPolicyInInterpolatedStrings advanced setting. Use it where a typo
/// should be reported rather than rendered as an empty string. Write `name?` to allow an
/// undefined value.
@objc(iTermStrictSwiftyString)
class iTermStrictSwiftyString: iTermSwiftyString {
    override func expressionEvaluator(using scope: iTermVariableScope?) -> iTermExpressionEvaluator {
        it_betaAssert(Thread.isMainThread, "A swifty string is evaluated on the main thread")
        return iTermExpressionEvaluator(strictInterpolatedString: swiftyString, scope: scope)
    }
}

/// Evaluates its string as an expression rather than as an interpolated string, so the result
/// can be any value an expression produces, such as a number.
@objc(iTermExpressionObserver)
class iTermExpressionObserver: iTermGenericEvaluator {
    override func expressionEvaluator(using scope: iTermVariableScope?) -> iTermExpressionEvaluator {
        it_betaAssert(Thread.isMainThread, "An expression observer is evaluated on the main thread")
        return iTermExpressionEvaluator(expressionString: stringToEvaluate, scope: scope)
    }
}

/// Holds a swifty string for display, as the status bar setup does, with no scope and no side
/// effects. It evaluates nothing while it is being made, because the superclass evaluates during
/// its initializer, before the placeholder has stored its string. Setting `swiftyString` changes
/// only `stringToEvaluate`, and the getter keeps returning the string the placeholder was made
/// with. The reevaluation that the setter schedules evaluates that original string with no scope.
@objc(iTermSwiftyStringPlaceholder)
class iTermSwiftyStringPlaceholder: iTermSwiftyString {
    /// The string the placeholder was made with. It is nil only during `init`, while the
    /// superclass's initializer runs its evaluations.
    private var string: String?

    @objc(initWithString:)
    init(string swiftyString: String) {
        super.init(string: "",
                   scope: nil,
                   sideEffectsAllowed: false,
                   observer: { newValue, _ in newValue })
        string = swiftyString
    }

    /// A Swift override of a read-write property must also be read-write, so the setter forwards
    /// to the superclass's, which sets `stringToEvaluate`.
    override var swiftyString: String {
        get {
            string ?? ""
        }
        set {
            super.swiftyString = newValue
        }
    }

    override var interpolatedStringForEvaluation: String? {
        string == nil ? nil : swiftyString
    }
}
