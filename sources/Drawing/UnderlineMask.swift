//
//  UnderlineMask.swift
//  iTerm2SharedARC
//
//  Makes the gaps the legacy renderer leaves in an underline around descenders. Text is drawn once,
//  just as it is displayed, into a bitmap that records only its coverage. Each pixel of the
//  underline is then dimmed by the greatest coverage found at 15 points around it. This is what
//  iTermUnderlineCompositeFragmentShader does, so both renderers leave the same gaps.
//

import Foundation

@objc(iTermUnderlineMask)
final class UnderlineMask: NSObject {
    // Draw text here, in points, with the origin at the top left. Only the coverage is kept; colors are ignored.
    @objc let context: CGContext
    private let scale: Int

    // `size` is in points.
    @objc(initWithSize:scale:)
    init?(size: NSSize, scale: Int) {
        let width = Int(size.width * CGFloat(scale))
        let height = Int(size.height * CGFloat(scale))
        guard width > 0,
              height > 0,
              let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else {
            DLog("Failed to create a \(width)x\(height) underline mask")
            return nil
        }
        // Flip it like the view. Glyphs drawn upside down would be antialiased differently.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        self.context = context
        self.scale = scale
        super.init()
    }

    // An image to clip the underline to: white where it is unobstructed and black in the gaps. It is
    // upside down because that is how CGContextClipToMask draws an image in a flipped view.
    @objc func clippingImage() -> CGImage? {
        context.flush()
        guard let data = context.data else {
            return nil
        }
        let width = context.width
        let height = context.height
        let coverage = UnsafeRawBufferPointer(start: data, count: context.bytesPerRow * height)
        let bytes = Self.clippingBytes(coverage: coverage,
                                       width: width,
                                       height: height,
                                       bytesPerRow: context.bytesPerRow,
                                       scale: scale)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else {
            return nil
        }
        return CGImage(width: width,
                       height: height,
                       bitsPerComponent: 8,
                       bitsPerPixel: 8,
                       bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider,
                       decode: nil,
                       shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    // The shader samples at -1, -0.5, 0, 0.5, and 1 points horizontally and -1, 0, and 1 points
    // vertically. At 2x those are whole pixels. At 1x a half point sample is the average of two
    // pixels that are also sampled, so it can't be the maximum. Either way that is every column
    // within a point and three rows. The result's rows are in the opposite order.
    static func clippingBytes(coverage: UnsafeRawBufferPointer,
                              width: Int,
                              height: Int,
                              bytesPerRow: Int,
                              scale: Int) -> [UInt8] {
        // The greatest coverage in the three rows, then the greatest of those in nearby columns.
        var columnMax = [UInt8](repeating: 0, count: width)
        return [UInt8](unsafeUninitializedCapacity: width * height) { output, initializedCount in
            columnMax.withUnsafeMutableBufferPointer { columnMax in
                for y in 0..<height {
                    let row = y * bytesPerRow
                    let above = max(0, y - scale) * bytesPerRow
                    let below = min(height - 1, y + scale) * bytesPerRow
                    var rowMax = UInt8(0)
                    for x in 0..<width {
                        let value = max(coverage[row + x], coverage[above + x], coverage[below + x])
                        columnMax[x] = value
                        rowMax = max(rowMax, value)
                    }
                    let outputRow = (height - 1 - y) * width
                    if rowMax == 0 {
                        // Most rows have no text.
                        for x in 0..<width {
                            output[outputRow + x] = 255
                        }
                        continue
                    }
                    // One pass over the row per sampled column is easy for the compiler to vectorize,
                    // unlike a loop over the samples for each pixel.
                    let rowOutput = output.baseAddress! + outputRow
                    for x in 0..<width {
                        rowOutput[x] = columnMax[x]
                    }
                    for distance in stride(from: 1, through: min(scale, width - 1), by: 1) {
                        for x in 0..<(width - distance) {
                            rowOutput[x] = max(rowOutput[x], columnMax[x + distance])
                        }
                        for x in distance..<width {
                            rowOutput[x] = max(rowOutput[x], columnMax[x - distance])
                        }
                    }
                    for x in 0..<width {
                        rowOutput[x] = 255 - rowOutput[x]
                    }
                }
            }
            initializedCount = width * height
        }
    }
}
