//
//  iTermPreferences+TabTitleHTMLMode.swift
//  iTerm2SharedARC
//
//  How titles are read: as plain text, as HTML, or as HTML only between
//  <html> and </html>.
//

import Foundation

@objc extension iTermPreferences {
    @objc static var tabTitleHTMLMode: PSMHTMLTitleMode {
        return PSMTitleMarkup.mode(rawValue: iTermPreferences.integer(forKey: kPreferenceKeyTabTitleHTMLMode))
    }
}
