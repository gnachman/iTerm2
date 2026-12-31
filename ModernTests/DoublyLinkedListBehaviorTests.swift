//
//  DoublyLinkedListBehaviorTests.swift
//  iTerm2
//
//  Ported from the legacy iTermDoublyLinkedListTests.m. Exercises the ObjC
//  iTermDoublyLinkedList (distinct from the Swift DoublyLinkedList covered by
//  DoublyLinkedListTests.swift).
//

import XCTest
@testable import iTerm2SharedARC

final class DoublyLinkedListBehaviorTests: XCTestCase {
    private func makeEntry(_ value: Int) -> iTermDoublyLinkedListEntry {  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
        return iTermDoublyLinkedListEntry(object: NSNumber(value: value))  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
    }

    // The integer held by an entry, or nil when there is no entry.
    private func value(_ entry: iTermDoublyLinkedListEntry?) -> Int? {  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
        return (entry?.object as? NSNumber)?.intValue
    }

    func testPrependBuildsListInReverseInsertionOrder() {
        let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
        let e1 = makeEntry(1)
        let e2 = makeEntry(2)
        dll.prepend(e2)
        dll.prepend(e1)

        XCTAssertEqual(dll.count, 2)

        XCTAssertNil(dll.first?.dllPrevious)
        XCTAssertEqual(value(dll.first), 1)
        XCTAssertEqual(value(dll.first?.dllNext), 2)
        XCTAssertNil(dll.first?.dllNext?.dllNext)

        XCTAssertNil(dll.last?.dllNext)
        XCTAssertEqual(value(dll.last), 2)
        XCTAssertEqual(value(dll.last?.dllPrevious), 1)
        XCTAssertNil(dll.last?.dllPrevious?.dllPrevious)
    }

    func testRemoveFromTail() {
        let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
        let e1 = makeEntry(1)
        let e2 = makeEntry(2)
        dll.prepend(e2)
        dll.prepend(e1)

        dll.remove(e2)
        XCTAssertEqual(dll.count, 1)
        XCTAssertEqual(value(dll.first), 1)
        XCTAssertNil(dll.first?.dllNext)
        XCTAssertNil(dll.first?.dllPrevious)

        XCTAssertEqual(value(dll.last), 1)
        XCTAssertNil(dll.last?.dllPrevious)
        XCTAssertNil(dll.last?.dllNext)

        dll.remove(e1)
        XCTAssertEqual(dll.count, 0)
        XCTAssertNil(dll.first)
        XCTAssertNil(dll.last)
    }

    func testRemoveFromHead() {
        let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
        let e1 = makeEntry(1)
        let e2 = makeEntry(2)
        dll.prepend(e2)
        dll.prepend(e1)

        dll.remove(e1)
        XCTAssertEqual(dll.count, 1)
        XCTAssertEqual(value(dll.first), 2)
        XCTAssertNil(dll.first?.dllNext)
        XCTAssertNil(dll.first?.dllPrevious)

        XCTAssertEqual(value(dll.last), 2)
        XCTAssertNil(dll.last?.dllPrevious)
        XCTAssertNil(dll.last?.dllNext)

        dll.remove(e2)
        XCTAssertEqual(dll.count, 0)
        XCTAssertNil(dll.first)
        XCTAssertNil(dll.last)
    }

    func testRemoveMiddle() {
        let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
        let e1 = makeEntry(1)
        let e2 = makeEntry(2)
        let e3 = makeEntry(3)
        dll.prepend(e3)
        dll.prepend(e2)
        dll.prepend(e1)

        dll.remove(e2)
        XCTAssertEqual(dll.count, 2)
        XCTAssertEqual(value(dll.first), 1)
        XCTAssertEqual(value(dll.first?.dllNext), 3)
        XCTAssertNil(dll.first?.dllNext?.dllNext)
        XCTAssertNil(dll.first?.dllPrevious)

        XCTAssertEqual(value(dll.last), 3)
        XCTAssertEqual(value(dll.last?.dllPrevious), 1)
        XCTAssertNil(dll.last?.dllPrevious?.dllPrevious)
        XCTAssertNil(dll.last?.dllNext)
    }

    func testEntryHoldsTheObjectItWasMadeWith() {
        let number = NSNumber(value: 12345678.5)
        let entry = iTermDoublyLinkedListEntry(object: number)  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
        XCTAssertTrue(entry.object === number)
        XCTAssertNil(entry.dll)
        XCTAssertNil(entry.dllNext)
        XCTAssertNil(entry.dllPrevious)
    }

    // Prepending records the list in the entry, and removing an entry clears the list and both
    // of its links, whichever position it held.
    func testPrependSetsTheListAndRemoveClearsTheEntry() {
        let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
        let e1 = makeEntry(1)
        let e2 = makeEntry(2)
        let e3 = makeEntry(3)
        dll.prepend(e3)
        XCTAssertTrue(e3.dll === dll)
        XCTAssertTrue(dll.first === e3)
        XCTAssertTrue(dll.last === e3)
        dll.prepend(e2)
        dll.prepend(e1)
        XCTAssertTrue(e1.dll === dll)
        XCTAssertTrue(e2.dll === dll)
        XCTAssertTrue(e2.dllPrevious === e1)
        XCTAssertTrue(e2.dllNext === e3)

        dll.remove(e2)
        XCTAssertNil(e2.dll)
        XCTAssertNil(e2.dllNext)
        XCTAssertNil(e2.dllPrevious)
        XCTAssertTrue(e1.dllNext === e3)
        XCTAssertTrue(e3.dllPrevious === e1)

        dll.remove(e1)
        XCTAssertNil(e1.dll)
        XCTAssertNil(e1.dllNext)
        XCTAssertNil(e3.dllPrevious)
        XCTAssertTrue(dll.first === e3)
        XCTAssertTrue(dll.last === e3)

        dll.remove(e3)
        XCTAssertNil(e3.dll)
        XCTAssertEqual(dll.count, 0)
    }

    // An entry holds the entry after it strongly, so a chain stays alive from its first entry.
    func testNextLinkKeepsItsEntryAlive() {
        weak var weakSecond: iTermDoublyLinkedListEntry?  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
        var first: iTermDoublyLinkedListEntry?  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
        autoreleasepool {
            let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
            let second = makeEntry(2)
            let firstEntry = makeEntry(1)
            first = firstEntry
            dll.prepend(second)
            dll.prepend(firstEntry)
            weakSecond = second
        }
        XCTAssertNotNil(weakSecond)
        XCTAssertEqual(value(first?.dllNext), 2)
    }

    // An entry holds the entry before it weakly, so the pair does not keep each other alive.
    func testPreviousLinkDoesNotKeepItsEntryAlive() {
        weak var weakFirst: iTermDoublyLinkedListEntry?  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
        var second: iTermDoublyLinkedListEntry?  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<NSNumber>
        autoreleasepool {
            let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
            let first = makeEntry(1)
            let secondEntry = makeEntry(2)
            second = secondEntry
            dll.prepend(secondEntry)
            dll.prepend(first)
            weakFirst = first
            XCTAssertTrue(second?.dllPrevious === first)
        }
        XCTAssertNil(weakFirst)
        XCTAssertNil(second?.dllPrevious)
    }

    // An entry holds its list weakly, so the list goes away while one of its entries lives on.
    func testEntryDoesNotKeepItsListAlive() {
        weak var weakList: iTermDoublyLinkedList?  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
        let entry = makeEntry(1)
        autoreleasepool {
            let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
            dll.prepend(entry)
            weakList = dll
            XCTAssertTrue(entry.dll === dll)
        }
        XCTAssertNil(weakList)
        XCTAssertNil(entry.dll)
    }
}
