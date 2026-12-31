//
//  Bijection.swift
//  iTerm2
//
//  Created by George Nachman on 11/1/24.
//

// An object that decides for itself which instances are the same object for the purposes of
// a bijection. Use this when the class's own -isEqual: and -hash can't be dictionary keys, or
// don't describe the identity the bijection needs. Objects with equal identities map to the
// same counterpart. The identity must not change while the object is in a bijection.
protocol BijectionIdentifiable {
    var bijectionIdentity: AnyHashable { get }
}

// A one-to-one map between two sets of values that keeps the values that were linked. Linking a
// pair replaces any earlier pair that shared either of its values. Values are matched by their
// identity. A value that conforms to BijectionIdentifiable is identified by its bijectionIdentity.
// Any other value is identified as AnyHashable compares it: an instance of a class Swift does not
// bridge is compared with its own == and hash, while an NSString or NSNumber is first converted to
// a Swift string or number, so precomposed and decomposed forms of the same text match and a
// Boolean does not match the number 1. A lookup returns the value that was linked, which may be a
// different instance from the one used to look it up. Not thread safe.
struct Bijection<Left: Hashable, Right: Hashable> {
    // The linked pairs, by identity, in both directions.
    private var rightIdentitiesByLeftIdentity = [AnyHashable: AnyHashable]()
    private var leftIdentitiesByRightIdentity = [AnyHashable: AnyHashable]()
    // Maps each identity to the value that was linked, so that lookups return values rather than
    // identities.
    private var leftValues = [AnyHashable: Left]()
    private var rightValues = [AnyHashable: Right]()

    mutating func link(_ left: Left, to right: Right) {
        link(left,
             leftIdentity: Self.identity(of: AnyHashable(left)),
             to: right,
             rightIdentity: Self.identity(of: AnyHashable(right)))
    }

    func value(forLeft left: Left) -> Right? {
        value(forLeftIdentity: Self.identity(of: AnyHashable(left)))
    }

    func value(forRight right: Right) -> Left? {
        value(forRightIdentity: Self.identity(of: AnyHashable(right)))
    }

    fileprivate mutating func link(_ left: Left,
                                   leftIdentity: AnyHashable,
                                   to right: Right,
                                   rightIdentity: AnyHashable) {
        if let existingRight = rightIdentitiesByLeftIdentity[leftIdentity] {
            leftIdentitiesByRightIdentity.removeValue(forKey: existingRight)
            rightValues.removeValue(forKey: existingRight)
        }
        if let existingLeft = leftIdentitiesByRightIdentity[rightIdentity] {
            rightIdentitiesByLeftIdentity.removeValue(forKey: existingLeft)
            leftValues.removeValue(forKey: existingLeft)
        }
        rightIdentitiesByLeftIdentity[leftIdentity] = rightIdentity
        leftIdentitiesByRightIdentity[rightIdentity] = leftIdentity
        leftValues[leftIdentity] = left
        rightValues[rightIdentity] = right
    }

    fileprivate func value(forLeftIdentity leftIdentity: AnyHashable) -> Right? {
        guard let rightIdentity = rightIdentitiesByLeftIdentity[leftIdentity] else {
            return nil
        }
        return rightValues[rightIdentity]
    }

    fileprivate func value(forRightIdentity rightIdentity: AnyHashable) -> Left? {
        guard let leftIdentity = leftIdentitiesByRightIdentity[rightIdentity] else {
            return nil
        }
        return leftValues[leftIdentity]
    }

    // The identity of a value that has been wrapped in an AnyHashable. The check for
    // BijectionIdentifiable looks at the wrapped value itself, the AnyHashable's base.
    fileprivate static func identity(of hashable: AnyHashable) -> AnyHashable {
        if let identifiable = hashable.base as? BijectionIdentifiable {
            return identifiable.bijectionIdentity
        }
        return hashable
    }
}

// The same operations for a bijection of AnyHashable values, taking each value as it is. The
// generic members above wrap each value in a new AnyHashable, and for a value that is already an
// AnyHashable that wrapping is a call into the standard library that returns the value unchanged.
// These members are more specific than the generic ones, so a caller with AnyHashable values uses
// them.
extension Bijection where Left == AnyHashable, Right == AnyHashable {
    mutating func link(_ left: AnyHashable, to right: AnyHashable) {
        link(left,
             leftIdentity: Self.identity(of: left),
             to: right,
             rightIdentity: Self.identity(of: right))
    }

    func value(forLeft left: AnyHashable) -> AnyHashable? {
        value(forLeftIdentity: Self.identity(of: left))
    }

    func value(forRight right: AnyHashable) -> AnyHashable? {
        value(forRightIdentity: Self.identity(of: right))
    }
}
