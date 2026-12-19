//
//  PreferencesSearchStemmer.swift
//  iTerm2SharedARC
//

import Foundation

/// Reduces words to stems with Snowball (ThirdParty/libstemmer_c), so settings search finds a
/// word by its other forms: “Farben” finds “Farbe”. Each language has its own rules, and applied
/// to another language they cut words to stems that match unrelated words. So a language
/// Snowball lacks gets no stemmer, and search then matches only the prefixes of words: a query
/// finds longer forms of a word (“color” finds “colores”) but not shorter ones.
@objc(iTermPreferencesSearchStemmer)
final class PreferencesSearchStemmer: NSObject {
    /// Snowball's algorithm for each language it can stem that iTerm2 is translated into, by
    /// language code. Keep in step with ALGORITHMS in tools/import_libstemmer.py.
    static let algorithms = [
        "ca": "catalan", "cs": "czech", "da": "danish", "de": "german", "el": "greek",
        "en": "english", "es": "spanish", "fi": "finnish", "fr": "french", "hi": "hindi",
        "hu": "hungarian", "id": "indonesian", "it": "italian", "nb": "norwegian", "nl": "dutch",
        "pl": "polish", "pt": "portuguese", "ro": "romanian", "ru": "russian", "sv": "swedish",
        "tr": "turkish", "uk": "ukrainian",
    ]

    /// Snowball's name for the algorithm, such as “german”.
    let algorithm: String
    // Lowercasing depends on the language: Turkish lowercases I to ı.
    private let locale: Locale
    // A Snowball stemmer keeps its working buffer between calls, so calls take turns.
    private let lock = NSLock()
    private let stemmer: OpaquePointer

    /// The stemmer for the language of `localization`, an identifier such as “de” or “pt-BR”,
    /// or nil if there is none.
    convenience init?(localization: String?) {
        guard let localization else {
            return nil
        }
        let locale = Locale(identifier: localization)
        guard let language = locale.language.languageCode?.identifier,
              let algorithm = Self.algorithms[language] else {
            return nil
        }
        self.init(algorithm: algorithm, locale: locale)
    }

    /// Nil if the library lacks `algorithm`.
    init?(algorithm: String, locale: Locale) {
        guard let stemmer = sb_stemmer_new(algorithm, "UTF_8") else {
            DLog("libstemmer has no \(algorithm) stemmer")
            return nil
        }
        self.algorithm = algorithm
        self.locale = locale
        self.stemmer = stemmer
        super.init()
    }

    deinit {
        sb_stemmer_delete(stemmer)
    }

    /// The stemmer for the language the app's strings are shown in.
    static func forCurrentLocalization() -> PreferencesSearchStemmer? {
        PreferencesSearchStemmer(localization: Bundle.main.preferredLocalizations.first)
    }

    /// The stems settings search indexes and looks up for `word`, written as in a setting or a
    /// query, normalized as search compares words (see PreferencesSearchNormalization). The
    /// first is the stem of the word as written: stemming after removing accents would hide the
    /// suffixes they’re part of. The second, when it differs, is the stem of the word without
    /// accents, which is what someone who types it without them gets.
    func stems(ofWord word: String) -> [String] {
        if word.isEmpty {
            return []
        }
        let lowercased = PreferencesSearchNormalization.composed(word).lowercased(with: locale)
        let normalized = PreferencesSearchNormalization.normalized(word)
        let asWritten = PreferencesSearchNormalization.normalized(stem(lowercased))
        // Most words, and all ASCII ones, have no accents, so there is no second stem to find.
        if lowercased == normalized {
            return [asWritten]
        }
        let withoutAccents = PreferencesSearchNormalization.normalized(stem(normalized))
        return asWritten == withoutAccents ? [asWritten] : [asWritten, withoutAccents]
    }

    /// Snowball's stem of `word`, which should be lowercase and composed.
    private func stem(_ word: String) -> String {
        let utf8 = Array(word.utf8)
        guard let size = Int32(exactly: utf8.count) else {
            return word
        }
        lock.lock()
        defer {
            lock.unlock()
        }
        // Nil only when out of memory.
        guard let result = sb_stemmer_stem(stemmer, utf8, size) else {
            return word
        }
        let length = Int(sb_stemmer_length(stemmer))
        return String(decoding: UnsafeBufferPointer(start: result, count: length), as: UTF8.self)
    }
}
