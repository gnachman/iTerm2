//
//  iTermReflectionCharacterizationTests.swift
//  ModernTests
//
//  iTermReflection reads a method's argument names (the keywords of its selector) and argument
//  kinds (from the runtime's type encodings). The built-in scripting functions use it to decide
//  which methods they can call and which arguments a call needs. These tests reflect real methods
//  of the app's and Foundation's classes, and call the type-string parser by its selector for the
//  encodings no real method argument has.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermReflectionCharacterizationTests: XCTestCase {
    private struct Expected: Equatable, CustomStringConvertible {
        var name: String
        var type: iTermReflectionMethodArgumentType
        // Compared only for object arguments, the only kind that has a class name.
        var className: String?

        var description: String {
            "\(name): \(type.rawValue) \(className ?? "-")"
        }
    }

    private func reflect(_ theClass: AnyClass, _ selectorName: String) -> [Expected] {
        let reflection = iTermReflection(with: theClass, selector: NSSelectorFromString(selectorName))
        return reflection.arguments.map { describe($0) }
    }

    private func describe(_ argument: iTermReflectionMethodArgument) -> Expected {
        Expected(name: argument.argumentName,
                 type: argument.type,
                 className: argument.type == .object ? argument.className : nil)
    }

    // Calls +[iTermReflectionMethodArgument argumentForTypeString:argumentName:] by its selector,
    // the way an Objective-C caller that declares it reaches it.
    private func parse(_ typeString: String, name: String = "value") -> Expected {
        let selector = NSSelectorFromString("argumentForTypeString:argumentName:")
        let receiver: AnyObject = iTermReflectionMethodArgument.self
        // SWIFT-MIGRATION-UNSAFE(system): -[NSObject performSelector:withObject:withObject:], the only way to send a selector Swift cannot see, returns its result as an unretained Unmanaged.
        let result = (receiver.perform?(selector, with: typeString, with: name) ?? nil)?.takeUnretainedValue()
        guard let argument = result as? iTermReflectionMethodArgument else {
            XCTFail("argumentForTypeString:argumentName: returned no argument for \(typeString)")
            return Expected(name: "", type: .unknown, className: nil)
        }
        return describe(argument)
    }

    private func block(_ name: String) -> Expected {
        Expected(name: name, type: .block, className: nil)
    }

    private func object(_ name: String, _ className: String = "NSObject") -> Expected {
        Expected(name: name, type: .object, className: className)
    }

    private func kind(_ name: String, _ type: iTermReflectionMethodArgumentType) -> Expected {
        Expected(name: name, type: type, className: nil)
    }

    // MARK: - The methods the app registers as built-in functions

    // Every method PTYSession registers in -objectMethodRegistry. The first keyword names the
    // completion block and the others name the scripting function's arguments. The runtime's
    // encodings give no class for an object argument, so every one reads as NSObject.
    func testSessionBuiltInMethods() {
        let cases: [(String, [Expected])] = [
            ("setNameWithCompletion:name:",
             [block("setNameWithCompletion"), object("name")]),
            ("sendTmuxCommandWithCompletion:command:",
             [block("sendTmuxCommandWithCompletion"), object("command")]),
            ("setStatusBarComponentUnreadCountWithCompletion:identifier:count:",
             [block("setStatusBarComponentUnreadCountWithCompletion"), object("identifier"), object("count")]),
            ("stopCoprocessWithCompletion:",
             [block("stopCoprocessWithCompletion")]),
            ("getCoprocessWithCompletion:",
             [block("getCoprocessWithCompletion")]),
            ("runCoprocessWithCompletion:commandLine:mute:",
             [block("runCoprocessWithCompletion"), object("commandLine"), object("mute")]),
            ("addAnnotationWithCompletion:startX:startY:endX:endY:text:",
             [block("addAnnotationWithCompletion"), object("startX"), object("startY"),
              object("endX"), object("endY"), object("text")]),
            ("fetchTimeOffsetWithCompletion:",
             [block("fetchTimeOffsetWithCompletion")]),
            ("loadURLWithCompletion:url:connectionKey:cancellation:",
             [block("loadURLWithCompletion"), object("url"), object("connectionKey"), object("cancellation")]),
            ("browserSetToolbarHiddenWithCompletion:hidden:",
             [block("browserSetToolbarHiddenWithCompletion"), object("hidden")]),
            ("browserEvalJSWithCompletion:js:connectionKey:cancellation:",
             [block("browserEvalJSWithCompletion"), object("js"), object("connectionKey"), object("cancellation")]),
        ]
        for (selectorName, expected) in cases {
            XCTAssertEqual(reflect(PTYSession.self, selectorName), expected, selectorName)
        }
    }

    // The methods PTYTab and PseudoTerminal register in their -objectMethodRegistry.
    func testTabAndWindowBuiltInMethods() {
        XCTAssertEqual(reflect(PTYTab.self, "setTitleWithCompletion:title:"),
                       [block("setTitleWithCompletion"), object("title")])
        XCTAssertEqual(reflect(PTYTab.self, "selectPaneInDirectionWithCompletion:direction:"),
                       [block("selectPaneInDirectionWithCompletion"), object("direction")])
        XCTAssertEqual(reflect(PseudoTerminal.self, "setTitleWithCompletion:title:"),
                       [block("setTitleWithCompletion"), object("title")])
        XCTAssertEqual(reflect(PseudoTerminal.self, "apiCreateTabGroupWithCompletion:tab_ids:name:color:parent_group_id:"),
                       [block("apiCreateTabGroupWithCompletion"), object("tab_ids"), object("name"),
                        object("color"), object("parent_group_id")])
        XCTAssertEqual(reflect(PseudoTerminal.self, "apiAddTabToGroupWithCompletion:tab_id:group_id:"),
                       [block("apiAddTabToGroupWithCompletion"), object("tab_id"), object("group_id")])
        XCTAssertEqual(reflect(PseudoTerminal.self, "apiRemoveTabFromGroupWithCompletion:tab_id:"),
                       [block("apiRemoveTabFromGroupWithCompletion"), object("tab_id")])
    }

    // A method implemented in Swift, as a test's built-in function target is.
    func testSwiftMethod() {
        XCTAssertEqual(reflect(ScriptCallCancellationTestTarget.self, "holdWithCompletion:cancellation:"),
                       [block("holdWithCompletion"), object("cancellation")])
    }

    // Asking twice gives the same arguments.
    func testArgumentsAreStable() {
        let reflection = iTermReflection(with: PTYSession.self,
                                         selector: NSSelectorFromString("runCoprocessWithCompletion:commandLine:mute:"))
        let first = reflection.arguments.map { describe($0) }
        let second = reflection.arguments.map { describe($0) }
        XCTAssertEqual(first, [block("runCoprocessWithCompletion"), object("commandLine"), object("mute")])
        XCTAssertEqual(second, first)
    }

    // MARK: - Each kind of argument, from real methods

    // Every integer, floating point and Boolean encoding is a scalar. On a 64-bit Mac long
    // encodes as q, the same as long long.
    func testScalarArgumentsOfRealMethods() {
        let selectors = ["initWithChar:", "initWithShort:", "initWithInt:", "initWithLong:",
                         "initWithLongLong:", "initWithUnsignedChar:", "initWithUnsignedShort:",
                         "initWithUnsignedInt:", "initWithUnsignedLong:", "initWithUnsignedLongLong:",
                         "initWithFloat:", "initWithDouble:", "initWithBool:"]
        for selectorName in selectors {
            let keyword = String(selectorName.dropLast())
            XCTAssertEqual(reflect(NSNumber.self, selectorName), [kind(keyword, .scalar)], selectorName)
        }
    }

    // A char * (encoded *) and a typed pointer (^S) are pointers, a struct ({_NSRange=QQ}) is a
    // struct, a Class is a class and a SEL is a selector.
    func testPointerStructClassAndSelectorArgumentsOfRealMethods() {
        XCTAssertEqual(reflect(NSString.self, "getCString:maxLength:encoding:"),
                       [kind("getCString", .pointer), kind("maxLength", .scalar), kind("encoding", .scalar)])
        XCTAssertEqual(reflect(NSString.self, "getCharacters:range:"),
                       [kind("getCharacters", .pointer), kind("range", .`struct`)])
        XCTAssertEqual(reflect(NSObject.self, "isKindOfClass:"),
                       [kind("isKindOfClass", .`class`)])
        XCTAssertEqual(reflect(NSObject.self, "performSelector:withObject:"),
                       [kind("performSelector", .selector), object("withObject")])
        XCTAssertEqual(reflect(NSArray.self, "sortedArrayUsingFunction:context:"),
                       [kind("sortedArrayUsingFunction", .pointer), kind("context", .pointer)])
    }

    // A const qualifier comes before the type in an encoding (r* for const char *, r^v for
    // const void *), so such an argument is unknown.
    func testConstArgumentsOfRealMethodsAreUnknown() {
        XCTAssertEqual(reflect(NSString.self, "initWithUTF8String:"),
                       [kind("initWithUTF8String", .unknown)])
        XCTAssertEqual(reflect(NSValue.self, "initWithBytes:objCType:"),
                       [kind("initWithBytes", .unknown), kind("objCType", .unknown)])
    }

    // A block (@?) and an object (@) from real methods.
    func testBlockAndObjectArgumentsOfRealMethods() {
        XCTAssertEqual(reflect(NSArray.self, "enumerateObjectsWithOptions:usingBlock:"),
                       [kind("enumerateObjectsWithOptions", .scalar), block("usingBlock")])
        XCTAssertEqual(reflect(NSObject.self, "isEqual:"), [object("isEqual")])
    }

    // MARK: - The type-string parser

    func testSimpleTypeStrings() {
        let cases: [(String, iTermReflectionMethodArgumentType)] = [
            ("c", .scalar), ("i", .scalar), ("s", .scalar), ("q", .scalar),
            ("C", .scalar), ("I", .scalar), ("S", .scalar), ("Q", .scalar),
            ("f", .scalar), ("d", .scalar), ("B", .scalar),
            ("v", .void), ("*", .pointer), ("#", .`class`), (":", .selector), ("?", .unknown),
        ]
        for (typeString, type) in cases {
            XCTAssertEqual(parse(typeString, name: "arg"), kind("arg", type), typeString)
        }
    }

    // Encodings the parser does not list are unknown: l and L (long on a 32-bit system), the
    // empty string, a const qualifier, and letters it never mentions.
    func testUnlistedTypeStringsAreUnknown() {
        for typeString in ["l", "L", "", "r*", "ri", "Vv", "n@", "D", "x"] {
            XCTAssertEqual(parse(typeString), kind("value", .unknown), typeString)
        }
    }

    // The first character decides pointers, structs, unions and bit fields, whatever follows.
    func testCompoundTypeStrings() {
        XCTAssertEqual(parse("^i"), kind("value", .pointer))
        XCTAssertEqual(parse("^{CGPoint=dd}"), kind("value", .pointer))
        XCTAssertEqual(parse("{CGPoint=dd}"), kind("value", .`struct`))
        XCTAssertEqual(parse("{"), kind("value", .`struct`))
        XCTAssertEqual(parse("(u=ic)"), kind("value", .union))
        XCTAssertEqual(parse("b3"), kind("value", .bitField))
    }

    // An array encoding is an array, whatever its element type.
    func testArrayTypeStrings() {
        XCTAssertEqual(parse("[4i]"), kind("value", .array))
        XCTAssertEqual(parse("[2{CGPoint=dd}]"), kind("value", .array))
        XCTAssertEqual(parse("[]"), kind("value", .array))
    }

    // An object encoding may carry its class name in quotes; without one the class is NSObject.
    // A question mark after the @ makes it a block.
    func testObjectTypeStrings() {
        XCTAssertEqual(parse("@", name: "x"), object("x"))
        XCTAssertEqual(parse("@\"NSString\"", name: "x"), object("x", "NSString"))
        XCTAssertEqual(parse("@\"X\"", name: "x"), object("x", "X"))
        XCTAssertEqual(parse("@\"\"", name: "x"), object("x", ""))
        XCTAssertEqual(parse("@\"NSArray\"trailing", name: "x"), object("x", "NSArray"))
        XCTAssertEqual(parse("@\"<NSCopying>\"", name: "x"), object("x", "<NSCopying>"))
        XCTAssertEqual(parse("@?", name: "x"), block("x"))
        XCTAssertEqual(parse("@?<v@?>", name: "x"), block("x"))
        XCTAssertEqual(parse("@x", name: "x"), object("x"))
    }

    // The argument name is kept as given.
    func testArgumentNameIsKept() {
        XCTAssertEqual(parse("i", name: "count").name, "count")
        XCTAssertEqual(parse("@", name: "text").name, "text")
        XCTAssertEqual(parse("@\"NSString\"", name: "").name, "")
        XCTAssertEqual(parse("[4i]", name: "cells").name, "cells")
    }
}
