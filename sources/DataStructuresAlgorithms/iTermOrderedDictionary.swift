//
//  iTermOrderedDictionary.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/29/20.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermOrderedDictionary<KeyType, ObjectType>
// Objective-C code still uses this class, and Swift cannot give Objective-C a generic class, so keys
// are typed NSObject and values AnyObject. Objective-C users that had type arguments name them with
// iTermSwiftErasedGeneric. Once no Objective-C uses this class, its users can hold the generic
// OrderedDictionary<Key, Value> below instead. These are the members of the class's former
// Objective-C interface that took the type parameters:
//   @interface iTermOrderedDictionary<__covariant KeyType, __covariant ObjectType> : NSObject
//   + (instancetype)byMapping:(nullable NSArray<ObjectType> *)array
//                       block:(nullable KeyType _Nullable (^NS_NOESCAPE)(NSUInteger index, ObjectType object))block;
//   + (instancetype)byMappingEnumerator:(nullable NSEnumerator<ObjectType> *)array
//                                 block:(nullable KeyType (^NS_NOESCAPE)(NSUInteger index, ObjectType object))block;
//   + (instancetype)withTuples:(NSArray<iTermTuple<KeyType, ObjectType> *> *)tuples;
//   - (NSArray<KeyType> *)keys;
//   - (NSArray<ObjectType> *)values;
//   - (nullable ObjectType)objectForKeyedSubscript:(KeyType)key;
//
// An immutable dictionary for Objective-C that remembers the order of its keys. Keys are compared
// with -isEqual: and -hash, because NSObject's Hashable conformance uses them, and the lookup table
// keeps a copy of each key, as NSDictionary does, so a mutable key changed afterward still finds its
// value under its old contents. Instances never change after they are made, so any thread may use
// one.
@objc(iTermOrderedDictionary)
final class iTermOrderedDictionary: NSObject {
    private let impl: OrderedDictionary<NSObject, AnyObject>

    required init(_ impl: OrderedDictionary<NSObject, AnyObject>) {
        self.impl = impl
    }

    // An empty dictionary.
    override convenience init() {
        self.init(OrderedDictionary(pairs: []))
    }

    // The key the lookup table keeps: a copy, made with -copy as NSDictionary makes one.
    private static func storedKey(_ key: NSObject) -> NSObject {
        guard let copy = key.copy() as? NSObject else {
            it_fatalError("The copy of the key \(key) is not an NSObject")
        }
        return copy
    }

    // Maps each element of the array to a key with the block. See byMappingEnumerator(_:block:).
    @objc(byMapping:block:)
    class func byMapping(_ array: [AnyObject]?,
                         block: ((UInt, AnyObject) -> NSObject?)?) -> Self {
        return make(elements: array ?? [], block: block)
    }

    // Maps each object the enumerator gives to a key with the block. An object whose key is nil,
    // or whose key is already in the dictionary, is left out, so the first object with each key
    // wins. The block's index is the number of keys accepted so far, not the object's position.
    @objc(byMappingEnumerator:block:)
    class func byMappingEnumerator(_ enumerator: NSEnumerator?,
                                   block: ((UInt, AnyObject) -> NSObject?)?) -> Self {
        let objects = AnyIterator<AnyObject> {
            enumerator?.nextObject().map { $0 as AnyObject }
        }
        return make(elements: IteratorSequence(objects), block: block)
    }

    private class func make<S: Sequence>(elements: S,
                                         block: ((UInt, AnyObject) -> NSObject?)?) -> Self where S.Element == AnyObject {
        let impl = OrderedDictionary<NSObject, AnyObject>(mapping: elements,
                                                          storageKey: storedKey) { index, element in
            guard let block else {
                it_fatalError("A nil block was given elements to map")
            }
            return block(UInt(bitPattern: index), element)
        }
        return self.init(impl)
    }

    // Each tuple's first object is a key and its second object that key's value. Every key is
    // listed in tuple order, repeats included. A later tuple's value replaces an earlier one's for
    // the same key, and a nil value removes the key's value, leaving the key listed without one.
    //
    // The array is typed [AnyObject], an NSArray of id to Objective-C, because Objective-C does not
    // accept an array of iTermTuple<NSString *, NSString *> where one of iTermTuple<id, id> is
    // declared.
    @objc(withTuples:)
    class func withTuples(_ tuples: [AnyObject]) -> Self {
        let pairs = tuples.map { object -> (NSObject, AnyObject?) in
            guard let tuple = object as? iTermTuple<AnyObject, AnyObject> else {
                it_fatalError("withTuples: was given \(object), which is not a tuple")
            }
            guard let key = tuple.firstObject as? NSObject else {
                it_fatalError("A tuple has no key: \(tuple)")
            }
            return (key, tuple.secondObject)
        }
        return self.init(OrderedDictionary(pairs: pairs, storageKey: storedKey))
    }

    // "ok" when no key is listed twice. Otherwise, the description of each key that is listed more
    // than once, separated by a comma and a space.
    @objc var debugString: String {
        let duplicates = impl.duplicateKeys
        if duplicates.isEmpty {
            return "ok"
        }
        return duplicates.map { $0.description }.joined(separator: ", ")
    }

    // The keys are typed AnyObject so that Objective-C sees an NSArray of id, which a caller can
    // enumerate with a block that takes the keys' own class.
    @objc func keys() -> [AnyObject] {
        return impl.keys
    }

    // The value of each key, in key order. A key with no value is left out.
    @objc func values() -> [AnyObject] {
        return impl.values
    }

    @objc subscript(key: NSObject) -> AnyObject? {
        return impl[key]
    }
}

// An immutable dictionary that remembers the order of its keys.
struct OrderedDictionary<Key: Hashable, Value> {
    // Every key, in order. A dictionary made from pairs may list a key more than once.
    let keys: [Key]
    private let storage: [Key: Value]

    // Maps each element to a key with keyForElement, which receives the number of keys accepted so
    // far and the element. An element whose key is nil, or whose key is already present, is left
    // out, so the first element with each key wins. storageKey gives the key the lookup table keeps
    // in place of each key (for example a copy, so that later changes to a mutable key do not
    // affect lookups); `keys` lists the keys themselves.
    init<S: Sequence>(mapping elements: S,
                      storageKey: (Key) -> Key = { $0 },
                      keyForElement: (Int, Value) -> Key?) where S.Element == Value {
        var keys = [Key]()
        var storage = [Key: Value]()
        for element in elements {
            guard let key = keyForElement(keys.count, element), storage[key] == nil else {
                continue
            }
            keys.append(key)
            storage[storageKey(key)] = element
        }
        self.keys = keys
        self.storage = storage
    }

    // Lists every key of the pairs in order, repeats included. A later pair's value replaces an
    // earlier one's for the same key, and a nil value removes the key's value, leaving the key
    // listed without one. storageKey is as for init(mapping:storageKey:keyForElement:).
    init(pairs: [(Key, Value?)], storageKey: (Key) -> Key = { $0 }) {
        var storage = [Key: Value]()
        for (key, value) in pairs {
            storage[storageKey(key)] = value
        }
        self.keys = pairs.map { $0.0 }
        self.storage = storage
    }

    // The value of each key, in key order. A key with no value is left out.
    var values: [Value] {
        return keys.compactMap { storage[$0] }
    }

    subscript(key: Key) -> Value? {
        return storage[key]
    }

    // Each key listed more than once, once, in the order of its first appearance.
    var duplicateKeys: [Key] {
        var counts = [Key: Int]()
        for key in keys {
            counts[key, default: 0] += 1
        }
        var named = Set<Key>()
        return keys.filter { counts[$0, default: 0] > 1 && named.insert($0).inserted }
    }
}
