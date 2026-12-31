//
//  iTermChangeTrackingDictionary.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/25/23.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermChangeTrackingDictionary<KeyType, ObjectType>
// Objective-C code still uses this class, and Swift cannot give Objective-C a generic class, so
// keys and values are typed Any. Once no Objective-C uses it, this wrapper is deleted and its users
// hold ChangeTrackingDictionary with the type arguments of these members of its Objective-C
// declaration:
//   @interface iTermChangeTrackingDictionary<__covariant KeyType, __covariant ObjectType> : NSObject<iTermGraphCodable>
//   @property (nonatomic, readonly) NSDictionary<KeyType, ObjectType> *dictionary;
//   @property (nonatomic, readonly) NSArray<KeyType> *allKeys;
//   - (nullable ObjectType)objectForKey:(KeyType)aKey;
//   - (void)setObject:(ObjectType _Nullable)anObject forKey:(KeyType <NSCopying>)aKey;
//   - (nullable ObjectType)objectForKeyedSubscript:(KeyType)key;
//   - (void)setObject:(nullable ObjectType)obj forKeyedSubscript:(KeyType <NSCopying>)key;
//   - (void)removeObjectForKey:(KeyType)key;
//   - (void)enumerateKeysAndObjectsUsingBlock:(void (^ NS_NOESCAPE)(KeyType key, ObjectType obj, BOOL *stop))block;
//   - (NSInteger)generationForKey:(KeyType)key;

/// The Objective-C interface of ChangeTrackingDictionary, holding one with keys and values of any
/// object type. Swift code that does not hand its dictionary to Objective-C uses
/// ChangeTrackingDictionary with its real type arguments instead.
@objc(iTermChangeTrackingDictionary)
class iTermChangeTrackingDictionary: NSObject, iTermGraphCodable {
    private let impl = ChangeTrackingDictionary<NSObject, AnyObject>()

    /// The number of keys that have a value.
    @objc var count: UInt {
        UInt(bitPattern: impl.count)
    }

    /// An immutable copy of the contents, which later changes to this object do not affect.
    @objc var dictionary: NSDictionary {
        impl.dictionary
    }

    @objc var allKeys: [Any] {
        impl.keys
    }

    @objc(objectForKey:)
    func object(forKey aKey: Any) -> Any? {
        impl[Self.objectKey(aKey)]
    }

    /// Stores `anObject` for `aKey`, or removes the key when `anObject` is nil. Either way the key
    /// gets a fresh generation, even when nothing was stored for it before.
    @objc(setObject:forKey:)
    func setObject(_ anObject: Any?, forKey aKey: NSCopying) {
        impl[Self.objectKey(aKey)] = anObject.map { $0 as AnyObject }
    }

    @objc subscript(key: Any) -> Any? {
        get {
            impl[Self.objectKey(key)]
        }
        set {
            impl[Self.objectKey(key)] = newValue.map { $0 as AnyObject }
        }
    }

    /// Removes the key's value. This is a change: the key gets a fresh generation.
    @objc(removeObjectForKey:)
    func removeObject(forKey key: Any) {
        impl.removeValue(forKey: Self.objectKey(key))
    }

    @objc(enumerateKeysAndObjectsUsingBlock:)
    func enumerateKeysAndObjects(_ block: (Any, Any) -> Void) {
        impl.forEach { key, value in
            block(key, value)
        }
    }

    /// The generation of the latest change to `key`, or 0 if it never changed.
    @objc(generationForKey:)
    func generation(forKey key: Any) -> Int {
        impl.generation(forKey: Self.objectKey(key))
    }

    // An object passed from Objective-C as id arrives as itself; a Swift value is bridged to its
    // Foundation object.
    private static func objectKey(_ key: Any) -> NSObject {
        guard let object = key as AnyObject as? NSObject else {
            it_fatalError("Key \(type(of: key)) is not an NSObject")
        }
        return object
    }

    // MARK: - iTermGraphCodable

    @objc(encodeGraphWithEncoder:)
    func encodeGraph(with encoder: iTermGraphEncoder) -> Bool {
        impl.encodeGraph(with: encoder)
    }

    /// Merges the entries of a saved record into the contents. A nil record (state saved without
    /// this dictionary) loads nothing.
    @objc(loadFromRecord:keyClass:valueClass:)
    func load(from record: iTermEncoderGraphRecord?, keyClass: AnyClass, valueClass: AnyClass) {
        impl.load(from: record, keyClass: keyClass, valueClass: valueClass)
    }
}

/// A mutable dictionary that tracks a generation number of each key, so that state restoration can
/// tell which entries changed since they were last saved. Careful! The list of generations grows
/// monotonically: removing a key gives it a new generation and keeps it.
///
/// Keys are Foundation objects, hashed with -hash and compared with -isEqual:, and each key is
/// copied when it is stored, as NSMutableDictionary does, so that a mutable key changed later
/// does not move its entry. The order of `keys`, `dictionary` and `forEach` is a Swift
/// dictionary's, which can differ from one launch to the next.
final class ChangeTrackingDictionary<Key: NSObject, Value: AnyObject> {
    // The keys of both dictionaries are copies that `store` makes or objects that `load` decodes,
    // which no caller holds, so a key's -hash cannot change after insertion unless a copy shares a
    // mutable part with its original, as a tuple of mutable strings would.
    private var contents = [Key: Value]()
    // The generation of the latest change to each key. Removing a key keeps its entry here.
    private var generations = [Key: Int]()
    // The generation of the latest change to any key.
    private var generation = 0

    /// The number of keys that have a value.
    var count: Int {
        contents.count
    }

    /// An immutable Foundation copy of the contents, which later changes to this dictionary do not
    /// affect. Its keys are the stored key objects, compared with -isEqual:.
    var dictionary: NSDictionary {
        contents as NSDictionary
    }

    /// The keys that have a value.
    var keys: [Key] {
        Array(contents.keys)
    }

    /// Reading returns the key's value. Writing stores the value, or removes the key when the
    /// value is nil; either way the key gets a fresh generation, even when nothing was stored for
    /// it before.
    subscript(key: Key) -> Value? {
        get {
            contents[key]
        }
        set {
            store(newValue, forKey: key)
        }
    }

    /// Removes the key's value. This is a change: the key gets a fresh generation.
    func removeValue(forKey key: Key) {
        store(nil, forKey: key)
    }

    /// The generation of the latest change to `key`, or 0 if it never changed.
    func generation(forKey key: Key) -> Int {
        generations[key] ?? 0
    }

    /// Calls `body` with each key and its value.
    func forEach(_ body: (Key, Value) -> Void) {
        for (key, value) in contents {
            body(key, value)
        }
    }

    private func store(_ value: Value?, forKey key: Key) {
        guard let storedKey = key.copy() as? Key else {
            it_fatalError("A copy of a \(type(of: key)) key is not a \(Key.self)")
        }
        contents[storedKey] = value
        // Fresh numbers from the shared counter, never in-place increments, so they can't equal a
        // generation saved by an earlier run. See iTermGeneration.h.
        let newGeneration = iTermGenerationNext()
        generations[storedKey] = newGeneration
        generation = newGeneration
    }

    // MARK: - Graph encoding

    /// Writes the contents as a child record named "changeTrackingDictionary" with one child per
    /// entry, whose identifier is the JSON-encoded key and whose generation is the key's.
    func encodeGraph(with encoder: iTermGraphEncoder) -> Bool {
        encoder.encodeChild(withKey: "changeTrackingDictionary",
                            identifier: "",
                            generation: generation) { subencoder in
            forEach { key, value in
                subencoder.encodeChild(withKey: "",
                                       identifier: key.jsonEncoded(),
                                       generation: generation(forKey: key)) { subsubencoder in
                    subsubencoder.encode(value, key: "")
                    return true
                }
            }
            return true
        }
        return true
    }

    /// Merges the entries of a saved record into the contents. A nil record (state saved without
    /// this dictionary) loads nothing. An entry whose identifier does not decode to an instance of
    /// `keyClass`, or whose value is missing or not an instance of `valueClass`, is skipped.
    func load(from record: iTermEncoderGraphRecord?, keyClass: AnyClass, valueClass: AnyClass) {
        guard let root = record?.childRecord(withKey: "changeTrackingDictionary", identifier: "") else {
            return
        }
        // Loading merges into the existing contents, which may have changed before the saved state
        // loaded. See iTermGenerationAdopt. Each key's generation is adopted as-is below because its
        // value is replaced by the saved one.
        generation = iTermGenerationAdopt(generation, root.generation)

        root.index().enumerateKeysAndObjects { key, value, _ in
            guard let indexKey = key as? iTermTuple<NSString, NSString>,
                  indexKey.firstObject as? String == "" else {
                return
            }
            guard let subrecord = value as? iTermEncoderGraphRecord else {
                it_fatalError("A graph record's index holds \(type(of: value)), not a graph record")
            }
            guard let keyType = keyClass as? NSObject.Type else {
                it_fatalError("Key class \(keyClass) is not a subclass of NSObject")
            }
            let savedGeneration = subrecord.generation
            // fromJsonEncodedString: returns nil when the identifier does not decode to the key
            // class, and such an entry is skipped.
            let dictionaryKey = keyType.fromJsonEncodedString(subrecord.identifier) as? Key
            let dictionaryValue = subrecord.object(withKey: "", class: valueClass) as? Value
            if let dictionaryKey, let dictionaryValue {
                contents[dictionaryKey] = dictionaryValue
                generations[dictionaryKey] = savedGeneration
                iTermGenerationRaiseFloorAbove(savedGeneration)
            }
        }
    }
}
