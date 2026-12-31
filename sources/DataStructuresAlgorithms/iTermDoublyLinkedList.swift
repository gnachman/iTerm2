//
//  iTermDoublyLinkedList.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/5/19.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedListEntry<T>
// Swift cannot give Objective-C a generic class, so the object an entry holds is typed AnyObject,
// and its list and its neighbors are typed without a type argument. Once no Objective-C uses the
// class, it becomes generic again, with these members of its Objective-C declaration taking the
// type parameter T:
//   @interface iTermDoublyLinkedListEntry<T>: NSObject
//   @property (nullable, nonatomic, weak) iTermDoublyLinkedList<T> *dll;
//   @property (nullable, nonatomic, strong) iTermDoublyLinkedListEntry<T> *dllNext;
//   @property (nullable, nonatomic, weak) iTermDoublyLinkedListEntry<T> *dllPrevious;
//   @property (nonatomic, strong, readonly) T object;
//   - (instancetype)initWithObject:(T)object NS_DESIGNATED_INITIALIZER;
//
// One entry of an iTermDoublyLinkedList, holding one object. An entry belongs to at most one list
// at a time. It holds the entry after it strongly and the entry before it weakly, so a list's
// entries never form a retain cycle, and it holds its list weakly, since the list holds its first
// and last entries.
@objc(iTermDoublyLinkedListEntry)
final class iTermDoublyLinkedListEntry: NSObject {
    // The list this entry is in, or nil when it is in none.
    @objc weak var dll: iTermDoublyLinkedList?

    // The entry after this one, or nil when this entry is the last or in no list.
    @objc var dllNext: iTermDoublyLinkedListEntry?

    // The entry before this one, or nil when this entry is the first or in no list.
    @objc weak var dllPrevious: iTermDoublyLinkedListEntry?

    // The object this entry holds.
    @objc let object: AnyObject

    @objc(initWithObject:)
    init(object: AnyObject) {
        self.object = object
        super.init()
    }
}

// SWIFT-MIGRATION-GENERIC: iTermDoublyLinkedList<T>
// Swift cannot give Objective-C a generic class, so the list's entries are typed without a type
// argument. Once no Objective-C uses the class, it becomes generic again, with these members of
// its Objective-C declaration taking the type parameter T:
//   @interface iTermDoublyLinkedList<T>: NSObject
//   @property (nullable, nonatomic, readonly) iTermDoublyLinkedListEntry<T> *first;
//   @property (nullable, nonatomic, readonly) iTermDoublyLinkedListEntry<T> *last;
//   - (void)prepend:(iTermDoublyLinkedListEntry<T> *)object;
//   - (void)remove:(iTermDoublyLinkedListEntry<T> *)object;
//
// A doubly linked list of entries, which callers make and keep themselves so that an entry can be
// removed in constant time. Adding and removing an entry stores a few references and allocates
// nothing.
@objc(iTermDoublyLinkedList)
final class iTermDoublyLinkedList: NSObject {
    private var firstEntry: iTermDoublyLinkedListEntry?
    private var lastEntry: iTermDoublyLinkedListEntry?
    private var entryCount = 0

    // The list keeps its first entry, last entry and count in private storage and exposes them
    // through computed properties. Objective-C therefore sees all three as read only, and the class
    // does not respond to a setter selector for any of them.
    @objc var first: iTermDoublyLinkedListEntry? { firstEntry }
    @objc var last: iTermDoublyLinkedListEntry? { lastEntry }
    @objc var count: Int { entryCount }

    // Makes `object` the first entry. The entry must be in no list.
    @objc(prepend:)
    func prepend(_ object: iTermDoublyLinkedListEntry) {
        it_assert(object.dll == nil, "Entry is already in a list")
        it_assert(object.dllNext == nil, "Entry not in a list has a next entry")
        it_assert(object.dllPrevious == nil, "Entry not in a list has a previous entry")

        entryCount += 1
        object.dll = self
        guard let oldFirst = firstEntry else {
            it_assert(lastEntry == nil, "Empty list has a last entry")
            firstEntry = object
            lastEntry = object
            return
        }
        it_assert(lastEntry != nil, "Nonempty list has no last entry")

        oldFirst.dllPrevious = object
        object.dllNext = oldFirst
        firstEntry = object
    }

    // Unlinks `object`, which must be in this list, and leaves it in no list.
    @objc(remove:)
    func remove(_ object: iTermDoublyLinkedListEntry) {
        it_assert(object.dll === self, "Entry is not in this list")
        entryCount -= 1
        if firstEntry === object {
            firstEntry = object.dllNext
        }
        if lastEntry === object {
            lastEntry = object.dllPrevious
        }
        object.dllPrevious?.dllNext = object.dllNext
        object.dllNext?.dllPrevious = object.dllPrevious
        object.dll = nil
        object.dllNext = nil
        object.dllPrevious = nil
    }
}
