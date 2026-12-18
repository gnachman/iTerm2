//
//  SettingsToolTipTests.swift
//  ModernTests
//
//  What the classic Settings window says about a setting in its control's tooltip, the new
//  window says too, in the control's tooltip or help.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsToolTipTests: XCTestCase {
    private struct Setting: Hashable, CustomStringConvertible {
        var key: String
        var isProfile: Bool

        var description: String {
            "\(isProfile ? "profile" : "global") \(key)"
        }
    }

    /// Quotes and spacing aside, the same text.
    private static func normalized(_ text: String) -> String {
        let quotes = CharacterSet(charactersIn: "\"“”'‘’")
        return text.unicodeScalars.map { quotes.contains($0) ? "'" : String($0) }.joined()
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Each classic control's tooltip, by setting.
    private static func classicToolTips() -> [Setting: String] {
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            var result = [Setting: String]()
            for setting in panel.allSettings() {
                guard let key = setting.info.key,
                      let toolTip = (setting.info.control as? NSView)?.toolTip,
                      !toolTip.isEmpty else {
                    continue
                }
                result[Setting(key: key, isProfile: setting.isProfile)] = toolTip
            }
            return result
        }
    }

    /// What the new window says about each setting: its controls' tooltips and help, and their
    /// rows'.
    private static func newDescriptions() -> [Setting: [String]] {
        var result = [Setting: [String]]()
        for location in SettingsNavigation.tree.flatMap(\.pages) {
            var rowTexts = [String: [String]]()
            location.page.init().define().walk { visit in
                let node = visit.node
                if case .row(let label, _) = node.kind {
                    var texts = [String]()
                    if let toolTip = node.toolTip?.string {
                        texts.append(toolTip)
                    }
                    if case .text(let help)? = node.help?.content {
                        texts.append(String(localized: help))
                    }
                    rowTexts[label.string] = texts
                }
                var texts = [String]()
                if let toolTip = node.toolTip?.string {
                    texts.append(toolTip)
                }
                if case .text(let help)? = node.help?.content {
                    texts.append(String(localized: help))
                }
                if let label = visit.rowLabel?.string {
                    texts += rowTexts[label] ?? []
                }
                var settings = Set((node.binding?.reference.map { [$0] } ?? []) + node.editedSettings).map {
                    Setting(key: $0.name, isProfile: $0.scope == .profile)
                }
                if case .synthetic(let id, _, _)? = node.binding {
                    settings.append(Setting(key: id, isProfile: location.page.scope == .profile))
                }
                for setting in settings {
                    result[setting, default: []] += texts
                }
            }
        }
        return result
    }

    /// Classic settings the new window calls something else: its synthetic control's id.
    private static let renamed: [String: String] = [
        "ProfilesSessionPreferencesViewControllerPhonyShortLivedSessionsKey": "session.warnAboutShortLivedSessions",
        "PhonyOpenTmuxWindowsAsTabsInAttachingWindow": "general.tmux.tabsInAttachingWindow",
    ]

    /// Classic tooltips the new window rightly doesn't show, and why.
    private static let notShown: [String: String] = [
        "DisableFullscreenTransparency": "Rewritten: it named menus and settings that have moved",
        "HideMenuBarInFullscreen": "Rewritten: it named a setting that has moved",
        "Blend": "Rewritten: says what 0% and 100% mean",
        "Tmux Newline": "Rewritten: the classic one misspells “carriage” and repeats “in”",
        "EnableDivisionView": "Disable Fullscreen Transparency’s, copied by mistake",
        "NSMenuEnableActionImages": "Hide Menu Bar in Fullscreen’s, copied by mistake",
        "Cursor Hidden When Unfocused": "Animate Movement’s, copied by mistake",
        "Enable Progress Bars": "Paste Bracketing’s, copied by mistake",
        "Restrict Mouse Reporting to Alternate Screen Mode": "Scroll Wheel Sends Arrow Keys’, copied by mistake",
        "Timestamps Visible": "Status Bar Enabled’s, copied by mistake",
        "Use libtickit protocol": "Allow Application Keypad Mode’s, copied by mistake; it has help about CSI u",
        "Show Offscreen Command line for Current Command": "The checkbox it refines’, copied by mistake; that one shows it",
    ]

    /// Classic tooltips that began with another control’s, copied by mistake: the new window
    /// shows the rest.
    private static let shownInPart: [String: String] = [
        "Allow modifyOtherKeys": "Allow Application Keypad Mode’s, then a note about this setting",
    ]

    func testClassicToolTipsAreShown() {
        let classic = Self.classicToolTips()
        XCTAssertGreaterThan(classic.count, 20)
        let new = Self.newDescriptions()
        var problems = [String]()
        for (setting, toolTip) in classic.sorted(by: { $0.key.description < $1.key.description }) {
            if Self.notShown[setting.key] != nil {
                continue
            }
            let shown = (new[Setting(key: Self.renamed[setting.key] ?? setting.key, isProfile: setting.isProfile)] ?? [])
                .map(Self.normalized)
            let expected = Self.normalized(toolTip)
            let found = Self.shownInPart[setting.key] == nil
                ? shown.contains(expected)
                : shown.contains { !$0.isEmpty && expected.hasSuffix($0) }
            if !found {
                problems.append("\(setting): “\(toolTip)” (new: \(new[setting] ?? []))")
            }
        }
        XCTAssertEqual(problems, [], problems.joined(separator: "\n"))
    }
}
