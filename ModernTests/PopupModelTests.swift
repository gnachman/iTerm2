//
//  PopupModelTests.swift
//  ModernTests
//
//  Characterization tests for PopupModel, the list of entries behind the
//  autocomplete, paste history, command history and recent directories
//  popups. A model made with a maximum number of entries evicts its
//  lowest-scoring entry to make room for a new hit, and a hit equal to an
//  entry already in the model (PopupEntry compares main values) adds to that
//  entry's score instead of being stored.
//

import XCTest
@testable import iTerm2SharedARC

final class PopupModelTests: XCTestCase {
    private func makeEntry(_ mainValue: String?, score: Double) -> PopupEntry {
        let entry = PopupEntry()
        entry.mainValue = mainValue
        entry.score = score
        return entry
    }

    // The Objective-C initializer's result is optional in Swift and the Swift
    // one's is not, so the model goes through an optional either way.
    private func makeModel(maxEntries: Int32) throws -> PopupModel {
        let model: PopupModel? = PopupModel(maxEntries: maxEntries)
        return try XCTUnwrap(model)
    }

    private func entries(of model: PopupModel) -> [PopupEntry] {
        return (0..<model.count).compactMap { model.object(at: $0) as? PopupEntry }
    }

    private func mainValues(of model: PopupModel) -> [String?] {
        return entries(of: model).map { $0.mainValue }
    }

    private func scores(of model: PopupModel) -> [Double] {
        return entries(of: model).map { $0.score }
    }

    // MARK: - init and count

    func testNewModelIsEmpty() throws {
        XCTAssertEqual(PopupModel().count, 0)
        XCTAssertEqual(try makeModel(maxEntries: 3).count, 0)
    }

    // A model made with -init has no maximum, so every distinct hit is kept.
    func testPlainInitKeepsEveryHit() {
        let model = PopupModel()
        for i in 0..<40 {
            model.addHit(makeEntry("value \(i)", score: Double(i)))
        }
        XCTAssertEqual(model.count, 40)
        XCTAssertEqual(mainValues(of: model), (0..<40).map { "value \($0)" })
    }

    // A negative maximum also means no maximum.
    func testNegativeMaxEntriesKeepsEveryHit() throws {
        let model = try makeModel(maxEntries: -1)
        for i in 0..<10 {
            model.addHit(makeEntry("value \(i)", score: Double(i)))
        }
        XCTAssertEqual(model.count, 10)
    }

    func testCountFollowsAddsAndRemovals() {
        let model = PopupModel()
        model.add(makeEntry("a", score: 1))
        XCTAssertEqual(model.count, 1)
        model.add(makeEntry("b", score: 2))
        XCTAssertEqual(model.count, 2)
        model.removeAllObjects()
        XCTAssertEqual(model.count, 0)
    }

    // MARK: - addObject:

    // addObject: appends without merging equal entries and without looking at
    // the maximum.
    func testAddObjectAppendsWithoutMergingOrEvicting() throws {
        let model = try makeModel(maxEntries: 1)
        model.add(makeEntry("a", score: 1))
        model.add(makeEntry("a", score: 2))
        model.add(makeEntry("b", score: 3))
        XCTAssertEqual(mainValues(of: model), ["a", "a", "b"])
        XCTAssertEqual(scores(of: model), [1, 2, 3])
    }

    // MARK: - addHit: and the maximum

    func testAddHitAppendsUntilTheMaximum() throws {
        let model = try makeModel(maxEntries: 3)
        model.addHit(makeEntry("a", score: 5))
        model.addHit(makeEntry("b", score: 1))
        model.addHit(makeEntry("c", score: 3))
        XCTAssertEqual(mainValues(of: model), ["a", "b", "c"])
    }

    // At the maximum, the entry with the lowest score goes and the new hit is
    // appended at the end.
    func testAddHitAtTheMaximumEvictsTheLowestScoringEntry() throws {
        let model = try makeModel(maxEntries: 3)
        model.addHit(makeEntry("a", score: 5))
        model.addHit(makeEntry("b", score: 1))
        model.addHit(makeEntry("c", score: 3))
        model.addHit(makeEntry("d", score: 2))
        XCTAssertEqual(mainValues(of: model), ["a", "c", "d"])
        XCTAssertEqual(scores(of: model), [5, 3, 2])
    }

    // The new hit is added even when its score is lower than every entry's.
    func testAddHitAtTheMaximumAddsEvenALowerScoringHit() throws {
        let model = try makeModel(maxEntries: 2)
        model.addHit(makeEntry("a", score: 5))
        model.addHit(makeEntry("b", score: 4))
        model.addHit(makeEntry("c", score: 1))
        XCTAssertEqual(mainValues(of: model), ["a", "c"])
    }

    // Of two entries with the same lowest score, the earlier one goes.
    func testAddHitAtTheMaximumEvictsTheFirstOfTiedLowestEntries() throws {
        let model = try makeModel(maxEntries: 3)
        model.addHit(makeEntry("a", score: 7))
        model.addHit(makeEntry("b", score: 1))
        model.addHit(makeEntry("c", score: 1))
        model.addHit(makeEntry("d", score: 9))
        XCTAssertEqual(mainValues(of: model), ["a", "c", "d"])
    }

    // Eviction removes every entry equal to the lowest-scoring one, and only
    // addObject: can put two equal entries in the model.
    func testEvictionRemovesEveryEntryEqualToTheLowestScoringOne() throws {
        let model = try makeModel(maxEntries: 2)
        model.add(makeEntry("a", score: 1))
        model.add(makeEntry("a", score: 9))
        model.addHit(makeEntry("b", score: 4))
        XCTAssertEqual(mainValues(of: model), ["b"])
    }

    // A maximum of zero still keeps the latest hit: the model evicts from an
    // empty list and then adds.
    func testMaxEntriesZeroKeepsOnlyTheLatestHit() throws {
        let model = try makeModel(maxEntries: 0)
        model.addHit(makeEntry("a", score: 5))
        XCTAssertEqual(mainValues(of: model), ["a"])
        model.addHit(makeEntry("b", score: 1))
        XCTAssertEqual(mainValues(of: model), ["b"])
    }

    // MARK: - addHit: merging

    // A hit equal to an entry already in the model adds its score, scaled by
    // the stored entry's hit multiplier, which starts at 1 and shrinks by 0.8
    // with each further hit. The stored entry stays and the hit is dropped.
    func testAddHitMergesAnEqualEntry() {
        let model = PopupModel()
        let first = makeEntry("a", score: 2)
        model.addHit(first)
        model.addHit(makeEntry("b", score: 1))
        model.addHit(makeEntry("a", score: 10))
        XCTAssertEqual(model.count, 2)
        XCTAssertTrue(model.object(at: 0) as? PopupEntry === first)
        XCTAssertEqual(first.score, 2 + 10 * 0.8, accuracy: 1e-9)
        model.addHit(makeEntry("a", score: 10))
        XCTAssertEqual(first.score, 2 + 10 * 0.8 + 10 * 0.8 * 0.8, accuracy: 1e-9)
        XCTAssertEqual(mainValues(of: model), ["a", "b"])
    }

    // The new score is the old score plus the hit's score times the hit
    // multiplier. On arm64 the product is not rounded before the sum (one
    // fused multiply-add), and on x86_64 it is. These inputs give different
    // results for the two, so each slice is held to its own.
    func testAddHitMergedScoreRounding() {
        let model = PopupModel()
        let first = makeEntry("a", score: 0.1)
        model.addHit(first)
        model.addHit(makeEntry("a", score: 0.3))
#if arch(arm64)
        XCTAssertEqual(first.score, 0.34)
#else
        XCTAssertEqual(first.score, 0.33999999999999997)
#endif
    }

    // Merging needs no room, so a full model evicts nothing for an equal hit.
    func testAddHitMergesInAFullModelWithoutEvicting() throws {
        let model = try makeModel(maxEntries: 2)
        model.addHit(makeEntry("a", score: 1))
        model.addHit(makeEntry("b", score: 5))
        model.addHit(makeEntry("a", score: 1))
        XCTAssertEqual(mainValues(of: model), ["a", "b"])
        XCTAssertEqual(scores(of: model)[0], 1 + 0.8, accuracy: 1e-9)
    }

    // MARK: - objectAtIndex:

    func testObjectAtIndexReturnsEntriesInOrder() {
        let model = PopupModel()
        let a = makeEntry("a", score: 1)
        let b = makeEntry("b", score: 2)
        model.add(a)
        model.add(b)
        XCTAssertTrue(model.object(at: 0) as? PopupEntry === a)
        XCTAssertTrue(model.object(at: 1) as? PopupEntry === b)
    }

    // MARK: - indexOfObject:

    // The search uses -isEqual:, which for PopupEntry compares main values,
    // and finds the first equal entry.
    func testIndexOfObjectFindsTheFirstEqualEntry() {
        let model = PopupModel()
        model.add(makeEntry("a", score: 1))
        model.add(makeEntry("b", score: 2))
        model.add(makeEntry("b", score: 3))
        XCTAssertEqual(model.index(of: makeEntry("b", score: 0)), 1)
        XCTAssertEqual(model.index(of: makeEntry("a", score: 0)), 0)
    }

    func testIndexOfObjectNotFound() {
        let model = PopupModel()
        model.add(makeEntry("a", score: 1))
        XCTAssertEqual(model.index(of: makeEntry("z", score: 1)), UInt(bitPattern: NSNotFound))
    }

    // MARK: - sortByScore

    func testSortByScorePutsTheHighestScoreFirst() {
        let model = PopupModel()
        for (value, score) in [("a", 1.0), ("b", 3.0), ("c", 2.0), ("d", -1.0), ("e", 10.0)] {
            model.add(makeEntry(value, score: score))
        }
        model.sortByScore()
        XCTAssertEqual(mainValues(of: model), ["e", "b", "c", "a", "d"])
    }

    // Entries with equal scores keep the order they had before the sort.
    func testSortByScoreKeepsTiedEntriesInTheirOrder() {
        let model = PopupModel()
        var expectedHigh = [String]()
        var expectedLow = [String]()
        for i in 0..<60 {
            let value = "value \(i)"
            let score: Double = (i * 7) % 3 == 0 ? 2 : 1
            if score == 2 {
                expectedHigh.append(value)
            } else {
                expectedLow.append(value)
            }
            model.add(makeEntry(value, score: score))
        }
        model.sortByScore()
        XCTAssertEqual(mainValues(of: model), expectedHigh + expectedLow)
    }

    // MARK: - indexOfObjectWithMainValue:

    func testIndexOfObjectWithMainValueFindsTheFirstMatch() {
        let model = PopupModel()
        model.add(makeEntry("a", score: 1))
        model.add(makeEntry("b", score: 2))
        model.add(makeEntry("b", score: 3))
        XCTAssertEqual(model.indexOfObject(withMainValue: "b"), 1)
        XCTAssertEqual(model.indexOfObject(withMainValue: "a"), 0)
    }

    func testIndexOfObjectWithMainValueNotFound() {
        let model = PopupModel()
        XCTAssertEqual(model.indexOfObject(withMainValue: "a"), -1)
        model.add(makeEntry("a", score: 1))
        XCTAssertEqual(model.indexOfObject(withMainValue: "A"), -1)
    }

    // The comparison is of UTF-16 code units, so a precomposed letter does not
    // match the same letter written with a combining mark.
    func testIndexOfObjectWithMainValueComparesCodeUnits() {
        let model = PopupModel()
        model.add(makeEntry("caf\u{E9}", score: 1))
        XCTAssertEqual(model.indexOfObject(withMainValue: "cafe\u{301}"), -1)
        XCTAssertEqual(model.indexOfObject(withMainValue: "caf\u{E9}"), 0)
    }

    // MARK: - removeAllObjects

    func testRemoveAllObjectsEmptiesTheModel() {
        let model = PopupModel()
        model.add(makeEntry("a", score: 1))
        model.add(makeEntry("b", score: 1))
        model.removeAllObjects()
        XCTAssertEqual(model.count, 0)
        XCTAssertEqual(model.indexOfObject(withMainValue: "a"), -1)
    }

    // MARK: - Fast enumeration

    // Objective-C's for-in loop asks the model for its entries through
    // NSFastEnumeration, as NSFastEnumerationIterator does here.
    func testFastEnumerationVisitsEveryEntryInOrder() {
        let model = PopupModel()
        let added = (0..<40).map { makeEntry("value \($0)", score: Double($0 % 5)) }
        for entry in added {
            model.add(entry)
        }
        var iterator = NSFastEnumerationIterator(model)
        var seen = [PopupEntry]()
        while let object = iterator.next() {
            if let entry = object as? PopupEntry {
                seen.append(entry)
            }
        }
        XCTAssertEqual(seen.count, added.count)
        XCTAssertTrue(zip(seen, added).allSatisfy { $0 === $1 })
    }

    func testFastEnumerationAfterRemoveAllObjectsVisitsNothing() {
        let model = PopupModel()
        model.add(makeEntry("a", score: 1))
        model.removeAllObjects()
        var iterator = NSFastEnumerationIterator(model)
        XCTAssertNil(iterator.next())
    }

    // MARK: - Lifetimes

    // The model holds its entries strongly and lets them go when they leave it.
    func testRemoveAllObjectsReleasesTheEntries() {
        let model = PopupModel()
        weak var weakEntry: PopupEntry?
        autoreleasepool {
            let entry = makeEntry("a", score: 1)
            weakEntry = entry
            model.add(entry)
        }
        XCTAssertNotNil(weakEntry)
        autoreleasepool {
            model.removeAllObjects()
        }
        XCTAssertNil(weakEntry)
    }

    func testEvictionReleasesTheEvictedEntry() throws {
        let model = try makeModel(maxEntries: 1)
        weak var weakEntry: PopupEntry?
        autoreleasepool {
            let entry = makeEntry("a", score: 1)
            weakEntry = entry
            model.addHit(entry)
        }
        XCTAssertNotNil(weakEntry)
        autoreleasepool {
            model.addHit(makeEntry("b", score: 2))
        }
        XCTAssertNil(weakEntry)
    }

    // A hit merged into an equal entry is not kept.
    func testMergedHitIsNotKept() {
        let model = PopupModel()
        model.addHit(makeEntry("a", score: 1))
        weak var weakHit: PopupEntry?
        autoreleasepool {
            let hit = makeEntry("a", score: 1)
            weakHit = hit
            model.addHit(hit)
        }
        XCTAssertNil(weakHit)
        XCTAssertEqual(model.count, 1)
    }

    // Sorting replaces the list but keeps every entry alive.
    func testSortByScoreKeepsTheEntriesAlive() {
        let model = PopupModel()
        weak var weakEntry: PopupEntry?
        autoreleasepool {
            let entry = makeEntry("a", score: 1)
            weakEntry = entry
            model.add(entry)
            model.add(makeEntry("b", score: 2))
            model.sortByScore()
        }
        XCTAssertNotNil(weakEntry)
        XCTAssertEqual(model.indexOfObject(withMainValue: "a"), 1)
    }

    func testDeallocatingTheModelReleasesItsEntries() {
        weak var weakEntry: PopupEntry?
        weak var weakModel: PopupModel?
        autoreleasepool {
            let model = PopupModel()
            weakModel = model
            let entry = makeEntry("a", score: 1)
            weakEntry = entry
            model.add(entry)
            model.sortByScore()
        }
        XCTAssertNil(weakModel)
        XCTAssertNil(weakEntry)
    }
}
