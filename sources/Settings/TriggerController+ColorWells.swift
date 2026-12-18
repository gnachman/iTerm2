//
//  TriggerController+ColorWells.swift
//  iTerm2SharedARC
//

import AppKit
import ColorPicker

extension TriggerController {
    /// Picking a status in a combo-box-and-two-color-wells parameter can change
    /// the parameter's colors too (e.g., a standard status fills in its
    /// standard colors). Shows the parameter's current colors in the color
    /// wells beside the combo box.
    @objc(updateColorWellsBesideComboBox:trigger:param:)
    static func updateColorWells(besideComboBox comboBox: NSView,
                                 trigger: Trigger,
                                 param: Any?) {
        guard trigger.paramIsComboBoxAndTwoColorWells() else {
            return
        }
        for case let well as CPKColorWell in comboBox.superview?.subviews ?? [] {
            switch well.identifier?.rawValue {
            case kTextColorWellIdentifier:
                well.color = trigger.textColor(inParam: param)
            case kBackgroundColorWellIdentifier:
                well.color = trigger.backgroundColor(inParam: param)
            default:
                break
            }
        }
    }
}
