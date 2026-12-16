//
//  ITAddressBookMgr+Diagnostics.swift
//  iTerm2
//

import Foundation

extension ITAddressBookMgr {
    // Called at launch when no usable profiles were loaded, just before a fresh
    // Default profile is created. Records why, so a later debug log can tell
    // whether the profile list was missing, the wrong type, or filtered to
    // nothing, and whether the rest of the settings were missing too.
    @objc(logNoProfilesLoadedFromValue:)
    static func logNoProfilesLoaded(from value: Any?) {
        let description: String
        switch value {
        case nil:
            description = "missing"
        case let array as [Any]:
            description = "an array of \(array.count) entries, none usable"
        case let other?:
            description = "of unexpected type \(type(of: other))"
        }
        let domainName = iTermUserDefaults.customSuiteName() ?? Bundle.main.bundleIdentifier ?? ""
        let keyCount = iTermUserDefaults.userDefaults().persistentDomain(forName: domainName)?.count ?? 0
        RLog("No profiles loaded at launch. The profile list was \(description). The settings domain has \(keyCount) keys. Creating a Default profile.")
    }
}
