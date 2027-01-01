//
//  iTermReflection.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/18/19.
//

import Foundation

/// The kind of a method argument, as read from its Objective-C type encoding.
@objc enum iTermReflectionMethodArgumentType: UInt {
    case object
    case `class`
    case scalar
    case void
    case pointer
    case selector
    case `struct`
    case union
    case bitField
    case array
    case block
    case unknown
}

/// One argument of a method: its name (the selector keyword before it) and its kind.
@objc(iTermReflectionMethodArgument)
class iTermReflectionMethodArgument: NSObject {
    @objc let argumentName: String
    @objc let type: iTermReflectionMethodArgumentType
    private let objectClassName: String?

    /// The class named in an object argument's type encoding, or NSObject when the encoding names
    /// none. NSObject already declares a nonnull `className`, so this property overrides it and
    /// cannot be nil: an argument that is not an object has the empty string.
    @objc override var className: String {
        objectClassName ?? ""
    }

    @objc(initWithObjectHavingClassName:argumentName:)
    private init(objectHavingClassName className: String, argumentName: String) {
        self.argumentName = argumentName
        self.type = .object
        self.objectClassName = className
        super.init()
    }

    @objc(initWithType:argumentName:)
    private init(type: iTermReflectionMethodArgumentType, argumentName: String) {
        self.argumentName = argumentName
        self.type = type
        self.objectClassName = nil
        super.init()
    }

    /// The kinds of the type encodings that are a single character. On a 64-bit system long and
    /// unsigned long encode as q and Q, the same as long long and unsigned long long, so l and L
    /// are not listed.
    private static let simpleTypes: [String: iTermReflectionMethodArgumentType] = [
        "c": .scalar,  // char
        "i": .scalar,  // int
        "s": .scalar,  // short
        "q": .scalar,  // long and long long
        "C": .scalar,  // unsigned char
        "I": .scalar,  // unsigned int
        "S": .scalar,  // unsigned short
        "Q": .scalar,  // unsigned long and unsigned long long
        "f": .scalar,  // float
        "d": .scalar,  // double
        "B": .scalar,  // _Bool
        "v": .void,
        "*": .pointer,  // char *
        "#": .class,
        ":": .selector,
        "?": .unknown,
    ]

    /// Describes an argument from its type encoding, such as `@"NSString"`, `{CGPoint=dd}` or `i`.
    @objc(argumentForTypeString:argumentName:)
    class func argument(forTypeString typeString: String,
                        argumentName: String) -> iTermReflectionMethodArgument {
        if let type = simpleTypes[typeString] {
            return iTermReflectionMethodArgument(type: type, argumentName: argumentName)
        }
        if typeString.hasPrefix("@") {
            return argument(forObjectTypeString: String(typeString.dropFirst()),
                            argumentName: argumentName)
        }
        if typeString.hasPrefix("^") {
            return iTermReflectionMethodArgument(type: .pointer, argumentName: argumentName)
        }
        if typeString.hasPrefix("{") {
            return iTermReflectionMethodArgument(type: .struct, argumentName: argumentName)
        }
        if typeString.hasPrefix("(") {
            return iTermReflectionMethodArgument(type: .union, argumentName: argumentName)
        }
        if typeString.hasPrefix("b") {
            return iTermReflectionMethodArgument(type: .bitField, argumentName: argumentName)
        }
        if typeString.hasPrefix("[") {
            // The encoding without its brackets, such as 4i for [4i].
            return argument(forArrayTypeString: String(typeString.dropFirst().dropLast()),
                            argumentName: argumentName)
        }
        return iTermReflectionMethodArgument(type: .unknown, argumentName: argumentName)
    }

    /// Describes an object argument from its type encoding without the leading @: a question mark
    /// for a block, or an optional class name in double quotes.
    @objc(argumentForObjectTypeString:argumentName:)
    private class func argument(forObjectTypeString typeString: String,
                                argumentName: String) -> iTermReflectionMethodArgument {
        if typeString.hasPrefix("?") {
            return iTermReflectionMethodArgument(type: .block, argumentName: argumentName)
        }
        let scalars = typeString.unicodeScalars
        guard scalars.first == "\"" else {
            // Really, this is an id, but non-NSObject objects do not matter here.
            return iTermReflectionMethodArgument(objectHavingClassName: "NSObject",
                                                 argumentName: argumentName)
        }
        let afterOpenQuote = scalars.dropFirst()
        guard let closeQuote = afterOpenQuote.firstIndex(of: "\"") else {
            it_fatalError("No closing quote in object type encoding \(typeString)")
        }
        return iTermReflectionMethodArgument(objectHavingClassName: String(afterOpenQuote[..<closeQuote]),
                                             argumentName: argumentName)
    }

    /// Describes an array argument from its element type's encoding. The element type is not yet
    /// used.
    @objc(argumentForArrayTypeString:argumentName:)
    private class func argument(forArrayTypeString typeString: String,
                                argumentName: String) -> iTermReflectionMethodArgument {
        return iTermReflectionMethodArgument(type: .array, argumentName: argumentName)
    }
}

/// Reads the argument names and kinds of an instance method of a class. The names are the
/// selector's keywords, so `setTitleWithCompletion:title:` has the arguments
/// `setTitleWithCompletion` and `title`.
@objc(iTermReflection)
class iTermReflection: NSObject {
    private let theClass: AnyClass
    private let selector: Selector
    private var cachedArguments: [iTermReflectionMethodArgument]?

    @objc(initWithClass:selector:)
    init(with theClass: AnyClass, selector: Selector) {
        self.theClass = theClass
        self.selector = selector
        super.init()
    }

    /// The method's arguments after self and _cmd, in order. They are read the first time they
    /// are asked for.
    @objc var arguments: [iTermReflectionMethodArgument] {
        if let cachedArguments {
            return cachedArguments
        }
        let arguments = reflectedArguments()
        cachedArguments = arguments
        return arguments
    }

    // MARK: - Private

    @objc private func reflectedArguments() -> [iTermReflectionMethodArgument] {
        guard let method = class_getInstanceMethod(theClass, selector) else {
            it_fatalError("\(NSStringFromClass(theClass)) has no instance method \(NSStringFromSelector(selector))")
        }
        // The count includes self and _cmd.
        let numberOfArguments: Int = numericCast(method_getNumberOfArguments(method))
        let selectorName = NSStringFromSelector(method_getName(method))
        var parts = selectorName.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.last == "" {
            parts.removeLast()
        }
        it_assert(parts.count + 2 == numberOfArguments,
                  "The selector \(selectorName) does not have one keyword per argument")
        var args = [iTermReflectionMethodArgument]()
        for i in 2..<numberOfArguments {
            // The runtime writes the encoding into a buffer of 256 bytes, ending it with a NUL
            // byte when it is shorter than that.
            var buffer = [CChar](repeating: 0, count: 256)
            // SWIFT-MIGRATION-UNSAFE(system): method_getArgumentType, an Objective-C runtime C function with no Swift equivalent, writes the encoding into a caller's buffer.
            method_getArgumentType(method, numericCast(i), &buffer, buffer.count)
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            // An encoding that is not valid UTF-8 becomes the empty string, which the parser
            // reports as unknown.
            let typeString = String(bytes: bytes, encoding: .utf8) ?? ""
            args.append(iTermReflectionMethodArgument.argument(forTypeString: typeString,
                                                               argumentName: parts[i - 2]))
        }
        return args
    }
}
