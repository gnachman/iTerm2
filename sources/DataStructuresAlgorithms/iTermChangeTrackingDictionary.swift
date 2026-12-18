//
//  iTermChangeTrackingDictionary.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/25/23.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermChangeTrackingDictionary<KeyType, ObjectType>
// Objective-C code still uses this class, and Swift cannot give Objective-C a generic class, so
// keys and values are typed Any. Once no Objective-C uses the class, it becomes generic again, with
// these members of its Objective-C declaration taking the type parameters KeyType and ObjectType:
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

/// A mutable dictionary that tracks a generation number of each key. Careful! The list of
/// generations grows monotonically: removing a key gives it a new generation and keeps it.
@objc(iTermChangeTrackingDictionary)
class iTermChangeTrackingDictionary: NSObject, iTermGraphCodable {
    // The contents are kept in Foundation dictionaries, not Swift dictionaries, because callers can
    // see three differences. NSMutableDictionary copies each key it stores. It compares NSString
    // keys by their UTF-16 code units, where Swift String keys would make the precomposed and
    // decomposed forms of the same text one key. And its key order, which `dictionary`, `allKeys`
    // and enumeration report, is the same on every launch, unlike a Swift dictionary's.
    private let impl = NSMutableDictionary()
    // The generation of the latest change to each key, as an NSNumber, keyed as `impl` is.
    private let generations = NSMutableDictionary()
    // The generation of the latest change to any key.
    private var generation = 0

    /// The number of keys that have a value.
    @objc var count: UInt {
        UInt(bitPattern: impl.count)
    }

    /// An immutable copy of the contents, which later changes to this object do not affect.
    @objc var dictionary: NSDictionary {
        guard let snapshot = impl.copy() as? NSDictionary else {
            it_fatalError("A copy of an NSMutableDictionary is always an NSDictionary")
        }
        return snapshot
    }

    @objc var allKeys: [Any] {
        impl.allKeys
    }

    @objc(objectForKey:)
    func object(forKey aKey: Any) -> Any? {
        impl[aKey]
    }

    /// Stores `anObject` for `aKey`, or removes the key when `anObject` is nil. Either way the key
    /// gets a fresh generation, even when nothing was stored for it before.
    @objc(setObject:forKey:)
    func setObject(_ anObject: Any?, forKey aKey: NSCopying) {
        store(anObject, forKey: aKey)
    }

    @objc subscript(key: Any) -> Any? {
        get {
            impl[key]
        }
        set {
            store(newValue, forKey: key)
        }
    }

    /// Removes the key's value. This is a change: the key gets a fresh generation.
    @objc(removeObjectForKey:)
    func removeObject(forKey key: Any) {
        store(nil, forKey: key)
    }

    private func store(_ object: Any?, forKey key: Any) {
        impl[key] = object
        // Fresh numbers from the shared counter, never in-place increments, so they can't equal a
        // generation saved by an earlier run. See iTermGeneration.h.
        let newGeneration = iTermGenerationNext()
        generations[key] = NSNumber(value: newGeneration)
        generation = newGeneration
    }

    @objc(enumerateKeysAndObjectsUsingBlock:)
    func enumerateKeysAndObjects(_ block: (Any, Any) -> Void) {
        // NSDictionary's own block enumeration, so that the order is the one
        // the dictionary has always given.
        impl.enumerateKeysAndObjects { key, obj, _ in
            block(key, obj)
        }
    }

    /// The generation of the latest change to `key`, or 0 if it never changed.
    @objc(generationForKey:)
    func generation(forKey key: Any) -> Int {
        (generations[key] as? NSNumber)?.intValue ?? 0
    }

    // MARK: - iTermGraphCodable

    @objc(encodeGraphWithEncoder:)
    func encodeGraph(with encoder: iTermGraphEncoder) -> Bool {
        encoder.encodeChild(withKey: "changeTrackingDictionary",
                            identifier: "",
                            generation: generation) { subencoder in
            impl.enumerateKeysAndObjects { key, obj, _ in
                guard let keyObject = key as? NSObject else {
                    it_fatalError("Key \(type(of: key)) is not an NSObject and cannot be JSON encoded")
                }
                subencoder.encodeChild(withKey: "",
                                       identifier: keyObject.jsonEncoded(),
                                       generation: generation(forKey: key)) { subsubencoder in
                    subsubencoder.encode(obj, key: "")
                    return true
                }
            }
            return true
        }
        return true
    }

    /// Merges the entries of a saved record into the contents. A nil record (state saved without
    /// this dictionary) loads nothing.
    @objc(loadFromRecord:keyClass:valueClass:)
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
            let dictionaryKey = keyType.fromJsonEncodedString(subrecord.identifier)
            let dictionaryValue = subrecord.object(withKey: "", class: valueClass)
            if let dictionaryKey, let dictionaryValue {
                impl[dictionaryKey] = dictionaryValue
                generations[dictionaryKey] = NSNumber(value: savedGeneration)
                iTermGenerationRaiseFloorAbove(savedGeneration)
            }
        }
    }
}
