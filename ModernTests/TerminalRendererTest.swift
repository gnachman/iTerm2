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

    func testPaddedPreviewDrawsBackgroundImageInMargins() throws {
        let marginKey = kPreferenceKeyTopBottomMargins
        let savedMargin = iTermPreferences.object(forKey: marginKey)
        let margin: Int32 = 10
        iTermPreferences.setInt(margin, forKey: marginKey)
        defer { iTermPreferences.setObject(savedMargin, forKey: marginKey) }

        let profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultProfile())
        let guid = try XCTUnwrap(profile[KEY_GUID] as? String)
        let (session, _) = try TerminalRenderer.makeSession(rows: 3,
                                                            columns: 20,
                                                            profileGUID: guid,
                                                            data: Data("\r\n\r\nComplete".utf8))
        let view = try XCTUnwrap(session.textview)
        let fill = NSColor(calibratedRed: 1, green: 0, blue: 1, alpha: 1)

        // End-to-end 10pt padded preview keeps final-row glyphs and expected height.
        let preview = try XCTUnwrap(view.renderImage(withLines: NSRange(location: 0, length: 3),
                                                     includeMargins: true,
                                                     backgroundColor: fill,
                                                     showCursor: false))
        XCTAssertEqual(preview.size.height, 3 * view.lineHeight + 2 * CGFloat(margin))
        let previewBitmap = try XCTUnwrap(preview.representations.first as? NSBitmapImageRep)
        let previewScale = CGFloat(previewBitmap.pixelsHigh) / preview.size.height
        let previewLastY = previewBitmap.pixelsHigh - Int((CGFloat(margin) + view.lineHeight / 2) * previewScale)
        let previewBg = previewBitmap.colorAt(x: previewBitmap.pixelsWide - 1, y: previewLastY)
        XCTAssertTrue((0..<previewBitmap.pixelsWide).contains { previewBitmap.colorAt(x: $0, y: previewLastY) != previewBg },
                      "Missing final-row glyphs in 10pt padded preview")

        // Verify that offscreen rendering gives drawingHelperDrawBackgroundImageInRect:
        // and drawAccessoriesInRect: the full padded contentRect (covering both 10pt
        // top and bottom margins) while rangeOfVisibleRows stays narrowed to lineRect
        // so the last row still renders.
        final class SnapshotHostView: NSView {
            var block: (() -> Void)?
            override func draw(_ dirtyRect: NSRect) {
                block?()
            }
        }
        final class RecordingDelegate: NSObject, iTermTextDrawingHelperDelegate {
            let screen: VT100Screen
            let viewFrame: NSRect
            let font = PTYFontInfo(font: NSFont.userFixedPitchFont(ofSize: 12)!)
            var backgroundImageRects: [NSRect] = []
            private var keptLines = [ScreenCharArray]()

            init(screen: VT100Screen, frame: NSRect) {
                self.screen = screen
                self.viewFrame = frame
            }

            func drawingHelperDrawBackgroundImage(in rect: NSRect,
                                                  blendDefaultBackground: Bool,
                                                  virtualOffset: CGFloat) {
                backgroundImageRects.append(rect)
                NSColor(calibratedRed: 0, green: 1, blue: 1, alpha: 1).set()
                let shifted = NSRect(x: rect.origin.x,
                                     y: rect.origin.y - virtualOffset,
                                     width: rect.size.width,
                                     height: rect.size.height)
                shifted.fill(using: .sourceOver)
            }
            func drawingHelperMark(onLine line: Int32) -> (any VT100ScreenMarkReading)? { nil }
            func drawingHelperLine(at line: Int32) -> UnsafePointer<screen_char_t> {
                let sca = screen.screenCharArray(forLine: line)
                keptLines.append(sca)
                return sca.line
            }
            func drawingHelperLine(atScreenIndex line: Int32) -> UnsafePointer<screen_char_t> {
                let sca = screen.screenCharArray(atScreenIndex: line)
                keptLines.append(sca)
                return sca.line
            }
            func drawingHelperCharactersWithNotes(onLine line: Int32) -> [Any]? { nil }
            func drawingHelperUpdateFindCursorView() {}
            func drawingHelperTimestamp(forLine line: Int32) -> Date? { nil }
            func drawingHelperColor(forCode theIndex: Int32,
                                    green: Int32,
                                    blue: Int32,
                                    colorMode theMode: ColorMode,
                                    bold isBold: Bool,
                                    faint isFaint: Bool,
                                    isBackground: Bool) -> NSColor? {
                return isBackground ? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1) : .white
            }
            func drawingHelperFont(forChar ch: UniChar,
                                   isComplex: Bool,
                                   renderBold: UnsafeMutablePointer<ObjCBool>,
                                   renderItalic: UnsafeMutablePointer<ObjCBool>,
                                   remapped: UnsafeMutablePointer<UTF32Char>) -> PTYFontInfo {
                renderBold.pointee = false
                renderItalic.pointee = false
                return font
            }
            func drawingHelperMatches(onLine line: Int32) -> Data? { nil }
            func drawingHelperDidFindRunOfAnimatedCellsStarting(at coord: VT100GridCoord, ofLength length: Int32) {}
            func drawingHelperLabelForDropTarget(onLine line: Int32) -> String? { nil }
            func textDrawingHelperVisibleRectExcludingTopMargin() -> NSRect { viewFrame }
            func textDrawingHelperVisibleRectIncludingTopMargin() -> NSRect { viewFrame }
            func drawingHelperExternalAttributes(onLine lineNumber: Int32) -> (any iTermExternalAttributeIndexReading)? {
                return screen.externalAttributeIndex(forLine: lineNumber)
            }
            func drawingHelperMetadata(onLine lineNumber: Int32) -> iTermImmutableMetadata {
                return screen.metadata(onLine: lineNumber)
            }
            func frame() -> NSRect { viewFrame }
            func enclosingScrollView() -> NSScrollView? { nil }
            func drawingHelperShouldPadBackgrounds(_ padding: UnsafeMutablePointer<NSSize>) -> Bool { false }
            func drawingHelperTerminalButtons() -> [TerminalButton] { [] }
            func absCoord(for button: TerminalButton) -> VT100GridAbsCoord { VT100GridAbsCoord(x: 0, y: 0) }
            func drawingHelperBidiInfo(forLine line: Int32) -> BidiDisplayInfoObjc? { nil }
            func drawingHelperIsFirstLine(ofBlock line: Int32) -> Bool { false }
            func drawingHelperSlideAnimationInProgress() -> Bool { false }
        }

        let imageWidth = view.frame.size.width
        let vmargin = CGFloat(margin)
        let imageHeight = 3 * view.lineHeight + 2 * vmargin
        let virtualOffset = -vmargin
        var contentRect = NSRect(x: 0, y: virtualOffset, width: imageWidth, height: imageHeight)
        let lineRect = contentRect.insetBy(dx: 0, dy: vmargin)
        let scale: CGFloat = 2.0
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(imageWidth * scale),
            pixelsHigh: Int(imageHeight * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0))
        rep.size = NSSize(width: imageWidth, height: imageHeight)

        let helper = iTermTextDrawingHelper()
        let recorder = RecordingDelegate(screen: session.screen,
                                         frame: NSRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
        helper.delegate = recorder
        helper.cellSize = NSSize(width: view.charWidth, height: view.lineHeight)
        helper.cellSizeWithoutSpacing = NSSize(width: view.charWidthWithoutSpacing, height: view.lineHeight)
        helper.gridSize = VT100GridSizeMake(session.screen.width(), session.screen.height())
        helper.numberOfLines = session.screen.numberOfLines()
        helper.numberOfScrollbackLines = session.screen.numberOfScrollbackLines()
        helper.colorMap = view.colorMap
        helper.fontTable = view.fontTable
        helper.fontProvider = view.fontTable.fontProvider
        helper.hasBackgroundImage = true
        helper.blend = 1.0
        helper.isRetina = true
        helper.antiAliasedShift = 0.5
        helper.configureForOffscreenRendering(withFrame: NSRect(x: 0, y: 0, width: imageWidth, height: imageHeight),
                                              visibleRect: lineRect,
                                              boundingRect: contentRect)

        // Drive drawTextViewContent inside snapshotOfRect so iterm_takingSnapshot is true
        // and the background-image pass runs.
        let host = SnapshotHostView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        host.block = {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let transform = NSAffineTransform()
            transform.translateX(by: 0, yBy: imageHeight)
            transform.scaleX(by: 1, yBy: -1)
            transform.concat()
            helper.drawTextViewContent(in: contentRect,
                                       rectsPtr: &contentRect,
                                       rectCount: 1,
                                       virtualOffset: virtualOffset)
            fill.set()
            NSRect(x: 0, y: 0, width: imageWidth, height: imageHeight).fill(using: .destinationOver)
            NSGraphicsContext.restoreGraphicsState()
        }
        _ = host.it_snapshot()

        XCTAssertEqual(recorder.backgroundImageRects.count, 1)
        XCTAssertEqual(recorder.backgroundImageRects.first, contentRect,
                       "Background image must receive full contentRect including margins")
        let inset = Int(vmargin * scale)
        let midX = rep.pixelsWide / 2
        for edge in [0, inset / 2, inset - 1, rep.pixelsHigh - inset, rep.pixelsHigh - inset / 2, rep.pixelsHigh - 1] {
            let pixel = try XCTUnwrap(rep.colorAt(x: midX, y: edge)?.usingColorSpace(.genericRGB))
            XCTAssertEqual(pixel.redComponent, 0, accuracy: 0.02, "margin y=\(edge) got \(pixel)")
            XCTAssertEqual(pixel.greenComponent, 1, accuracy: 0.02, "margin y=\(edge) got \(pixel)")
            XCTAssertEqual(pixel.blueComponent, 1, accuracy: 0.02, "margin y=\(edge) got \(pixel)")
        }
        let lastRowY = rep.pixelsHigh - Int((vmargin + view.lineHeight / 2) * scale)
        let rowBg = rep.colorAt(x: rep.pixelsWide - 1, y: lastRowY)
        XCTAssertTrue((0..<rep.pixelsWide).contains { rep.colorAt(x: $0, y: lastRowY) != rowBg },
                      "Final row glyphs must still render when padded preview has a background image")
        withExtendedLifetime(recorder) {}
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
