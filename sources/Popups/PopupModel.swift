//
//  PopupModel.swift
//  iTerm2SharedARC
//
//  The list of entries behind the autocomplete, paste history, command
//  history and recent directories popups.
//

import Foundation

@objc(PopupModel)
class PopupModel: NSObject, NSFastEnumeration {
    // The entries, in display order. Every object in it is a PopupEntry. It
    // stays a Foundation array because fast enumeration is answered by the
    // array itself, which needs one array object whose enumeration state
    // stays valid from call to call and which detects being changed during
    // an enumeration.
    private var values = NSMutableArray()

    // The most entries addHit: keeps, or a negative number for no limit.
    private let maxEntries: Int32

    @objc
    override init() {
        maxEntries = -1
        super.init()
    }

    @objc(initWithMaxEntries:)
    init(maxEntries: Int32) {
        self.maxEntries = maxEntries
        super.init()
    }

    @objc var count: UInt {
        return it_narrow(values.count, to: UInt.self)
    }

    @objc
    func removeAllObjects() {
        values.removeAllObjects()
    }

    // Appends the object without merging it into an equal entry and without
    // looking at the maximum.
    @objc(addObject:)
    func add(_ object: Any?) {
        guard let object else {
            it_fatalError("Nil added to a PopupModel")
        }
        values.add(object)
    }

    // Every object in the model is a PopupEntry, because the popups add only
    // entries.
    private func popupEntry(_ object: Any) -> PopupEntry {
        guard let entry = object as? PopupEntry else {
            it_fatalError("A PopupModel holds \(type(of: object)), which is not a PopupEntry")
        }
        return entry
    }

    // The first entry equal to the given one. PopupEntry's -isEqual: compares
    // main values.
    @objc(entryEqualTo:)
    private func entry(equalTo entry: PopupEntry) -> PopupEntry? {
        for object in values {
            let candidate = popupEntry(object)
            if candidate.isEqual(entry) {
                return candidate
            }
        }
        return nil
    }

    // Removes the entry with the lowest score (the first of several with the
    // same lowest score) and every other entry equal to it.
    @objc
    private func removeLowestScoringEntry() {
        var entryWithMinScore: PopupEntry?
        for object in values {
            let entry = popupEntry(object)
            if entryWithMinScore.map({ entry.score < $0.score }) ?? true {
                entryWithMinScore = entry
            }
        }
        if let entryWithMinScore {
            values.remove(entryWithMinScore)
        }
    }

    // Adds a hit. A hit equal to an entry already in the model adds its score,
    // scaled by the entry's hit multiplier, to that entry and is not kept. Any
    // other hit is appended, first evicting the lowest-scoring entry when the
    // model has a maximum and holds that many.
    @objc(addHit:)
    func addHit(_ object: PopupEntry?) {
        guard let object else {
            it_fatalError("Nil hit added to a PopupModel")
        }
        if let entry = entry(equalTo: object) {
            let hitMultiplier = entry.advanceHitMult()
            // Each processor keeps the rounding this sum has always had. On
            // arm64 the product of the hit's score and the multiplier is not
            // rounded before it is added (one fused multiply-add), and on
            // x86_64 it is rounded first. The two can differ in the last bit.
#if arch(arm64)
            entry.score = entry.score.addingProduct(object.score, hitMultiplier)
#else
            entry.score = entry.score + object.score * hitMultiplier
#endif
            DLog("Add additional hit for \(d(entry.mainValue)) bringing score to \(entry.score)")
        } else if maxEntries < 0 || values.count < numericCast(maxEntries) {
            add(object)
            DLog("Add entry for \(d(object.mainValue)) with score \(object.score)")
        } else {
            removeLowestScoringEntry()
            add(object)
            DLog("Not adding entry because max of \(maxEntries) hit")
        }
    }

    // An index past the end raises, as NSArray does.
    @objc(objectAtIndex:)
    func object(at index: UInt) -> Any? {
        return values.object(at: it_narrow(index, to: Int.self))
    }

    // SWIFT-MIGRATION-UNSAFE(system): NSFastEnumeration's only requirement takes the enumeration state and the object buffer as pointers, which Objective-C's for-in loop passes; they go straight to the array's own implementation.
    func countByEnumerating(with state: UnsafeMutablePointer<NSFastEnumerationState>, objects buffer: AutoreleasingUnsafeMutablePointer<AnyObject?>, count len: Int) -> Int {
        return values.countByEnumerating(with: state, objects: buffer, count: len)
    }

    // The index of the first entry equal to the object (PopupEntry compares
    // main values), or NSNotFound.
    @objc(indexOfObject:)
    func index(of object: Any?) -> UInt {
        guard let object else {
            return UInt(bitPattern: NSNotFound)
        }
        return it_narrow(values.index(of: object), to: UInt.self)
    }

    // Sorts the entries by score, highest first.
    @objc
    func sortByScore() {
        // NSArray's sort by descriptor keeps entries with equal scores in
        // their current order, which Swift's sort does not promise.
        let sortDescriptor = NSSortDescriptor(key: "score", ascending: false)
        values = NSMutableArray(array: values.sortedArray(using: [sortDescriptor]))
    }

    // The index of the first entry whose main value equals the value, or -1.
    @objc(indexOfObjectWithMainValue:)
    func indexOfObject(withMainValue value: String?) -> Int32 {
        guard let value else {
            return -1
        }
        for (i, object) in values.enumerated() {
            // NSString compares UTF-16 code units, where Swift's == would
            // match a precomposed letter with the same letter written with a
            // combining mark.
            if (popupEntry(object).mainValue as NSString?)?.isEqual(to: value) ?? false {
                return it_narrow(i, to: Int32.self)
            }
        }
        return -1
    }
}
