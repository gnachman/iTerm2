//
//  iTermTouchbarMappings.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/21/20.
//

import Foundation

/// The global Touch Bar map: identifiers of the form "touchbar:<uuid>" mapped to key binding action
/// dictionaries ("Action", "Text", "Label" and so on). It is read from user defaults on first use and
/// written back whenever it is set.
///
/// The map is kept as an `NSDictionary` and the Objective-C entry points take and return
/// `NSDictionary`. Items whose labels are equal are listed in the order of the dictionary's `allKeys`,
/// which for a dictionary made by Foundation is the same on every launch. A Swift dictionary's key
/// order changes from one launch to the next, so the map never passes through one on the way from
/// Objective-C. Swift callers use the `@nonobjc` methods, which take and return Swift dictionaries.
@objc(iTermTouchbarMappings)
class iTermTouchbarMappings: NSObject {
    private static let userDefaultsKey = "GlobalTouchBarMap"

    // Nil until the first read loads it.
    private static var globalMap: NSDictionary?

    // MARK: - The global map

    /// Returns the global Touch Bar map, loading it on first use.
    @objc(globalTouchBarMap)
    class func objcGlobalTouchBarMap() -> NSDictionary {
        it_betaAssert(Thread.isMainThread, "The global Touch Bar map is read and written only on the main thread")
        if let globalMap {
            return globalMap
        }
        let loaded = self.loadGlobalTouchBarMap()
        globalMap = loaded
        return loaded
    }

    @nonobjc
    class func globalTouchBarMap() -> [AnyHashable: Any] {
        // The fallback is never used, because an NSDictionary always converts to [AnyHashable: Any].
        return self.objcGlobalTouchBarMap() as? [AnyHashable: Any] ?? [:]
    }

    /// Replaces the global Touch Bar map with a copy of `src` and stores it in user defaults.
    @objc(setGlobalTouchBarMap:)
    class func objcSetGlobalTouchBarMap(_ src: NSDictionary) {
        it_betaAssert(Thread.isMainThread, "The global Touch Bar map is read and written only on the main thread")
        // The copy keeps a caller's mutable dictionary from changing the map afterwards. Copying a
        // dictionary that is already immutable returns the same object, so its key order is kept.
        guard let copied = src.copy() as? NSDictionary else {
            it_fatalError("Copying an NSDictionary did not give an NSDictionary")
        }
        globalMap = copied
        iTermUserDefaults.userDefaults().set(copied, forKey: userDefaultsKey)
    }

    @nonobjc
    class func setGlobalTouchBarMap(_ src: [AnyHashable: Any]) {
        self.objcSetGlobalTouchBarMap(src as NSDictionary)
    }

    /// Removes `item` from the global map and stores the result, whether or not the map held it.
    @objc(removeTouchbarItem:)
    class func remove(_ item: iTermTouchbarItem) {
        let map = self.objcGlobalTouchBarMap()
        self.objcSetGlobalTouchBarMap(self.dictionary(removing: item, from: map))
    }

    // MARK: - Helpers on dictionaries

    /// The identifiers of `dict` as Touch Bar items, sorted by the labels of their actions. A key that
    /// does not begin with "touchbar:" makes no item and is left out.
    @objc(sortedTouchbarItemsInDictionary:)
    class func sortedTouchbarItems(in dict: NSDictionary) -> [iTermTouchbarItem] {
        // Keys whose labels are identical keep their order in allKeys.
        let keys = (dict.allKeys as NSArray).sortedArray { key1, key2 in
            let desc1 = self.label(dict[key1])
            let desc2 = self.label(dict[key2])
            // A label is nil only when the action is not a dictionary, which only a hand-edited
            // preference produces. The results for a missing label are fixed so that such a key
            // sorts where it always has. They do not form a consistent order, so where the key
            // lands depends on which comparisons the sort makes.
            guard let desc1 else {
                return .orderedSame
            }
            guard let desc2 else {
                return .orderedDescending
            }
            // The labels are shown to the user, so they are sorted the way Finder sorts names, by
            // the current language's rules: case decides only between labels that are otherwise
            // the same, and runs of digits compare by their numeric value.
            return desc1.localizedStandardCompare(desc2)
        }
        return keys.compactMap { key in
            guard let identifier = key as? String else {
                return nil
            }
            return iTermTouchbarItem(identifier: identifier)
        }
    }

    @nonobjc
    class func sortedTouchbarItems(in dict: [String: Any]) -> [iTermTouchbarItem] {
        return self.sortedTouchbarItems(in: dict as NSDictionary)
    }

    /// `dictionary` without `item`'s entry. When `item` is not in it, the contents are unchanged.
    @objc(dictionaryByRemovingTouchbarItem:fromDictionary:)
    class func dictionary(byRemoving item: iTermTouchbarItem,
                          from dictionary: [AnyHashable: Any]) -> [AnyHashable: Any] {
        // The fallback is never used, because an NSDictionary always converts to [AnyHashable: Any].
        return self.dictionary(removing: item, from: dictionary as NSDictionary) as? [AnyHashable: Any] ?? [:]
    }

    /// Sets `touchbarItem`'s entry in `dict` to the dictionary form of `keyBindingAction`.
    @objc(updateDictionary:forTouchbarItem:action:)
    class func update(_ dict: NSMutableDictionary,
                      for touchbarItem: iTermTouchbarItem,
                      action keyBindingAction: iTermKeyBindingAction) {
        dict[touchbarItem.identifier] = keyBindingAction.dictionaryValue
    }

    // MARK: - Private

    // Works on NSDictionary throughout so that the result keeps the key order that a Foundation
    // dictionary has: the same dictionary when `item` is absent, else a mutable copy without its key.
    private class func dictionary(removing item: iTermTouchbarItem, from dictionary: NSDictionary) -> NSDictionary {
        // The fallback is never used, because an NSDictionary always converts to [AnyHashable: Any].
        guard let key = item.key(in: dictionary as? [AnyHashable: Any] ?? [:]) else {
            return dictionary
        }
        guard let temp = dictionary.mutableCopy() as? NSMutableDictionary else {
            it_fatalError("A mutable copy of an NSDictionary was not an NSMutableDictionary")
        }
        temp.removeObject(forKey: key)
        return temp
    }

    // The map in user defaults, or else the default map bundled with the app, or else an empty map.
    // The stored object is kept as it is, so the map keeps its key order.
    private class func loadGlobalTouchBarMap() -> NSDictionary {
        if let stored = iTermUserDefaults.userDefaults().object(forKey: userDefaultsKey) as? NSDictionary {
            return stored
        }
        // No target bundles DefaultGlobalTouchBarMap.plist, so this lookup finds nothing today and
        // the map starts empty. The lookup is kept so that the resource takes effect if it is ever added.
        guard let plistFile = Bundle(for: self).path(forResource: "DefaultGlobalTouchBarMap", ofType: "plist") else {
            return NSDictionary()
        }
        return NSDictionary(contentsOfFile: plistFile) ?? NSDictionary()
    }

    // The label of the action that `value` describes, or nil when `value` is not a dictionary.
    private class func label(_ value: Any?) -> String? {
        guard let dictionary = value as? [AnyHashable: Any] else {
            return nil
        }
        return iTermKeyBindingAction.withDictionary(dictionary)?.label
    }
}
