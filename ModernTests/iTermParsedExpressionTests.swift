//
//  iTermParsedExpressionTests.swift
//  ModernTests
//
//  Characterization tests for iTermParsedExpression and the two parser
//  placeholder classes. An iTermParsedExpression is one node of a parsed
//  expression: a type, the object that the type describes, an optional flag,
//  and, for an expression built from a variable's value, the error to report
//  if the value turns out to be missing. The tests use only the Objective-C
//  visible interface. Calls that pass nil to the initializers, and a mutable
//  string passed to a placeholder's path, are in
//  iTermParsedExpressionNilArgumentTests.m.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermParsedExpressionTests: XCTestCase {
    private struct WrongExpressionType: Error {}

    // A subclass, to show that equality accepts any kind of iTermParsedExpression
    // and that +parsedString: makes an instance of the class it is sent to.
    private class ParsedExpressionSubclass: iTermParsedExpression {}

    // The owner of the variables that the parser tests look up.
    private class Owner: NSObject, iTermObject {
        func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
        func objectScope() -> iTermVariableScope? { nil }
    }
    private let owner = Owner()

    // MARK: - Helpers

    // Reads the stored object by key-value coding. `object` is nil for a Nil
    // expression. Key-value coding returns the stored instance itself, so the
    // identity checks below compare the very object that was passed in.
    private func storedObject(_ expression: iTermParsedExpression) -> AnyObject? {
        return expression.value(forKey: "object") as AnyObject?
    }

    // Fails and throws when the type is not the expected one, so that a test
    // stops before it reads a typed getter, which aborts when the stored object
    // is of the wrong class.
    private func requireType(_ expression: iTermParsedExpression,
                             _ expected: iTermParsedExpressionType,
                             file: StaticString = #filePath,
                             line: UInt = #line) throws {
        guard expression.expressionType == expected else {
            XCTFail("Expected type \(expected.rawValue), got \(expression.expressionType.rawValue)",
                    file: file,
                    line: line)
            throw WrongExpressionType()
        }
    }

    // A function call parsed from text, since iTermScriptFunctionCall has no
    // public way to set its name.
    private func functionCall(_ invocation: String) throws -> iTermScriptFunctionCall {
        let parser = try XCTUnwrap(iTermExpressionParser.callParser())
        let parsed = try XCTUnwrap(parser.parse(invocation, scope: iTermVariableScope()))
        try requireType(parsed, .functionCall)
        return parsed.functionCall
    }

    private func scopeWithVariables() -> iTermVariableScope {
        let scope = iTermVariableScope()
        scope.add(iTermVariables(context: [], owner: owner), toScopeNamed: nil)
        return scope
    }

    private func parse(_ text: String, scope: iTermVariableScope) throws -> iTermParsedExpression {
        let parser = try XCTUnwrap(iTermExpressionParser.expressionParser())
        return try XCTUnwrap(parser.parse(text, scope: scope))
    }

    // MARK: - The enum

    // The planned move of this enum to its own header must keep every value,
    // because the values are compiled into the Objective-C callers and
    // printed in an evaluator error.
    func testExpressionTypeRawValues() {
        XCTAssertEqual(iTermParsedExpressionType.nil.rawValue, 0)
        XCTAssertEqual(iTermParsedExpressionType.arrayOfExpressions.rawValue, 1)
        XCTAssertEqual(iTermParsedExpressionType.arrayOfValues.rawValue, 2)
        XCTAssertEqual(iTermParsedExpressionType.string.rawValue, 3)
        XCTAssertEqual(iTermParsedExpressionType.subexpression.rawValue, 4)
        XCTAssertEqual(iTermParsedExpressionType.functionCall.rawValue, 5)
        XCTAssertEqual(iTermParsedExpressionType.error.rawValue, 6)
        XCTAssertEqual(iTermParsedExpressionType.interpolatedString.rawValue, 7)
        XCTAssertEqual(iTermParsedExpressionType.reference.rawValue, 8)
        XCTAssertEqual(iTermParsedExpressionType.indirectValue.rawValue, 9)
        XCTAssertEqual(iTermParsedExpressionType.variableReference.rawValue, 10)
        XCTAssertEqual(iTermParsedExpressionType.arrayLookup.rawValue, 11)
        XCTAssertEqual(iTermParsedExpressionType.functionCalls.rawValue, 12)
    }

    // MARK: - Initializers

    func testInitWithString() throws {
        let expression = iTermParsedExpression(string: "hello")
        try requireType(expression, .string)
        XCTAssertEqual(expression.string, "hello")
        XCTAssertEqual(storedObject(expression) as? String, "hello")
        XCTAssertFalse(expression.optional)
    }

    func testParsedStringMakesAStringExpression() throws {
        let expression = iTermParsedExpression.parsedString("hello")
        try requireType(expression, .string)
        XCTAssertEqual(expression.string, "hello")
        XCTAssertFalse(expression.optional)
    }

    // +parsedString: allocates the class it is sent to.
    func testParsedStringMakesAnInstanceOfTheReceivingClass() {
        let expression = ParsedExpressionSubclass.parsedString("hello")
        XCTAssertTrue(type(of: expression) == ParsedExpressionSubclass.self)
        XCTAssertEqual(expression.expressionType, .string)
    }

    func testInitWithSubexpression() throws {
        let subexpression = Subexpression(number: 5)
        let expression = iTermParsedExpression(subexpression: subexpression)
        try requireType(expression, .subexpression)
        XCTAssertTrue(expression.subexpression === subexpression)
        XCTAssertTrue(storedObject(expression) === subexpression)
        XCTAssertFalse(expression.optional)
    }

    func testInitWithFunctionCall() throws {
        let call = try functionCall("f()")
        let expression = iTermParsedExpression(functionCall: call)
        try requireType(expression, .functionCall)
        XCTAssertTrue(expression.functionCall === call)
        XCTAssertTrue(storedObject(expression) === call)
        XCTAssertFalse(expression.optional)
    }

    func testInitWithFunctionCalls() throws {
        let first = try functionCall("f()")
        let second = try functionCall("g()")
        let expression = iTermParsedExpression(functionCalls: [first, second])
        try requireType(expression, .functionCalls)
        XCTAssertEqual(expression.functionCalls.count, 2)
        XCTAssertTrue(expression.functionCalls[0] === first)
        XCTAssertTrue(expression.functionCalls[1] === second)
        XCTAssertFalse(expression.optional)
    }

    func testInitWithErrorCodeMakesAParserError() throws {
        let expression = iTermParsedExpression(errorCode: 7, reason: "Something went wrong")
        try requireType(expression, .error)
        let error = expression.error as NSError
        XCTAssertEqual(error.domain, "com.iterm2.parser")
        XCTAssertEqual(error.code, 7)
        XCTAssertEqual(error.localizedDescription, "Something went wrong")
        XCTAssertTrue(storedObject(expression) === error)
        XCTAssertFalse(expression.optional)
    }

    // The code is an int, which NSError widens to NSInteger with its sign.
    func testInitWithErrorCodeKeepsExtremeCodes() throws {
        let negative = iTermParsedExpression(errorCode: -1, reason: "r")
        try requireType(negative, .error)
        XCTAssertEqual((negative.error as NSError).code, -1)

        let largest = iTermParsedExpression(errorCode: Int32.max, reason: "r")
        try requireType(largest, .error)
        XCTAssertEqual((largest.error as NSError).code, Int(Int32.max))

        let smallest = iTermParsedExpression(errorCode: Int32.min, reason: "r")
        try requireType(smallest, .error)
        XCTAssertEqual((smallest.error as NSError).code, Int(Int32.min))
    }

    func testInitWithError() throws {
        let error = NSError(domain: "test.domain", code: 42, userInfo: nil)
        let expression = iTermParsedExpression(error: error)
        try requireType(expression, .error)
        XCTAssertTrue((expression.error as NSError) === error)
        XCTAssertTrue(storedObject(expression) === error)
        XCTAssertFalse(expression.optional)
    }

    func testInitWithIndirectValueStoresTheValueButItsGetterReturnsNil() throws {
        let indirectValue = IndirectValue(path: "a.b")
        let expression = iTermParsedExpression(indirectValue: indirectValue)
        try requireType(expression, .indirectValue)
        XCTAssertTrue(storedObject(expression) === indirectValue)
        // The getter reads a separate variable that nothing ever sets.
        XCTAssertNil(expression.value(forKey: "indirectValue"))
        XCTAssertFalse(expression.optional)
    }

    func testInitWithInterpolatedStringParts() throws {
        let parts = [iTermParsedExpression(string: "a"), iTermParsedExpression(string: "b")]
        let expression = iTermParsedExpression(interpolatedStringParts: parts)
        try requireType(expression, .interpolatedString)
        XCTAssertEqual(expression.interpolatedStringParts.count, 2)
        XCTAssertTrue(expression.interpolatedStringParts[0] === parts[0])
        XCTAssertTrue(expression.interpolatedStringParts[1] === parts[1])
        XCTAssertFalse(expression.optional)
    }

    func testInitWithArrayOfExpressions() throws {
        let elements = [iTermParsedExpression(string: "a"), iTermParsedExpression(string: "b")]
        let expression = iTermParsedExpression(arrayOf: elements)
        try requireType(expression, .arrayOfExpressions)
        XCTAssertEqual(expression.arrayOfExpressions.count, 2)
        XCTAssertTrue(expression.arrayOfExpressions[0] === elements[0])
        XCTAssertTrue(expression.arrayOfExpressions[1] === elements[1])
        XCTAssertFalse(expression.optional)
    }

    func testInitWithArrayOfValues() throws {
        let expression = iTermParsedExpression(arrayOfValues: [1, "two"])
        try requireType(expression, .arrayOfValues)
        XCTAssertEqual(expression.arrayOfValues as NSArray, [1, "two"] as NSArray)
        XCTAssertFalse(expression.optional)
    }

    func testInitWithReference() throws {
        let reference = iTermVariableReference<AnyObject>(path: "x.y", vendor: iTermVariableScope())
        let expression = iTermParsedExpression(reference: reference)
        try requireType(expression, .reference)
        XCTAssertTrue(storedObject(expression) === reference)
        XCTAssertFalse(expression.optional)
    }

    // The type comes from the placeholder.
    func testInitWithVariableReferencePlaceholder() throws {
        let placeholder = iTermExpressionParserVariableReferencePlaceholder(path: "a.b")
        let expression = iTermParsedExpression(placeholder: placeholder, optional: true)
        try requireType(expression, .variableReference)
        XCTAssertTrue(expression.placeholder === placeholder)
        XCTAssertTrue(storedObject(expression) === placeholder)
        XCTAssertTrue(expression.optional)
    }

    func testInitWithArrayDereferencePlaceholder() throws {
        let placeholder = iTermExpressionParserArrayDereferencePlaceholder(path: "a.b",
                                                                          indexExpression: Subexpression(number: 2))
        let expression = iTermParsedExpression(placeholder: placeholder, optional: false)
        try requireType(expression, .arrayLookup)
        XCTAssertTrue(expression.placeholder === placeholder)
        XCTAssertFalse(expression.optional)
    }

    func testInitWithExpressionTypeObjectOptional() throws {
        let expression = iTermParsedExpression(expressionType: .string, object: "s", optional: true)
        try requireType(expression, .string)
        XCTAssertEqual(expression.string, "s")
        XCTAssertTrue(expression.optional)

        let nullLiteral = iTermParsedExpression(expressionType: .nil, object: nil, optional: false)
        try requireType(nullLiteral, .nil)
        XCTAssertNil(storedObject(nullLiteral))
        XCTAssertFalse(nullLiteral.optional)
    }

    // NSObject's -init is inherited and makes a Nil expression with no
    // fallback error.
    func testPlainInitMakesANilExpression() throws {
        let expression = iTermParsedExpression()
        try requireType(expression, .nil)
        XCTAssertNil(storedObject(expression))
        XCTAssertFalse(expression.optional)
        XCTAssertEqual(expression.deoptionalized().expressionType, .nil)
    }

    func testOptionalIsWritable() {
        let expression = iTermParsedExpression(string: "s")
        expression.optional = true
        XCTAssertTrue(expression.optional)
        expression.optional = false
        XCTAssertFalse(expression.optional)
    }

    // MARK: - initWithObject:errorReason:

    // A string subclass is still a string, and the object is the one passed
    // in, not a copy or a bridged value.
    func testInitWithObjectKeepsAStringSubclassAsIs() throws {
        let string = NSMutableString(string: "mutable")
        let expression = iTermParsedExpression(object: string, errorReason: "reason")
        try requireType(expression, .string)
        XCTAssertTrue(storedObject(expression) === string)
        XCTAssertEqual(expression.string, "mutable")
        XCTAssertFalse(expression.optional)
    }

    func testInitWithObjectWrapsANumberInASubexpression() throws {
        let expression = iTermParsedExpression(object: NSNumber(value: 5), errorReason: "reason")
        try requireType(expression, .subexpression)
        XCTAssertEqual(expression.subexpression.description, "<Subexpression 5>")
        XCTAssertFalse(expression.optional)
    }

    // An array subclass is still an array of values, and the object is the
    // very array that was passed in.
    func testInitWithObjectKeepsAMutableArrayAsIs() throws {
        let array = NSMutableArray(array: [1, "two"])
        let expression = iTermParsedExpression(object: array, errorReason: "reason")
        try requireType(expression, .arrayOfValues)
        XCTAssertTrue(storedObject(expression) === array)
        XCTAssertFalse(expression.optional)
    }

    func testInitWithObjectOfAnotherClassIsErrorSevenWithTheReason() throws {
        let expression = iTermParsedExpression(object: ["key": "value"] as NSDictionary,
                                               errorReason: "Not supported")
        try requireType(expression, .error)
        let error = expression.error as NSError
        XCTAssertEqual(error.domain, "com.iterm2.parser")
        XCTAssertEqual(error.code, 7)
        XCTAssertEqual(error.localizedDescription, "Not supported")
        XCTAssertFalse(expression.optional)
    }

    // A nil object gives a Nil expression that remembers the reason, which
    // deoptionalized turns into an error.
    func testInitWithNilObjectIsNilAndKeepsTheReason() throws {
        let expression = iTermParsedExpression(object: nil, errorReason: "Undefined")
        try requireType(expression, .nil)
        XCTAssertNil(storedObject(expression))
        XCTAssertFalse(expression.optional)

        let deoptionalized = expression.deoptionalized()
        try requireType(deoptionalized, .error)
        let error = deoptionalized.error as NSError
        XCTAssertEqual(error.domain, "com.iterm2.parser")
        XCTAssertEqual(error.code, 7)
        XCTAssertEqual(error.localizedDescription, "Undefined")
    }

    // MARK: - initWithOptionalObject:

    func testInitWithOptionalObjectString() throws {
        let string = NSMutableString(string: "s")
        let expression = iTermParsedExpression(optionalObject: string)
        try requireType(expression, .string)
        XCTAssertTrue(storedObject(expression) === string)
        XCTAssertTrue(expression.optional)
    }

    func testInitWithOptionalObjectNumber() throws {
        let expression = iTermParsedExpression(optionalObject: NSNumber(value: 3))
        try requireType(expression, .subexpression)
        XCTAssertEqual(expression.subexpression.description, "<Subexpression 3>")
        XCTAssertTrue(expression.optional)
    }

    func testInitWithOptionalObjectArray() throws {
        let array = NSMutableArray(array: [1])
        let expression = iTermParsedExpression(optionalObject: array)
        try requireType(expression, .arrayOfValues)
        XCTAssertTrue(storedObject(expression) === array)
        XCTAssertTrue(expression.optional)
    }

    // The reason names the object's Objective-C class.
    func testInitWithOptionalObjectOfAnotherClassNamesTheClass() throws {
        let expression = iTermParsedExpression(optionalObject: NSObject())
        try requireType(expression, .error)
        let error = expression.error as NSError
        XCTAssertEqual(error.domain, "com.iterm2.parser")
        XCTAssertEqual(error.code, 7)
        XCTAssertEqual(error.localizedDescription, "Invalid type: NSObject")
        XCTAssertTrue(expression.optional)
    }

    func testInitWithOptionalObjectDictionaryNamesItsClass() throws {
        let dictionary = ["key": "value"] as NSDictionary
        let expression = iTermParsedExpression(optionalObject: dictionary)
        try requireType(expression, .error)
        let className = NSStringFromClass(type(of: dictionary))
        XCTAssertEqual((expression.error as NSError).localizedDescription, "Invalid type: \(className)")
        XCTAssertTrue(expression.optional)
    }

    // MARK: - optionalized and deoptionalized

    func testOptionalizedCopiesWithOptionalSet() throws {
        let original = iTermParsedExpression(string: "s")
        let optionalized = original.optionalized()
        XCTAssertFalse(optionalized === original)
        try requireType(optionalized, .string)
        XCTAssertTrue(storedObject(optionalized) === storedObject(original))
        XCTAssertTrue(optionalized.optional)
        XCTAssertFalse(original.optional)
    }

    // The copy keeps the reason for a missing value.
    func testOptionalizedKeepsTheFallbackError() throws {
        let optionalized = iTermParsedExpression(object: nil, errorReason: "Undefined").optionalized()
        try requireType(optionalized, .nil)
        XCTAssertTrue(optionalized.optional)
        optionalized.optional = false
        let deoptionalized = optionalized.deoptionalized()
        try requireType(deoptionalized, .error)
        XCTAssertEqual((deoptionalized.error as NSError).localizedDescription, "Undefined")
    }

    func testDeoptionalizedNilWithoutFallbackStaysNil() throws {
        let expression = iTermParsedExpression(expressionType: .nil, object: nil, optional: false)
        let deoptionalized = expression.deoptionalized()
        XCTAssertFalse(deoptionalized === expression)
        try requireType(deoptionalized, .nil)
        XCTAssertFalse(deoptionalized.optional)
    }

    // An optional Nil stays an optional Nil and keeps its reason.
    func testDeoptionalizedOptionalNilWithFallbackStaysOptionalNil() throws {
        let expression = iTermParsedExpression(object: nil, errorReason: "Undefined").optionalized()
        let deoptionalized = expression.deoptionalized()
        try requireType(deoptionalized, .nil)
        XCTAssertTrue(deoptionalized.optional)

        deoptionalized.optional = false
        let again = deoptionalized.deoptionalized()
        try requireType(again, .error)
        XCTAssertEqual((again.error as NSError).localizedDescription, "Undefined")
    }

    // Every other type loses the optional flag.
    func testDeoptionalizedClearsOptionalOnOtherTypes() throws {
        let string = NSMutableString(string: "s")
        let expression = iTermParsedExpression(expressionType: .string, object: string, optional: true)
        let deoptionalized = expression.deoptionalized()
        XCTAssertFalse(deoptionalized === expression)
        try requireType(deoptionalized, .string)
        XCTAssertTrue(storedObject(deoptionalized) === string)
        XCTAssertFalse(deoptionalized.optional)
    }

    // MARK: - asSubexpression

    func testAsSubexpressionOfASubexpressionIsTheSameObject() {
        let subexpression = Subexpression(number: 5)
        let expression = iTermParsedExpression(subexpression: subexpression)
        XCTAssertTrue(expression.asSubexpression() === subexpression)
    }

    func testAsSubexpressionWrapsAFunctionCall() throws {
        let call = try functionCall("f()")
        let subexpression = try XCTUnwrap(iTermParsedExpression(functionCall: call).asSubexpression())
        XCTAssertEqual(subexpression.description, "<Subexpression <Func f()>>")
        XCTAssertTrue(subexpression.containsAnyFunctionCall)
    }

    func testAsSubexpressionWrapsAString() throws {
        let subexpression = try XCTUnwrap(iTermParsedExpression(string: "abc").asSubexpression())
        XCTAssertEqual(subexpression.description, "<Subexpression \"abc\">")
    }

    // The null literal has no fallback error.
    func testAsSubexpressionOfTheNullLiteralIsNull() throws {
        let expression = iTermParsedExpression(expressionType: .nil, object: nil, optional: false)
        let subexpression = try XCTUnwrap(expression.asSubexpression())
        XCTAssertEqual(subexpression.description, "<Subexpression null>")
    }

    // An undefined variable written with a trailing question mark.
    func testAsSubexpressionOfAnOptionalUndefinedVariableIsNull() throws {
        let expression = iTermParsedExpression(object: nil, errorReason: "Undefined").optionalized()
        let subexpression = try XCTUnwrap(expression.asSubexpression())
        XCTAssertEqual(subexpression.description, "<Subexpression null>")
    }

    // A bare undefined variable has no subexpression, so the caller reports
    // an error.
    func testAsSubexpressionOfABareUndefinedVariableIsNil() {
        let expression = iTermParsedExpression(object: nil, errorReason: "Undefined")
        XCTAssertNil(expression.asSubexpression())
    }

    func testAsSubexpressionOfOtherTypesIsNil() throws {
        let call = try functionCall("f()")
        let others: [iTermParsedExpression] = [
            iTermParsedExpression(errorCode: 1, reason: "r"),
            iTermParsedExpression(reference: iTermVariableReference<AnyObject>(path: "x",
                                                                               vendor: iTermVariableScope())),
            iTermParsedExpression(arrayOfValues: [1]),
            iTermParsedExpression(arrayOf: [iTermParsedExpression(string: "a")]),
            iTermParsedExpression(interpolatedStringParts: [iTermParsedExpression(string: "a")]),
            iTermParsedExpression(functionCalls: [call]),
            iTermParsedExpression(placeholder: iTermExpressionParserVariableReferencePlaceholder(path: "p"),
                                  optional: false),
            iTermParsedExpression(placeholder: iTermExpressionParserArrayDereferencePlaceholder(path: "p",
                                                                                               indexExpression: Subexpression(number: 0)),
                                  optional: false),
        ]
        for expression in others {
            XCTAssertNil(expression.asSubexpression(), "type \(expression.expressionType.rawValue)")
        }
    }

    // MARK: - containsAnyFunctionCall

    func testContainsAnyFunctionCallForCalls() throws {
        let call = try functionCall("f()")
        XCTAssertTrue(iTermParsedExpression(functionCall: call).containsAnyFunctionCall())
        XCTAssertTrue(iTermParsedExpression(functionCalls: [call]).containsAnyFunctionCall())
        // The type alone decides: an empty list of calls still counts.
        XCTAssertTrue(iTermParsedExpression(functionCalls: []).containsAnyFunctionCall())
    }

    func testContainsAnyFunctionCallIsFalseForLeafTypes() {
        let leaves: [iTermParsedExpression] = [
            iTermParsedExpression(expressionType: .nil, object: nil, optional: false),
            iTermParsedExpression(errorCode: 1, reason: "r"),
            iTermParsedExpression(reference: iTermVariableReference<AnyObject>(path: "x",
                                                                               vendor: iTermVariableScope())),
            iTermParsedExpression(string: "s"),
            iTermParsedExpression(arrayOfValues: [1]),
            iTermParsedExpression(placeholder: iTermExpressionParserVariableReferencePlaceholder(path: "p"),
                                  optional: false),
            iTermParsedExpression(placeholder: iTermExpressionParserArrayDereferencePlaceholder(path: "p",
                                                                                               indexExpression: Subexpression(number: 0)),
                                  optional: false),
        ]
        for expression in leaves {
            XCTAssertFalse(expression.containsAnyFunctionCall(), "type \(expression.expressionType.rawValue)")
        }
    }

    func testContainsAnyFunctionCallAsksTheSubexpression() throws {
        XCTAssertFalse(iTermParsedExpression(subexpression: Subexpression(number: 1)).containsAnyFunctionCall())
        let call = try functionCall("f()")
        XCTAssertTrue(iTermParsedExpression(subexpression: Subexpression(functionCall: call)).containsAnyFunctionCall())
    }

    // The getter for the indirect value always returns nil, so the
    // expression reports no function call.
    func testContainsAnyFunctionCallIsFalseForAnIndirectValue() {
        let expression = iTermParsedExpression(indirectValue: IndirectValue(path: "p"))
        XCTAssertFalse(expression.containsAnyFunctionCall())
    }

    func testContainsAnyFunctionCallSearchesArraysOfExpressions() throws {
        let call = try functionCall("f()")
        let withCall = iTermParsedExpression(arrayOf: [
            iTermParsedExpression(string: "a"),
            iTermParsedExpression(arrayOf: [iTermParsedExpression(functionCall: call)]),
        ])
        XCTAssertTrue(withCall.containsAnyFunctionCall())

        let withoutCall = iTermParsedExpression(arrayOf: [iTermParsedExpression(string: "a")])
        XCTAssertFalse(withoutCall.containsAnyFunctionCall())
        XCTAssertFalse(iTermParsedExpression(arrayOf: []).containsAnyFunctionCall())
    }

    func testContainsAnyFunctionCallSearchesInterpolatedStringParts() throws {
        let call = try functionCall("f()")
        let withCall = iTermParsedExpression(interpolatedStringParts: [
            iTermParsedExpression(string: "a"),
            iTermParsedExpression(subexpression: Subexpression(functionCall: call)),
        ])
        XCTAssertTrue(withCall.containsAnyFunctionCall())

        let withoutCall = iTermParsedExpression(interpolatedStringParts: [iTermParsedExpression(string: "a")])
        XCTAssertFalse(withoutCall.containsAnyFunctionCall())
    }

    // MARK: - description

    func testDescriptionOfAString() {
        XCTAssertEqual(iTermParsedExpression(string: "abc").description, "<Expr abc>")
    }

    func testDescriptionOfAnOptionalExpressionEndsInAQuestionMark() {
        XCTAssertEqual(iTermParsedExpression(string: "abc").optionalized().description, "<Expr abc?>")
        XCTAssertEqual(iTermParsedExpression(object: nil, errorReason: "r").optionalized().description,
                       "<Expr nil?>")
    }

    func testDescriptionOfNil() {
        XCTAssertEqual(iTermParsedExpression(expressionType: .nil, object: nil, optional: false).description,
                       "<Expr nil>")
    }

    func testDescriptionOfAnInterpolatedStringJoinsThePartsWithNoSeparator() {
        let expression = iTermParsedExpression(interpolatedStringParts: [
            iTermParsedExpression(string: "a"),
            iTermParsedExpression(expressionType: .nil, object: nil, optional: false),
        ])
        XCTAssertEqual(expression.description, "<Expr <Expr a><Expr nil>>")
    }

    func testDescriptionOfAFunctionCall() throws {
        let call = try functionCall("f()")
        XCTAssertEqual(iTermParsedExpression(functionCall: call).description, "<Expr <Func f()>>")
    }

    func testDescriptionOfFunctionCallsJoinsThemWithSemicolons() throws {
        let first = try functionCall("f()")
        let second = try functionCall("g()")
        let expression = iTermParsedExpression(functionCalls: [first, second])
        XCTAssertEqual(expression.description, "<Expr <Func f()>; <Func g()>>")
    }

    func testDescriptionOfAnError() {
        let error = NSError(domain: "test.domain", code: 3, userInfo: [NSLocalizedDescriptionKey: "bad"])
        XCTAssertEqual(iTermParsedExpression(error: error).description, "<Expr \(error.description)>")
    }

    func testDescriptionOfASubexpression() {
        XCTAssertEqual(iTermParsedExpression(subexpression: Subexpression(number: 5)).description,
                       "<Expr <Subexpression 5>>")
    }

    func testDescriptionOfAReferenceIsItsPath() {
        let reference = iTermVariableReference<AnyObject>(path: "x.y", vendor: iTermVariableScope())
        XCTAssertEqual(iTermParsedExpression(reference: reference).description, "<Expr x.y>")
    }

    // Array elements are described as Objective-C objects, so a boolean
    // NSNumber prints as 1.
    func testDescriptionOfAnArrayOfValuesDescribesBooleansAsNumbers() {
        let expression = iTermParsedExpression(object: [true, 2] as NSArray, errorReason: "r")
        XCTAssertEqual(expression.description, "<Expr [ 1 2 ]>")
        XCTAssertEqual(iTermParsedExpression(arrayOfValues: [true as NSNumber, "x"]).description,
                       "<Expr [ 1 x ]>")
    }

    func testDescriptionOfAnEmptyArray() {
        XCTAssertEqual(iTermParsedExpression(arrayOfValues: []).description, "<Expr [  ]>")
    }

    func testDescriptionOfAnArrayOfExpressions() {
        let expression = iTermParsedExpression(arrayOf: [
            iTermParsedExpression(string: "a"),
            iTermParsedExpression(string: "b").optionalized(),
        ])
        XCTAssertEqual(expression.description, "<Expr [ <Expr a> <Expr b?> ]>")
    }

    // The two placeholder types print without the wrapper or a question mark.
    func testDescriptionOfAVariableReferencePlaceholderIsThePath() {
        let expression = iTermParsedExpression(placeholder: iTermExpressionParserVariableReferencePlaceholder(path: "a.b"),
                                               optional: true)
        XCTAssertEqual(expression.description, "a.b")
    }

    func testDescriptionOfAnArrayLookupIsThePathAndIndex() {
        let placeholder = iTermExpressionParserArrayDereferencePlaceholder(path: "a.b",
                                                                          indexExpression: Subexpression(number: 2))
        let expression = iTermParsedExpression(placeholder: placeholder, optional: true)
        XCTAssertEqual(expression.description, "a.b[<Subexpression 2>]")
    }

    // The variable reference case reads only the path, so it works for any
    // placeholder.
    func testDescriptionOfAVariableReferenceWithAnArrayPlaceholderIsThePath() {
        let placeholder = iTermExpressionParserArrayDereferencePlaceholder(path: "a.b",
                                                                          indexExpression: Subexpression(number: 2))
        let expression = iTermParsedExpression(expressionType: .variableReference,
                                               object: placeholder,
                                               optional: false)
        XCTAssertEqual(expression.description, "a.b")
    }

    // MARK: - isEqual

    func testEqualWhenObjectTypeAndOptionalAreEqual() {
        let first = iTermParsedExpression(string: "a")
        let second = iTermParsedExpression(object: NSMutableString(string: "a"), errorReason: "r")
        XCTAssertFalse(storedObject(first) === storedObject(second))
        XCTAssertTrue(first.isEqual(second))
        XCTAssertTrue(second.isEqual(first))
        XCTAssertTrue(iTermParsedExpression(arrayOfValues: [1, 2]).isEqual(iTermParsedExpression(arrayOfValues: [1, 2])))
    }

    func testNotEqualWhenObjectsDiffer() {
        XCTAssertFalse(iTermParsedExpression(string: "a").isEqual(iTermParsedExpression(string: "b")))
    }

    func testNotEqualWhenTypesDiffer() {
        let string = iTermParsedExpression(string: "a")
        let sameObjectOtherType = iTermParsedExpression(expressionType: .interpolatedString,
                                                        object: "a",
                                                        optional: false)
        XCTAssertFalse(string.isEqual(sameObjectOtherType))
    }

    func testNotEqualWhenOptionalDiffers() {
        let string = iTermParsedExpression(string: "a")
        XCTAssertFalse(string.isEqual(string.optionalized()))
        XCTAssertFalse(string.optionalized().isEqual(string))
    }

    // Nil objects are equal to each other and to nothing else.
    func testNilObjectsAreEqualOnlyToNilObjects() {
        let nilExpression = iTermParsedExpression(expressionType: .nil, object: nil, optional: false)
        XCTAssertTrue(nilExpression.isEqual(iTermParsedExpression()))
        XCTAssertTrue(nilExpression.isEqual(iTermParsedExpression(object: nil, errorReason: "r")))
        let nilTypeWithObject = iTermParsedExpression(expressionType: .nil, object: "x", optional: false)
        XCTAssertFalse(nilExpression.isEqual(nilTypeWithObject))
        XCTAssertFalse(nilTypeWithObject.isEqual(nilExpression))
    }

    func testNotEqualToOtherClassesOrNil() {
        let expression = iTermParsedExpression(string: "a")
        XCTAssertFalse(expression.isEqual("a"))
        XCTAssertFalse(expression.isEqual(NSObject()))
        XCTAssertFalse(expression.isEqual(nil))
    }

    // Any kind of iTermParsedExpression can be equal, a subclass included.
    func testEqualToASubclassInstance() {
        let base = iTermParsedExpression(string: "a")
        let subclass = ParsedExpressionSubclass(string: "a")
        XCTAssertTrue(base.isEqual(subclass))
        XCTAssertTrue(subclass.isEqual(base))
    }

    // There is no -hash to match -isEqual:, so NSObject's, which is based on
    // the object's address, gives two equal expressions different hashes.
    func testEqualExpressionsKeepNSObjectHashes() {
        let first = iTermParsedExpression(string: "a")
        let second = iTermParsedExpression(string: "a")
        XCTAssertTrue(first.isEqual(second))
        XCTAssertNotEqual(first.hash, second.hash)
        XCTAssertEqual(UInt(bitPattern: first.hash), UInt(bitPattern: ObjectIdentifier(first)))
    }

    // MARK: - Placeholders

    func testPlaceholderTypes() {
        let index = Subexpression(number: 1)
        let variable = iTermExpressionParserVariableReferencePlaceholder(path: "a")
        let lookup = iTermExpressionParserArrayDereferencePlaceholder(path: "a", indexExpression: index)
        XCTAssertEqual(variable.expressionType(), .variableReference)
        XCTAssertEqual(lookup.expressionType(), .arrayLookup)
        XCTAssertTrue(lookup.indexExpression === index)
        XCTAssertEqual(iTermExpressionParserVariableReferencePlaceholder().expressionType(), .variableReference)
        XCTAssertEqual(iTermExpressionParserArrayDereferencePlaceholder().expressionType(), .arrayLookup)
    }

    // MARK: - Through the parser

    // With a placeholder scope the parser builds placeholder expressions.
    func testParserBuildsPlaceholderExpressions() throws {
        let reference = try parse("a.b", scope: iTermVariablePlaceholderScope())
        try requireType(reference, .variableReference)
        XCTAssertEqual(reference.description, "a.b")

        let lookup = try parse("a.b[1]", scope: iTermVariablePlaceholderScope())
        try requireType(lookup, .arrayLookup)
        XCTAssertEqual(lookup.description, "a.b[<Subexpression 1>]")
    }

    // An index that is not a number is reported with the Objective-C class
    // name of the index expression's object. A dictionary's value becomes an
    // error expression, whose object is an NSError.
    func testParserNamesTheClassOfANonNumericIndex() throws {
        let scope = scopeWithVariables()
        scope.setValue(["key": "value"] as NSDictionary, forVariableNamed: "d")
        let expression = try parse("x[d]", scope: scope)
        try requireType(expression, .error)
        XCTAssertEqual((expression.error as NSError).localizedDescription,
                       "Array index for “x” must be a number, not NSError")
    }

    // An array used as an index is named by the class of the array stored in
    // the variable, because the expression keeps that very object.
    func testParserNamesTheArrayClassOfAnArrayIndex() throws {
        let scope = scopeWithVariables()
        scope.setValue(NSMutableArray(array: [1]), forVariableNamed: "a")
        let stored = try XCTUnwrap(scope.value(forVariableName: "a") as AnyObject?)
        let expression = try parse("x[a]", scope: scope)
        try requireType(expression, .error)
        XCTAssertEqual((expression.error as NSError).localizedDescription,
                       "Array index for “x” must be a number, not \(NSStringFromClass(type(of: stored)))")
    }
}
