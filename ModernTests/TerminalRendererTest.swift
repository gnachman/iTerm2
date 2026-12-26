//
//  TerminalRendererTest.swift
//  ModernTests
//
//  Tests for TerminalRenderer.
//

import Foundation
import XCTest
@testable import iTerm2SharedARC

class TerminalRendererTest: XCTestCase {
    func testLastRowOfPreviewWithMargins() throws {
        let key = kPreferenceKeyTopBottomMargins
        let saved = iTermPreferences.object(forKey: key)
        let margin: Int32 = 2
        iTermPreferences.setInt(margin, forKey: key)
        defer { iTermPreferences.setObject(saved, forKey: key) }

        let profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultProfile())
        let guid = try XCTUnwrap(profile[KEY_GUID] as? String)
        let (session, _) = try TerminalRenderer.makeSession(rows: 3,
                                                             columns: 20,
                                                             profileGUID: guid,
                                                             data: Data("\r\n\r\nComplete".utf8))
        let view = try XCTUnwrap(session.textview)
        for start in 0...2 {
            let lines = NSRange(location: start, length: 3 - start)
            for margins in [false, true] {
                let image = try XCTUnwrap(view.renderImage(withLines: lines,
                                                           includeMargins: margins,
                                                           backgroundColor: .black,
                                                           showCursor: false))
                let attachment = XCTAttachment(image: image)
                attachment.name = "Preview-\(start)-\(margins)"
                attachment.lifetime = .keepAlways
                add(attachment)

                // Only the final row contains text. Its center must contain glyphs
                // whether the requested range begins at the top or farther down.
                let bitmap = try XCTUnwrap(image.representations.first as? NSBitmapImageRep)
                let padding = margins ? CGFloat(margin) : 0
                XCTAssertEqual(image.size.height, CGFloat(lines.length) * view.lineHeight + 2 * padding)
                let scale = CGFloat(bitmap.pixelsHigh) / image.size.height
                let y = bitmap.pixelsHigh - Int((padding + view.lineHeight / 2) * scale)
                let background = bitmap.colorAt(x: 0, y: y)
                XCTAssertTrue((1..<bitmap.pixelsWide).contains { bitmap.colorAt(x: $0, y: y) != background },
                              "Missing text for start \(start), margins \(margins)")
            }
        }
    }

    func testPaddedPreviewPreservesMarginColorAndRowBounds() throws {
        let key = kPreferenceKeyTopBottomMargins
        let saved = iTermPreferences.object(forKey: key)
        let margin: Int32 = 2
        iTermPreferences.setInt(margin, forKey: key)
        defer { iTermPreferences.setObject(saved, forKey: key) }

        let profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultProfile())
        let guid = try XCTUnwrap(profile[KEY_GUID] as? String)
        let fill = NSColor(calibratedRed: 1, green: 0, blue: 1, alpha: 1)

        func assertMarginsMatchFill(_ image: NSImage, label: String) throws {
            let bitmap = try XCTUnwrap(image.representations.first as? NSBitmapImageRep)
            let inset = Int(margin) * bitmap.pixelsHigh / Int(image.size.height)
            XCTAssertGreaterThan(inset, 0, label)
            let midX = bitmap.pixelsWide / 2
            for edge in [0, inset - 1, bitmap.pixelsHigh - inset, bitmap.pixelsHigh - 1] {
                let pixel = try XCTUnwrap(bitmap.colorAt(x: midX, y: edge)?.usingColorSpace(.genericRGB))
                XCTAssertTrue(pixel.redComponent == 1 &&
                              pixel.greenComponent == 0 &&
                              pixel.blueComponent == 1 &&
                              pixel.alphaComponent == 1,
                              "\(label) y=\(edge) got \(pixel)")
            }
        }

        // 1. Middle slice surrounded by non-blank rows: first and last requested rows render,
        // and outer top/bottom margin strips stay clean caller backgroundColor (no bleed or shift).
        let (sliceSession, _) = try TerminalRenderer.makeSession(rows: 5,
                                                                 columns: 20,
                                                                 profileGUID: guid,
                                                                 data: Data("Row0\r\nRow1\r\nRow2\r\nRow3\r\nRow4".utf8))
        let sliceView = try XCTUnwrap(sliceSession.textview)
        let sliceImage = try XCTUnwrap(sliceView.renderImage(withLines: NSRange(location: 1, length: 3),
                                                             includeMargins: true,
                                                             backgroundColor: fill,
                                                             showCursor: false))
        XCTAssertEqual(sliceImage.size.height, 3 * sliceView.lineHeight + 2 * CGFloat(margin))
        try assertMarginsMatchFill(sliceImage, label: "middle-slice")
        let sliceBitmap = try XCTUnwrap(sliceImage.representations.first as? NSBitmapImageRep)
        let sliceScale = CGFloat(sliceBitmap.pixelsHigh) / sliceImage.size.height
        let firstRowY = Int((CGFloat(margin) + sliceView.lineHeight / 2) * sliceScale)
        let lastRowY = sliceBitmap.pixelsHigh - Int((CGFloat(margin) + sliceView.lineHeight / 2) * sliceScale)
        for (name, rowY) in [("first-row", firstRowY), ("last-row", lastRowY)] {
            let bg = sliceBitmap.colorAt(x: sliceBitmap.pixelsWide - 1, y: rowY)
            XCTAssertTrue((0..<sliceBitmap.pixelsWide).contains { sliceBitmap.colorAt(x: $0, y: rowY) != bg },
                          "Missing glyphs in \(name)")
        }
        // Check outermost top and bottom scanlines across the text columns for no row-0/row-4 bleed or shift.
        for edge in [0, sliceBitmap.pixelsHigh - 1] {
            for x in stride(from: 0, to: sliceBitmap.pixelsWide, by: 4) {
                let pixel = try XCTUnwrap(sliceBitmap.colorAt(x: x, y: edge)?.usingColorSpace(.genericRGB))
                XCTAssertTrue(pixel.redComponent == 1 &&
                              pixel.greenComponent == 0 &&
                              pixel.blueComponent == 1 &&
                              pixel.alphaComponent == 1,
                              "middle-slice bleed/shift at x=\(x), y=\(edge) got \(pixel)")
            }
        }

        // 2. Reverse video (DECSCNM): top and bottom margins must still both receive backgroundColor.
        let (revSession, _) = try TerminalRenderer.makeSession(rows: 3,
                                                               columns: 20,
                                                               profileGUID: guid,
                                                               data: Data("\u{1b}[?5h\r\n\r\nComplete".utf8))
        let revView = try XCTUnwrap(revSession.textview)
        let revImage = try XCTUnwrap(revView.renderImage(withLines: NSRange(location: 0, length: 3),
                                                         includeMargins: true,
                                                         backgroundColor: fill,
                                                         showCursor: false))
        try assertMarginsMatchFill(revImage, label: "reverse-video")
        let revBitmap = try XCTUnwrap(revImage.representations.first as? NSBitmapImageRep)
        let revScale = CGFloat(revBitmap.pixelsHigh) / revImage.size.height
        let revLastY = revBitmap.pixelsHigh - Int((CGFloat(margin) + revView.lineHeight / 2) * revScale)
        let revBg = revBitmap.colorAt(x: revBitmap.pixelsWide - 1, y: revLastY)
        XCTAssertTrue((0..<revBitmap.pixelsWide).contains { revBitmap.colorAt(x: $0, y: revLastY) != revBg },
                      "Missing reverse-video last row glyphs")

        // 3. Active dominant marginColor: top and bottom margins must both receive backgroundColor
        // rather than painting only the top margin with the dominant color.
        let (domSession, _) = try TerminalRenderer.makeSession(rows: 3,
                                                               columns: 20,
                                                               profileGUID: guid,
                                                               data: Data("\r\n\r\nComplete".utf8))
        let domView = try XCTUnwrap(domSession.textview)
        domView.marginColor = VT100MarginColor(enabled: true,
                                               bgColorCode: 0,
                                               bgGreen: 255,
                                               bgBlue: 0,
                                               bgColorMode: ColorMode24bit)
        let domImage = try XCTUnwrap(domView.renderImage(withLines: NSRange(location: 0, length: 3),
                                                         includeMargins: true,
                                                         backgroundColor: fill,
                                                         showCursor: false))
        try assertMarginsMatchFill(domImage, label: "dominant-margin")
    }

    func testLegacyRender() throws {
        try renderAndVerify(gpu: false, filename: "terminal_legacy_test.png")
    }

    private func renderAndVerify(gpu: Bool, filename: String) throws {
        guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
              let guid = profile[KEY_GUID] as? String else {
            XCTFail("No default profile found")
            return
        }

        let text = "Hello, World!\r\n\u{1b}[1mBold text\u{1b}[0m and \u{1b}[31mred text\u{1b}[0m"
        let data = text.data(using: .utf8)!
        let path = NSTemporaryDirectory() + filename

        try TerminalRenderer.render(
            rows: 24,
            columns: 80,
            profileGUID: guid,
            data: data,
            path: path,
            gpu: gpu
        )

        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        let size = attrs[.size] as? Int ?? 0
        XCTAssertGreaterThan(size, 0, "PNG file should not be empty")
        NSLog("\(gpu ? "GPU" : "Legacy") PNG written to: \(path) (\(size) bytes)")
    }
}
