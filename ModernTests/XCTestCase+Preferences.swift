//
//  XCTestCase+Preferences.swift
//  ModernTests
//
//  Helpers for tests whose subject reads global preferences, so the result doesn't depend on the
//  settings of the machine running the tests.
//

import XCTest
@testable import iTerm2SharedARC

extension XCTestCase {
    /// Sets preferences for the rest of the current test. The previous values are restored during
    /// teardown.
    func setPreferences(_ values: [String: Any]) {
        let ud = iTermUserDefaults.userDefaults()
        for (key, value) in values {
            let saved = ud.object(forKey: key)
            addTeardownBlock {
                if let saved {
                    ud.set(saved, forKey: key)
                } else {
                    ud.removeObject(forKey: key)
                }
            }
            ud.set(value, forKey: key)
        }
    }
}
