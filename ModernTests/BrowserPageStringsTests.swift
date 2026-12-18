//
//  BrowserPageStringsTests.swift
//  ModernTests
//
//  The browser’s built-in pages (settings, history, bookmarks, permissions, welcome and
//  onboarding) were English only because their text was in the HTML and JavaScript.
//

import JavaScriptCore
import XCTest
@testable import iTerm2SharedARC

final class BrowserPageStringsTests: XCTestCase {
    private typealias Strings = iTermBrowserPageStrings

    private struct Page {
        var path: String
        var substitutions: [String: String]
    }

    private let pages = [
        Page(path: "History/history-page.html", substitutions: Strings.history.merging(["HISTORY_SCRIPT": ""]) { $1 }),
        Page(path: "History/history-page.js", substitutions: Strings.historyScript),
        Page(path: "Bookmarks/bookmarks-page.html", substitutions: Strings.bookmarks.merging(["BOOKMARKS_SCRIPT": ""]) { $1 }),
        Page(path: "Bookmarks/bookmarks-page.js", substitutions: Strings.bookmarksScript),
        Page(path: "Permissions/permissions-page.html", substitutions: Strings.permissions.merging(["PERMISSIONS_SCRIPT": ""]) { $1 }),
        Page(path: "Permissions/permissions-page.js", substitutions: Strings.permissionsScript),
        Page(path: "LocalPages/welcome-page.html", substitutions: Strings.welcome.merging(["WELCOME_SCRIPT": ""]) { $1 }),
        Page(path: "LocalPages/welcome-page.js", substitutions: Strings.welcomeScript.merging(["SECRET": ""]) { $1 }),
        Page(path: "LocalPages/onboarding-intro.html", substitutions: Strings.onboardingIntro),
        Page(path: "LocalPages/onboarding-features.html", substitutions: Strings.onboardingFeatures),
        Page(path: "LocalPages/onboarding-profile.html",
             substitutions: Strings.onboardingProfile.merging(Strings.onboardingProfileScript) { $1 }.merging(["SECRET": ""]) { $1 }),
        Page(path: "LocalPages/onboarding-setup.html",
             substitutions: Strings.onboardingSetup.merging(Strings.onboardingSetupScript) { $1 }.merging(["SECRET": ""]) { $1 }),
        Page(path: "Settings/settings-page.html",
             substitutions: Strings.settings.merging(Strings.settingsScript) { $1 }.merging([
                "SECRET": "", "ADBLOCK_ENABLED": "", "ADBLOCK_URL": "", "DEV_NULL_NOTE": "", "SHOW_EXTENSIONS": ""]) { $1 }),
        Page(path: "Marks/show-named-mark-annotations.js", substitutions: Strings.namedMarksScript.merging(["MARKS_JSON": "[]", "SECRET": ""]) { $1 }),
        Page(path: "Autofill/autofill-detector.js", substitutions: Strings.autofillScript.merging(["SECRET": ""]) { $1 }),
        Page(path: "PasswordManager/password-button.js", substitutions: Strings.passwordButtonScript.merging(["SECRET": ""]) { $1 }),
        Page(path: "ReaderMode/reader-mode-with-styles.js", substitutions: Strings.readerModeScript.merging(["READER_MODE_CSS": ""]) { $1 })
    ]

    private func template(_ path: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sources/Browser")
            .appendingPathComponent(path)
        // The loader handles included files itself.
        return try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "\\{\\{INCLUDE:[^}]+\\}\\}", with: "", options: .regularExpression)
    }

    private func filled(_ page: Page) throws -> String {
        return iTermBrowserTemplateLoader.substitutePlaceholders(in: try template(page.path),
                                                                 substitutions: page.substitutions)
    }

    // COMMON_CSS is filled in by the loader itself.
    func testEveryPlaceholderIsFilled() throws {
        for page in pages {
            let leftovers = try filled(page)
                .replacingOccurrences(of: "{{COMMON_CSS}}", with: "")
                .components(separatedBy: "{{").dropFirst().map { $0.prefix(30) }
            XCTAssertEqual(leftovers, [], page.path)
        }
    }

    func testEveryStringIsUsed() throws {
        for page in pages {
            let template = try template(page.path)
            for key in page.substitutions.keys {
                XCTAssertTrue(template.contains("{{\(key)}}"), "\(key) is not in \(page.path)")
            }
        }
    }

    // Names of search engines are the same in every language. The extensions section is shown
    // only in debug builds.
    func testHTMLHasNoEnglishText() throws {
        for page in pages where page.path.hasSuffix(".html") {
            var text = try template(page.path)
            if let start = text.range(of: "<div class=\"extensions-section\""),
               let end = text.range(of: "<script>", range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.lowerBound)
            }
            for pattern in ["(?s)<style.*?</style>", "(?s)<script.*?</script>", "(?s)<!--.*?-->", "(?s)<[^>]*>", "\\{\\{[A-Z_]+\\}\\}"] {
                text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            }
            // CharacterSet.letters would include the variation selectors in emoji.
            let latin = CharacterSet(charactersIn: "a"..."z").union(CharacterSet(charactersIn: "A"..."Z"))
            let words = text.components(separatedBy: latin.inverted).filter { !$0.isEmpty }
            XCTAssertEqual(words.filter { !["Google", "DuckDuckGo", "Bing", "Kagi"].contains($0) }, [], page.path)
        }
    }

    func testScriptsParse() throws {
        let context = try XCTUnwrap(JSContext())
        for page in pages {
            let text = try filled(page)
            let scripts: [String]
            if page.path.hasSuffix(".js") {
                scripts = [text]
            } else {
                scripts = text.components(separatedBy: "<script>").dropFirst().compactMap {
                    $0.components(separatedBy: "</script>").first
                }
            }
            for script in scripts {
                context.exception = nil
                // Compile without running, since there is no document.
                _ = context.objectForKeyedSubscript("Function").construct(withArguments: [script])
                XCTAssertNil(context.exception, "\(page.path): \(context.exception?.toString() ?? "")")
            }
        }
    }

    func testJavascriptLiteralRoundTrips() throws {
        let context = try XCTUnwrap(JSContext())
        for string in ["l'eau", "a \"b\" \\ c", "line\nbreak", "</script>", "日本語 “x”"] {
            let literal = Strings.javascriptLiteral(string)
            XCTAssertFalse(literal.contains("</"), literal)
            XCTAssertEqual(context.evaluateScript(literal)?.toString(), string)
        }
    }

    func testFeaturesPageLinksToBugTracker() {
        XCTAssertEqual(Strings.onboardingFeatures["BETA_BODY"],
                       "This is the first release! Expect some turbulence. As always, <a href=\"https://iterm2.com/bugs\">file an issue</a> if something goes wrong.")
    }

    func testFilterStatistics() {
        XCTAssertEqual(Strings.filterStatistics(ruleCount: 0, lastUpdate: nil), "No filter rules loaded")
        XCTAssertEqual(Strings.filterStatistics(ruleCount: 5, lastUpdate: nil), "Filter rules loaded: 5")
    }
}
