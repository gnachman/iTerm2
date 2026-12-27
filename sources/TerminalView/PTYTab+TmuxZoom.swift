//
//  PTYTab+TmuxZoom.swift
//  iTerm2SharedARC
//

import Foundation

extension PTYTab {
    /// Whether moving to `session` in a maximized tmux tab unzooms `zoomed`, the maximized pane, in
    /// tmux and zooms `session` instead. A float shows over the zoomed pane, so it is activated
    /// where it is: zooming it would cover the window with it.
    @objc(shouldMoveTmuxZoomFromSession:toSession:)
    func shouldMoveTmuxZoom(from zoomed: PTYSession?, to session: PTYSession?) -> Bool {
        guard let session, let zoomed, isMaximized, activeSession?.isTmuxClient == true else {
            return false
        }
        return session !== zoomed && !sessionIsFloating(session)
    }
}
