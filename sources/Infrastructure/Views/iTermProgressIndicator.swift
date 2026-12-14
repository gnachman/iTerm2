//
//  iTermProgressIndicator.swift
//  iTerm
//
//  Created by George Nachman on 4/26/14.
//

import AppKit

// A progress bar for a file transfer's menu item. NSProgressIndicator does not
// work well in a menu item's view: it either flashes or fails to redraw itself.
// This view draws a gray rounded track, fills the part given by `fraction` in
// blue, and in the light appearance outlines the track.
@objc(iTermProgressIndicator)
class iTermProgressIndicator: NSView {
    // The part of the track to fill, normally from 0 to 1. Values outside that
    // range are stored as given; drawing clips the fill to the track.
    @objc var fraction: Double = 0

    override var isOpaque: Bool {
        false
    }

    @objc private func lightMode() -> Bool {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
    }

    @objc private func darkMode() -> Bool {
        !lightMode()
    }

    @objc private func shouldOutline() -> Bool {
        lightMode()
    }

    // gray() and blue() give the light color when the view's appearance is
    // closer to Aqua than to Dark Aqua, and the dark color for every other
    // appearance, including one that matches neither.
    @objc private func gray() -> NSColor {
        if lightMode() {
            return NSColor(srgbRed: 221 / 255.0, green: 221 / 255.0, blue: 221 / 255.0, alpha: 1)
        }
        return NSColor(srgbRed: 78 / 255.0, green: 80 / 255.0, blue: 82 / 255.0, alpha: 1)
    }

    @objc private func blue() -> NSColor {
        if lightMode() {
            return NSColor(srgbRed: 59 / 255.0, green: 136 / 255.0, blue: 253 / 255.0, alpha: 1)
        }
        return NSColor(srgbRed: 23 / 255.0, green: 105 / 255.0, blue: 230 / 255.0, alpha: 1)
    }

    // The whole track: a rectangle the size of the bounds, starting at the
    // origin whatever the bounds' origin is, with semicircular ends.
    @objc private func fullPath() -> NSBezierPath {
        let radius = bounds.size.height / 2
        let rect = NSRect(origin: .zero, size: bounds.size)
        return NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }

    // The filled part of the track, before it is clipped to the track's
    // rounded ends.
    @objc private func fractionPath() -> NSBezierPath {
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: bounds.size.width * fraction, height: bounds.size.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        // Erase to transparent with the copy operation, which replaces the
        // pixels. A plain fill blends, and blending a clear color changes
        // nothing, so the corners outside the rounded track would keep
        // whatever was there before.
        NSColor.clear.set()
        bounds.fill(using: .copy)

        fullPath().setClip()

        gray().set()
        fullPath().fill()

        blue().set()
        fractionPath().fill()

        if shouldOutline() {
            NSColor(white: 0, alpha: 0.12).set()
            fullPath().stroke()
        }
    }
}
