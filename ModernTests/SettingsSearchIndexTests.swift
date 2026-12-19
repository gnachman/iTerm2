//
//  SettingsSearchIndexTests.swift
//  ModernTests
//
//  The new Settings window's search documents (SettingsSearchIndex) are the classic window's:
//  each classic document has one in the new window with the same name, words and profile types,
//  so searching finds the same settings in either window.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsSearchIndexTests: XCTestCase {
    private static func classicDocuments() -> [iTermPreferencesSearchDocument] {
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            panel.allSearchDocuments()
        }
    }

    /// The words documents are found by, worked out once per document (stemming is slow, and
    /// Advanced's hundreds of documents are each compared with hundreds).
    private final class Words {
        private var new = [ObjectIdentifier: (words: Set<String>, stems: Set<String>)]()
        private var classic = [ObjectIdentifier: [(word: String, stems: [String])]]()
        private let stemmer = PreferencesSearchStemmer.forCurrentLocalization()

        /// The words a query can find a new document by (it matches a word, or its stem when
        /// search stems the app’s language).
        private func words(of document: iTermPreferencesSearchDocument) -> (words: Set<String>, stems: Set<String>) {
            if let cached = new[ObjectIdentifier(document)] {
                return cached
            }
            let words = Set(document.allKeywords)
            let stems = stemmer.map { stemmer in
                Set(document.indexableWords().flatMap { stemmer.stems(ofWord: $0) })
            } ?? []
            let result = (words, stems)
            new[ObjectIdentifier(document)] = result
            return result
        }

        /// The words that find a classic document, less those of phrases the new window rightly
        /// lacks.
        private func classicWords(of document: iTermPreferencesSearchDocument) -> [(word: String, stems: [String])] {
            if let cached = classic[ObjectIdentifier(document)] {
                return cached
            }
            let ignored = SettingsSearchIndexTests.ignoredClassicPhrases[document.identifier] ?? []
            let phrases = (document.keywordPhrases + [document.displayName]).filter { phrase in
                !ignored.contains { phrase.contains($0.fragment) }
            }
            // Each word as written, so it's stemmed as search stems it.
            var stemsByWord = [String: [String]]()
            for word in phrases.flatMap({ PreferencesSearchNormalization.words(in: $0) }) {
                stemsByWord[PreferencesSearchNormalization.normalized(word), default: []] += stemmer?.stems(ofWord: word) ?? []
            }
            let result = stemsByWord.keys.sorted().map { ($0, stemsByWord[$0] ?? []) }
            classic[ObjectIdentifier(document)] = result
            return result
        }

        /// The classic words a new document lacks: what finds the classic one but not the new one.
        /// Filler words don't count: nobody finds a setting by “the” or “through”.
        func missing(classic document: iTermPreferencesSearchDocument,
                     new candidate: iTermPreferencesSearchDocument) -> [String] {
            let have = words(of: candidate)
            return classicWords(of: document).filter {
                !SettingsSearchIndexTests.isUnneeded($0.word, classic: document) &&
                    !have.words.contains($0.word) && have.stems.isDisjoint(with: $0.stems)
            }.map(\.word)
        }
    }

    /// Words too common to find a setting by, which a new document needn't have even if the
    /// classic one did (as in “Enable custom tab title for new tabs” beside a checkbox titled
    /// “Use custom tab title”).
    private static let fillerWords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "by", "can", "do", "enable", "enabled", "for",
        "from", "if", "in", "into", "is", "it", "its", "no", "not", "of", "on", "or", "so", "that",
        "the", "this", "through", "to", "use", "using", "when", "with", "you", "your",
    ]

    /// Classic words a new document rightly lacks, by classic identifier (or name, for a
    /// document with no setting), and why: usually the classic name said its new name in more
    /// words.
    private static let unneededClassicWords: [String: [String: String]] = [
        "API Authentication Method": ["method": "“Authentication” says it"],
        "NoUserDefaultAIAPIKey": ["set": "“Manage AI API Keys” says it"],
        "Command": ["custom": "The command field says it"],
        "Title Components": ["options": "“Title” says it"],
        "NoUserDefaultConfigureHotkeyWindow": ["configure": "“Hotkey Window” says it"],
        "Bell Sound": ["other": "The menu item “Other…”, not a word anyone searches for"],
        "Background Image Source Mode": ["mode": "“Background Image” › “Source” says it"],
        "Background image source mode": ["mode": "“Background Image” › “Source” says it"],
        "URL schemes handled by profile": ["http": "“https” starts with it, so searching for it finds the setting"],
    ]

    private static func isUnneeded(_ word: String, classic document: iTermPreferencesSearchDocument) -> Bool {
        fillerWords.contains(word) ||
            unneededClassicWords[document.identifier]?[word] != nil ||
            unneededClassicWords[document.displayName]?[word] != nil
    }

    /// Classic documents (by identifier, or by name for those with no setting) that the new
    /// window finds under another identifier: its synthetic control's or the node's that took
    /// the classic control's place.
    private static let renamed: [String: String] = [
        "OpenArrangementAtStartup": "general.startup.policy",
        "PhonyAllowSendingClipboardContents": "general.selection.sendClipboard",
        "PhonyOpenTmuxWindowsAsTabsInAttachingWindow": "general.tmux.tabsInAttachingWindow",
        "PhonyOpenUnrecognizedTmuxWindowsIn": "general.tmux.unrecognizedWindows",
        "Profile Type (Phony)": "general.profileType",
        "ProfilesSessionPreferencesViewControllerPhonyShortLivedSessionsKey": "session.warnAboutShortLivedSessions",
        "NoUserDefaultTriggers": "triggers.editor",
        "NoUserDefaultSmartSelection": "smartSelection.editor",
        "NoUserDefaultAutomaticProfileSwitching": "automaticSwitching.rules",
        "NoUserDefaultSemanticHistory": "semanticHistory.editor",
        kPreferenceKeyActions: "actions.editor",
        kPreferenceKeySnippets: "snippets.editor",
        "NoUserDefaultConfigureHotkeyWindow": "hotkey.shortcut",
        "NoUserDefaultConfigureStatusBar": "session.configureStatusBar",
        "NoUserDefaultAIAPIKey": "general.ai.setAPIKey",
        // Documents with no setting, by name.
        "Background image enabled": "window.useBackgroundImage",
        "Background image source mode": "Background Image Source Mode",
        "Profile key bindings": "profiles.keyBindings.editor",
        "Rich tab content": "window.richTabContent",
    ]

    /// Classic documents the new window's Settings search rightly doesn't have, and why.
    private static let notInNewWindow: [String: String] = [
        "Prevent Automatic Profile Switching": "About one session, so only in Edit Session (its General page).",
        "NoUserDefaultAIPromptPlaceholder": "Not a setting: the classic prompt text view's. Its words find AI › Prompts' editor.",
    ]

    /// Classic phrases (by a fragment of each) whose words the new window rightly lacks, by
    /// document identifier, and why: mostly tooltips the classic XIBs copied from another control.
    private static let ignoredClassicPhrases: [String: [(fragment: String, reason: String)]] = [
        "EnableDivisionView": [("If this is on then transparency", "Disable Fullscreen Transparency's tooltip")],
        "NSMenuEnableActionImages": [("For this setting to take effect", "Auto-hide Menu Bar's tooltip")],
        "HideMenuBarInFullscreen": [("For this setting to take effect", "Points to Settings > General, where the setting it names no longer is")],
        "DisableFullscreenTransparency": [("If this is on then transparency", "Points to Settings > General, where the setting it names no longer is")],
        "Cursor Hidden When Unfocused": [("When enabled, large cursor movements", "Animate Movement's tooltip")],
        "Restrict Mouse Reporting to Alternate Screen Mode": [("Alternate Mouse Scroll is a feature", "Scroll Wheel Sends Arrow Keys' tooltip")],
        "Enable Progress Bars": [("Paste bracketing tells", "Paste Bracketing's tooltip")],
        "Use libtickit protocol": [("Some programs (such as vim and emacs)", "Allow Application Keypad Mode's tooltip")],
        "Allow modifyOtherKeys": [("Some programs (such as vim and emacs)", "Allow Application Keypad Mode's tooltip, then a note about this setting, which is its tooltip")],
        "Tmux Newline": [("Some crusty old systems", "Misspells “carriage”, which the new help spells right")],
        "KeyboardLocale": [("Item ", "The XIB's placeholder items, replaced by the keyboard layouts when shown")],
        "Shortcut": [("⌘", "Its menu's keystrokes, ⌃⌘A and so on, which aren't words")]
            + (0...9).map { ("\($0)", "Its menu's keystrokes, ⌃⌘0 and so on, which aren't words") },
        "Timestamps Visible": [("Shows a configurable status bar", "Status Bar Enabled's tooltip"),
                               ("Enabled", "Named for its checkbox's title under a Timestamps heading; the new one is “Show timestamps”")],
        "Selected Text Color": [("1 color", "A name made from the selection's label, “1”")],
    ]

    /// Classic documents whose types of profile differ in the new window, and why.
    private static let intendedTypeDifferences: [String: String] = [
        "Cursor Blink Fade In Duration": "On Cursor, which browser profiles don't have",
        "Cursor Blink Fade Out Duration": "On Cursor, which browser profiles don't have",
        "Cursor Blink Visible Dwell": "On Cursor, which browser profiles don't have",
        "Cursor Blink Hidden Dwell": "On Cursor, which browser profiles don't have",
        "Cursor Blink Fade In Curve": "On Cursor, which browser profiles don't have",
        "Cursor Blink Fade Out Curve": "On Cursor, which browser profiles don't have",
        "Initial Use Transparency": "Shown only for terminal profiles: browser windows have no transparency",
        "NoUserDefaultSmartSelection": "Its page is shown only for terminal profiles, as smart selection is about terminal text",
        "Snippets Filter": "Shown only for terminal profiles, since snippets are for terminals",
        "Prompt Before Closing 2": "Browser profiles have a menu of their own with only Never and Always",
    ]

    /// The installed bell sounds, once the Sounds folders have been scanned (both windows' bell
    /// sound menus, and so their search words, have them only then).
    private func waitForInstalledSounds() {
        guard iTermBellSound.installedSoundNames.isEmpty else {
            return
        }
        let scanned = expectation(forNotification: iTermBellSound.installedSoundsDidChangeNotification, object: nil)
        iTermBellSound.refreshInstalledSounds()
        wait(for: [scanned], timeout: 60)
    }

    /// A bell sound's name finds the bell sound setting, as in the classic window.
    func testInstalledSoundNamesFindTheBellSound() throws {
        waitForInstalledSounds()
        let name = try XCTUnwrap(iTermBellSound.installedSoundNames.first)
        let results = PagesSettingsSearch(tree: SettingsNavigation.tree, profileTypes: { .all }).results(for: name)
        XCTAssertTrue(results.contains { $0.bindingIdentifier == "terminal.bellSound" }, "\(name): \(results)")
    }

    /// Every classic document has a new one for the same setting (or, for a document with no
    /// setting, the same name), for the same types of profile, with every word that finds it.
    /// The new window's names may differ (it names some settings better); the classic names'
    /// words are then among the new one's keywords.
    func testNewDocumentsFindWhatTheClassicOnesFind() {
        // Both windows have the same words for the bell sound however far the scan has got;
        // with it done, there are more of them to compare.
        waitForInstalledSounds()
        let classic = Self.classicDocuments()
        let entries = SettingsSearchIndex.entries(in: SettingsNavigation.tree)
        var newByIdentifier = [String: [iTermPreferencesSearchDocument]]()
        for entry in entries {
            // By its identifier and by the settings it edits.
            for identifier in Set([entry.document.identifier] + entry.edits.map(\.name)) {
                newByIdentifier[identifier, default: []].append(entry.document)
            }
        }
        let words = Words()
        var problems = [String]()
        for document in classic {
            let keyless = UUID(uuidString: document.identifier) != nil
            let label = "\(document.ownerIdentifier ?? "") \(keyless ? "“\(document.displayName)”" : document.identifier)"
            if let reason = Self.notInNewWindow[keyless ? document.displayName : document.identifier] {
                _ = reason
                continue
            }
            let newIdentifier = Self.renamed[keyless ? document.displayName : document.identifier]
            let candidates: [iTermPreferencesSearchDocument]
            if let newIdentifier {
                candidates = newByIdentifier[newIdentifier] ?? []
            } else if keyless {
                candidates = entries.map(\.document).filter { $0.displayName == document.displayName }
            } else {
                candidates = newByIdentifier[document.identifier] ?? []
            }
            guard !candidates.isEmpty else {
                problems.append("MISSING \(label): “\(document.displayName)” \(document.keywordPhrases)")
                continue
            }
            // Advanced's hundreds of documents share one identifier: stop at one that matches.
            var missingByCandidate = [(document: iTermPreferencesSearchDocument, missing: [String])]()
            for candidate in candidates {
                let missing = words.missing(classic: document, new: candidate)
                missingByCandidate.append((candidate, missing))
                if missing.isEmpty && candidate.identifier == document.identifier {
                    break
                }
            }
            let best = missingByCandidate.min { $0.missing.count < $1.missing.count }!
            let missing = best.missing
            if !missing.isEmpty {
                problems.append("WORDS \(label): \(missing) (classic “\(document.displayName)” \(document.keywordPhrases); new “\(best.document.displayName)” \(best.document.keywordPhrases))")
            }
            // Together, the documents that find everything the classic one finds (a terminal
            // and a browser profile's controls, say) are for the same types of profile.
            let types = missingByCandidate.filter(\.missing.isEmpty)
                .reduce(ProfileType()) { $0.union($1.document.profileTypes) }
            if !missing.isEmpty || types == document.profileTypes || Self.intendedTypeDifferences[document.identifier] != nil {
                continue
            }
            problems.append("TYPES \(label): classic \(document.profileTypes.rawValue), new \(types.rawValue)")
        }
        XCTAssertEqual(problems, [], problems.joined(separator: "\n"))
    }
}
