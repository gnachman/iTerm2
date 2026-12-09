//
//  SettingsPathReferencesTests.swift
//  ModernTests
//
//  Every place in Settings that text elsewhere in the app names (SettingsPathReference) is found in
//  both Settings windows, so that text never says just “Settings”.
//
//  These use the new window's paths or a test panel rather than the window in use, whose classic
//  paths would load the shared Settings panel.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsPathReferencesTests: XCTestCase {
    func testEveryReferenceIsFoundInTheNewWindow() {
        for reference in SettingsPathReference.allCases {
            let components = SettingsPath.components(for: reference.location, in: .new)
            XCTAssertFalse(components?.isEmpty ?? true, "\(reference) (\(reference.location)) isn't in the new window")
            XCTAssertNotEqual(reference.pathInNewWindow, "Settings", "\(reference)")
        }
    }

    func testEveryReferenceIsFoundInTheClassicWindow() {
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            for reference in SettingsPathReference.allCases {
                let components = SettingsPath.components(for: reference.location, in: .classic(panel))
                XCTAssertFalse(components?.isEmpty ?? true, "\(reference) (\(reference.location)) isn't in the classic window")
            }
        }
    }

    func testPathsNameTheSetting() {
        XCTAssertEqual(SettingsPathReference.gpuRendering.pathInNewWindow, "Settings › General › Performance › GPU rendering")
        XCTAssertEqual(SettingsPathReference.aiPrompts.pathInNewWindow, "Settings › AI › Prompts")
        XCTAssertEqual(SettingsPathReference.advanced.pathInNewWindow, "Settings › Advanced")
    }

    /// An advanced setting is named by its key, so text that points to it follows it if it moves
    /// out of Advanced, and its path ends with its name.
    func testAdvancedSettingPath() {
        XCTAssertEqual(SettingsPathReference.configFolder.pathInNewWindow,
                       "Settings › Advanced › Folder for config files")
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            XCTAssertEqual(SettingsPath.components(for: SettingsPathReference.configFolder.location, in: .classic(panel)),
                           ["Advanced", "Folder for config files"])
        }
    }

    /// Each named advanced setting exists, and its description (what its row shows) starts with
    /// its name, so the user can find it by that.
    func testAdvancedSettingNames() throws {
        var descriptions = [String: String]()
        iTermAdvancedSettingsModel.enumerateDictionaries { dict in
            if let identifier = dict?[kAdvancedSettingIdentifier] as? String,
               let description = dict?[kAdvancedSettingDescription] as? String {
                descriptions[identifier] = description
            }
        }
        XCTAssertFalse(SettingsPath.advancedSettingNames.isEmpty)
        for (identifier, name) in SettingsPath.advancedSettingNames {
            let description = try XCTUnwrap(descriptions[identifier], "No advanced setting \(identifier)")
            XCTAssertTrue(description.hasPrefix(String(localized: name)), identifier)
        }
    }

    /// Each advanced setting whose description names a place exists, and its description has one
    /// place for the path, which goes in both where it's shown and where it's searched.
    func testAdvancedSettingDescriptions() throws {
        var descriptions = [String: String]()
        iTermAdvancedSettingsModel.enumerateDictionaries { dict in
            if let identifier = dict?[kAdvancedSettingIdentifier] as? String,
               let description = dict?[kAdvancedSettingDescription] as? String {
                descriptions[identifier] = description
            }
        }
        for (identifier, reference) in SettingsPathReference.advancedSettingDescriptionReferences {
            let description = try XCTUnwrap(descriptions[identifier], "No advanced setting \(identifier)")
            XCTAssertEqual(description.components(separatedBy: "%@").count, 2, identifier)
            let searchable = SettingsPathObjC.searchableDescription(ofAdvancedSetting: identifier, description: description)
            XCTAssertFalse(searchable.contains("%"), identifier)
            XCTAssertTrue(searchable.contains(reference.pathInNewWindow), identifier)
        }
    }

    /// A tip that names a place has one place in its body for the path, and one that doesn't is
    /// shown as it is.
    func testTips() throws {
        for (identifier, value) in try XCTUnwrap(iTermTipData.allTips()) {
            let dictionary = try XCTUnwrap(value as? [String: Any])
            let format = try XCTUnwrap(dictionary[kTipBodyKey] as? String)
            if let number = dictionary[kTipSettingsPathReferenceKey] as? NSNumber {
                let reference = try XCTUnwrap(SettingsPathReference(rawValue: number.intValue), "\(identifier)")
                XCTAssertEqual(format.components(separatedBy: "%@").count, 2, "\(identifier)")
                let body = String(format: format, reference.pathInNewWindow)
                XCTAssertTrue(body.contains(reference.pathInNewWindow), "\(identifier)")
                XCTAssertFalse(body.contains("%"), "\(identifier)")
            } else {
                let body = try XCTUnwrap(iTermTip(dictionary: dictionary, identifier: "\(identifier)").body)
                XCTAssertEqual(body, format, "\(identifier)")
                XCTAssertFalse(format.contains("Settings >"), "\(identifier) names a place in Settings without a reference")
            }
        }
    }
}
