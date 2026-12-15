//
//  MethodExchange.swift
//  ModernTests
//
//  Lets a test wrap one of a class's methods, for example to count calls, for the duration of a block.
//

import XCTest

/// Exchanges `original` with `replacement` on `cls` while `body` runs, then exchanges them back.
/// `original` must be implemented by `cls` itself: exchanging an inherited method would change it for
/// every class that inherits it, which would then crash calling `replacement`, which they lack.
func withExchangedMethod(_ cls: AnyClass,
                         _ original: Selector,
                         _ replacement: Selector,
                         _ body: () -> Void) throws {
    let originalMethod = try XCTUnwrap(class_getInstanceMethod(cls, original))
    let replacementMethod = try XCTUnwrap(class_getInstanceMethod(cls, replacement))
    var count: UInt32 = 0
    let methods = class_copyMethodList(cls, &count)
    defer {
        free(methods)
    }
    let ownsOriginal = (0..<Int(count)).contains { methods?[$0] == originalMethod }
    try XCTSkipUnless(ownsOriginal, "\(cls) doesn’t implement \(original) itself")
    method_exchangeImplementations(originalMethod, replacementMethod)
    defer {
        method_exchangeImplementations(originalMethod, replacementMethod)
    }
    body()
}
