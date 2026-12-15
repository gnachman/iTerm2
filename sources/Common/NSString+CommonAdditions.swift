//
//  NSString+CommonAdditions.swift
//  iTerm2
//
//  Created by George Nachman on 2/24/22.
//

import Foundation

// These methods work on NSString rather than String because they count and
// cut UTF-16 code units. The prefix and suffix tests are made on the receiver
// as an NSString, so a string made by Foundation is compared code unit by code
// unit (a bracket followed by a combining mark still matches), while a Swift
// string bridged to NSString is compared by canonical equivalence. String's
// own hasPrefix would compare every receiver the second way.
//
// The methods are public because the pidinfo helper, which also compiles this
// file, has no bridging header, and the header Swift generates for such a
// target declares only public members to Objective-C.
@objc extension NSString {
    // Removes one matching pair of brackets or quotes from the ends of the
    // string, then repeats on what is left. The pair is looked for at the ends
    // of the string with leading and trailing whitespace trimmed (any Unicode
    // space, such as the no-break or ideographic space, and tab, but not
    // newlines), but one UTF-16 code unit is
    // then cut from each end of the untrimmed string, so when there is
    // whitespace at an end, that end loses a whitespace character and keeps
    // its bracket.
    @objc(stringByRemovingEnclosingBrackets)
    public func removingEnclosingBrackets() -> NSString {
        if length < 2 {
            return self
        }
        let trimmed = trimmingCharacters(in: .whitespaces) as NSString
        for (open, close) in NSStringEnclosingBracketPairs.pairs {
            if trimmed.hasPrefix(open) && trimmed.hasSuffix(close) {
                // bounded-by-guard: the early return when length < 2 means length is at least 2 here, so length - 2 is not negative.
                let inner = substring(with: NSRange(location: 1, length: length - 2)) as NSString
                return inner.removingEnclosingBrackets()
            }
        }
        return self
    }

    // Returns the string without its last `count` UTF-16 code units, which may
    // split a surrogate pair or a composed character. A count of zero returns
    // the receiver. A negative count, like a count of at least the length,
    // gives the empty string.
    @objc(stringByDroppingLastCharacters:)
    public func droppingLastCharacters(_ count: Int) -> NSString {
        if count < 0 || count >= length {
            return ""
        }
        if count == 0 {
            return self
        }
        // bounded-by-guard: the early returns above leave count between 1 and length - 1, so length - count is positive.
        return substring(with: NSRange(location: 0, length: length - count)) as NSString
    }
}

// The opening and closing characters that removingEnclosingBrackets() strips.
// Each is a single UTF-16 code unit.
private enum NSStringEnclosingBracketPairs {
    static let pairs: [(String, String)] = [
        ("(", ")"),
        ("<", ">"),
        ("[", "]"),
        ("{", "}"),
        ("'", "'"),
        ("\"", "\""),
        ("（", "）"),
        ("［", "］"),
        ("｛", "｝"),
        ("【", "】"),
        ("《", "》"),
        ("〈", "〉"),
        ("「", "」"),
        ("『", "』"),
        ("“", "”"),
        ("‘", "’")
    ]
}
