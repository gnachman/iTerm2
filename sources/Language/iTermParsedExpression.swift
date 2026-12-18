//
//  iTermParsedExpression.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/1/19.
//

import Foundation

// Stands in for an array lookup (path[index]) when the parser is asked for a
// syntax tree instead of values.
@objc(iTermExpressionParserArrayDereferencePlaceholder)
class iTermExpressionParserArrayDereferencePlaceholder: NSObject, iTermExpressionParserPlaceholder {
    @objc let path: String

    // Nil only for an instance made with -init, which no code does.
    @objc let indexExpression: Subexpression?

    @objc(initWithPath:indexExpression:)
    init(path: String, indexExpression: Subexpression) {
        self.path = path
        self.indexExpression = indexExpression
    }

    // An instance made this way has an empty path and no index expression.
    override init() {
        path = ""
        indexExpression = nil
    }

    @objc func expressionType() -> iTermParsedExpressionType {
        return .arrayLookup
    }
}

// Stands in for a variable reference when the parser is asked for a syntax
// tree instead of values.
@objc(iTermExpressionParserVariableReferencePlaceholder)
class iTermExpressionParserVariableReferencePlaceholder: NSObject, iTermExpressionParserPlaceholder {
    @objc let path: String

    @objc(initWithPath:)
    init(path: String) {
        self.path = path
    }

    // An instance made this way has an empty path.
    override init() {
        path = ""
    }

    @objc func expressionType() -> iTermParsedExpressionType {
        return .variableReference
    }
}

// One node of a parsed expression: a type, the object that the type
// describes, and an optional flag. An expression made from a variable's value
// also keeps the error to report if that value turns out to be missing.
@objc(iTermParsedExpression)
class iTermParsedExpression: NSObject {
    // Only one of the typed getters below is valid, the one this type names.
    @objc let expressionType: iTermParsedExpressionType

    // The object that the typed getters return. It is nil for a Nil
    // expression. It is the very object the initializer was given, not a
    // bridged copy, because callers print its class name and return it as an
    // evaluation result.
    @objc let object: Any?

    @objc var optional: Bool

    // The reason to give when a Nil expression made from a variable's value
    // has to become an error. Nil for every other expression.
    private let fallbackError: String?

    @objc(initWithExpressionType:object:optional:fallbackError:)
    init(expressionType: iTermParsedExpressionType,
         object: Any?,
         optional: Bool,
         fallbackError: String?) {
        self.expressionType = expressionType
        self.object = object
        self.optional = optional
        self.fallbackError = fallbackError
    }

    // A Nil expression with no fallback error.
    override convenience init() {
        self.init(expressionType: .nil, object: nil, optional: false, fallbackError: nil)
    }

    // Exposed for the parser to construct the null literal expression.
    @objc(initWithExpressionType:object:optional:)
    convenience init(expressionType: iTermParsedExpressionType, object: Any?, optional: Bool) {
        self.init(expressionType: expressionType, object: object, optional: optional, fallbackError: nil)
    }

    // Required so that parsedString(_:) can make an instance of the class it
    // is sent to.
    @objc(initWithString:)
    required convenience init(string: String?) {
        self.init(expressionType: .string, object: string, optional: false, fallbackError: nil)
    }

    @objc(parsedString:)
    class func parsedString(_ string: String) -> Self {
        return Self(string: string)
    }

    @objc(initWithSubexpression:)
    convenience init(subexpression: Subexpression) {
        self.init(expressionType: .subexpression, object: subexpression, optional: false, fallbackError: nil)
    }

    @objc(initWithFunctionCall:)
    convenience init(functionCall: iTermScriptFunctionCall) {
        self.init(expressionType: .functionCall, object: functionCall, optional: false, fallbackError: nil)
    }

    @objc(initWithFunctionCalls:)
    convenience init(functionCalls: [iTermScriptFunctionCall]) {
        self.init(expressionType: .functionCalls, object: functionCalls, optional: false, fallbackError: nil)
    }

    @objc(initWithErrorCode:reason:)
    convenience init(errorCode code: Int32, reason localizedDescription: String?) {
        self.init(expressionType: .error,
                  object: Self.parserError(code: code, reason: localizedDescription),
                  optional: false,
                  fallbackError: nil)
    }

    // Object may be a string, a number or an array. If it is nil, a Nil
    // expression is created, which becomes an error with the given reason if
    // it is deoptionalized while not optional. If it is of some other class,
    // an error expression with the given reason is created. Every result
    // keeps the reason as its fallback error.
    @objc(initWithObject:errorReason:)
    convenience init(object: Any?, errorReason: String) {
        guard let object else {
            self.init(expressionType: .nil, object: nil, optional: false, fallbackError: errorReason)
            return
        }
        if object is NSString {
            self.init(expressionType: .string, object: object, optional: false, fallbackError: errorReason)
        } else if let number = object as? NSNumber {
            self.init(expressionType: .subexpression,
                      object: Subexpression(number: number),
                      optional: false,
                      fallbackError: errorReason)
        } else if object is NSArray {
            self.init(expressionType: .arrayOfValues, object: object, optional: false, fallbackError: errorReason)
        } else {
            self.init(expressionType: .error,
                      object: Self.parserError(code: 7, reason: errorReason),
                      optional: false,
                      fallbackError: errorReason)
        }
    }

    @objc(initWithIndirectValue:)
    convenience init(indirectValue: IndirectValue) {
        self.init(expressionType: .indirectValue, object: indirectValue, optional: false, fallbackError: nil)
    }

    // Like init(object:errorReason:) with a reason that names the object's
    // class, but always optional. A nil object gives an optional Nil
    // expression with no fallback error.
    @objc(initWithOptionalObject:)
    convenience init(optionalObject object: Any?) {
        if let object {
            let className = NSStringFromClass(type(of: object as AnyObject))
            let format = NSLocalizedString("ParsedExpression.InvalidType",
                                           value: "Invalid type: %@",
                                           comment: "Error when an object has an unsupported type; placeholder is the class")
            self.init(object: object, errorReason: String(format: format, className))
        } else {
            self.init()
        }
        self.optional = true
    }

    @objc(initWithError:)
    convenience init(error: NSError) {
        self.init(expressionType: .error, object: error, optional: false, fallbackError: nil)
    }

    @objc(initWithInterpolatedStringParts:)
    convenience init(interpolatedStringParts parts: [iTermParsedExpression]) {
        self.init(expressionType: .interpolatedString, object: parts, optional: false, fallbackError: nil)
    }

    @objc(initWithArrayOfExpressions:)
    convenience init(arrayOf array: [iTermParsedExpression]) {
        self.init(expressionType: .arrayOfExpressions, object: array, optional: false, fallbackError: nil)
    }

    @objc(initWithArrayOfValues:)
    convenience init(arrayOfValues array: [Any]) {
        self.init(expressionType: .arrayOfValues, object: array, optional: false, fallbackError: nil)
    }

    // The type comes from the placeholder.
    @objc(initWithPlaceholder:optional:)
    convenience init(placeholder: iTermExpressionParserPlaceholder, optional: Bool) {
        self.init(expressionType: placeholder.expressionType(),
                  object: placeholder,
                  optional: optional,
                  fallbackError: nil)
    }

    @objc(initWithReference:)
    convenience init(reference: iTermVariableReference<AnyObject>) {
        self.init(expressionType: .reference, object: reference, optional: false, fallbackError: nil)
    }

    private static func parserError(code: Int32, reason: String?) -> NSError {
        let description = reason ?? NSLocalizedString("ParsedExpression.UnknownError",
                                                      value: "Unknown error",
                                                      comment: "Fallback error description when none is provided")
        return NSError(domain: "com.iterm2.parser",
                       code: numericCast(code),
                       userInfo: [NSLocalizedDescriptionKey: description])
    }

    // MARK: - Typed getters

    // Each getter stops the program when the stored object is not of the
    // getter's kind, because a caller that reads the wrong getter has
    // misread the expression's type.

    @objc var arrayOfValues: [Any] {
        guard let array = object as? [Any] else {
            it_fatalError("arrayOfValues of an expression of type \(expressionType.rawValue)")
        }
        return array
    }

    @objc var arrayOfExpressions: [iTermParsedExpression] {
        guard let array = object as? [iTermParsedExpression] else {
            it_fatalError("arrayOfExpressions of an expression of type \(expressionType.rawValue)")
        }
        return array
    }

    @objc var string: String {
        guard let string = object as? String else {
            it_fatalError("string of an expression of type \(expressionType.rawValue)")
        }
        return string
    }

    @objc private func reference() -> iTermVariableReference<AnyObject> {
        guard let reference = object as? iTermVariableReference<AnyObject> else {
            it_fatalError("reference of an expression of type \(expressionType.rawValue)")
        }
        return reference
    }

    @objc private func number() -> NSNumber {
        guard let number = object as? NSNumber else {
            it_fatalError("number of an expression of type \(expressionType.rawValue)")
        }
        return number
    }

    @objc var error: NSError {
        guard let error = object as? NSError else {
            it_fatalError("error of an expression of type \(expressionType.rawValue)")
        }
        return error
    }

    @objc var subexpression: Subexpression {
        guard let subexpression = object as? Subexpression else {
            it_fatalError("subexpression of an expression of type \(expressionType.rawValue)")
        }
        return subexpression
    }

    @objc var functionCall: iTermScriptFunctionCall {
        guard let functionCall = object as? iTermScriptFunctionCall else {
            it_fatalError("functionCall of an expression of type \(expressionType.rawValue)")
        }
        return functionCall
    }

    @objc var functionCalls: [iTermScriptFunctionCall] {
        guard let functionCalls = object as? [iTermScriptFunctionCall] else {
            it_fatalError("functionCalls of an expression of type \(expressionType.rawValue)")
        }
        return functionCalls
    }

    @objc var interpolatedStringParts: [iTermParsedExpression] {
        guard let parts = object as? [iTermParsedExpression] else {
            it_fatalError("interpolatedStringParts of an expression of type \(expressionType.rawValue)")
        }
        return parts
    }

    @objc var placeholder: iTermExpressionParserPlaceholder {
        guard let placeholder = object as? iTermExpressionParserPlaceholder else {
            it_fatalError("placeholder of an expression of type \(expressionType.rawValue)")
        }
        return placeholder
    }

    // Always nil: no initializer sets it. An indirect value expression keeps
    // its value in `object` instead.
    @objc var indirectValue: IndirectValue? {
        return nil
    }

    // MARK: - NSObject

    override var description: String {
        var value: String?
        switch expressionType {
        case .interpolatedString:
            value = interpolatedStringParts.map { $0.description }.joined()
        case .functionCall:
            value = functionCall.description
        case .functionCalls:
            value = functionCalls.map { $0.description }.joined(separator: "; ")
        case .nil:
            value = "nil"
        case .error:
            value = error.description
        case .subexpression:
            value = subexpression.description
        case .reference:
            value = reference().path
        case .string:
            value = string
        case .arrayOfExpressions, .arrayOfValues:
            // The elements are described as Objective-C objects, so a number
            // made from a Boolean prints as 1, not as true.
            let elements = (object as? NSArray)?.map { String(describing: $0 as AnyObject) }
            value = "[ \(elements?.joined(separator: " ") ?? "(null)") ]"
        case .indirectValue:
            return indirectValue?.description ?? ""
        case .arrayLookup:
            guard let lookup = placeholder as? iTermExpressionParserArrayDereferencePlaceholder else {
                it_fatalError("The placeholder of an array lookup is a \(type(of: placeholder))")
            }
            let index = lookup.indexExpression.map { $0.description } ?? "(null)"
            return "\(lookup.path)[\(index)]"
        case .variableReference:
            return placeholder.path
        @unknown default:
            break
        }
        if self.optional {
            value = value.map { $0 + "?" }
        }
        return "<Expr \(value ?? "(null)")>"
    }

    // Equal when the other object is any kind of iTermParsedExpression with
    // an equal object, the same type and the same optional flag. There is no
    // matching hash, so equal expressions keep different hashes.
    override func isEqual(_ other: Any?) -> Bool {
        guard let other = other as? iTermParsedExpression else {
            return false
        }
        return (Self.objectsAreEqual(object, other.object) &&
                expressionType == other.expressionType &&
                optional == other.optional)
    }

    // Two objects are equal when both are nil, when they are the same
    // object, or when the first says it is equal to the second.
    private static func objectsAreEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        guard let lhs else {
            return rhs == nil
        }
        guard let left = lhs as? NSObjectProtocol else {
            return false
        }
        if let rhs, left === (rhs as AnyObject) {
            return true
        }
        return left.isEqual(rhs)
    }

    // MARK: - Queries and copies

    @objc func containsAnyFunctionCall() -> Bool {
        switch expressionType {
        case .functionCall, .functionCalls:
            return true
        case .nil, .error, .reference, .string, .arrayOfValues, .variableReference, .arrayLookup:
            return false
        case .subexpression:
            return subexpression.containsAnyFunctionCall
        case .indirectValue:
            return indirectValue?.containsAnyFunctionCall ?? false
        case .arrayOfExpressions:
            return arrayOfExpressions.contains { $0.containsAnyFunctionCall() }
        case .interpolatedString:
            return interpolatedStringParts.contains { $0.containsAnyFunctionCall() }
        @unknown default:
            it_fatalError("Unknown expression type \(expressionType.rawValue)")
        }
    }

    @objc func optionalized() -> iTermParsedExpression {
        return iTermParsedExpression(expressionType: expressionType,
                                     object: object,
                                     optional: true,
                                     fallbackError: fallbackError)
    }

    @objc func deoptionalized() -> iTermParsedExpression {
        // A Nil expression with a fallback error that is not explicitly
        // optional becomes an error expression. Explicitly optional
        // expressions (the user wrote var?) stay Nil so they can take part in
        // null comparisons and ternaries.
        if expressionType == .nil, let fallbackError, !optional {
            return iTermParsedExpression(errorCode: 7, reason: fallbackError)
        }
        // Only Nil expressions keep the optional flag, because asSubexpression
        // depends on it: an optional Nil (the user wrote var?) gives a null
        // Subexpression for comparisons, while a Nil that is not optional (a
        // bare undefined variable) gives nil, which causes a "nil operand"
        // error. For every other type the flag has no effect, so it is
        // cleared.
        let keepOptional = expressionType == .nil && optional
        return iTermParsedExpression(expressionType: expressionType,
                                     object: object,
                                     optional: keepOptional,
                                     fallbackError: fallbackError)
    }

    // Returns a Subexpression for types that can take part in binary
    // operations: Subexpression, FunctionCall, String, IndirectValue, and Nil
    // (when optional or the null literal). Returns nil for other types and
    // for bare undefined variables, whose callers report an error.
    @objc func asSubexpression() -> Subexpression? {
        switch expressionType {
        case .subexpression:
            return subexpression
        case .functionCall:
            // The function is called at evaluation time and its result is
            // checked to be a number then.
            return Subexpression(functionCall: functionCall)
        case .string:
            return Subexpression(stringLiteral: string)
        case .nil:
            // A Nil with no fallback error is the null literal, which is
            // valid in comparisons. A Nil with a fallback error that is
            // optional is an undefined variable the user marked with ?, which
            // is null in comparisons. A Nil with a fallback error that is not
            // optional is a bare undefined variable, which is an error.
            if fallbackError == nil || optional {
                return Subexpression(nullValue: ())
            }
            return nil
        case .indirectValue:
            return indirectValue.map { Subexpression(indirectValue: $0) }
        default:
            return nil
        }
    }
}
