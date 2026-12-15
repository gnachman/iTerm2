//
//  iTermKeyLabels.swift
//  iTerm2
//
//  Created by George Nachman on 12/30/16.
//

import Foundation

/// One entry of a session's stack of key labels. A program pushes the
/// session's current key labels under a name and later pops them by that
/// name. The session saves the stack in its window arrangement as the
/// dictionaries that `dictionaryValue` returns and restores each entry with
/// `init(dictionary:)`, so the keys "map" and "name" are a saved format.
@objc(iTermKeyLabels)
class iTermKeyLabels: NSObject {
    /// The labels, keyed by key name. The object is held, not copied, so
    /// whoever sets it shares it with this entry.
    @objc var map: NSMutableDictionary?

    /// The name the entry was pushed under, which a pop may look for.
    @objc var name: String?

    /// The dictionary saved in an arrangement. It holds the map object itself
    /// under "map" and the name under "name". A missing map is saved as an
    /// empty dictionary and a missing name as the empty string, so both keys
    /// are always present.
    @objc var dictionaryValue: NSDictionary {
        // The result is built as an NSDictionary, not a Swift dictionary,
        // because an archive or binary property list writes its keys in the
        // dictionary's enumeration order. An NSDictionary with these keys
        // enumerates them in the same order in every launch, so a saved
        // arrangement holds the same bytes each time. A Swift dictionary seeds
        // its hashing per process and per instance, so its order would vary.
        let savedMap: NSDictionary = map ?? NSDictionary()
        return NSDictionary(objects: [savedMap, name ?? ""],
                            forKeys: ["map" as NSString, "name" as NSString])
    }

    override init() {
        super.init()
    }

    /// Restores an entry from a dictionary that `dictionaryValue` produced.
    /// The map is a mutable copy of the saved one, so changing it leaves the
    /// saved dictionary alone. Because the dictionary comes from a saved
    /// arrangement, which may be damaged, a missing map or one that is not a
    /// dictionary becomes an empty map, and a missing name or one that is not
    /// a string becomes the empty string.
    @objc(initWithDictionary:)
    init(dictionary: [AnyHashable: Any]?) {
        // The copy stays a Foundation dictionary. Converting it to a Swift
        // dictionary would merge keys that are equal only under Unicode
        // canonical equivalence, which NSDictionary keeps apart.
        let savedMap = dictionary?["map"] as? NSDictionary ?? NSDictionary()
        map = savedMap.mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary()
        name = dictionary?["name"] as? String ?? ""
        super.init()
    }
}
