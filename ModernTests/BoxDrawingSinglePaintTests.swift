//
//  BoxDrawingSinglePaintTests.swift
//  ModernTests
//
//  The legacy renderer brightens HDR box-drawing characters by drawing them again with
//  plusLighter. A character that paints some pixel twice would add its color twice there, so
//  such a character is drawn into a transparency layer first, which costs an offscreen buffer
//  per character. iTermBoxDrawingBezierCurveFactory's drawingPaintsEachPixelOnceForCode: names
//  the characters that can skip the layer. These tests draw every one of them with plusLighter
//  both directly and through a transparency layer and require identical pixels, so a character
//  that paints a pixel twice cannot be on the list.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class BoxDrawingSinglePaintTests: XCTestCase {
    // Cell sizes in points, as the legacy renderer passes them.
    private static let cellSizes = [NSSize(width: 7, height: 15),
                                    NSSize(width: 8, height: 17),
                                    NSSize(width: 9, height: 20)]
    private static let scales: [CGFloat] = [1, 2]

    // Every character the factory draws. The set with powerline glyphs contains the one without.
    private static func supportedCharacters() -> [UTF32Char] {
        let set = iTermBoxDrawingBezierCurveFactory.boxDrawingCharactersWithBezierPaths(includingPowerline: true)!
        return (iTermBoxDrawingCharacterLowerBound...0x1FFFF).filter {
            guard let scalar = Unicode.Scalar($0) else {
                return false
            }
            return set.contains(scalar)
        }
    }

    // Draws `code` at the origin of a floating-point bitmap that starts out opaque gray, with
    // plusLighter in a gray of 0.25, and returns the bitmap's components. The background is not
    // black so that drawing which replaces pixels instead of adding to them, as sourceOver or
    // copy does, gives a different result too. With `throughLayer` the character is drawn
    // normally into a transparency layer and the layer is added with plusLighter, which adds the
    // gray once per pixel however often the drawing paints a pixel. A floating-point bitmap keeps
    // the two results exactly equal when no pixel is painted twice, where an 8-bit bitmap rounds
    // partly covered pixels differently.
    private func render(code: UTF32Char,
                        cellSize: NSSize,
                        scale: CGFloat,
                        useNativePowerlineGlyphs: Bool,
                        throughLayer: Bool) -> [Float] {
        // Twice the cell width leaves room for double-width powerline glyphs.
        let width = Int(ceil(cellSize.width * 2 * scale))
        let height = Int(ceil(cellSize.height * scale))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let context = CGContext(data: nil,
                                width: width,
                                height: height,
                                bitsPerComponent: 32,
                                bytesPerRow: width * 16,
                                space: colorSpace,
                                bitmapInfo: bitmapInfo)!
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [0.5, 0.5, 0.5, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.setBlendMode(.plusLighter)
        let gray = CGColor(colorSpace: colorSpace, components: [0.25, 0.25, 0.25, 1])!

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        if throughLayer {
            let bounds = CGRect(x: 0, y: 0, width: cellSize.width * 2, height: cellSize.height).insetBy(dx: -2, dy: -2)
            context.beginTransparencyLayer(in: bounds, auxiliaryInfo: nil)
            context.saveGState()
            context.setBlendMode(.normal)
        }
        iTermBoxDrawingBezierCurveFactory.drawCode(inCurrentContext: code,
                                                   cellSize: cellSize,
                                                   scale: scale,
                                                   isPoints: true,
                                                   offset: .zero,
                                                   color: gray,
                                                   useNativePowerlineGlyphs: useNativePowerlineGlyphs)
        if throughLayer {
            context.restoreGState()
            context.endTransparencyLayer()
        }
        NSGraphicsContext.restoreGraphicsState()

        let count = width * height * 4
        let pixels = context.data!.bindMemory(to: Float.self, capacity: count)
        return Array(UnsafeBufferPointer(start: pixels, count: count))
    }

    func testCharactersThatSkipTheLayerPaintEachPixelOnce() {
        let codes = Self.supportedCharacters().filter {
            iTermBoxDrawingBezierCurveFactory.drawingPaintsEachPixelOnce(forCode: $0)
        }
        XCTAssertFalse(codes.isEmpty)
        var failures = [String]()
        for code in codes {
            for useNativePowerlineGlyphs in [false, true] {
                for cellSize in Self.cellSizes {
                    for scale in Self.scales {
                        let direct = render(code: code,
                                            cellSize: cellSize,
                                            scale: scale,
                                            useNativePowerlineGlyphs: useNativePowerlineGlyphs,
                                            throughLayer: false)
                        let layered = render(code: code,
                                             cellSize: cellSize,
                                             scale: scale,
                                             useNativePowerlineGlyphs: useNativePowerlineGlyphs,
                                             throughLayer: true)
                        if direct != layered {
                            let largest = zip(direct, layered).map { abs($0 - $1) }.max() ?? 0
                            failures.append(String(format: "U+%04X native=%d cell=%gx%g scale=%g differs by up to %g",
                                                   code,
                                                   useNativePowerlineGlyphs ? 1 : 0,
                                                   cellSize.width,
                                                   cellSize.height,
                                                   scale,
                                                   largest))
                        }
                    }
                }
            }
        }
        XCTAssertEqual(failures, [], "These characters paint some pixel more than once")
    }

    // The characters that make up most box drawing, including lines that cross, skip the layer.
    func testCommonCharactersSkipTheLayer() {
        let codes: [UTF32Char] = [
            0x2588,  // █ full block
            0x2580,  // ▀ upper half block
            0x259A,  // ▚ quadrant upper left and lower right
            0x2500,  // ─ light horizontal
            0x2502,  // │ light vertical
            0x2501,  // ━ heavy horizontal
            0x2503,  // ┃ heavy vertical
            0x250C,  // ┌ light down and right
            0x253C,  // ┼ light vertical and horizontal
            0x256C,  // ╬ double vertical and horizontal
            0x256D,  // ╭ light arc down and right
        ]
        for code in codes {
            XCTAssertTrue(iTermBoxDrawingBezierCurveFactory.drawingPaintsEachPixelOnce(forCode: code),
                          String(format: "U+%04X", code))
        }
    }

    // The solid powerline arrow is drawn from a PDF and then gets a filled rect over its left
    // edge, so it paints those pixels twice and must keep the layer.
    func testPowerlineArrowKeepsTheLayer() {
        XCTAssertFalse(iTermBoxDrawingBezierCurveFactory.drawingPaintsEachPixelOnce(forCode: 0xE0B0))
    }
}
