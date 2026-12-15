//
//  SettingsKey.swift
//  iTerm2
//
//  Typed names for settings, for the rewrite of Settings in code (docs/settings-rewrite.md). A key
//  carries the type of its value, so a control can't be bound to a setting of the wrong type. The
//  keys themselves are generated from the default-value tables into SettingsKeys.generated.swift.
//

import Foundation

/// A global setting, stored in user defaults (see iTermPreferences).
struct GlobalKey<Value>: Hashable, CustomStringConvertible {
    let name: String

    init(_ name: String) {
        self.name = name
    }

    var description: String { name }
}

/// A profile setting (see iTermProfilePreferences).
struct ProfileKey<Value>: Hashable, CustomStringConvertible {
    let name: String

    init(_ name: String) {
        self.name = name
    }

    var description: String { name }
}
