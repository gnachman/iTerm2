//
//  iTermPrintAccessoryViewController.swift
//  iTerm2
//
//  Created by George Nachman on 11/19/15.
//

import AppKit

// The view controller of the print panel's “Black and white” checkbox. It is
// loaded from iTermPrintAccessoryViewController.xib, which names this class
// as its File's Owner by its runtime name and binds the checkbox's value to
// blackAndWhite. The choice is kept in a user default, so the next print
// starts with the same setting.
@objc(iTermPrintAccessoryViewController)
class iTermPrintAccessoryViewController: NSViewController, NSPrintPanelAccessorizing {
    private static let blackAndWhiteKey = "Print In Black And White"

    private var storedBlackAndWhite = false

    // Whether the document prints without color. The checkbox in the xib is
    // bound to this property, and the print panel observes it (through
    // keyPathsForValuesAffectingPreview) to refresh its preview. The property
    // is dynamic so that every assignment, including the one in awakeFromNib,
    // goes through the Objective-C setter, which key-value observing replaces
    // to send its change notifications.
    //
    // Setting it writes the user default first, then stores the value, then
    // calls userDidChangeSetting, so the block sees the new value in both
    // places. The block is called on every assignment, also when the value is
    // unchanged.
    @objc dynamic var blackAndWhite: Bool {
        get {
            return storedBlackAndWhite
        }
        set {
            iTermUserDefaults.userDefaults().set(newValue, forKey: Self.blackAndWhiteKey)
            storedBlackAndWhite = newValue
            userDidChangeSetting?()
        }
    }

    // Called each time blackAndWhite is assigned. The printing code sets it to
    // update the text it prints, and sets it back to nil when the print
    // operation has finished.
    @objc var userDidChangeSetting: (() -> Void)?

    // Registers YES as the setting's default and assigns the stored setting
    // through the setter. The checkbox's binding has already read the initial
    // false by the time this runs, so the change notification from this
    // assignment is what turns the checkbox on, and the call of
    // userDidChangeSetting is what updates the first preview.
    override func awakeFromNib() {
        let userDefaults = iTermUserDefaults.userDefaults()
        userDefaults.register(defaults: [Self.blackAndWhiteKey: true])
        blackAndWhite = userDefaults.bool(forKey: Self.blackAndWhiteKey)
        super.awakeFromNib()
    }

    // MARK: - NSPrintPanelAccessorizing

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        return [[.itemName: "blackAndWhite",
                 .itemDescription: "Should the document print only in black and white?"]]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        return [#keyPath(iTermPrintAccessoryViewController.blackAndWhite)]
    }
}
