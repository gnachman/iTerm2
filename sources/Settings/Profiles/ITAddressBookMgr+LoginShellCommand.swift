//
//  ITAddressBookMgr+LoginShellCommand.swift
//  iTerm2
//

import Foundation

extension ITAddressBookMgr {
    /// `path` as the program word of a command line the user's login shell runs with -c,
    /// whatever shell that is. Bare when nothing in it needs quoting: nushell and xonsh take a
    /// quoted string at the start of a command line as a value rather than a program to run.
    /// Otherwise single-quoted, which the POSIX shells, fish and tcsh read as one word.
    @objc(programWordForLoginShell:)
    static func programWordForLoginShell(_ path: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/._-+")
        if !path.isEmpty && path.unicodeScalars.allSatisfy({ plain.contains($0) }) {
            return path
        }
        return "'" + path + "'"
    }
}
