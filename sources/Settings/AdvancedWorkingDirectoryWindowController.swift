//
//  AdvancedWorkingDirectoryWindowController.swift
//  iTerm
//
//  Created by George Nachman on 4/14/14.
//

import AppKit

// The sheet in a profile's General settings that chooses separate initial
// directories for new windows, new tabs and new split panes, used when the
// profile's initial directory setting is “Advanced”. It is the File's Owner
// of AdvancedWorkingDirectoryWindow.xib. For each kind of session the sheet
// has a radio matrix (a custom directory, the home directory, or the
// previous session's directory) and a text field for the custom directory.
//
// Assigning a profile fills the controls from its six “AWDS” keys. The OK
// button writes the controls back into the controller's copy of the profile
// and ends the sheet; the caller then copies the keys listed in allKeys from
// that copy into the real profile. The controller never writes a profile or
// any setting itself.
@objc(AdvancedWorkingDirectoryWindowController)
class AdvancedWorkingDirectoryWindowController: NSWindowController, NSWindowDelegate {
    // The tags of the radio cells in each matrix of the xib.
    private static let customDirectoryTag = 0
    private static let homeDirectoryTag = 1
    private static let recycleDirectoryTag = 2

    // The xib connects the controls by these key-value coding names.
    @IBOutlet @objc(_windowDirectoryType) var windowDirectoryType: NSMatrix?
    @IBOutlet @objc(_windowDirectory) var windowDirectory: NSTextField?
    @IBOutlet @objc(_tabDirectoryType) var tabDirectoryType: NSMatrix?
    @IBOutlet @objc(_tabDirectory) var tabDirectory: NSTextField?
    @IBOutlet @objc(_paneDirectoryType) var paneDirectoryType: NSMatrix?
    @IBOutlet @objc(_paneDirectory) var paneDirectory: NSTextField?

    // The profile being edited. Assigning it fills the controls, which must
    // already be loaded from the nib to be filled. Assigning nil selects the
    // home directory in every matrix and empties every field.
    @objc var profile: [AnyHashable: Any]? {
        didSet {
            updateControls()
        }
    }

    // The profile keys the sheet edits. All take string values.
    @objc var allKeys: [String] {
        return [KEY_AWDS_WIN_OPTION,
                KEY_AWDS_WIN_DIRECTORY,
                KEY_AWDS_TAB_OPTION,
                KEY_AWDS_TAB_DIRECTORY,
                KEY_AWDS_PANE_OPTION,
                KEY_AWDS_PANE_DIRECTORY]
    }

    // PreferencePanel.xib also makes an instance of this class with -init.
    @objc convenience init() {
        self.init(windowNibName: "AdvancedWorkingDirectoryWindow")
    }

    // MARK: - Actions

    // Stores the controls' values in the profile and ends the sheet. When no
    // profile has been assigned there is nothing to store the values in, so
    // the profile stays nil; because this method still assigns it, the
    // controls are reset to the home directory with empty fields.
    @IBAction func ok(_ sender: Any?) {
        profile = profile.map { original in
            var updated = original
            updated[KEY_AWDS_WIN_OPTION] = value(forTag: windowDirectoryType?.selectedTag() ?? 0)
            updated[KEY_AWDS_TAB_OPTION] = value(forTag: tabDirectoryType?.selectedTag() ?? 0)
            updated[KEY_AWDS_PANE_OPTION] = value(forTag: paneDirectoryType?.selectedTag() ?? 0)

            updated[KEY_AWDS_WIN_DIRECTORY] = windowDirectory?.stringValue
            updated[KEY_AWDS_TAB_DIRECTORY] = tabDirectory?.stringValue
            updated[KEY_AWDS_PANE_DIRECTORY] = paneDirectory?.stringValue
            return updated
        }
        guard let window else {
            return
        }
        window.sheetParent?.endSheet(window)
    }

    // MARK: - Private

    // Fills each matrix and field from the profile. A missing option, or one
    // that is not a known string, selects the home directory, and a missing
    // directory empties its field.
    private func updateControls() {
        select(in: windowDirectoryType, value: profile?[KEY_AWDS_WIN_OPTION])
        setStringValue(profile?[KEY_AWDS_WIN_DIRECTORY], in: windowDirectory)

        select(in: tabDirectoryType, value: profile?[KEY_AWDS_TAB_OPTION])
        setStringValue(profile?[KEY_AWDS_TAB_DIRECTORY], in: tabDirectory)

        select(in: paneDirectoryType, value: profile?[KEY_AWDS_PANE_OPTION])
        setStringValue(profile?[KEY_AWDS_PANE_DIRECTORY], in: paneDirectory)
    }

    private func select(in matrix: NSMatrix?, value: Any?) {
        switch value as? String {
        case kProfilePreferenceInitialDirectoryCustomValue:
            matrix?.selectCell(withTag: Self.customDirectoryTag)
        case kProfilePreferenceInitialDirectoryRecycleValue:
            matrix?.selectCell(withTag: Self.recycleDirectoryTag)
        default:
            matrix?.selectCell(withTag: Self.homeDirectoryTag)
        }
    }

    private func setStringValue(_ value: Any?, in field: NSTextField?) {
        field?.stringValue = value as? String ?? ""
    }

    // The option value stored for a matrix's selected tag. A tag of -1, which
    // a matrix with no selection reports, means the home directory.
    private func value(forTag tag: Int) -> String {
        switch tag {
        case Self.customDirectoryTag:
            return kProfilePreferenceInitialDirectoryCustomValue
        case Self.recycleDirectoryTag:
            return kProfilePreferenceInitialDirectoryRecycleValue
        default:
            return kProfilePreferenceInitialDirectoryHomeValue
        }
    }
}
