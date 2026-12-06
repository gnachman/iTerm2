//
//  iTermTmuxSessionObject.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/25/19.
//

import Foundation

// One tmux session as listed by list-sessions: its name and its number,
// which is the integer after the `$` in the session's ID.
@objc(iTermTmuxSessionObject)
class iTermTmuxSessionObject: NSObject {
    @objc var name = ""
    @objc var number: Int32 = 0

    override var description: String {
        return "<\(NSStringFromClass(type(of: self))): \(it_addressString) name=\(name) number=\(number)>"
    }

    // Returns a new session object with the same number and the given name.
    // The copy is always an iTermTmuxSessionObject, even when the receiver is
    // an instance of a subclass.
    @objc(copyWithName:)
    func copy(withName name: String) -> iTermTmuxSessionObject {
        let copy = iTermTmuxSessionObject()
        copy.name = name
        copy.number = number
        return copy
    }
}
