//
//  iTermCursorBlinkFadePreset.swift
//  iTerm2
//
//  Named presets for the smooth cursor blink configuration. Each preset sets
//  all six knobs (the two fade durations, the two easing curves, and the two
//  dwell times). The order matches the tags of the presets popup.
//

import Foundation

@objc(iTermCursorBlinkFadePreset)
class iTermCursorBlinkFadePreset: NSObject {
    @objc let name: String
    @objc let fadeInDuration: TimeInterval
    @objc let fadeOutDuration: TimeInterval
    @objc let fadeInCurve: iTermCursorBlinkFadeCurve
    @objc let fadeOutCurve: iTermCursorBlinkFadeCurve
    @objc let visibleDwell: TimeInterval
    @objc let hiddenDwell: TimeInterval

    private init(name: String,
                 fadeInDuration: TimeInterval,
                 fadeOutDuration: TimeInterval,
                 fadeInCurve: iTermCursorBlinkFadeCurve,
                 fadeOutCurve: iTermCursorBlinkFadeCurve,
                 visibleDwell: TimeInterval,
                 hiddenDwell: TimeInterval) {
        self.name = name
        self.fadeInDuration = fadeInDuration
        self.fadeOutDuration = fadeOutDuration
        self.fadeInCurve = fadeInCurve
        self.fadeOutCurve = fadeOutCurve
        self.visibleDwell = visibleDwell
        self.hiddenDwell = hiddenDwell
        super.init()
    }

    // The presets, in the order of the tags of the presets popup's items:
    // Breathing is 0, Linear 1, Fast 2, Slow 3 and Subtle 4. Swift makes them
    // once, on first use, and every caller shares them.
    private static let all: [iTermCursorBlinkFadePreset] = [
        // Slow, meditative, symmetric breath.
        iTermCursorBlinkFadePreset(name: "Breathing",
                                   fadeInDuration: 0.9,
                                   fadeOutDuration: 0.9,
                                   fadeInCurve: .easeInOut,
                                   fadeOutCurve: .easeInOut,
                                   visibleDwell: 0.5,
                                   hiddenDwell: 0.5),
        // Neutral, constant-rate fade.
        iTermCursorBlinkFadePreset(name: "Linear",
                                   fadeInDuration: 0.4,
                                   fadeOutDuration: 0.4,
                                   fadeInCurve: .linear,
                                   fadeOutCurve: .linear,
                                   visibleDwell: 0.7,
                                   hiddenDwell: 0.5),
        // Quick but still smooth.
        iTermCursorBlinkFadePreset(name: "Fast",
                                   fadeInDuration: 0.2,
                                   fadeOutDuration: 0.2,
                                   fadeInCurve: .easeInOut,
                                   fadeOutCurve: .easeInOut,
                                   visibleDwell: 0.7,
                                   hiddenDwell: 0.2),
        // Slow, with a longer fade-out than fade-in.
        iTermCursorBlinkFadePreset(name: "Slow",
                                   fadeInDuration: 0.5,
                                   fadeOutDuration: 0.75,
                                   fadeInCurve: .easeInOut,
                                   fadeOutCurve: .easeInOut,
                                   visibleDwell: 1.0,
                                   hiddenDwell: 0.2),
        // Mostly solid with a brief, soft dip.
        iTermCursorBlinkFadePreset(name: "Subtle",
                                   fadeInDuration: 0.15,
                                   fadeOutDuration: 0.15,
                                   fadeInCurve: .easeInOut,
                                   fadeOutCurve: .easeInOut,
                                   visibleDwell: 0.9,
                                   hiddenDwell: 0.2),
    ]

    // Returns the shared presets, in tag order.
    @objc class func presets() -> [iTermCursorBlinkFadePreset] {
        all
    }

    // The preset for a popup item's tag, or nil if out of range. The presets
    // come from the receiving class's presets(), so a subclass that overrides
    // presets() is looked up in its own list.
    @objc(presetWithTag:)
    class func preset(withTag tag: Int) -> iTermCursorBlinkFadePreset? {
        let presets = self.presets()
        guard presets.indices.contains(tag) else {
            return nil
        }
        return presets[tag]
    }

    // True if all six values match this preset (durations and dwells within a
    // small tolerance, curves exactly). Used to decide which preset, if any,
    // the current configuration corresponds to.
    @objc(matchesFadeInDuration:fadeOutDuration:fadeInCurve:fadeOutCurve:visibleDwell:hiddenDwell:)
    func matchesFade(inDuration fadeInDuration: TimeInterval,
                     fadeOutDuration: TimeInterval,
                     fadeIn fadeInCurve: iTermCursorBlinkFadeCurve,
                     fadeOutCurve: iTermCursorBlinkFadeCurve,
                     visibleDwell: TimeInterval,
                     hiddenDwell: TimeInterval) -> Bool {
        let tolerance: TimeInterval = 0.001
        return abs(self.fadeInDuration - fadeInDuration) < tolerance &&
            abs(self.fadeOutDuration - fadeOutDuration) < tolerance &&
            self.fadeInCurve == fadeInCurve &&
            self.fadeOutCurve == fadeOutCurve &&
            abs(self.visibleDwell - visibleDwell) < tolerance &&
            abs(self.hiddenDwell - hiddenDwell) < tolerance
    }
}
