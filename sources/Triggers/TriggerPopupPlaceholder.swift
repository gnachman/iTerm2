//
//  TriggerPopupPlaceholder.swift
//  iTerm2SharedARC
//

import Foundation

@objc extension Trigger {
    /// Shown, disabled, as the only item of the parameter popup when the trigger offers no
    /// choices, so that the popup says why it is empty. Nil leaves an empty popup.
    @objc var placeholderForEmptyPopup: String? {
        return nil
    }
}
