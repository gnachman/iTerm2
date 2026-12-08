//
//  iTermWarning+Press.swift
//  iTerm2SharedARC
//
//  Ending a shown warning from code, for one that shows progress and goes away when the work is
//  done. It's ended as if a button were pressed, so it unregisters from iTerm2 Buddy and runs its
//  completion as it would for a click.
//

import AppKit

extension iTermWarning {
    /// Presses the button of the action at `index` on the warning's sheet. Returns false if the
    /// warning isn't shown as a sheet, or the button can't be pressed (as a remote answer can't).
    @discardableResult
    func press(actionAt index: Int) -> Bool {
        guard let alert = presentedAlert else {
            DLog("Can't press action \(index) of \(self): not shown")
            return false
        }
        return modalAlertPressBlock(for: alert)(index, false, [:])
    }
}
