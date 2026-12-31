//
//  iTermBijection.swift
//  iTerm2
//
//  Created by George Nachman on 11/1/24.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermBijection<Left, Right>
// Objective-C code still uses this class, and Swift cannot give Objective-C a generic class, so its
// arguments are typed AnyHashable and its results Any. Once no Objective-C uses this class, it is
// deleted and its users hold Bijection<Left, Right> instead. These are the members of the class's
// Objective-C declaration that took the type parameters:
//   @interface iTermBijection<__covariant Left, __covariant Right>: NSObject
//   - (void)link:(Left)left to:(Right)right;
//   - (nullable Right)objectForLeft:(Left)left;
//   - (nullable Left)objectForRight:(Right)right;
//
// A one-to-one map between two sets of objects, usable from Objective-C. Swift code that does not
// share its map with Objective-C uses Bijection, to which this class forwards.
//
// Every argument crosses into Swift as an AnyHashable. An object of a class that Swift does not
// bridge to a value type is compared with -isEqual: and -hash, unless it conforms to
// BijectionIdentifiable, in which case its bijectionIdentity is compared (see Bijection). A string
// or a number becomes a Swift value and is compared as one, so a string is copied when it is
// linked, and changing a mutable string afterwards changes neither the stored value nor its key.
// The results are typed Any so that Objective-C sees them as id and can assign them to a variable
// of the class it linked, such as NSFont *, without a cast. They return the AnyHashable's base so
// that a lookup does not box the wrapper.
@objc(iTermBijection)
class iTermBijection: NSObject {
    private var impl = Bijection<AnyHashable, AnyHashable>()

    @objc(link:to:)
    func link(_ left: AnyHashable, to right: AnyHashable) {
        impl.link(left, to: right)
    }

    @objc(objectForLeft:)
    func object(forLeft left: AnyHashable) -> Any? {
        impl.value(forLeft: left)?.base
    }

    @objc(objectForRight:)
    func object(forRight right: AnyHashable) -> Any? {
        impl.value(forRight: right)?.base
    }
}
