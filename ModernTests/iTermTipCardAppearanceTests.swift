//
//  iTermTipCardAppearanceTests.swift
//  ModernTests
//
//  The tip of the day card must look right in light and dark mode: its icons
//  can't have an opaque fill behind them and must take the color they're given,
//  resolved for the appearance they're drawn in.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermTipCardAppearanceTests: XCTestCase {
    private let symbols: [SFSymbol] = [.locationCircle, .xmark, .chevronDown, .clock,
                                       .squareAndArrowUp, .calendar, .nosign, .arrowRight]

    private func render(_ symbol: SFSymbol,
                        color: NSColor,
                        appearance name: NSAppearance.Name) throws -> NSBitmapImageRep {
        let icon = try XCTUnwrap(iTermTipCardAppearance.icon(symbolName: symbol.rawValue))
        XCTAssertEqual(icon.size, NSSize(width: 22, height: 22))
        XCTAssertTrue(icon.isTemplate)
        let appearance = try XCTUnwrap(NSAppearance(named: name))
        let image = try XCTUnwrap(iTermTipCardAppearance.tintedIcon(icon,
                                                                    color: color,
                                                                    appearance: appearance,
                                                                    scale: 2))
        XCTAssertEqual(image.width, 44)
        XCTAssertEqual(image.height, 44)
        return NSBitmapImageRep(cgImage: image)
    }

    private func pixels(_ rep: NSBitmapImageRep) -> [NSColor] {
        (0..<rep.pixelsWide).flatMap { x in
            (0..<rep.pixelsHigh).compactMap { y in
                // Don't convert this to sRGB. colorAt mislabels the raw components as calibrated
                // RGB, so converting would change them.
                rep.colorAt(x: x, y: y)
            }
        }
    }

    func testIconsAreMostlyTransparent() throws {
        for symbol in symbols {
            let all = pixels(try render(symbol, color: .red, appearance: .aqua))
            let opaque = all.filter { $0.alphaComponent > 0.5 }
            XCTAssertGreaterThan(opaque.count, 0, symbol.rawValue)
            XCTAssertLessThan(opaque.count, all.count / 2, symbol.rawValue)
        }
    }

    func testIconColorFollowsAppearance() throws {
        let color = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
                          : NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        }
        for symbol in symbols {
            let light = pixels(try render(symbol, color: color, appearance: .aqua))
                .filter { $0.alphaComponent > 0.9 }
            let dark = pixels(try render(symbol, color: color, appearance: .darkAqua))
                .filter { $0.alphaComponent > 0.9 }
            XCTAssertFalse(light.isEmpty, symbol.rawValue)
            XCTAssertFalse(dark.isEmpty, symbol.rawValue)
            XCTAssertTrue(light.allSatisfy { $0.redComponent > 0.9 && $0.greenComponent < 0.1 }, symbol.rawValue)
            XCTAssertTrue(dark.allSatisfy { $0.greenComponent > 0.9 && $0.redComponent < 0.1 }, symbol.rawValue)
        }
    }
}
