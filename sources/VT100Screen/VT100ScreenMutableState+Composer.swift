//
//  VT100ScreenMutableState+Composer.swift
//  iTerm2SharedARC
//

import Foundation

extension VT100ScreenMutableState {
    /// Whether the shell may still be drawing `mark`'s command because the
    /// command hasn't ended. Usually a mark gets its command when it ends, but
    /// the auto-composer sets it before sending it.
    @objc(markIsAwaitingCommandEnd:)
    func markIsAwaitingCommandEnd(_ mark: VT100ScreenMarkReading) -> Bool {
        return mark.firstLineOfCommand == nil || mark === composerMarkAwaitingCommandEnd
    }
}
