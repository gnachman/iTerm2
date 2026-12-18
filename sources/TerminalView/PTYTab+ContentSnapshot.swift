//
//  PTYTab+ContentSnapshot.swift
//  iTerm2
//
//  Composites pictures of a tab's split panes into one image of the tab.
//

import AppKit

/// One pane of a tab, for a picture of the whole tab: where the pane and its
/// content are in the tab's root view, the color behind the content, and the
/// picture of the content once it has been made.
@objc(iTermTabContentSnapshotPiece)
final class TabContentSnapshotPiece: NSObject {
    @objc let sessionRect: NSRect
    @objc let contentRect: NSRect
    @objc let background: NSColor
    @objc var image: NSImage?

    @objc init(sessionRect: NSRect, contentRect: NSRect, background: NSColor) {
        self.sessionRect = sessionRect
        self.contentRect = contentRect
        self.background = background
        super.init()
    }
}

extension PTYTab {
    /// Returns an image of `size` that draws each piece's background over its
    /// pane and its picture over its content, filling the content's width,
    /// keeping the picture's aspect ratio, and pinned to the top of the pane.
    /// The image's drawing handler runs each time the image is drawn, so
    /// every piece's picture must already have been made.
    @objc(imageWithContentSnapshotPieces:size:flipped:)
    static func image(contentSnapshotPieces pieces: [TabContentSnapshotPiece],
                      size: NSSize,
                      flipped: Bool) -> NSImage {
        return NSImage(size: size, flipped: flipped) { _ in
            // Fill the whole image with gray, which shows in the gaps between panes.
            NSColor(white: 0.35, alpha: 1).set()
            NSRect(origin: .zero, size: size).fill()
            for piece in pieces {
                piece.background.set()
                piece.sessionRect.fill()
                guard let image = piece.image, image.size.width > 0, image.size.height > 0 else {
                    continue
                }
                let contentRect = piece.contentRect
                let height = contentRect.width * image.size.height / image.size.width
                let y = flipped ? contentRect.minY : contentRect.maxY - height
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath.clip(contentRect)
                image.draw(in: NSRect(x: contentRect.minX, y: y, width: contentRect.width, height: height),
                           from: .zero,
                           operation: .sourceOver,
                           fraction: 1,
                           respectFlipped: true,
                           hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
    }
}
