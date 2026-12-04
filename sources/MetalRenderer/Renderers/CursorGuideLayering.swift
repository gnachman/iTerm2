//
//  CursorGuideLayering.swift
//  iTerm2SharedARC
//
//  Where the GPU renderer draws the cursor guide (Highlight Cursor Line) relative to the text and
//  the cursor.
//

import Foundation
import Metal

// Where the GPU renderer draws the cursor guide in a frame.
@objc(iTermCursorGuidePlacement)
enum CursorGuidePlacement: Int {
    // The whole guide is drawn before the text and the cursors drawn before the text.
    case belowText
    // The whole guide is drawn after the text and the images over the text.
    case aboveText
    // The guide is drawn after the text and the images over the text everywhere except in the
    // filled block cursor's frame. In that frame it is drawn before the block cursor, so the
    // cursor covers it as the legacy renderer's block cursor, drawn after the guide, does.
    case aboveTextAroundBlockCursor
}

@objc(iTermCursorGuideLayering)
class CursorGuideLayering: NSObject {
    // Where the guide goes in a frame. `guideBelowText` is the per-frame state's
    // shouldDrawCursorGuideBelowText, and the rest describe the cursor as the driver's cursor
    // info does.
    @objc(placementWithGuideBelowText:cursorType:frameOnly:visible:password:copyMode:)
    static func placement(guideBelowText: Bool,
                          cursorType: ITermCursorType,
                          frameOnly: Bool,
                          visible: Bool,
                          password: Bool,
                          copyMode: Bool) -> CursorGuidePlacement {
        if guideBelowText {
            return .belowText
        }
        // A filled block cursor is drawn before the text, so a guide drawn after the text would
        // tint it. Underline and bar cursors are drawn before the text, under the guide, and the
        // hollow box and the password key are drawn after the guide.
        let drawsFilledBlockCursor = (visible &&
                                      !password &&
                                      !copyMode &&
                                      cursorType == .CURSOR_BOX &&
                                      !frameOnly)
        return drawsFilledBlockCursor ? .aboveTextAroundBlockCursor : .aboveText
    }

    // The scissor rectangle, whose origin is the viewport's top left, that covers every pixel
    // `rect` touches. `rect` is in the viewport's pixels with the y axis pointing up, and
    // `viewportSize` is the viewport's size in pixels.
    @objc(scissorRectInsideRect:viewportSize:)
    static func scissorRect(inside rect: CGRect, viewportSize: CGSize) -> MTLScissorRect {
        return KittyImageRenderer.scissorRect(for: rect, viewportSize: Self.vector(viewportSize))
    }

    // Writes to `result`, which has room for iTermCursorGuideMaximumScissorRects, the scissor
    // rectangles that together cover every pixel of the viewport that
    // scissorRect(inside: rect, viewportSize:) does not, with no pixel in two of them, and
    // returns how many it wrote. Empty rectangles are left out. Nothing is allocated, because
    // the driver calls this for every frame with a block cursor and the guide above the text.
    @objc(getScissorRectsOutsideRect:viewportSize:result:)
    static func scissorRects(outside rect: CGRect,
                             viewportSize: CGSize,
                             result: UnsafeMutablePointer<MTLScissorRect>) -> Int {
        let inside = scissorRect(inside: rect, viewportSize: viewportSize)
        let size = Self.vector(viewportSize)
        let width = Int(size.x)
        let height = Int(size.y)
        let right = inside.x + inside.width
        let bottom = inside.y + inside.height
        var count = 0
        // Left of the rectangle, from the top of the viewport to the bottom.
        append(MTLScissorRect(x: 0, y: 0, width: inside.x, height: height), to: result, count: &count)
        // Right of the rectangle, from the top of the viewport to the bottom.
        append(MTLScissorRect(x: right, y: 0, width: width - right, height: height), to: result, count: &count)
        // Above the rectangle, as wide as the rectangle.
        append(MTLScissorRect(x: inside.x, y: 0, width: inside.width, height: inside.y), to: result, count: &count)
        // Below the rectangle, as wide as the rectangle.
        append(MTLScissorRect(x: inside.x, y: bottom, width: inside.width, height: height - bottom), to: result, count: &count)
        return count
    }

    // Writes `scissor` at `result[count]` and counts it, unless it is empty.
    private static func append(_ scissor: MTLScissorRect,
                               to result: UnsafeMutablePointer<MTLScissorRect>,
                               count: inout Int) {
        if scissor.width > 0 && scissor.height > 0 {
            result[count] = scissor
            count += 1
        }
    }

    private static func vector(_ size: CGSize) -> vector_uint2 {
        return vector_uint2(UInt32(max(0, size.width)), UInt32(max(0, size.height)))
    }
}
