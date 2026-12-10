//
//  iTermImageComparisonTests.swift
//  iTerm2
//
//  iTermImageComparison compares two renderings of the same terminal contents by brightness and
//  can save a picture of where they differ.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermImageComparisonTests: XCTestCase {
    private struct Pixel: Equatable {
        var red: UInt8
        var green: UInt8
        var blue: UInt8
        var alpha: UInt8 = 255

        static func gray(_ value: UInt8) -> Pixel {
            Pixel(red: value, green: value, blue: value)
        }
    }

    private var directory: URL!
    private var diffPath: String { directory.appendingPathComponent("diff.png").path }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    /// An image with one pixel per point whose pixels are exactly `pixels`, top row first.
    private func makeImage(_ pixels: [Pixel], width: Int) throws -> NSImage {
        let bytes = pixels.flatMap { [$0.red, $0.green, $0.blue, $0.alpha] }
        let height = pixels.count / width
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let cgImage = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent))
        let image = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        // The comparison must see exactly these bytes for the expected values below to apply.
        XCTAssertEqual([UInt8](image.rawPixelsInRGBColorSpace()), bytes)
        return image
    }

    /// The size and the pixels, top row first, of the diff image that was saved.
    private func savedDiff() throws -> (width: Int, height: Int, pixels: [Pixel]) {
        let data = try Data(contentsOf: URL(fileURLWithPath: diffPath))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        var pixels = [Pixel]()
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                var samples = [Int](repeating: 0, count: 4)
                // SWIFT-MIGRATION-SHIM: getPixel writes the samples into a C array.
                rep.getPixel(&samples, atX: x, y: y)
                pixels.append(Pixel(red: numericCast(samples[0]),
                                    green: numericCast(samples[1]),
                                    blue: numericCast(samples[2])))
            }
        }
        return (rep.pixelsWide, rep.pixelsHigh, pixels)
    }

    // Each entry is a pixel of the first image, the pixel at the same place in the second image,
    // and the resulting pixel of the diff image.
    private let pairs: [(Pixel, Pixel, Pixel)] = [
        // Matching pixels are drawn in gray at their own brightness. White and black are the
        // ends of the range.
        (.gray(255), .gray(255), .gray(255)),
        (.gray(0), .gray(0), .gray(0)),
        (.gray(128), .gray(128), .gray(128)),
        (Pixel(red: 200, green: 30, blue: 90), Pixel(red: 200, green: 30, blue: 90), .gray(87)),
        // Other pixels are drawn with more red the more their brightness differs, and more
        // green the less it does.
        (.gray(255), .gray(0), Pixel(red: 254, green: 0, blue: 0)),
        (.gray(0), .gray(255), Pixel(red: 254, green: 0, blue: 0)),
        (Pixel(red: 255, green: 0, blue: 0),
         Pixel(red: 0, green: 255, blue: 0),
         Pixel(red: 73, green: 181, blue: 0)),
        // The brightness of these two differs by less than the threshold for counting a pixel
        // as different, and that of the next two by slightly more.
        (.gray(100), .gray(112), Pixel(red: 12, green: 243, blue: 0)),
        (.gray(100), .gray(113), Pixel(red: 12, green: 242, blue: 0)),
        (Pixel(red: 10, green: 20, blue: 30),
         Pixel(red: 11, green: 20, blue: 30),
         Pixel(red: 0, green: 254, blue: 0)),
        // Alpha is not compared.
        (.gray(0), Pixel(red: 0, green: 0, blue: 0, alpha: 0), .gray(0)),
        (.gray(64), .gray(192), Pixel(red: 128, green: 127, blue: 0)),
    ]

    func testEachKindOfPixel() throws {
        let image1 = try makeImage(pairs.map { $0.0 }, width: 4)
        let image2 = try makeImage(pairs.map { $0.1 }, width: 4)

        let result = iTermImageComparison.compare(image1, with: image2, diffImagePath: diffPath)

        XCTAssertFalse(result.diffImageWriteFailed)
        XCTAssertEqual(result.totalPixels, 12)
        XCTAssertEqual(result.differentPixels, 5)
        XCTAssertEqual(result.percentDifferent, 41.666666666666664)
        XCTAssertEqual(result.maxDifference, 0.99999999999999989)
        XCTAssertEqual(result.variance, 0.13702536924900677)

        let diff = try savedDiff()
        XCTAssertEqual(diff.width, 4)
        XCTAssertEqual(diff.height, 3)
        XCTAssertEqual(diff.pixels, pairs.map { $0.2 })
    }

    func testStatisticsOfGradientWithoutDiffImage() throws {
        let black = try makeImage(Array(repeating: .gray(0), count: 16), width: 8)
        let gradient = try makeImage(stride(from: 4, through: 64, by: 4).map { .gray($0) }, width: 8)

        let result = iTermImageComparison.compare(black, with: gradient, diffImagePath: nil)

        XCTAssertFalse(result.diffImageWriteFailed)
        XCTAssertEqual(result.totalPixels, 16)
        XCTAssertEqual(result.differentPixels, 13)
        XCTAssertEqual(result.percentDifferent, 81.25)
        XCTAssertEqual(result.maxDifference, 0.25098039215686274)
        XCTAssertEqual(result.variance, 0.0052287581699346402)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testImagesWithDifferentNumbersOfPixelsAreCompletelyDifferent() throws {
        let image1 = try makeImage(Array(repeating: .gray(50), count: 4), width: 2)
        let image2 = try makeImage(Array(repeating: .gray(50), count: 6), width: 2)

        let result = iTermImageComparison.compare(image1, with: image2, diffImagePath: diffPath)

        XCTAssertEqual(result.percentDifferent, 100)
        XCTAssertEqual(result.maxDifference, 1)
        XCTAssertEqual(result.variance, 0)
        XCTAssertEqual(result.totalPixels, 0)
        XCTAssertEqual(result.differentPixels, 0)
        XCTAssertFalse(result.diffImageWriteFailed)
        // No diff image can be made, and that is not reported as a failure to save it.
        XCTAssertFalse(FileManager.default.fileExists(atPath: diffPath))
    }

    /// Images of different shapes with the same number of pixels are compared in reading order,
    /// and the diff image has the first image's shape.
    func testImagesOfDifferentShapesWithTheSameNumberOfPixels() throws {
        let pixels = [Pixel.gray(10), .gray(20), .gray(30), .gray(40), .gray(50), .gray(60), .gray(70), .gray(80)]
        let image1 = try makeImage(pixels, width: 4)
        let image2 = try makeImage(pixels, width: 2)

        let result = iTermImageComparison.compare(image1, with: image2, diffImagePath: diffPath)

        XCTAssertEqual(result.totalPixels, 8)
        XCTAssertEqual(result.differentPixels, 0)
        XCTAssertEqual(result.percentDifferent, 0)
        XCTAssertEqual(result.maxDifference, 0)
        let diff = try savedDiff()
        XCTAssertEqual(diff.width, 4)
        XCTAssertEqual(diff.height, 2)
        XCTAssertEqual(diff.pixels, pixels)
    }

    func testEmptyImagesHaveNoDifference() {
        let result = iTermImageComparison.compare(NSImage(size: .zero),
                                                  with: NSImage(size: .zero),
                                                  diffImagePath: nil)

        XCTAssertEqual(result.totalPixels, 0)
        XCTAssertEqual(result.differentPixels, 0)
        XCTAssertEqual(result.percentDifferent, 0)
        XCTAssertEqual(result.maxDifference, 0)
        XCTAssertEqual(result.variance, 0)
        XCTAssertFalse(result.diffImageWriteFailed)
    }

    func testFailureToSaveOnlyTheDiffImage() throws {
        let image1 = try makeImage([.gray(0), .gray(0)], width: 2)
        let image2 = try makeImage([.gray(0), .gray(255)], width: 2)
        // A directory in the way of the diff image makes saving it fail.
        try FileManager.default.createDirectory(atPath: diffPath, withIntermediateDirectories: true)

        let result = iTermImageComparison.compare(image1, with: image2, diffImagePath: diffPath)

        XCTAssertTrue(result.diffImageWriteFailed)
        XCTAssertEqual(result.totalPixels, 2)
        XCTAssertEqual(result.differentPixels, 1)
        XCTAssertEqual(result.percentDifferent, 50)
    }
}
