//
//  iTermWeakBox.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/7/21.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermWeakBox<T>
// Objective-C code still uses this class, and Swift cannot give Objective-C a generic class, so the
// object is typed AnyObject. Once no Objective-C uses it, this wrapper is deleted and its users
// hold WeakBox<T> (WeakBox.swift) instead. These are the members of the class's Objective-C
// declaration that took the type parameter T:
//   @interface iTermWeakBox<T>: NSObject
//   @property (nullable, nonatomic, readonly, weak) T object;
//   + (instancetype)boxFor:(T)object;
//
// Holds one object weakly for Objective-C, so that an array of boxes can list
// objects without keeping them alive. The box's object becomes nil when the
// object is freed. The weak reference itself is a WeakBox (WeakBox.swift),
// which Swift code uses directly with its real type argument; this class only
// gives Objective-C a name and selectors for it.
//
// The object is stored as AnyObject, not Any, so that an object passed from
// Objective-C, such as a string or a number, is kept as that same object and
// not converted to a Swift value. -removeWeakBoxedObject: depends on this,
// because it compares the boxed objects by identity.
@objc(iTermWeakBox)
final class iTermWeakBox: NSObject {
    private let impl: WeakBox<AnyObject>

    // The boxed object, or nil once it has been freed.
    @objc var object: AnyObject? {
        impl.value
    }

    @objc(initWithObject:)
    private init(object: AnyObject?) {
        impl = WeakBox(object)
        super.init()
    }

    // Returns a new box holding the object weakly. Each call makes a new box,
    // even for the same object. A nil object gives a box whose object is nil.
    @objc(boxFor:)
    static func box(for object: AnyObject?) -> iTermWeakBox {
        return iTermWeakBox(object: object)
    }
}

// Methods for an NSMutableArray whose every element is an iTermWeakBox.
extension NSMutableArray {
    // Removes the first box whose object is identical to the argument (compared
    // by identity, not by isEqual:), keeping the order of the rest. Nothing
    // changes when no box holds the object. A nil argument matches a box whose
    // object has been freed, so it removes the first such box.
    @objc(removeWeakBoxedObject:)
    func removeWeakBoxedObject(_ object: AnyObject?) {
        let index = (0..<count).first { i in
            weakBox(at: i).object === object
        }
        if let index {
            removeObject(at: index)
        }
    }

    // Removes every box whose object has been freed, keeping the live boxes in
    // their order.
    @objc(pruneEmptyWeakBoxes)
    func pruneEmptyWeakBoxes() {
        let emptyIndexes = IndexSet((0..<count).filter { i in
            weakBox(at: i).object == nil
        })
        removeObjects(at: emptyIndexes)
    }

    // Returns the element at the index, which must be an iTermWeakBox: these
    // methods are only used on arrays that hold nothing else.
    private func weakBox(at index: Int) -> iTermWeakBox {
        guard let box = self[index] as? iTermWeakBox else {
            it_fatalError("Element \(index) of an array of weak boxes is a \(type(of: self[index])), not an iTermWeakBox")
        }
        return box
    }
}
