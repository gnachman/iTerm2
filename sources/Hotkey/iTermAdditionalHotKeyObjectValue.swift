//
//  iTermAdditionalHotKeyObjectValue.swift
//  iTerm2
//
//  Created by George Nachman on 7/7/16.
//
//

import Foundation

/// One row of the table of additional hotkeys in a hotkey window's settings: the row's shortcut,
/// and the hotkeys of other profiles that it must not repeat.
@objc(iTermAdditionalHotKeyObjectValue)
class iTermAdditionalHotKeyObjectValue: NSObject {
    /// The same object as in the window controller's list of shortcuts. The table's cell view
    /// changes it in place when the user presses a key, and the window controller saves the result.
    @objc var shortcut: iTermShortcut?

    /// The hotkeys that other profiles use, each an iTermHotKeyDescriptor dictionary.
    @objc var descriptorsInUseByOtherProfiles: NSArray?

    /// Whether another profile already uses this shortcut. A shortcut that has not been recorded
    /// yet has no descriptor and is never a duplicate.
    @objc var isDuplicate: Bool {
        guard let descriptor = shortcut?.descriptor else {
            return false
        }
        return descriptorsInUseByOtherProfiles?.contains(descriptor) ?? false
    }

    @objc(objectValueWithShortcut:inUseDescriptors:)
    class func objectValue(shortcut: iTermShortcut?, inUseDescriptors descriptors: NSArray?) -> iTermAdditionalHotKeyObjectValue {
        let objectValue = iTermAdditionalHotKeyObjectValue()
        objectValue.shortcut = shortcut
        objectValue.descriptorsInUseByOtherProfiles = descriptors
        return objectValue
    }
}
