//
//  iTermFileURLFragmentLocation.swift
//  iTerm2SharedARC
//

import Foundation

// Parses the fragment of a file: URL into a line and optional column.
// Accepts the plain form (10, 10:5) and the GitHub/editor form (L10, L10:5,
// L10C5), each optionally followed by a range (-20, -L20, -L20C3), whose end
// is ignored. Anything else (such as an HTML anchor) is not a location.
@objc(iTermFileURLFragmentLocation)
class iTermFileURLFragmentLocation: NSObject {
    @objc let lineNumber: String
    @objc let columnNumber: String?

    private static let regex = try! NSRegularExpression(
        pattern: "^L?([0-9]+)(?:[:C]([0-9]+))?(?:-L?[0-9]+(?:[:C][0-9]+)?)?$")

    @objc(initWithFragment:)
    init?(fragment: String) {
        let range = NSRange(fragment.startIndex..., in: fragment)
        guard let match = Self.regex.firstMatch(in: fragment, range: range),
              let lineRange = Range(match.range(at: 1), in: fragment) else {
            return nil
        }
        lineNumber = String(fragment[lineRange])
        columnNumber = Range(match.range(at: 2), in: fragment).map { String(fragment[$0]) }
        super.init()
    }
}
