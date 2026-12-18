//
//  iTermFontPanel.swift
//  iTerm
//
//  Created by George Nachman on 3/18/12.
//  Copyright (c) 2012 Georgetech. All rights reserved.
//

import AppKit

// A font panel that offers only the typeface, size and collection, and hides
// the controls for effects such as underline and text color.
@objc(iTermFontPanel)
class iTermFontPanel: NSFontPanel, NSFontChanging {
    // Makes NSFontManager create its font panel from this class. Call this
    // before the panel is first used, because NSFontManager ignores a change
    // of class once it has created the panel.
    @objc
    class func makeDefault() {
        it_betaAssert(Thread.isMainThread, "+[iTermFontPanel makeDefault] runs on the main thread only")
        NSFontManager.setFontPanelFactory(iTermFontPanel.self)
    }

    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {
        return kValidModesForFontPanel
    }
}
