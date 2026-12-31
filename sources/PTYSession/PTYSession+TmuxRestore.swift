//
//  PTYSession+TmuxRestore.swift
//  iTerm2SharedARC
//

import Foundation

extension PTYSession {
    /// The size of the pane in tmux when tmux reported `state`, which its captured screen and
    /// cursor are for, or 0x0 if `state` doesn't say. A zoomed window opens unzoomed, so this can
    /// differ from the pane's cell in the layout.
    @objc(tmuxCaptureSizeFromState:)
    static func tmuxCaptureSize(state: NSDictionary?) -> VT100GridSize {
        guard let width = (state?[kStateDictPaneWidth as Any] as? NSNumber)?.int32Value,
              let height = (state?[kStateDictPaneHeight as Any] as? NSNumber)?.int32Value,
              width > 0, height > 0 else {
            return VT100GridSizeMake(0, 0)
        }
        return VT100GridSizeMake(width, height)
    }
}
