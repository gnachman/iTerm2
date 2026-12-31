//
//  iTermDoublyLinkedList.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/5/19.
//

import Foundation

// An object that can be a node of an IntrusiveDoublyLinkedList. The links live in the node itself,
// so adding a node to a list allocates nothing, and a caller that keeps a node can remove it in
// constant time. The members carry a `dll` prefix so that they do not collide with a conforming
// class's own properties.
//
// A conforming class must store dllList and dllPrevious weakly and dllNext strongly. The list holds
// its first and last nodes strongly and each node holds the one after it, so a list keeps all of
// its nodes alive while nodes keep neither their list nor the node before them alive, and no retain
// cycle forms.
protocol IntrusiveDoublyLinkedListNode: AnyObject {
    // The list this node is in, or nil when it is in none.
    var dllList: IntrusiveDoublyLinkedList<Self>? { get set }

    // The node after this one, or nil when this node is the last or in no list.
    var dllNext: Self? { get set }

    // The node before this one, or nil when this node is the first or in no list.
    var dllPrevious: Self? { get set }
}

// A doubly linked list of nodes that callers make and keep themselves, so that removing a node takes
// constant time. Adding and removing a node stores a few references and allocates nothing. A node
// belongs to at most one list at a time. Not thread safe.
//
// The class inherits from NSObject only for speed. Every node in a list holds a weak reference to
// the list, and adding or removing a node reads and writes that reference. A weak reference to a
// native Swift object moves the object's reference counts to a side table, which slows each of
// those reads and every retain and release of the list; for an Objective-C object the runtime
// keeps weak references in its own table and leaves the object's reference counts alone. In an
// optimized build, iTermCache's read of an entry, which removes and prepends one node, took about
// 19 ns longer with a native Swift list.
final class IntrusiveDoublyLinkedList<Node: IntrusiveDoublyLinkedListNode>: NSObject {
    private(set) var first: Node?
    private(set) var last: Node?
    private(set) var count = 0

    // The object that callers use to identify this list, such as the Objective-C class that holds
    // it. That object owns this list, so this reference is weak.
    weak var owner: AnyObject?

    // Makes `node` the first node. The node must be in no list.
    func prepend(_ node: Node) {
        it_assert(node.dllList == nil, "Node is already in a list")
        it_assert(node.dllNext == nil, "Node not in a list has a next node")
        it_assert(node.dllPrevious == nil, "Node not in a list has a previous node")

        count += 1
        node.dllList = self
        guard let oldFirst = first else {
            it_assert(last == nil, "Empty list has a last node")
            first = node
            last = node
            return
        }
        it_assert(last != nil, "Nonempty list has no last node")

        oldFirst.dllPrevious = node
        node.dllNext = oldFirst
        first = node
    }

    // Unlinks `node`, which must be in this list, and leaves it in no list.
    func remove(_ node: Node) {
        it_assert(node.dllList === self, "Node is not in this list")
        count -= 1
        if first === node {
            first = node.dllNext
        }
        if last === node {
            last = node.dllPrevious
        }
        node.dllPrevious?.dllNext = node.dllNext
        node.dllNext?.dllPrevious = node.dllPrevious
        node.dllList = nil
        node.dllNext = nil
        node.dllPrevious = nil
    }
}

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
// One entry of an iTermDoublyLinkedList, holding one object. The entry is itself the node of the
// list's IntrusiveDoublyLinkedList, so the list hands back as its first or last the same entry
// object that its caller made, and making an entry allocates one object. An entry belongs to at
// most one list at a time. It holds the entry after it strongly and the entry before it weakly, so
// a list's entries never form a retain cycle, and it holds its list weakly, since the list holds
// its first and last entries.
@objc(iTermDoublyLinkedListEntry)
final class iTermDoublyLinkedListEntry: NSObject, IntrusiveDoublyLinkedListNode {
    // The list this entry is in, or nil when it is in none. The iTermDoublyLinkedList that owns
    // that list is its only strong owner, so the two go away together.
    weak var dllList: IntrusiveDoublyLinkedList<iTermDoublyLinkedListEntry>?

    // The iTermDoublyLinkedList this entry is in, or nil when it is in none.
    @objc var dll: iTermDoublyLinkedList? {
        get {
            dllList?.owner as? iTermDoublyLinkedList
        }
        set {
            dllList = newValue?.impl
        }
    }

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
// argument. Once no Objective-C uses the class, this wrapper is deleted and its users hold an
// IntrusiveDoublyLinkedList whose node type carries T, such as iTermDoublyLinkedListEntry made
// generic over T, or a node class of the user's own. These are the members of the class's former
// Objective-C declaration that took the type parameter T:
//   @interface iTermDoublyLinkedList<T>: NSObject
//   @property (nullable, nonatomic, readonly) iTermDoublyLinkedListEntry<T> *first;
//   @property (nullable, nonatomic, readonly) iTermDoublyLinkedListEntry<T> *last;
//   - (void)prepend:(iTermDoublyLinkedListEntry<T> *)object;
//   - (void)remove:(iTermDoublyLinkedListEntry<T> *)object;
//
// A doubly linked list of entries for Objective-C, which callers make and keep themselves so that
// an entry can be removed in constant time. Every member forwards to an IntrusiveDoublyLinkedList
// whose nodes are the entries. Adding and removing an entry stores a few references and allocates
// nothing.
@objc(iTermDoublyLinkedList)
final class iTermDoublyLinkedList: NSObject {
    fileprivate let impl = IntrusiveDoublyLinkedList<iTermDoublyLinkedListEntry>()

    override init() {
        super.init()
        impl.owner = self
    }

    // These are computed properties, so Objective-C sees all three as read only and the class does
    // not respond to a setter selector for any of them.
    @objc var first: iTermDoublyLinkedListEntry? { impl.first }
    @objc var last: iTermDoublyLinkedListEntry? { impl.last }
    @objc var count: Int { impl.count }

    // Makes `object` the first entry. The entry must be in no list.
    @objc(prepend:)
    func prepend(_ object: iTermDoublyLinkedListEntry) {
        impl.prepend(object)
    }

    // Unlinks `object`, which must be in this list, and leaves it in no list.
    @objc(remove:)
    func remove(_ object: iTermDoublyLinkedListEntry) {
        impl.remove(object)
    }
}
