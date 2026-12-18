//
//  iTermStatusBarAutoRainbowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/2/20.
//

import AppKit

@objc(iTermStatusBarAutoRainbowControllerDelegate)
protocol iTermStatusBarAutoRainbowControllerDelegate: NSObjectProtocol {
    @objc(autoRainbowControllerDidInvalidateColors:)
    func autoRainbowControllerDidInvalidateColors(_ controller: iTermStatusBarAutoRainbowController)
}

// Picks one color per status bar component when the status bar's
// auto-rainbow setting is on. The hues step from red toward magenta at a
// saturation and brightness chosen by the style; the automatic style picks
// pale colors on a dark background and deep ones on a light background.
// Changing the style or the background tells the delegate that the colors
// are out of date.
@objc(iTermStatusBarAutoRainbowController)
class iTermStatusBarAutoRainbowController: NSObject {
    private struct Parameters {
        let saturation: CGFloat
        let brightness: CGFloat
    }

    private static let light = Parameters(saturation: 0.3, brightness: 0.9)
    private static let dark = Parameters(saturation: 0.5, brightness: 0.5)

    @objc weak var delegate: iTermStatusBarAutoRainbowControllerDelegate?

    @objc var style: iTermStatusBarAutoRainbowStyle {
        didSet {
            delegate?.autoRainbowControllerDidInvalidateColors(self)
        }
    }

    @objc var darkBackground = false {
        didSet {
            delegate?.autoRainbowControllerDidInvalidateColors(self)
        }
    }

    @objc(initWithStyle:)
    init(style: iTermStatusBarAutoRainbowStyle) {
        self.style = style
        super.init()
    }

    @available(*, unavailable)
    override init() {
        it_fatalError("Use init(style:)")
    }

    private var automaticParameters: Parameters {
        darkBackground ? Self.light : Self.dark
    }

    // Calls the block with the colors for count components, numbered from 0.
    // A disabled style gives no colors.
    @objc(enumerateColorsWithCount:block:)
    func enumerateColors(count: Int, block: (Int, NSColor) -> Void) {
        let parameters: Parameters
        switch style {
        case .disabled:
            return
        case .dark:
            parameters = Self.dark
        case .light:
            parameters = Self.light
        case .automatic:
            parameters = automaticParameters
        @unknown default:
            // A style read from a profile may hold any number. A value that
            // names no style gives no colors.
            return
        }
        var hue: CGFloat = 0
        let hueStep = 0.91 / (CGFloat(count) - 1)
        for i in 0..<max(0, count) {
            block(i, NSColor(hue: hue,
                             saturation: parameters.saturation,
                             brightness: parameters.brightness,
                             alpha: 1))
            hue += hueStep
        }
    }
}
