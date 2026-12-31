//
//  VT100ScreenMutableState+KittyImages.swift
//  iTerm2
//

import Foundation

extension VT100ScreenMutableState {
    // The session is remote when the last host that shell integration or the SSH integration
    // reported is another machine. A session with no reported host, or whose remote end has no
    // shell integration, is not known to be remote and is treated as local; the controller's
    // own limits on what a file transmission may read still apply to it.
    @objc
    func kittyImageControllerSessionIsRemote() -> Bool {
        return lastRemoteHost?.localityState == .remote
    }
}
