//
//  NaturalWidthLegacyRenderTests.swift
//  ModernTests
//
//  End to end through the legacy renderer: with natural-width layout on, a complex-script word is
//  drawn as the font lays it out, starting at its own cell, so it ends sooner than when each
//  cluster starts at its own cell.
//

import XCTest
@testable import iTerm2SharedARC

final class NaturalWidthLegacyRenderTests: XCTestCase {
    private let settingKey = "NaturalWidthComplexScripts"

    private func render(_ text: String, naturalWidth: Bool) throws -> NSBitmapImageRep {
        guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
              let guid = profile[KEY_GUID] as? String else {
            throw XCTSkip("No default profile")
        }
        let defaults = iTermUserDefaults.userDefaults()
        let previous = defaults.object(forKey: settingKey)
        defaults.set(naturalWidth, forKey: settingKey)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            defaults.set(previous, forKey: settingKey)
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let path = NSTemporaryDirectory() + "natural-width-\(naturalWidth).png"
        try TerminalRenderer.render(rows: 2,
                                    columns: 20,
                                    profileGUID: guid,
                                    data: text.data(using: .utf8)!,
                                    path: path,
                                    gpu: false)
        guard let image = NSImage(contentsOfFile: path),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else {
            throw XCTSkip("Couldn't read \(path)")
        }
        return bitmap
    }

    // The leftmost and rightmost pixel columns in the top half of the image that differ from the
    // background, taken from the top-left pixel.
    private func inkExtent(_ bitmap: NSBitmapImageRep) -> ClosedRange<Int>? {
        guard let background = bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) else {
            return nil
        }
        var minX = Int.max
        var maxX = Int.min
        for y in 0..<(bitmap.pixelsHigh / 2) {
            for x in 0..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    continue
                }
                let difference = abs(c.redComponent - background.redComponent) +
                    abs(c.greenComponent - background.greenComponent) +
                    abs(c.blueComponent - background.blueComponent)
                if difference > 0.3 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        return minX <= maxX ? minX...maxX : nil
    }

    // The leftmost and rightmost pixel columns in the top half of the image that are red.
    private func redExtent(_ bitmap: NSBitmapImageRep) -> ClosedRange<Int>? {
        var minX = Int.max
        var maxX = Int.min
        for y in 0..<(bitmap.pixelsHigh / 2) {
            for x in 0..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    continue
                }
                if c.redComponent > 0.5 && c.greenComponent < 0.3 && c.blueComponent < 0.3 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        return minX <= maxX ? minX...maxX : nil
    }

    // A background on ब alone follows ब, which at natural width starts before its own cell. The
    // word's spare room is ब's, so the background still ends at the cell's right edge.
    func testBackgroundFollowsItsColumn() throws {
        let text = "पूर\u{1b}[41mब\u{1b}[0m"
        guard let off = redExtent(try render(text, naturalWidth: false)),
              let on = redExtent(try render(text, naturalWidth: true)) else {
            return XCTFail("no red background")
        }
        XCTAssertLessThan(on.lowerBound, off.lowerBound - 2, "the background starts where ब is drawn")
        XCTAssertEqual(on.upperBound, off.upperBound, accuracy: 1, "and ends at its cell's right edge")
    }

    func testWordIsDrawnNarrowerAtNaturalWidth() throws {
        // पूरब: र is narrower than a cell, so laid out naturally ब starts before its own cell.
        let text = "पूरब"
        guard let off = inkExtent(try render(text, naturalWidth: false)),
              let on = inkExtent(try render(text, naturalWidth: true)) else {
            return XCTFail("no ink")
        }
        XCTAssertEqual(on.lowerBound, off.lowerBound, accuracy: 1, "the word starts at its own cell either way")
        XCTAssertLessThan(on.upperBound, off.upperBound - 2, "the word ends sooner at its natural width")
    }
}
