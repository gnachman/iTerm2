//
//  iTermTipTests.swift
//  ModernTests
//
//  Tests for iTermTip, a tip of the day made from one dictionary of
//  +[iTermTipData allTips]: what it keeps from the dictionary, how its body
//  gets the path to a place in Settings, and the text it hands to the Share
//  button. iTermTipAttributedStringTests covers how the shared text escapes
//  characters that HTML treats specially.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermTipTests: XCTestCase {
    // MARK: - Helpers

    /// The user defaults key that +[iTermAdvancedSettingsModel setUseNewSettingsWindow:] writes.
    private static let useNewSettingsWindowKey = "UseNewSettingsWindow"

    /// Sets which Settings window is in use for the rest of the test. When the test ends, the
    /// setting and its user defaults entry go back to what they were before the first call,
    /// including having no entry at all.
    private func useNewSettingsWindow(_ value: Bool) {
        let defaults = iTermUserDefaults.userDefaults()
        let savedObject = defaults.object(forKey: Self.useNewSettingsWindowKey)
        let savedValue = iTermAdvancedSettingsModel.useNewSettingsWindow()
        addTeardownBlock {
            iTermAdvancedSettingsModel.setUseNewSettingsWindow(savedValue)
            if let savedObject {
                defaults.set(savedObject, forKey: Self.useNewSettingsWindowKey)
            } else {
                defaults.removeObject(forKey: Self.useNewSettingsWindowKey)
            }
        }
        iTermAdvancedSettingsModel.setUseNewSettingsWindow(value)
    }

    /// The dictionary that +[iTermTipData allTips] gives for the tip with this identifier.
    private func tipDictionary(_ identifier: String) throws -> [String: Any] {
        let allTips = try XCTUnwrap(iTermTipData.allTips())
        return try XCTUnwrap(allTips[identifier] as? [String: Any], identifier)
    }

    /// A tip whose body names a place in Settings that has a different path in the classic
    /// Settings window than in the new one, with both paths, or nil if no tip has one. It is
    /// found once for the whole class in `setUp()`, because finding it loads a classic Settings
    /// window, which takes about a second.
    private static var tipWithDifferingPaths: (identifier: String,
                                               newPath: String,
                                               classicPath: String)?

    override class func setUp() {
        super.setUp()
        tipWithDifferingPaths = findTipWithDifferingPaths()
    }

    /// Looks through the tips that name a place in Settings, in order of identifier, for the
    /// first whose path differs between the two Settings windows. The classic paths come from a
    /// private classic window on a private profile model, so the shared window is not loaded.
    private static func findTipWithDifferingPaths() -> (identifier: String,
                                                        newPath: String,
                                                        classicPath: String)? {
        let allTips = iTermTipData.allTips() ?? [:]
        let references = allTips.keys.compactMap { $0 as? String }.sorted().compactMap {
            identifier -> (identifier: String, reference: SettingsPathReference)? in
            let dictionary = allTips[identifier] as? [String: Any]
            guard let number = dictionary?[kTipSettingsPathReferenceKey] as? NSNumber,
                  let reference = SettingsPathReference(rawValue: number.intValue) else {
                return nil
            }
            return (identifier, reference)
        }
        return SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            for (identifier, reference) in references {
                let classicPath = SettingsPath.string(for: reference.location, in: .classic(panel))
                let newPath = reference.pathInNewWindow
                if classicPath != newPath {
                    return (identifier, newPath, classicPath)
                }
            }
            return nil
        }
    }

    /// Each run of text in `string` that has a link attribute, as the link's URL string and the
    /// text it covers with surrounding white space removed.
    private func links(in string: NSAttributedString) -> [(url: String, text: String)] {
        var result = [(url: String, text: String)]()
        string.enumerateAttribute(.link,
                                  in: NSRange(location: 0, length: string.length)) { value, range, _ in
            let url: String?
            switch value {
            case let value as URL:
                url = value.absoluteString
            case let value as String:
                url = value
            default:
                url = nil
            }
            if let url {
                let text = string.attributedSubstring(from: range).string
                result.append((url, text.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return result
    }

    // MARK: - What a tip keeps from its dictionary

    func testAccessorsComeFromTheDictionary() {
        let tip: iTermTip? = iTermTip(dictionary: [kTipTitleKey: "The Title",
                                                   kTipBodyKey: "The body.",
                                                   kTipUrlKey: "https://example.com/tip"],
                                      identifier: "1234")
        XCTAssertEqual(tip?.identifier, "1234")
        XCTAssertEqual(tip?.title, "The Title")
        XCTAssertEqual(tip?.body, "The body.")
        XCTAssertEqual(tip?.url, "https://example.com/tip")
    }

    /// A key the dictionary lacks gives nil, never an empty string.
    func testEmptyDictionaryGivesNilValues() {
        let tip: iTermTip? = iTermTip(dictionary: [:], identifier: nil)
        XCTAssertNotNil(tip)
        XCTAssertNil(tip?.identifier)
        XCTAssertNil(tip?.title)
        XCTAssertNil(tip?.body)
        XCTAssertNil(tip?.url)
    }

    func testNilDictionaryGivesNilValues() {
        let tip: iTermTip? = iTermTip(dictionary: nil, identifier: nil)
        XCTAssertNotNil(tip)
        XCTAssertNil(tip?.identifier)
        XCTAssertNil(tip?.title)
        XCTAssertNil(tip?.body)
        XCTAssertNil(tip?.url)
    }

    // MARK: - The body

    /// A body that names no place in Settings is not a format string: it is returned exactly as
    /// written, so a %% in it stays two characters.
    func testBodyWithoutReferenceIsReturnedAsWritten() {
        let body = "Shrink it to 50%% of the width."
        let tip: iTermTip? = iTermTip(dictionary: [kTipTitleKey: "Percent", kTipBodyKey: body],
                                      identifier: "test")
        XCTAssertEqual(tip?.body, body)
    }

    /// A body that names a place in Settings has the path to that place put in for its %@.
    func testBodyWithReferenceHasThePath() throws {
        useNewSettingsWindow(true)
        let dictionary = try tipDictionary("0004")
        let format = try XCTUnwrap(dictionary[kTipBodyKey] as? String)
        XCTAssertEqual((dictionary[kTipSettingsPathReferenceKey] as? NSNumber)?.intValue,
                       SettingsPathReference.undoCloseTimeout.rawValue)
        let tip: iTermTip? = iTermTip(dictionary: dictionary, identifier: "0004")
        let expected = String(format: format, SettingsPathObjC.path(to: .undoCloseTimeout))
        XCTAssertEqual(tip?.body, expected)
        XCTAssertFalse(tip?.body?.contains("%@") ?? true)
    }

    /// The path is found each time the body is read, not when the tip is made, so a tip made
    /// while the classic Settings window was in use names the new window's path once the new
    /// window is in use. The tip used is one whose path differs between the two windows.
    func testBodyFollowsTheSettingsWindowInUseWhenRead() throws {
        let differing = try XCTUnwrap(Self.tipWithDifferingPaths,
                                      "No tip names a place whose path differs between the Settings windows")
        let identifier = differing.identifier
        let dictionary = try tipDictionary(identifier)
        let format = try XCTUnwrap(dictionary[kTipBodyKey] as? String)

        useNewSettingsWindow(false)
        let tip: iTermTip? = iTermTip(dictionary: dictionary, identifier: identifier)
        iTermAdvancedSettingsModel.setUseNewSettingsWindow(true)
        let body = tip?.body

        XCTAssertEqual(body, String(format: format, differing.newPath), identifier)
        XCTAssertNotEqual(body, String(format: format, differing.classicPath), identifier)
    }

    // MARK: - The shared text

    /// A tip with a URL ends with a link to it, whose text is the localized “Learn More”.
    func testSharedTextLinksToTheURL() throws {
        let url = "https://example.com/learn"
        let tip: iTermTip? = iTermTip(dictionary: [kTipTitleKey: "Title",
                                                   kTipBodyKey: "Body text.",
                                                   kTipUrlKey: url],
                                      identifier: "test")
        let shared = try XCTUnwrap(tip?.attributedString)
        let format = Bundle.main.localizedString(forKey: "Tip.LearnMoreLink",
                                                 value: "<p><a href=\"%@\">Learn More</a></p>",
                                                 table: nil)
        let linkText = format.replacingOccurrences(of: "<[^>]*>",
                                                   with: "",
                                                   options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(linkText.isEmpty)
        let found = links(in: shared)
        XCTAssertEqual(found.count, 1, shared.string)
        XCTAssertEqual(found.first?.url, url)
        XCTAssertEqual(found.first?.text, linkText)
        XCTAssertTrue(shared.string.contains("Title"), shared.string)
        XCTAssertTrue(shared.string.contains("Body text."), shared.string)
    }

    /// A tip with no URL has no link at all.
    func testSharedTextWithoutURLHasNoLink() throws {
        let tip: iTermTip? = iTermTip(dictionary: [kTipTitleKey: "Title", kTipBodyKey: "Body text."],
                                      identifier: "test")
        let shared = try XCTUnwrap(tip?.attributedString)
        XCTAssertTrue(links(in: shared).isEmpty, shared.string)
        XCTAssertTrue(shared.string.contains("Body text."), shared.string)
    }

    /// A tip with no title shares the text “(null)” where the title would be. Every real tip has
    /// a title, so this only pins down what the shared text holds without one.
    func testMissingTitleIsSharedAsNull() throws {
        let tip: iTermTip? = iTermTip(dictionary: [kTipBodyKey: "Body text."], identifier: "test")
        let shared = try XCTUnwrap(tip?.attributedString)
        XCTAssertTrue(shared.string.hasPrefix("(null)"), shared.string)
        XCTAssertTrue(shared.string.contains("Body text."), shared.string)
    }

    /// A tip with no body shares the text “(null)” where the body would be. Every real tip has
    /// a body, so this only pins down what the shared text holds without one.
    func testMissingBodyIsSharedAsNull() throws {
        let tip: iTermTip? = iTermTip(dictionary: [kTipTitleKey: "Title"], identifier: "test")
        let shared = try XCTUnwrap(tip?.attributedString)
        XCTAssertTrue(shared.string.hasPrefix("Title"), shared.string)
        XCTAssertTrue(shared.string.contains("(null)"), shared.string)
    }
}
