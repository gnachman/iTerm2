//
//  PointerPreferencesViewController.swift
//  iTerm
//
//  Created by George Nachman on 4/7/14.
//

import AppKit

/// The Pointer pane of the classic Settings window. Its General tab holds the
/// controls that Settings > Pointer > General (PointerGeneralPage) defines.
///
/// PreferencePanel.xib creates the pane and connects its outlets by key-value
/// coding under the names below, so the class declares no initializer and
/// every outlet is optional with a default of nil. The legacy page host finds
/// each control outlet by reading the instance variable of the same name, so
/// the outlets keep their leading underscores and stay strong.
@objc(PointerPreferencesViewController)
class PointerPreferencesViewController: iTermPreferencesBaseViewController {
    /// The pane's tab view, with the General and Bindings tabs. The method
    /// `tabView()` returns it.
    @IBOutlet var _tabView: NSTabView?

    /// “⌘-Click opens filename/URL (semantic history)”.
    @IBOutlet var _cmdSelection: NSButton?

    /// “^-Click reported to apps, does not open menu”.
    @IBOutlet var _controlLeftClickActsLikeRightClick: NSButton?

    /// “Right click reported to apps, does not open menu”.
    @IBOutlet var _rightClickActsLikeRightClick: NSButton?

    /// “⌥-Click moves cursor”.
    @IBOutlet var _optionClickMovesCursor: NSButton?

    /// “Three-finger tap emulates middle click”.
    @IBOutlet var _threeFingerEmulatesMiddle: NSButton?

    /// “Focus follows mouse”.
    @IBOutlet var _focusFollowsMouse: NSButton?

    /// “…even to views like Search or Composer”, which is enabled only while
    /// focus follows the mouse.
    @IBOutlet var _focusFollowsMouseIncludingSubviews: NSButton?

    /// “Focus window after right or middle click”.
    @IBOutlet var _focusOnRightOrMiddleClick: NSButton?

    /// “Mouse reporting supports horizontal scrolling”.
    @IBOutlet var _reportHorizontalScrollEvents: NSButton?

    /// “Preview links on hover”: Off, Hover, or ⌘ + Hover.
    @IBOutlet var _quickLookHoverMode: NSPopUpButton?

    /// Settings > Pointer > General, defined by PointerGeneralPage. The host
    /// finds the control outlets above by name from the page's nodes.
    private var generalPage: SettingsLegacyPageHost?

    /// Binds the General tab's controls to their settings. The superclass's
    /// version is NSObject's, which does nothing, so it is not called.
    override func awakeFromNib() {
        let page = SettingsLegacyPageHost(pageIdentifier: "pointer.general", container: self)
        generalPage = page
        page.bind()
    }

    /// Opens the Quick Look settings sheet.
    @IBAction func configureQuickLook(_ sender: Any?) {
        generalPage?.performAction(nodeIdentifier: "configureQuickLook")
    }

    override func tabView() -> NSTabView? {
        return _tabView
    }

    override func minimumWidth() -> CGFloat {
        return 186
    }
}
