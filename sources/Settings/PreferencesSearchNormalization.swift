//
//  PreferencesSearchNormalization.swift
//  iTerm2SharedARC
//

import Foundation

/// Reduces a word to the form settings search compares, so a query typed on any keyboard finds
/// the word however it’s written. Search normalizes both the index and the query this way, so
/// folding more can only add matches.
@objc(iTermPreferencesSearchNormalization)
final class PreferencesSearchNormalization: NSObject {
    private static let locale = Locale(identifier: "en_US")
    private static let latinToASCII = StringTransform("Latin-ASCII")

    @objc(normalizedString:)
    static func normalized(_ string: String) -> String {
        // Case folding (unlike lowercasing) turns “ß” into “ss” and “ﬁ” into “fi”; width folding
        // turns full-width Latin and half-width katakana into their usual forms.
        let folded = string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                    locale: locale)
        if folded.unicodeScalars.allSatisfy(\.isASCII) {
            return folded
        }
        // Latin letters with no decomposition to strip (ł, đ, ı, ø, æ) and curly apostrophes.
        // It leaves other scripts alone. Skipped for ASCII, where it does nothing, because it is
        // much slower than folding.
        return folded.applyingTransform(latinToASCII, reverse: false) ?? folded
    }
}
