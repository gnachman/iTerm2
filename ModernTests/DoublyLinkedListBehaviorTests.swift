//
//  DoublyLinkedListBehaviorTests.swift
//  iTerm2
//
//  Ported from the legacy iTermDoublyLinkedListTests.m. Exercises the ObjC
//  iTermDoublyLinkedList (distinct from the Swift DoublyLinkedList covered by
//  DoublyLinkedListTests.swift) and the IntrusiveDoublyLinkedList it forwards to.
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

    // Objective-C can set an entry's list directly. The entry then reports that list until it is
    // set to nil.
    func testSettingTheListOfAnEntry() {
        let dll = iTermDoublyLinkedList()  // SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<NSNumber>
        let entry = makeEntry(1)
        entry.dll = dll
        XCTAssertTrue(entry.dll === dll)
        entry.dll = nil
        XCTAssertNil(entry.dll)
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
        // The list the entry refers to internally goes away with the Objective-C list. If the
        // entry held it strongly, the list and its entries would keep each other alive.
        XCTAssertNil(entry.dllList)
    }
}

// A node with an integer value, for testing IntrusiveDoublyLinkedList through its Swift interface.
private final class TestNode: IntrusiveDoublyLinkedListNode {
    let value: Int
    weak var dllList: IntrusiveDoublyLinkedList<TestNode>?
    var dllNext: TestNode?
    weak var dllPrevious: TestNode?

    init(_ value: Int) {
        self.value = value
    }
}

final class IntrusiveDoublyLinkedListTests: XCTestCase {
    // More nodes than any test's list holds. A walk that gets this far stops, so that links that
    // form a cycle make the test fail instead of hang.
    private static let walkLimit = 10

    // The values of the list's nodes from first to last, following the next links.
    private func forwardValues(_ list: IntrusiveDoublyLinkedList<TestNode>) -> [Int] {
        var result = [Int]()
        var node = list.first
        while let current = node {
            result.append(current.value)
            if result.count > Self.walkLimit {
                // The links form a cycle.
                break
            }
            node = current.dllNext
        }
        return result
    }

    // The values of the list's nodes from last to first, following the previous links.
    private func backwardValues(_ list: IntrusiveDoublyLinkedList<TestNode>) -> [Int] {
        var result = [Int]()
        var node = list.last
        while let current = node {
            result.append(current.value)
            if result.count > Self.walkLimit {
                // The links form a cycle.
                break
            }
            node = current.dllPrevious
        }
        return result
    }

    // Builds a list holding `values` in order, by prepending them in reverse.
    private func makeList(_ values: [Int]) -> (IntrusiveDoublyLinkedList<TestNode>, [TestNode]) {
        let list = IntrusiveDoublyLinkedList<TestNode>()
        let nodes = values.map { TestNode($0) }
        for node in nodes.reversed() {
            list.prepend(node)
        }
        return (list, nodes)
    }

    func testPrependMakesTheNodeFirstAndLinksBothWays() {
        let list = IntrusiveDoublyLinkedList<TestNode>()
        XCTAssertNil(list.first)
        XCTAssertNil(list.last)
        XCTAssertEqual(list.count, 0)

        let third = TestNode(3)
        let second = TestNode(2)
        let first = TestNode(1)
        list.prepend(third)
        list.prepend(second)
        list.prepend(first)

        XCTAssertEqual(list.count, 3)
        XCTAssertTrue(list.first === first)
        XCTAssertTrue(list.last === third)
        XCTAssertEqual(forwardValues(list), [1, 2, 3])
        XCTAssertEqual(backwardValues(list), [3, 2, 1])
        XCTAssertTrue(first.dllList === list)
        XCTAssertTrue(second.dllList === list)
        XCTAssertTrue(third.dllList === list)
    }

    func testRemoveJoinsTheNeighborsOfAMiddleNode() {
        let (list, nodes) = makeList([1, 2, 3])

        list.remove(nodes[1])

        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(forwardValues(list), [1, 3])
        XCTAssertEqual(backwardValues(list), [3, 1])
    }

    func testRemovingTheEndsMovesFirstAndLast() {
        let (list, nodes) = makeList([1, 2, 3])

        list.remove(nodes[0])
        XCTAssertTrue(list.first === nodes[1])
        XCTAssertTrue(list.last === nodes[2])

        list.remove(nodes[2])
        XCTAssertTrue(list.first === nodes[1])
        XCTAssertTrue(list.last === nodes[1])
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(forwardValues(list), [2])
        XCTAssertEqual(backwardValues(list), [2])

        list.remove(nodes[1])
        XCTAssertNil(list.first)
        XCTAssertNil(list.last)
        XCTAssertEqual(list.count, 0)
    }

    // A removed node is in no list and has no links, so it can be prepended again, which is how a
    // cache moves the node it just read to the front.
    func testRemovedNodeCanBePrependedAgain() {
        let (list, nodes) = makeList([1, 2, 3])

        list.remove(nodes[1])
        // Prepending a node that still records a list or a link stops the process, so the test
        // stops here instead when the removal left one behind.
        guard nodes[1].dllList == nil, nodes[1].dllNext == nil, nodes[1].dllPrevious == nil else {
            XCTFail("The removed node still records a list or a link")
            return
        }
        list.prepend(nodes[1])

        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(forwardValues(list), [2, 1, 3])
        XCTAssertEqual(backwardValues(list), [3, 1, 2])
    }
}
