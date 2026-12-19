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
        // The common case. None of the steps below changes ASCII except to lowercase it.
        if string.utf8.allSatisfy({ $0 < 0x80 }) {
            return string.lowercased()
        }
        // Case folding (unlike lowercasing) turns “ß” into “ss”.
        let folded = composed(string).folding(options: [.caseInsensitive, .diacriticInsensitive],
                                              locale: locale)
        if folded.utf8.allSatisfy({ $0 < 0x80 }) {
            return folded
        }
        // Latin letters with no decomposition to strip (ł, đ, ı, ø, æ) and curly apostrophes.
        // It leaves other scripts alone. Skipped for ASCII, where it does nothing, because it is
        // slower than folding.
        return folded.applyingTransform(latinToASCII, reverse: false) ?? folded
    }

    /// `string` with full-width Latin, half-width katakana and ligatures in their usual forms,
    /// but its case and accents kept, as stemmers need them.
    static func composed(_ string: String) -> String {
        if string.utf8.allSatisfy({ $0 < 0x80 }) {
            return string
        }
        // Compatibility mapping leaves a half-width voiced mark as a combining mark after its
        // kana (“ｽﾞ” becomes ス + U+3099), so composing again makes “ズ”, as typed with a
        // full-width keyboard.
        return string.precomposedStringWithCompatibilityMapping.precomposedStringWithCanonicalMapping
    }

    /// The words of `string` as written, split where settings search splits text into words.
    @objc(wordsInString:)
    static func words(in string: String) -> [String] {
        var words = [String]()
        string.enumerateSubstrings(in: string.startIndex..., options: .byWords) { word, _, _, _ in
            if let word {
                words.append(word)
            }
        }
        return words
    }
}

/// Text in scripts written without spaces between words (Chinese, Japanese, Thai and others).
/// Their word breaks depend on the surrounding text: alone, “背景色” splits as 背 + 景色, but in
/// “背景色を変更” as 背景 + 色. So search matches a run of such text anywhere inside a document’s
/// runs instead of word by word.
@objc(iTermPreferencesSearchUnspacedText)
final class PreferencesSearchUnspacedText: NSObject {
    // ー (U+30FC) and 々 (U+3005) belong to no script but occur inside Japanese words.
    private static let runRegex: NSRegularExpression = {
        let pattern = "[\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Thai}\\p{Lao}\\p{Khmer}\\p{Myanmar}\\x{30FC}\\x{3005}]+"
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            it_fatalError("Bad pattern \(pattern): \(error)")
        }
    }()

    /// The runs of unspaced text in `string`, normalized. Punctuation and spaces end a run.
    @objc(runsInString:)
    static func runs(in string: String) -> [String] {
        // Every document is checked when it's indexed, and most are ASCII.
        if string.utf8.allSatisfy({ $0 < 0x80 }) {
            return []
        }
        let normalized = PreferencesSearchNormalization.normalized(string) as NSString
        return runRegex.matches(in: normalized as String,
                                range: NSRange(location: 0, length: normalized.length)).map {
            normalized.substring(with: $0.range)
        }
    }

    /// The text between the runs of unspaced text in `string`: the parts that split into words
    /// at spaces. Empty parts are left out. It is composed but not normalized (see
    /// PreferencesSearchNormalization.composed), so its words can be stemmed as written. Runs
    /// are found as in the normalized text: normalizing changes no letter’s script.
    @objc(textBetweenRunsInString:)
    static func textBetweenRuns(in string: String) -> [String] {
        let composed = PreferencesSearchNormalization.composed(string)
        let separator = "\n"
        return runRegex.stringByReplacingMatches(in: composed,
                                                 range: NSRange(location: 0, length: (composed as NSString).length),
                                                 withTemplate: separator)
            .components(separatedBy: separator)
            .filter { !$0.isEmpty }
    }
}
