//
//  PreferencesSearchStemming.swift
//  iTerm2SharedARC
//

import Foundation

/// Decides whether settings search adds stems to its index. The stemmer is Porter's, which knows
/// only English suffixes: applied to another language it cuts words to stems that match unrelated
/// words. Without stems, search still matches the prefix of every word, so a query finds longer
/// forms of a word (“color” finds “colores”) but not shorter ones (“colores” misses “color”).
@objc(iTermPreferencesSearchStemming)
final class PreferencesSearchStemming: NSObject {
    /// Whether to stem when the settings' strings are in `localization`, a localization identifier
    /// such as “en-GB” or “pt-BR”.
    @objc(usesStemmingForLocalization:)
    static func usesStemming(forLocalization localization: String?) -> Bool {
        guard let localization else {
            return false
        }
        return Locale(identifier: localization).language.languageCode == .english
    }

    /// Whether to stem for the localization the app's strings are shown in.
    @objc static var usesStemmingForCurrentLocalization: Bool {
        usesStemming(forLocalization: Bundle.main.preferredLocalizations.first)
    }
}
