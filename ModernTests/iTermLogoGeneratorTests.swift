//
//  iTermLogoGeneratorTests.swift
//  ModernTests
//
//  Characterization tests for iTermLogoGenerator, which draws the small
//  terminal icon that Open Quickly shows beside a session or a color preset.
//  The caller sets four colors and asks for -generatedImage: a 48 by 48 point
//  image of a rounded rectangle in the background color inside the bundle's
//  LogoFrame.png, its top 9 points replaced by the tab color at half alpha
//  where something was already drawn, LogoShadow.png along the bottom, a “$”
//  prompt in the text color and a block cursor in the cursor color. Images
//  are cached for the life of the process under a key made of the four
//  colors' red, green and blue components quantized to sixteenths, so
//  generators whose colors fall in the same buckets share one image.
//
//  The image is checked by structure: it is drawn into an offscreen sRGB
//  bitmap at two pixels per point and sampled away from antialiased edges,
//  with tolerances. The logo is drawn with lockFocus in the screen's color
//  space, so each expected color is the test's color filled into an image
//  the same way and read back the same way. Every test uses colors of its
//  own so that the shared cache cannot hand one test an image made for
//  another. Nothing is put on screen.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermLogoGeneratorTests: XCTestCase {
    private let unitClassName = "iTermLogoGenerator"
    private let colorProperties = ["textColor", "cursorColor", "backgroundColor", "tabColor"]

    private func generatorClass() throws -> NSObject.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSObject.Type)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func srgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    private func generator(text: NSColor?,
                           cursor: NSColor?,
                           background: NSColor?,
                           tab: NSColor?) -> iTermLogoGenerator {
        let generator = iTermLogoGenerator()
        generator.textColor = text
        generator.cursorColor = cursor
        generator.backgroundColor = background
        generator.tabColor = tab
        return generator
    }

    // The image drawn into a transparent sRGB bitmap of 96 by 96 pixels, two
    // pixels per point.
    private func rendered(_ image: NSImage) throws -> NSBitmapImageRep {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil,
                                              width: 96,
                                              height: 96,
                                              bitsPerComponent: 8,
                                              bytesPerRow: 96 * 4,
                                              space: colorSpace,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: 96, height: 96))
        NSGraphicsContext.restoreGraphicsState()
        return NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
    }

    // The color at the point (x, y) of the image, measured in points from the
    // image's bottom left corner, in sRGB.
    private func color(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> NSColor {
        let raw = try XCTUnwrap(rep.colorAt(x: Int(x * 2), y: 95 - Int(y * 2)))
        return try XCTUnwrap(raw.usingColorSpace(.sRGB))
    }

    // What a pixel filled with `fill` in an image drawn with lockFocus, as the
    // logo is, reads as after the same rendering. The image's color space is
    // the screen's, so this differs from `fill` by the screen's color
    // conversion, which the test must not depend on.
    private func throughLockFocus(_ fill: NSColor) throws -> NSColor {
        let image = NSImage(size: NSSize(width: 48, height: 48))
        image.lockFocus()
        fill.set()
        NSRect(x: 0, y: 0, width: 48, height: 48).fill(using: .copy)
        image.unlockFocus()
        return try color(try rendered(image), x: 24, y: 24)
    }

    private func assertColor(_ actual: NSColor,
                             _ expected: NSColor,
                             accuracy: CGFloat = 0.02,
                             _ message: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: accuracy, "\(message) alpha", file: file, line: line)
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: accuracy, "\(message) red", file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: accuracy, "\(message) green", file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: accuracy, "\(message) blue", file: file, line: line)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls = try generatorClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls = try generatorClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "generatedImage"), "@16@0:8")
        for name in colorProperties {
            XCTAssertEqual(instanceMethodEncoding(cls, name), "@16@0:8", name)
            let setter = "set" + name.prefix(1).uppercased() + name.dropFirst() + ":"
            XCTAssertEqual(instanceMethodEncoding(cls, setter), "v24@0:8@16", setter)
        }
    }

    // Each color is a readwrite, nonatomic, strong NSColor.
    func testColorPropertyAttributes() throws {
        let cls = try generatorClass()
        for name in colorProperties {
            let property = try XCTUnwrap(class_getProperty(cls, name), name)
            let attributes = try XCTUnwrap(property_getAttributes(property))
            let parts = String(cString: attributes).split(separator: ",").map(String.init)
            XCTAssertEqual(parts.first, "T@\"NSColor\"", name)
            XCTAssertTrue(parts.contains("&"), "\(name): \(parts)")
            XCTAssertTrue(parts.contains("N"), "\(name): \(parts)")
            XCTAssertFalse(parts.contains("R"), "\(name): \(parts)")
            XCTAssertFalse(parts.contains("C"), "\(name): \(parts)")
        }
    }

    // MARK: - The colors

    func testColorsStartNilAndRoundTrip() {
        let generator = iTermLogoGenerator()
        XCTAssertNil(generator.textColor)
        XCTAssertNil(generator.cursorColor)
        XCTAssertNil(generator.backgroundColor)
        XCTAssertNil(generator.tabColor)

        let text = srgb(0.1, 0.2, 0.3)
        let cursor = srgb(0.4, 0.5, 0.6)
        let background = srgb(0.7, 0.8, 0.9)
        let tab = srgb(0.15, 0.25, 0.35)
        generator.textColor = text
        generator.cursorColor = cursor
        generator.backgroundColor = background
        generator.tabColor = tab
        XCTAssertTrue(generator.textColor === text)
        XCTAssertTrue(generator.cursorColor === cursor)
        XCTAssertTrue(generator.backgroundColor === background)
        XCTAssertTrue(generator.tabColor === tab)

        generator.tabColor = nil
        XCTAssertNil(generator.tabColor)
    }

    // The generator holds its colors until it goes away, and then releases
    // them.
    func testColorsAreReleasedWithTheGenerator() {
        weak var weakGenerator: iTermLogoGenerator?
        var weakColors = [() -> NSColor?]()
        autoreleasepool {
            let generator = iTermLogoGenerator()
            weakGenerator = generator
            for name in colorProperties {
                let color = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))
                weak let weakColor = color
                weakColors.append { weakColor }
                generator.setValue(color, forKey: name)
            }
            for (name, read) in zip(colorProperties, weakColors) {
                XCTAssertNotNil(read(), name)
            }
        }
        XCTAssertNil(weakGenerator)
        for (name, read) in zip(colorProperties, weakColors) {
            XCTAssertNil(read(), name)
        }
    }

    // Replacing a color releases the one it replaces.
    func testReplacedColorIsReleased() {
        let generator = iTermLogoGenerator()
        weak var weakColor: NSColor?
        autoreleasepool {
            let color = NSColor(patternImage: NSImage(size: NSSize(width: 3, height: 3)))
            weakColor = color
            generator.cursorColor = color
            generator.cursorColor = srgb(0.2, 0.2, 0.2)
        }
        XCTAssertNil(weakColor)
    }

    // MARK: - The cache

    func testImageIsFortyEightPointsSquare() throws {
        let image = try XCTUnwrap(generator(text: srgb(0.9, 0.9, 0.1),
                                            cursor: srgb(0.1, 0.9, 0.9),
                                            background: srgb(0.05, 0.05, 0.3),
                                            tab: srgb(0.9, 0.1, 0.9)).generatedImage())
        XCTAssertEqual(image.size, NSSize(width: 48, height: 48))
        XCTAssertFalse(image.representations.isEmpty)
    }

    func testTheSameColorsGiveTheSameImageObject() throws {
        let colors = (srgb(0.81, 0.11, 0.21), srgb(0.31, 0.41, 0.51), srgb(0.01, 0.61, 0.71), srgb(0.91, 0.07, 0.17))
        let first = generator(text: colors.0, cursor: colors.1, background: colors.2, tab: colors.3)
        let image = try XCTUnwrap(first.generatedImage())
        XCTAssertTrue(first.generatedImage() === image)
        let second = generator(text: colors.0, cursor: colors.1, background: colors.2, tab: colors.3)
        XCTAssertTrue(second.generatedImage() === image)
    }

    // Each component is multiplied by 16 and truncated, so 0.5 (8.0) and
    // 0.56 (8.96) share a bucket and 0.57 (9.12) does not. Each of the four
    // colors is part of the key.
    func testColorsInTheSameSixteenthShareAnImageAndEachColorIsInTheKey() throws {
        let base = [srgb(0.5, 0.25, 0.75), srgb(0.75, 0.5, 0.25), srgb(0.25, 0.75, 0.5), srgb(0.125, 0.375, 0.625)]
        func image(_ colors: [NSColor]) -> NSImage? {
            return generator(text: colors[0], cursor: colors[1], background: colors[2], tab: colors[3]).generatedImage()
        }
        let baseImage = try XCTUnwrap(image(base))
        for index in 0..<4 {
            let original = try XCTUnwrap(base[index].usingColorSpace(.sRGB))
            let r = original.redComponent
            let g = original.greenComponent
            let b = original.blueComponent
            var sameBucket = base
            sameBucket[index] = srgb(r + 0.06, g + 0.06, b + 0.06)
            XCTAssertTrue(image(sameBucket) === baseImage, colorProperties[index])
            for component in 0..<3 {
                var otherBucket = base
                otherBucket[index] = srgb(r + (component == 0 ? 0.07 : 0),
                                          g + (component == 1 ? 0.07 : 0),
                                          b + (component == 2 ? 0.07 : 0))
                XCTAssertFalse(image(otherBucket) === baseImage, "\(colorProperties[index]) component \(component)")
            }
        }
    }

    // Alpha is not part of the key.
    func testAlphaIsNotPartOfTheKey() throws {
        let opaque = try XCTUnwrap(generator(text: srgb(0.33, 0.66, 0.99),
                                             cursor: srgb(0.44, 0.22, 0.11),
                                             background: srgb(0.12, 0.34, 0.56),
                                             tab: srgb(0.78, 0.9, 0.01)).generatedImage())
        let translucent = generator(text: srgb(0.33, 0.66, 0.99, 0.2),
                                    cursor: srgb(0.44, 0.22, 0.11, 0.3),
                                    background: srgb(0.12, 0.34, 0.56, 0.4),
                                    tab: srgb(0.78, 0.9, 0.01, 0.5)).generatedImage()
        XCTAssertTrue(translucent === opaque)
    }

    // A missing tab color has the key of black, so a logo without a tab color
    // and one with a black tab color share whichever image was made first.
    func testNoTabColorSharesTheKeyOfBlack() throws {
        let text = srgb(0.62, 0.63, 0.64)
        let cursor = srgb(0.02, 0.93, 0.44)
        let background = srgb(0.36, 0.12, 0.84)
        let withoutTab = try XCTUnwrap(generator(text: text, cursor: cursor, background: background, tab: nil).generatedImage())
        let blackTab = generator(text: text, cursor: cursor, background: background, tab: srgb(0, 0, 0)).generatedImage()
        XCTAssertTrue(blackTab === withoutTab)
    }

    // MARK: - Drawing

    // The background fills the inside of the frame, the cursor is a block of
    // its color, and the top band is the tab color at half alpha, replacing
    // what was drawn there.
    func testRegionsCarryTheirColors() throws {
        let background = srgb(0.2, 0.3, 0.7)
        let cursor = srgb(0.3, 0.7, 0.3)
        let tab = srgb(0.7, 0.7, 0.2)
        let image = try XCTUnwrap(generator(text: srgb(0.8, 0.3, 0.2), cursor: cursor, background: background, tab: tab).generatedImage())
        let rep = try rendered(image)

        let expectedBackground = try throughLockFocus(background)
        assertColor(try color(rep, x: 35, y: 15), expectedBackground, "background")
        assertColor(try color(rep, x: 30, y: 30), expectedBackground, "background beside the cursor")
        assertColor(try color(rep, x: 18, y: 32), try throughLockFocus(cursor), "cursor")
        let expectedBand = try throughLockFocus(tab.withAlphaComponent(0.5))
        assertColor(try color(rep, x: 25, y: 40), expectedBand, "tab band")
        assertColor(try color(rep, x: 10, y: 40), expectedBand, "tab band left")
    }

    // The tab band only recolors what is already drawn: above the frame it
    // stays transparent, as do the image's corners.
    func testOutsideTheFrameIsTransparent() throws {
        let image = try XCTUnwrap(generator(text: srgb(0.6, 0.3, 0.2),
                                            cursor: srgb(0.3, 0.6, 0.3),
                                            background: srgb(0.2, 0.3, 0.6),
                                            tab: srgb(0.6, 0.6, 0.2)).generatedImage())
        let rep = try rendered(image)
        XCTAssertEqual(try color(rep, x: 25, y: 45).alphaComponent, 0, accuracy: 0.01)
        XCTAssertEqual(try color(rep, x: 0.5, y: 0.5).alphaComponent, 0, accuracy: 0.01)
        XCTAssertEqual(try color(rep, x: 47, y: 47).alphaComponent, 0, accuracy: 0.01)
        XCTAssertEqual(try color(rep, x: 47, y: 20).alphaComponent, 0, accuracy: 0.01)
    }

    // Without a tab color the top band keeps the background.
    func testWithoutATabColorTheBandKeepsTheBackground() throws {
        let background = srgb(0.25, 0.35, 0.65)
        let image = try XCTUnwrap(generator(text: srgb(0.75, 0.25, 0.25),
                                            cursor: srgb(0.25, 0.75, 0.25),
                                            background: background,
                                            tab: nil).generatedImage())
        let rep = try rendered(image)
        let expectedBackground = try throughLockFocus(background)
        assertColor(try color(rep, x: 25, y: 40), expectedBackground, "band without a tab color")
        assertColor(try color(rep, x: 35, y: 15), expectedBackground, "background")
    }

    // The cursor replaces the pixels under it rather than blending over
    // them, so a translucent cursor color leaves translucent pixels.
    func testTheCursorReplacesThePixelsUnderIt() throws {
        let cursor = srgb(0.6, 0.5, 0.3, 0.5)
        let image = try XCTUnwrap(generator(text: srgb(0.3, 0.3, 0.6),
                                            cursor: cursor,
                                            background: srgb(0.3, 0.6, 0.3),
                                            tab: srgb(0.5, 0.3, 0.6)).generatedImage())
        let rep = try rendered(image)
        let actual = try color(rep, x: 18, y: 32)
        XCTAssertEqual(actual.alphaComponent, 0.5, accuracy: 0.02)
        assertColor(actual, try throughLockFocus(cursor), "translucent cursor")
    }

    // The prompt is drawn in the text color left of the cursor, and nowhere
    // else.
    func testThePromptIsDrawnInTheTextColor() throws {
        let background = srgb(0.2, 0.2, 0.6)
        let image = try XCTUnwrap(generator(text: srgb(0.9, 0.2, 0.2),
                                            cursor: srgb(0.2, 0.6, 0.6),
                                            background: background,
                                            tab: srgb(0.2, 0.6, 0.2)).generatedImage())
        let rep = try rendered(image)
        let backgroundRed = try throughLockFocus(background).redComponent
        var reddest: CGFloat = 0
        for x in stride(from: CGFloat(7), through: 14.5, by: 0.5) {
            for y in stride(from: CGFloat(25), through: 38.5, by: 0.5) {
                reddest = max(reddest, try color(rep, x: x, y: y).redComponent)
            }
        }
        XCTAssertGreaterThan(reddest, backgroundRed + 0.3)
        XCTAssertEqual(try color(rep, x: 35, y: 30).redComponent, backgroundRed, accuracy: 0.02)
        XCTAssertEqual(try color(rep, x: 25, y: 15).redComponent, backgroundRed, accuracy: 0.02)
    }

    // LogoFrame.png draws a light gray border, about one point wide, over the
    // left edge of the background at x = 3. The border is too thin to sample
    // one point inside it, so the test averages red times alpha over the band
    // from x = 2 to x = 5 and y = 18 to y = 22, whose sides are a point away
    // from any edge, so that resampling at any display scale only moves color
    // within the band. Without the border the band would hold one point of
    // nothing and two points of background.
    func testTheFrameImageIsDrawn() throws {
        let background = srgb(0.1, 0.1, 0.5)
        let image = try XCTUnwrap(generator(text: srgb(0.5, 0.1, 0.1),
                                            cursor: srgb(0.1, 0.5, 0.1),
                                            background: background,
                                            tab: nil).generatedImage())
        let rep = try rendered(image)
        var sum: CGFloat = 0
        var count: CGFloat = 0
        for x in stride(from: CGFloat(2), to: 5, by: 0.5) {
            for y in stride(from: CGFloat(18), to: 22, by: 0.5) {
                let sample = try color(rep, x: x, y: y)
                sum += sample.redComponent * sample.alphaComponent
                count += 1
            }
        }
        let backgroundRed = try throughLockFocus(background).redComponent
        XCTAssertGreaterThan(sum / count, backgroundRed * 2 / 3 + 0.1,
                             "the frame's border covers the background")
    }
}
