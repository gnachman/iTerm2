//
//  iTermImageComparison.swift
//  iTerm2SharedARC
//

import AppKit

struct iTermImageComparisonResult {
    var percentDifferent = 0.0
    var maxDifference = 0.0
    var variance = 0.0
    var totalPixels: UInt = 0
    var differentPixels: UInt = 0
    /// True if a diff image path was given and the diff image could not be saved there.
    var diffImageWriteFailed = false
}

@objc(iTermImageComparison)
class iTermImageComparison: NSObject {
    /// A pixel counts as different when its brightness differs by more than this. It is above the
    /// noise floor from GPU dithering (+/-1 per component) and color space conversion.
    private static let threshold = 0.05

    /// Compares two images by perceived brightness. If `diffPath` is not nil, saves a PNG there
    /// with one pixel for each pair of pixels compared: red for the amount of difference and green
    /// for the amount of similarity, or gray where the two pixels have the same brightness.
    ///
    /// Images with different numbers of pixels are reported as completely different, and no diff
    /// image is saved.
    class func compare(_ image1: NSImage,
                       with image2: NSImage,
                       diffImagePath diffPath: String?) -> iTermImageComparisonResult {
        var result = iTermImageComparisonResult()

        // Four bytes per pixel: red, green, blue and alpha.
        let bytes1 = [UInt8](image1.rawPixelsInRGBColorSpace())
        let bytes2 = [UInt8](image2.rawPixelsInRGBColorSpace())
        guard bytes1.count == bytes2.count else {
            result.percentDifferent = 100
            result.maxDifference = 1
            return result
        }

        let pixelCount = bytes1.count / 4
        var sumOfSquares = 0.0
        var sum = 0.0
        // Three bytes per pixel: red, green and blue.
        var diffBytes = [UInt8]()
        if diffPath != nil {
            // bounded-by-guard: pixelCount * 3 is at most bytes1.count, the size of an array in memory.
            diffBytes.reserveCapacity(pixelCount * 3)
        }

        for i in stride(from: 0, to: bytes1.count, by: 4) {
            let brightness1 = brightness(ofPixelAt: i, in: bytes1)
            let brightness2 = brightness(ofPixelAt: i, in: bytes2)
            let difference = abs(brightness1 - brightness2)

            if diffPath != nil {
                if difference > 0 {
                    diffBytes.append(it_floatToInteger(difference * 255, to: UInt8.self))
                    diffBytes.append(it_floatToInteger((1 - difference) * 255, to: UInt8.self))
                    diffBytes.append(0)
                } else {
                    // This fits in a byte even for white, whose brightness is computed as
                    // slightly less than 1 because of rounding.
                    let gray = it_floatToInteger((brightness1 + brightness2) * 128, to: UInt8.self)
                    diffBytes.append(gray)
                    diffBytes.append(gray)
                    diffBytes.append(gray)
                }
            }

            // addProduct, and addingProduct below, round once, after the addition. So the variance
            // does not depend on whether the compiler fuses a multiplication with an addition.
            sumOfSquares.addProduct(difference, difference)
            sum += difference
            result.maxDifference = max(result.maxDifference, difference)
            if difference > threshold {
                result.differentPixels += 1
            }
        }

        result.totalPixels = numericCast(pixelCount)
        if pixelCount > 0 {
            let divisor = Double(pixelCount)
            let mean = sum / divisor
            result.percentDifferent = 100 * Double(result.differentPixels) / divisor
            result.variance = (sumOfSquares / divisor).addingProduct(-mean, mean)
        }

        if let diffPath {
            let diffImage = NSImage(rawData: Data(diffBytes),
                                    size: image1.size,
                                    scaledSize: image1.size,
                                    bitsPerSample: 8,
                                    samplesPerPixel: 3,
                                    hasAlpha: false,
                                    colorSpaceName: NSColorSpaceName.calibratedRGB.rawValue)
            result.diffImageWriteFailed = !diffImage.saveAsPNG(to: diffPath)
        }
        return result
    }

    private class func brightness(ofPixelAt offset: Int, in bytes: [UInt8]) -> CGFloat {
        return PerceivedBrightness(CGFloat(bytes[offset]) / 255,
                                   CGFloat(bytes[offset + 1]) / 255,
                                   CGFloat(bytes[offset + 2]) / 255)
    }
}
