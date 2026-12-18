//
//  TemporaryNumberAllocatorTests.swift
//  ModernTests
//
//  Characterization tests for TemporaryNumberAllocator, which hands out the
//  smallest non-negative number not currently allocated and takes numbers
//  back when they are freed. WindowInitialPositioner allocates one from the
//  shared instance for each window that needs a legacy saved-position key
//  and frees it when the positioner goes away. These tests use fresh
//  instances so that they do not disturb the numbers the app's windows hold,
//  except where the shared instance itself is the subject.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

@objc private protocol TemporaryNumberAllocatorSelectors {
    @objc(sharedInstance)
    func temporaryNumberAllocatorTest_sharedInstance() -> AnyObject
}

final class TemporaryNumberAllocatorTests: XCTestCase {
    private let unitClassName = "TemporaryNumberAllocator"

    private func classMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getClassMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeName() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls.superclass() === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(classMethodEncoding(cls, "sharedInstance"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "allocateNumber"), "i16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "deallocateNumber:"), "v20@0:8i16")
        XCTAssertNotNil(class_getInstanceMethod(cls, NSSelectorFromString("init")))
    }

    // MARK: - The shared instance

    func testSharedInstanceIsOneObject() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let first = try XCTUnwrap((cls as AnyObject).temporaryNumberAllocatorTest_sharedInstance?())
        let second = try XCTUnwrap((cls as AnyObject).temporaryNumberAllocatorTest_sharedInstance?())
        XCTAssertTrue(first === second)
        XCTAssertTrue(first is TemporaryNumberAllocator)
        XCTAssertTrue(TemporaryNumberAllocator.sharedInstance() === first)
    }

    // The shared instance gives out a number no one holds and takes it back.
    func testSharedInstanceAllocatesAFreeNumber() {
        let shared: TemporaryNumberAllocator = TemporaryNumberAllocator.sharedInstance()
        let first = shared.allocateNumber()
        let second = shared.allocateNumber()
        XCTAssertGreaterThanOrEqual(first, 0)
        XCTAssertNotEqual(first, second)
        shared.deallocateNumber(second)
        shared.deallocateNumber(first)
    }

    func testFreshInstanceIsNotTheSharedInstance() {
        XCTAssertFalse(TemporaryNumberAllocator() === TemporaryNumberAllocator.sharedInstance())
    }

    // MARK: - Allocating and freeing

    func testFreshInstanceCountsUpFromZero() {
        let allocator = TemporaryNumberAllocator()
        XCTAssertEqual(allocator.allocateNumber(), 0)
        XCTAssertEqual(allocator.allocateNumber(), 1)
        XCTAssertEqual(allocator.allocateNumber(), 2)
    }

    func testInstancesAreIndependent() {
        let first = TemporaryNumberAllocator()
        let second = TemporaryNumberAllocator()
        XCTAssertEqual(first.allocateNumber(), 0)
        XCTAssertEqual(first.allocateNumber(), 1)
        XCTAssertEqual(second.allocateNumber(), 0)
    }

    func testAFreedNumberIsReusedFirst() {
        let allocator = TemporaryNumberAllocator()
        for _ in 0..<5 {
            _ = allocator.allocateNumber()
        }
        allocator.deallocateNumber(2)
        XCTAssertEqual(allocator.allocateNumber(), 2)
        XCTAssertEqual(allocator.allocateNumber(), 5)
    }

    func testTheSmallestFreedNumberIsReusedFirst() {
        let allocator = TemporaryNumberAllocator()
        for _ in 0..<6 {
            _ = allocator.allocateNumber()
        }
        allocator.deallocateNumber(4)
        allocator.deallocateNumber(1)
        allocator.deallocateNumber(3)
        XCTAssertEqual(allocator.allocateNumber(), 1)
        XCTAssertEqual(allocator.allocateNumber(), 3)
        XCTAssertEqual(allocator.allocateNumber(), 4)
        XCTAssertEqual(allocator.allocateNumber(), 6)
    }

    func testFreeingZeroMakesZeroAvailableAgain() {
        let allocator = TemporaryNumberAllocator()
        XCTAssertEqual(allocator.allocateNumber(), 0)
        allocator.deallocateNumber(0)
        XCTAssertEqual(allocator.allocateNumber(), 0)
    }

    // Freeing a number that was never allocated, a negative number or one
    // freed twice changes nothing.
    func testFreeingANumberNotHeldDoesNothing() {
        let allocator = TemporaryNumberAllocator()
        XCTAssertEqual(allocator.allocateNumber(), 0)
        XCTAssertEqual(allocator.allocateNumber(), 1)
        allocator.deallocateNumber(7)
        allocator.deallocateNumber(-1)
        allocator.deallocateNumber(Int32.min)
        allocator.deallocateNumber(Int32.max)
        XCTAssertEqual(allocator.allocateNumber(), 2)
        allocator.deallocateNumber(1)
        allocator.deallocateNumber(1)
        XCTAssertEqual(allocator.allocateNumber(), 1)
        XCTAssertEqual(allocator.allocateNumber(), 3)
    }

    func testFreeingEverythingStartsOverAtZero() {
        let allocator = TemporaryNumberAllocator()
        let numbers = (0..<4).map { _ in allocator.allocateNumber() }
        XCTAssertEqual(numbers, [0, 1, 2, 3])
        for n in numbers {
            allocator.deallocateNumber(n)
        }
        XCTAssertEqual(allocator.allocateNumber(), 0)
    }
}
