//
//  iTermOpenQuicklyCommands.swift
//  iTerm2
//
//  Created by George Nachman on 3/7/16.
//

import Foundation

// A command restricts the items Open Quickly offers. The user picks one by
// starting the query with a slash and the command's letter, such as “/p” to
// switch profiles; the rest of the query becomes the command's text.
// iTermOpenQuicklyModel keeps the command classes as Class objects and sends
// them the class methods below by name, so every class method stays
// overridable and reachable from Objective-C.
@objc(iTermOpenQuicklyCommand)
protocol iTermOpenQuicklyCommandProtocol: NSObjectProtocol {
    // The query that follows the command letter, or the whole query when
    // there is no command.
    var text: String? { get set }

    // The tip Open Quickly shows when the query is a lone slash, naming the
    // command's letter, and the detail under it, describing the restriction.
    static func tipTitle() -> String
    static func tipDetail() -> String

    // The letter that selects the command after a slash, or nil for a class
    // that no letter selects.
    static func command() -> String?

    func supportsSessionLocation() -> Bool
    func supportsWindowLocation() -> Bool
    func supportsCreateNewTab() -> Bool
    func supportsChangeProfile() -> Bool

    // Returns whether window arrangements are offered. When they are, the
    // command stores in tabsOnlyPtr whether they open in tabs of the current
    // window rather than in new windows.
    // SWIFT-MIGRATION-SHIM: -[iTermOpenQuicklyModel updateWithQuery:], in Objective-C, passes the address of a BOOL local and reads it after the call.
    @objc(supportsOpenArrangement:) func supportsOpenArrangement(_ tabsOnlyPtr: UnsafeMutablePointer<ObjCBool>!) -> Bool  // SWIFT-MIGRATION-IUO: the caller always passes the address of a local, and an unannotated pointer keeps the Objective-C declaration unchanged.

    func supportsScript() -> Bool
    func supportsColorPreset() -> Bool
    func supportsAction() -> Bool
    func supportsSnippet() -> Bool
    func supportsNamedMarks() -> Bool
    func supportsMenuItems() -> Bool
    func supportsBookmarks() -> Bool
    func supportsURLs() -> Bool
}

// The base command, which no letter selects and which offers nothing. Each
// subclass overrides the class methods and the capabilities it offers.
@objc(iTermOpenQuicklyCommand)
class iTermOpenQuicklyCommand: NSObject, iTermOpenQuicklyCommandProtocol {
    @objc var text: String?

    @objc class func tipTitle() -> String {
        // A class with no letter is shown as “(null)”, which is what a %@
        // format gives for nil.
        let letter = command() ?? "(null)"
        return String(localized: "OpenQuickly.TipTitle",
                      defaultValue: "Tip: Start your query with “/\(letter)”",
                      bundle: .main,
                      comment: "Open Quickly tip title; %@ is a command letter")
    }

    @objc class func tipDetail() -> String {
        // A class with no restriction is shown as “(null)”, which is what a
        // %@ format gives for nil.
        let restriction = restrictionDescription() ?? "(null)"
        return String(localized: "OpenQuickly.TipDetail",
                      defaultValue: "Restricts results to \(restriction)",
                      bundle: .main,
                      comment: "Open Quickly tip detail; %@ is a restriction description")
    }

    @objc class func command() -> String? {
        nil
    }

    // Describes the items the command restricts Open Quickly to, for the
    // tip's detail, or nil for a class that restricts nothing.
    @objc class func restrictionDescription() -> String? {
        nil
    }

    @objc func supportsSessionLocation() -> Bool {
        false
    }

    @objc func supportsWindowLocation() -> Bool {
        false
    }

    @objc func supportsCreateNewTab() -> Bool {
        false
    }

    @objc func supportsChangeProfile() -> Bool {
        false
    }

    // Declines arrangements and leaves tabsOnlyPtr unchanged.
    // SWIFT-MIGRATION-SHIM: -[iTermOpenQuicklyModel updateWithQuery:], in Objective-C, passes the address of a BOOL local and reads it after the call.
    @objc(supportsOpenArrangement:) func supportsOpenArrangement(_ tabsOnlyPtr: UnsafeMutablePointer<ObjCBool>!) -> Bool {  // SWIFT-MIGRATION-IUO: the caller always passes the address of a local, and an unannotated pointer keeps the Objective-C declaration unchanged.
        false
    }

    @objc func supportsScript() -> Bool {
        false
    }

    @objc func supportsColorPreset() -> Bool {
        false
    }

    @objc func supportsAction() -> Bool {
        false
    }

    @objc func supportsSnippet() -> Bool {
        false
    }

    @objc func supportsNamedMarks() -> Bool {
        false
    }

    @objc func supportsMenuItems() -> Bool {
        false
    }

    @objc func supportsBookmarks() -> Bool {
        false
    }

    @objc func supportsURLs() -> Bool {
        false
    }
}

// “/A” offers window arrangements, opened in tabs of the current window.
@objc(iTermOpenQuicklyInTabsWindowArrangementCommand)
class iTermOpenQuicklyInTabsWindowArrangementCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionWindowArrangementsInTabs",
               defaultValue: "window arrangements that open in tabs",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "A"
    }

    override func supportsOpenArrangement(_ tabsOnlyPtr: UnsafeMutablePointer<ObjCBool>!) -> Bool {  // SWIFT-MIGRATION-IUO: the overridden declaration's parameter is unannotated.
        // SWIFT-MIGRATION-SHIM: -[iTermOpenQuicklyModel updateWithQuery:], in Objective-C, passes the address of a BOOL local and reads it after the call.
        tabsOnlyPtr.pointee = true
        return true
    }
}

// “/a” offers window arrangements, opened in new windows.
@objc(iTermOpenQuicklyWindowArrangementCommand)
class iTermOpenQuicklyWindowArrangementCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionWindowArrangements",
               defaultValue: "window arrangements",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "a"
    }

    override func supportsOpenArrangement(_ tabsOnlyPtr: UnsafeMutablePointer<ObjCBool>!) -> Bool {  // SWIFT-MIGRATION-IUO: the overridden declaration's parameter is unannotated.
        // SWIFT-MIGRATION-SHIM: -[iTermOpenQuicklyModel updateWithQuery:], in Objective-C, passes the address of a BOOL local and reads it after the call.
        tabsOnlyPtr.pointee = false
        return true
    }
}

// “/f” offers existing sessions.
@objc(iTermOpenQuicklySearchSessionsCommand)
class iTermOpenQuicklySearchSessionsCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionExistingSessions",
               defaultValue: "existing sessions",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "f"
    }

    override func supportsSessionLocation() -> Bool {
        true
    }
}

// “/w” offers existing windows.
@objc(iTermOpenQuicklySearchWindowsCommand)
class iTermOpenQuicklySearchWindowsCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionExistingWindows",
               defaultValue: "existing windows",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "w"
    }

    override func supportsWindowLocation() -> Bool {
        true
    }
}

// “/p” offers profiles to switch the current session to.
@objc(iTermOpenQuicklySwitchProfileCommand)
class iTermOpenQuicklySwitchProfileCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionSwitchProfiles",
               defaultValue: "switch profiles",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "p"
    }

    override func supportsChangeProfile() -> Bool {
        true
    }
}

// “/t” offers profiles to open a new tab with.
@objc(iTermOpenQuicklyCreateTabCommand)
class iTermOpenQuicklyCreateTabCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionCreateTab",
               defaultValue: "create tab",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "t"
    }

    override func supportsCreateNewTab() -> Bool {
        true
    }
}

// “/s” offers scripts to run.
@objc(iTermOpenQuicklyScriptCommand)
class iTermOpenQuicklyScriptCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionScript",
               defaultValue: "run script",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "s"
    }

    override func supportsScript() -> Bool {
        true
    }
}

// “/c” offers color presets to load.
@objc(iTermOpenQuicklyColorPresetCommand)
class iTermOpenQuicklyColorPresetCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionColorPreset",
               defaultValue: "load color preset",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "c"
    }

    override func supportsColorPreset() -> Bool {
        true
    }
}

// The command for a query that names no command. It offers every kind of
// item, and window arrangements open in new windows.
@objc(iTermOpenQuicklyNoCommand)
class iTermOpenQuicklyNoCommand: iTermOpenQuicklyCommand {
    override func supportsSessionLocation() -> Bool {
        true
    }

    override func supportsCreateNewTab() -> Bool {
        true
    }

    override func supportsChangeProfile() -> Bool {
        true
    }

    override func supportsOpenArrangement(_ tabsOnlyPtr: UnsafeMutablePointer<ObjCBool>!) -> Bool {  // SWIFT-MIGRATION-IUO: the overridden declaration's parameter is unannotated.
        // SWIFT-MIGRATION-SHIM: -[iTermOpenQuicklyModel updateWithQuery:], in Objective-C, passes the address of a BOOL local and reads it after the call.
        tabsOnlyPtr.pointee = false
        return true
    }

    override func supportsScript() -> Bool {
        true
    }

    override func supportsColorPreset() -> Bool {
        true
    }

    override func supportsAction() -> Bool {
        true
    }

    override func supportsSnippet() -> Bool {
        true
    }

    override func supportsWindowLocation() -> Bool {
        true
    }

    override func supportsNamedMarks() -> Bool {
        true
    }

    override func supportsMenuItems() -> Bool {
        true
    }

    override func supportsBookmarks() -> Bool {
        true
    }

    override func supportsURLs() -> Bool {
        true
    }
}

// “/:” offers actions to perform.
@objc(iTermOpenQuicklyActionCommand)
class iTermOpenQuicklyActionCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionAction",
               defaultValue: "perform action",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        ":"
    }

    override func supportsAction() -> Bool {
        true
    }
}

// “/.” offers snippets to send.
@objc(iTermOpenQuicklySnippetCommand)
class iTermOpenQuicklySnippetCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionSnippet",
               defaultValue: "send snippet",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "."
    }

    override func supportsSnippet() -> Bool {
        true
    }
}

// “/b” offers bookmarks to open.
@objc(iTermOpenQuicklyBookmarkCommand)
class iTermOpenQuicklyBookmarkCommand: iTermOpenQuicklyCommand {
    override class func restrictionDescription() -> String? {
        String(localized: "OpenQuickly.RestrictionBookmark",
               defaultValue: "open bookmark",
               bundle: .main,
               comment: "Open Quickly restriction description")
    }

    override class func command() -> String? {
        "b"
    }

    override func supportsBookmarks() -> Bool {
        true
    }
}
