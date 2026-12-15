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
