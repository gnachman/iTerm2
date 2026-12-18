//
//  SettingsSignposts.swift
//  iTerm2
//
//  Signposts for measuring how long the Settings window takes to open. In
//  Instruments, add the os_signpost instrument and filter on subsystem
//  com.googlecode.iterm2.Settings. Each interval is also logged with DLog.
//

import Foundation
import os

@objc(iTermSettingsSignposts)
final class SettingsSignposts: NSObject {
    private static let signposter = OSSignposter(subsystem: "com.googlecode.iterm2.Settings",
                                                 category: "Settings")

    /// Loading the nib, which runs every pane's awakeFromNib.
    @objc(measureWindowLoad:)
    static func measureWindowLoad(_ block: () -> Void) {
        measure("Load Window", block)
    }

    /// Everything from a request to show Settings until the window is ordered in.
    @objc(measureShow:)
    static func measureShow(_ block: () -> Void) {
        measure("Show", block)
    }

    /// Building the search index from every pane's controls.
    @objc(measureBuildSearchIndex:)
    static func measureBuildSearchIndex(_ block: () -> Void) {
        measure("Build Search Index", block)
    }

    private static func measure(_ name: StaticString, _ block: () -> Void) {
        let start = DispatchTime.now().uptimeNanoseconds
        let state = signposter.beginInterval(name)
        defer {
            signposter.endInterval(name, state)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            DLog("Settings \(name) took \(Double(elapsed) / 1_000_000) ms")
        }
        block()
    }
}
