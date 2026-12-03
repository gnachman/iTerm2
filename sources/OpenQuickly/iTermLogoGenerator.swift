//
//  iTermLogoGenerator.swift
//  iTerm2
//

import AppKit

// Generates a small iTerm2 logo with custom text, cursor, background, and tab
// colors. The text color must be set before a logo can be generated. Logos
// are cached for the life of the process, keyed by their colors quantized to
// four bits per component, so generators with nearly equal colors share an
// image.
@objc(iTermLogoGenerator)
class iTermLogoGenerator: NSObject {
    @objc var textColor: NSColor?
    @objc var cursorColor: NSColor?
    @objc var backgroundColor: NSColor?
    @objc var tabColor: NSColor?

    // Generated images by cache key. Used only on the main thread.
    private static var logoCache = [String: NSImage]()

    // Quantizing at 4 bits per component should be enough to produce good
    // logos, while hopefully getting cache hits here and there. A missing
    // color has the key of black, and alpha is not part of the key.
    private func key(for color: NSColor?) -> String {
        let r = it_floatToInteger(16 * (color?.redComponent ?? 0), to: Int32.self)
        let g = it_floatToInteger(16 * (color?.greenComponent ?? 0), to: Int32.self)
        let b = it_floatToInteger(16 * (color?.blueComponent ?? 0), to: Int32.self)
        return "\(r),\(g),\(b)"
    }

    private var cacheKey: String {
        return [textColor, cursorColor, backgroundColor, tabColor]
            .map { key(for: $0) }
            .joined(separator: " ")
    }

    @objc func generatedImage() -> NSImage? {
        let key = cacheKey
        if let cachedImage = Self.logoCache[key] {
            return cachedImage
        }

        let image = NSImage(size: NSSize(width: 48, height: 48))
        let bounds = NSRect(origin: .zero, size: image.size)
        image.lockFocus()

        let frame = NSImage.it_imageNamed("LogoFrame.png", for: type(of: self))
        let shadow = NSImage.it_imageNamed("LogoShadow.png", for: type(of: self))

        backgroundColor?.set()
        let path = NSBezierPath()
        path.appendRoundedRect(NSRect(x: 3, y: 6, width: 42, height: 36), xRadius: 2, yRadius: 2)
        path.fill()

        frame?.draw(in: bounds)
        if let tabColor {
            tabColor.withAlphaComponent(0.5).set()
            let tabHeight: CGFloat = 9
            NSRect(x: 0, y: bounds.maxY - tabHeight, width: bounds.width, height: tabHeight).fill(using: .sourceIn)
        }

        shadow?.draw(in: bounds)
        guard let font = NSFont(name: "Helvetica Neue", size: 12), let textColor else {
            it_fatalError("A logo needs a text color and the Helvetica Neue font")
        }
        "$".draw(at: NSPoint(x: 7, y: 25), withAttributes: [.font: font, .foregroundColor: textColor])

        cursorColor?.set()
        // The cursor replaces the pixels under it, so a translucent cursor
        // color leaves translucent pixels.
        NSRect(x: 15.5, y: 27, width: 5.5, height: 11).fill(using: .copy)

        image.unlockFocus()

        Self.logoCache[key] = image
        return image
    }
}
