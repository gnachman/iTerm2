//
//  iTermSoundPlayer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/6/19.
//

import AppKit

// Plays a sound loaded from the app's bundle. keyClick() returns the shared
// player for the key click; a player made with init() has no sound and
// plays nothing.
@objc(iTermSoundPlayer)
class iTermSoundPlayer: NSObject {
    private static let keyClickInstance = iTermSoundPlayer(path: keyClickPath)

    private static var keyClickPath: String? {
        return Bundle(for: iTermSoundPlayer.self).path(forResource: "keyclick", ofType: "m4a")
    }

    private let sound: NSSound?

    // The shared player for the key click sound.
    @objc(keyClick)
    class func keyClick() -> iTermSoundPlayer {
        return keyClickInstance
    }

    @objc(initWithPath:)
    private init(path: String?) {
        sound = path.flatMap { NSSound(contentsOfFile: $0, byReference: false) }
        super.init()
    }

    // A player with no sound, whose play does nothing.
    @objc override convenience init() {
        self.init(path: nil)
    }

    @objc func play() {
        sound?.play()
    }
}
