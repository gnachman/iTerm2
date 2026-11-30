//
//  SCPPath.swift
//  iTerm
//
//  Created by George Nachman on 12/21/13.
//
//

import Foundation

// A file on a remote host: its path, the host name and the user name. Any of
// the three may be nil. stringValue and description print a missing part as
// “(null)”.
@objc(SCPPath)
class SCPPath: NSObject {
    // Each part is nil when it is not known.
    @objc var path: String!
    @objc var hostname: String!
    @objc var username: String!

    override var description: String {
        return "<\(NSStringFromClass(type(of: self))): \(it_addressString) hostname=\(Self.formatted(hostname)) username=\(Self.formatted(username)) path=\(Self.formatted(path))>"
    }

    // Returns the location as user@host:path.
    @objc func stringValue() -> String {
        return "\(Self.formatted(username))@\(Self.formatted(hostname)):\(Self.formatted(path))"
    }

    @objc(URL)
    func url() -> NSURL? {
        return NSURL(string: stringValue())
    }

    // user@host, or the host name alone (nil if that is nil too) when there
    // is no user name.
    @objc var usernameHostnameString: String! {
        guard let username else {
            return hostname
        }
        return "\(username)@\(Self.formatted(hostname))"
    }

    // Returns the part as the %@ format specifier prints it: the string
    // itself, or “(null)” when the part is nil.
    private static func formatted(_ part: String?) -> String {
        return part ?? "(null)"
    }
}
