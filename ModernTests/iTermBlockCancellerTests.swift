//
//  iTermBlockCancellerTests.swift
//  ModernTests
//
//  Characterization tests for iTermBlockCanceller, the iTermCancelable that runs a block the
//  first time it is cancelled.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermBlockCancellerTests: XCTestCase {
    // An object whose lifetime a test watches through a weak reference.
    private final class Witness {}

    func testFirstCancelRunsTheBlockOnce() {
        var runs = 0
        let canceller: iTermBlockCanceller = iTermBlockCanceller(block: { runs += 1 })
        XCTAssertEqual(runs, 0, "Creating the canceller must not run the block")
        canceller.cancelOperation()
        XCTAssertEqual(runs, 1)
    }

    func testSecondCancelDoesNotRunTheBlockAgain() {
        var runs = 0
        let canceller: iTermBlockCanceller = iTermBlockCanceller(block: { runs += 1 })
        canceller.cancelOperation()
        canceller.cancelOperation()
        canceller.cancelOperation()
        XCTAssertEqual(runs, 1)
    }

    // Before cancellation the getter returns the block that was passed in, and calling it
    // through the getter does not count as a cancellation.
    func testBlockGetterReturnsTheBlockBeforeCancel() {
        var runs = 0
        let canceller: iTermBlockCanceller = iTermBlockCanceller(block: { runs += 1 })
        guard let block = canceller.block else {
            XCTFail("The getter returned nil before cancellation")
            return
        }
        block()
        XCTAssertEqual(runs, 1)
        XCTAssertNotNil(canceller.block)
        canceller.cancelOperation()
        XCTAssertEqual(runs, 2)
    }

    func testBlockIsNilAfterCancel() {
        let canceller: iTermBlockCanceller = iTermBlockCanceller(block: {})
        canceller.cancelOperation()
        XCTAssertNil(canceller.block)
    }

    func testNilBlockIsToleratedByInitAndCancel() {
        let canceller: iTermBlockCanceller = iTermBlockCanceller(block: nil)
        XCTAssertNil(canceller.block)
        canceller.cancelOperation()
        canceller.cancelOperation()
        XCTAssertNil(canceller.block)
    }

    // The plain initializer, which Objective-C reaches as -init and +new, makes a canceller with no block.
    func testPlainInitHasNoBlock() {
        let canceller = iTermBlockCanceller()
        XCTAssertNil(canceller.block)
        canceller.cancelOperation()
        XCTAssertNil(canceller.block)
    }

    // The canceller keeps its own reference to the block, so the block still runs after the
    // caller's references to it are gone.
    func testCancellerKeepsTheBlockAlive() {
        var runs = 0
        weak var weakWitness: Witness?
        var canceller: iTermBlockCanceller?
        autoreleasepool {
            let witness = Witness()
            weakWitness = witness
            canceller = iTermBlockCanceller(block: {
                withExtendedLifetime(witness) {
                    runs += 1
                }
            })
        }
        XCTAssertNotNil(weakWitness, "The canceller must hold the block and what it captures")
        canceller?.cancelOperation()
        XCTAssertEqual(runs, 1)
    }

    // After cancellation the canceller no longer holds the block, so what the block captured is
    // freed.
    func testCancelReleasesTheBlock() {
        weak var weakWitness: Witness?
        let canceller: iTermBlockCanceller = autoreleasepool {
            let witness = Witness()
            weakWitness = witness
            return iTermBlockCanceller(block: { withExtendedLifetime(witness) {} })
        }
        XCTAssertNotNil(weakWitness)
        autoreleasepool {
            canceller.cancelOperation()
        }
        XCTAssertNil(weakWitness, "The block must be released by cancellation")
    }

    // The block is cleared before it runs, so a block that cancels its own canceller does not
    // run a second time, and sees no block in the getter. The block cancels only on its first
    // run, so that a canceller that ran the block before clearing it would show a second run
    // here instead of recursing without end.
    func testCancelFromInsideTheBlockDoesNotRunItAgain() {
        var runs = 0
        var blockSeenInside = true
        var canceller: iTermBlockCanceller?
        canceller = iTermBlockCanceller(block: {
            runs += 1
            if runs == 1 {
                blockSeenInside = canceller?.block != nil
                canceller?.cancelOperation()
            }
        })
        canceller?.cancelOperation()
        XCTAssertEqual(runs, 1)
        XCTAssertFalse(blockSeenInside)
        canceller = nil
    }

    // Objective-C callers hand the canceller out as id<iTermCancelable>.
    func testConformsToCancelable() {
        let canceller: iTermBlockCanceller = iTermBlockCanceller(block: nil)
        XCTAssertTrue(canceller.conforms(to: iTermCancelable.self))
        var runs = 0
        let cancelable: iTermCancelable = iTermBlockCanceller(block: { runs += 1 })
        cancelable.cancelOperation()
        XCTAssertEqual(runs, 1)
    }
}
