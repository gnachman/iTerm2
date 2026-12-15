//
//  TmuxTitleFormat.swift
//  iTerm2SharedARC
//
//  With tmux integration, a tab's title is its window's name and a session's name is its pane's
//  title. The tmux server chooses those, and a program in a pane can set its title. When the user
//  edits one, the result is saved as an interpolated string.
//

import Foundation

@objc(iTermTmuxTitleFormat)
class TmuxTitleFormat: NSObject {
    // The interpolated string to let the user edit. It can't call functions unless it is the one
    // already in use, as when the user gave the tab or session that title.
    @objc(editableFormatForServerTitle:currentFormat:)
    static func editableFormat(serverTitle: String, currentFormat: String?) -> String {
        let safeTitle: String = iTermExpressionParser.interpolatedString(byDisablingFunctionCalls: serverTitle)
        if let currentFormat {
            let safeCurrent: String = iTermExpressionParser.interpolatedString(byDisablingFunctionCalls: currentFormat)
            if safeCurrent == safeTitle {
                return currentFormat
            }
        }
        return safeTitle
    }
}
