//
//  iTermTipCardAppearance.swift
//  iTerm2
//
//  Colors and icons for the tip of the day card.
//

import AppKit

@objc(iTermTipCardAppearance)
class iTermTipCardAppearance: NSObject {
    private static let iconSize = NSSize(width: 22, height: 22)

    /// Color of action button labels and icons.
    @objc static var actionColor: NSColor { .linkColor }

    /// Color of the thin lines between buttons and around the card.
    @objc static var dividerColor: NSColor { .separatorColor }

    /// A 22x22pt template image with the symbol centered in it.
    @objc(iconWithSymbolName:)
    static func icon(symbolName: String) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        guard let symbol = NSImage.it_image(forSymbolName: symbolName,
                                            accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else {
            DLog("No symbol named \(symbolName)")
            return nil
        }
        let symbolSize = symbol.size
        let image = NSImage(size: iconSize, flipped: false) { bounds in
            symbol.draw(in: NSRect(x: bounds.midX - symbolSize.width / 2,
                                   y: bounds.midY - symbolSize.height / 2,
                                   width: symbolSize.width,
                                   height: symbolSize.height))
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Layers don't tint template images, so this draws the icon's shape in `color`. The color is
    /// resolved for `appearance`, so call this again when the appearance changes.
    @objc(tintedIcon:color:appearance:scale:)
    static func tintedIcon(_ icon: NSImage,
                           color: NSColor,
                           appearance: NSAppearance,
                           scale: CGFloat) -> CGImage? {
        let size = icon.size
        guard let context = CGContext(data: nil,
                                      width: Int(ceil(size.width * scale)),
                                      height: Int(ceil(size.height * scale)),
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            DLog("Failed to create a context of size \(size) at scale \(scale)")
            return nil
        }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        appearance.performAsCurrentDrawingAppearance {
            let bounds = NSRect(origin: .zero, size: size)
            icon.draw(in: bounds)
            color.set()
            bounds.fill(using: .sourceIn)
        }
        return context.makeImage()
    }
}
