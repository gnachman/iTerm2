//
//  WeakBoxTests.swift
//  ModernTests
//
//  Tests of WeakBox<T>, which holds one object weakly, through its Swift
//  interface with real type arguments. iTermWeakBoxTests.m tests the
//  Objective-C class iTermWeakBox, which keeps its object in a WeakBox.
//

import XCTest
@testable import iTerm2SharedARC

// A referent with no special lifetime, so that it is freed as soon as the
// last strong reference to it goes.
private final class WeakBoxTestsReferent {
}

// A protocol that only classes adopt, so that a box can be typed by the
// protocol instead of by a class.
private protocol WeakBoxTestsProtocol: AnyObject {
    var name: String { get }
}

private final class WeakBoxTestsConformer: WeakBoxTestsProtocol {
    let name = "conformer"
}

final class WeakBoxTests: XCTestCase {
    func testValueIsTheVeryObjectWhileItLives() {
        let referent = WeakBoxTestsReferent()
        let box = WeakBox(referent)
        withExtendedLifetime(referent) {
            XCTAssertTrue(box.value === referent)
        }
    }

    // The box does not keep its object alive, and its value becomes nil when
    // the object is freed.
    func testValueBecomesNilWhenTheObjectIsFreed() {
        var referent: WeakBoxTestsReferent? = WeakBoxTestsReferent()
        weak let weakReferent = referent
        let box = WeakBox(referent)
        XCTAssertNotNil(box.value)
        referent = nil
        XCTAssertNil(weakReferent)
        XCTAssertNil(box.value)
    }

    func testBoxMadeWithNilHoldsNil() {
        let box = WeakBox<AnyObject>(nil)
        XCTAssertNil(box.value)
    }

    // A box typed by a protocol gives back the object as that protocol.
    func testProtocolTypeArgumentGivesBackTheObjectAsTheProtocol() {
        let conformer = WeakBoxTestsConformer()
        let box = WeakBox<WeakBoxTestsProtocol>(conformer)
        withExtendedLifetime(conformer) {
            XCTAssertTrue(box.value === conformer)
            XCTAssertEqual(box.value?.name, "conformer")
        }
    }
}
