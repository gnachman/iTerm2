//
//  SettingsRouterUsageTests.swift
//  ModernTests
//
//  Showing the Settings window to the user goes through SettingsRouter, which will choose between
//  the classic window and the new one during the rewrite (docs/settings-rewrite.md). This fails if
//  code outside the Settings window itself opens the classic window directly.
//

import XCTest

final class SettingsRouterUsageTests: XCTestCase {
    /// Calls that show the classic Settings window, in Objective-C (bracket and dot syntax) and
    /// Swift spellings, and ways of holding the window in a variable, which could be used to show
    /// it. A line containing “// settings-router-ok: <reason>” is allowed. Use it only for code
    /// that keeps working whichever window the user has open (the classic window's own code, or
    /// reading and writing settings through it unseen), and list it in docs/settings-rewrite.md.
    /// Anything that asks about the window the user is looking at (focus, visibility) belongs in
    /// SettingsRouter.
    private let patterns = [
        #"\[PreferencePanel[ .](sharedInstance|sessionsInstance)\]?\s+(openTo\w*|run|runAndShow|selectProfilesTab|showWindow)"#,
        #"PreferencePanel[ .](sharedInstance|sessionsInstance)\]?\s*(\]\s*window\]|\.window)\s+(makeKeyAndOrderFront|orderFront)"#,
        #"PreferencePanel\.(sharedInstance|sessionsInstance)\(\)\??\.(openTo\w*|run|selectProfilesTab|showWindow|window)"#,
        #"PreferencePanel\s*\*\s*\w+\s*[=;]"#,
        #"\w+\s*=\s*\[PreferencePanel[ .](sharedInstance|sessionsInstance)"#,
        #"(let|var)\s+\w+\s*(:\s*PreferencePanel\s*)?=\s*PreferencePanel\.(sharedInstance|sessionsInstance)\(\)\s*($|//)"#,
        // Asking about, refreshing or closing the window the user may be looking at (Edit
        // Session's bookkeeping).
        #"PreferencePanel[ .](sharedInstance|sessionsInstance)\]?(\s+|\.)(isWindowLoaded|currentProfileGuid|underlyingProfileDidChange|changeFont|windowIfLoaded)"#,
        #"PreferencePanel[ .](sharedInstance|sessionsInstance)\]?(\s+|\.)window\]?\s+(close|performClose|orderOut)"#,
        #"PreferencePanel\.(sharedInstance|sessionsInstance)\(\)\??\.(isWindowLoaded|currentProfileGuid|underlyingProfileDidChange|changeFont|windowIfLoaded)"#,
    ]
    private let allowMarker = "// settings-router-ok:"

    /// Files that may use those calls: the router, and the window's own implementation.
    private let allowedFiles: Set<String> = ["SettingsRouter.swift", "PreferencePanel.m"]

    func testOnlyTheRouterShowsTheSettingsWindow() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sources")
        let regexes = try patterns.map { try NSRegularExpression(pattern: $0) }
        var offenders = [String]()
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator {
            guard ["m", "mm", "swift"].contains(url.pathExtension),
                  !allowedFiles.contains(url.lastPathComponent),
                  let text = Self.read(url) else {
                continue
            }
            for (number, line) in text.components(separatedBy: "\n").enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                if !line.contains(allowMarker),
                   regexes.contains(where: { $0.firstMatch(in: line, range: range) != nil }) {
                    offenders.append("\(url.lastPathComponent):\(number + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        XCTAssertEqual(offenders, [], "Show Settings through SettingsRouter (iTermSettingsRouter in Objective-C)")
    }

    /// A few source files aren't valid UTF-8; read those as Latin-1 rather than skipping them.
    private static func read(_ url: URL) -> String? {
        (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
    }

    /// The patterns must catch the ways the old call sites were written.
    func testPatternsCatchDirectUses() throws {
        let regexes = try patterns.map { try NSRegularExpression(pattern: $0) }
        func matches(_ line: String) -> Bool {
            let range = NSRange(line.startIndex..., in: line)
            return !line.contains(allowMarker) && regexes.contains { $0.firstMatch(in: line, range: range) != nil }
        }
        let shouldMatch = [
            "[[PreferencePanel sharedInstance] openToPreferenceWithKey:kKey];",
            "[PreferencePanel.sharedInstance openToPreferenceWithKey:kKey];",
            "[[[PreferencePanel sessionsInstance] window] makeKeyAndOrderFront:nil];",
            "[[PreferencePanel sharedInstance] run];",
            "PreferencePanel *panel = [PreferencePanel sharedInstance];",
            "PreferencePanel.sharedInstance().openToPreference(withKey: kKey)",
            "let panel = PreferencePanel.sharedInstance()",
            "PreferencePanel *panel;",
            "panel = [PreferencePanel sessionsInstance];",
            "_panel = [PreferencePanel sharedInstance];",
            "[[PreferencePanel sharedInstance].window makeKeyAndOrderFront:nil];",
            "[PreferencePanel.sharedInstance.window makeKeyAndOrderFront:nil];",
            "if ([[PreferencePanel sessionsInstance] isWindowLoaded]) {",
            "[[[PreferencePanel sessionsInstance] currentProfileGuid] isEqualToString:guid] &&",
            "[[PreferencePanel sessionsInstance] underlyingProfileDidChange];",
            "[[[PreferencePanel sessionsInstance] window] close];",
            "if ([[[PreferencePanel sessionsInstance] windowIfLoaded] isVisible]) {",
            "[[PreferencePanel sharedInstance] changeFont:fontManager];",
            "PreferencePanel.sessionsInstance().isWindowLoaded",
            "PreferencePanel.sessionsInstance()?.currentProfileGuid",
            "[PreferencePanel sessionsInstance].isWindowLoaded",
            "PreferencePanel.sessionsInstance.isWindowLoaded",
            "[PreferencePanel.sessionsInstance.windowIfLoaded isVisible]",
            "[[PreferencePanel sessionsInstance].window close];",
            "[PreferencePanel.sessionsInstance.window close];",
            "[[[PreferencePanel sessionsInstance] window] performClose:nil];",
            "[[[PreferencePanel sessionsInstance] window] orderOut:nil];",
        ]
        let shouldNotMatch = [
            "[iTermSettingsRouter revealSettingWithKey:kKey];",
            "let settings = PreferencePanel.sharedInstance().allSettings()",
            "[PreferencePanel.sharedInstance toggleSetting:key];",
            "[[[PreferencePanel sharedInstance] window] beginSheet:sheet completionHandler:nil];",
            "if (iTermSettingsRouter.editSessionIsLoaded) {",
            "PreferencePanel *panel = [PreferencePanel sharedInstance];  // settings-router-ok: lists settings",
        ]
        for line in shouldMatch {
            XCTAssertTrue(matches(line), line)
        }
        for line in shouldNotMatch {
            XCTAssertFalse(matches(line), line)
        }
    }
}
