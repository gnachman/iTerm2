//
//  XTGETXRESReply.swift
//  iTerm2
//
//  Builds the reply to XTGETXRES (DCS + Q Pt ST), xterm's query for X resource
//  values. iTerm2 has no X resources, so it answers the way xterm answers a name
//  it can't find. xterm sends at most one reply, whose status comes from the
//  first name, and stops at the first name it can't find. So only the first
//  name ever gets answered here: DCS 0 + R name ST, with a trailing “;” if more
//  names followed. That tells the program the query was understood and that it
//  should not wait for a value.
//

import Foundation

@objc(iTermXTGETXRESReply)
class XTGETXRESReply: NSObject {
    /// `names` is the hex-encoded, semicolon-separated list from the request.
    /// Returns nil when there's nothing to answer: the request is empty or doesn't
    /// begin with a hex digit. xterm sends nothing in that case.
    @objc(replyForNames:)
    static func reply(forNames names: String) -> String? {
        let hex = names.prefix { $0.isASCII && $0.isHexDigit }
        if hex.isEmpty {
            return nil
        }
        let rest = names.dropFirst(hex.count)
        let separator = rest.first == ";" ? ";" : ""
        return "\u{1b}P0+R\(hex)\(separator)\u{1b}\\"
    }
}
