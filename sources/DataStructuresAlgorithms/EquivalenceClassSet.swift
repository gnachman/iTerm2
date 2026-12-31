//
//  EquivalenceClassSet.swift
//  iTerm2
//

import Foundation

/// Stores a set of equivalence classes. You can define that two objects are equal and then query
/// for the set of objects that are equal to some query object. For example, you can say that 1, 2
/// and 3 are equivalent and that 4 and 5 are equivalent. A query for the values equal to 1 gives
/// [1, 2, 3].
///
/// Every instance belongs to one TmuxController and is used only on the main thread.
@objc(EquivalenceClassSet)
class EquivalenceClassSet: NSObject {
    /// Maps each object that belongs to an equivalence class to its class's number. Keys are
    /// compared with -isEqual: and -hash, as an NSDictionary compares them.
    private var classNumberByValue = [NSObject: NSNumber]()

    /// Maps a class's number to the mutable set of objects that belong to it. This is an
    /// NSMutableDictionary rather than a Swift dictionary because `classes` returns its values in
    /// the dictionary's order, which TmuxController saves, and an NSDictionary keyed by numbers
    /// gives the same order on every launch where a Swift dictionary's order changes from one
    /// process to the next. The sets are NSMutableSet because valuesEqual(to:) hands out the
    /// class's own set, which later changes to the class are seen through.
    private let membersByClassNumber = NSMutableDictionary()

    /// All equivalence classes, each a set of the objects that are equivalent to one another, in
    /// the order of the dictionary of classes.
    @objc var classes: [NSSet] {
        it_betaAssert(Thread.isMainThread, "EquivalenceClassSet is used on the main thread only")
        return membersByClassNumber.allValues.compactMap { $0 as? NSSet }
    }

    /// Writes each class and its members to the debug log.
    @objc func log() {
        it_betaAssert(Thread.isMainThread, "EquivalenceClassSet is used on the main thread only")
        for (key, members) in membersByClassNumber {
            DLog("Class \(key) contains: \(Self.describe(members))")
        }
    }

    /// Returns the class's own mutable set of the objects equal to `target`, including `target`,
    /// or nil when `target` is nil or belongs to no class.
    @objc(valuesEqualTo:)
    func valuesEqual(to target: (NSObject & NSCopying)?) -> NSSet? {
        it_betaAssert(Thread.isMainThread, "EquivalenceClassSet is used on the main thread only")
        guard let target, let classNumber = classNumberByValue[target] else {
            return nil
        }
        return membersByClassNumber[classNumber] as? NSSet
    }

    /// Records that `n1` and `n2` are equal, merging their classes when both already have one.
    @objc(setValue:equalToValue:)
    func setValue(_ n1: (NSObject & NSCopying)?, equalToValue n2: (NSObject & NSCopying)?) {
        it_betaAssert(Thread.isMainThread, "EquivalenceClassSet is used on the main thread only")
        guard let n1, let n2 else {
            // A nil value cannot be stored as a dictionary key, so there is nothing sensible to do.
            it_fatalError("EquivalenceClassSet cannot make nil equal to anything")
        }
        DLog("Set \(n1) = \(n2)")
        let n1Class = classNumberByValue[n1]
        let n2Class = classNumberByValue[n2]
        if let n1Class {
            if let n2Class {
                if n1Class.int32Value != n2Class.int32Value {
                    // Merge the equivalence classes. Move every value in n2's class (including n2,
                    // of course) into n1's. The members are copied first because moving them
                    // changes n2's set.
                    let n2Members = (membersByClassNumber[n2Class] as? NSSet)?.allObjects ?? []
                    for case let member as NSObject in n2Members {
                        add(member, toClass: n1Class)
                    }
                }
            } else {
                // n2 does not belong to an existing equivalence class yet, so add it to n1's class.
                add(n2, toClass: n1Class)
            }
        } else if let n2Class {
            // n1 has no equivalence relation yet but n2 has one, so add n1 to n2's class.
            add(n1, toClass: n2Class)
        } else {
            // Neither n1 nor n2 has an existing relation, so create a new equivalence class.
            let classNumber = unusedClassNumber()
            add(n2, toClass: classNumber)
            add(n1, toClass: classNumber)
        }
        log()
    }

    /// Removes `target` from its class. A class left with a single member is removed entirely.
    /// Does nothing when `target` is nil or belongs to no class.
    @objc(removeValue:)
    func removeValue(_ target: (NSObject & NSCopying)?) {
        it_betaAssert(Thread.isMainThread, "EquivalenceClassSet is used on the main thread only")
        if let target {
            removeFromItsClass(target)
        }
        DLog("Remove \(target.map { "\($0)" } ?? "(null)")")
        log()
    }

    @objc(addValue:toClass:)
    private func add(_ value: NSObject, toClass classNumber: NSNumber) {
        removeFromItsClass(value)
        classNumberByValue[value] = classNumber
        let members: NSMutableSet
        if let existing = membersByClassNumber[classNumber] as? NSMutableSet {
            members = existing
        } else {
            members = NSMutableSet()
            membersByClassNumber[classNumber] = members
        }
        members.add(value)
    }

    /// Returns the lowest class number that no class uses.
    @objc(addEquivalenceClass)
    private func unusedClassNumber() -> NSNumber {
        var i: Int32 = 0
        while membersByClassNumber[NSNumber(value: i)] != nil {
            // bounded-by-guard: the loop stops at the first unused number, which is at most the number of classes.
            i += 1
        }
        return NSNumber(value: i)
    }

    @objc(_removeValue:)
    private func removeFromItsClass(_ target: NSObject) {
        guard let classNumber = classNumberByValue[target] else {
            return
        }
        let members = membersByClassNumber[classNumber] as? NSMutableSet
        members?.remove(target)
        classNumberByValue[target] = nil
        let remaining = members?.count ?? 0
        if remaining == 0 {
            membersByClassNumber.removeObject(forKey: classNumber)
        } else if remaining == 1, let last = members?.allObjects.last as? NSObject {
            // An equivalence class with one object is silly, so remove its last element.
            removeFromItsClass(last)
        }
    }

    private static func describe(_ members: Any) -> String {
        guard let members = members as? NSSet else {
            return ""
        }
        return members.allObjects.map { "\($0)" }.joined(separator: ", ")
    }
}
