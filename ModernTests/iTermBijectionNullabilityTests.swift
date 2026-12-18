//
//  iTermBijectionNullabilityTests.swift
//  iTerm2
//
//  Created by George Nachman on 2026-05-05.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermBijectionNullabilityTests: XCTestCase {
    // The lookup methods on iTermBijection return nil for a key that was never linked,
    // so their Swift type must be Optional. A non-Optional result would let a caller
    // that infers the type, such as `let x = bijection.object(forLeft: key)`, hold a
    // nil in a value the type system claims cannot be nil. The tests check the type
    // of a method reference, so they never touch a possibly nil result.

    func testObjectForLeftIsImportedAsOptional() {
        let bijection = iTermBijection()  // SWIFT-MIGRATION-GENERIC: iTermBijection<NSNumber, NSString>
        let methodRef = bijection.object(forLeft:)
        let signature = String(describing: type(of: methodRef))
        XCTAssertTrue(signature.contains("Optional"),
                      "object(forLeft:) should be imported with Optional return, got \(signature)")
    }

    func testObjectForRightIsImportedAsOptional() {
        let bijection = iTermBijection()  // SWIFT-MIGRATION-GENERIC: iTermBijection<NSNumber, NSString>
        let methodRef = bijection.object(forRight:)
        let signature = String(describing: type(of: methodRef))
        XCTAssertTrue(signature.contains("Optional"),
                      "object(forRight:) should be imported with Optional return, got \(signature)")
    }

}
