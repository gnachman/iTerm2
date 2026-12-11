//
//  iTermTabTitleFrameFingerprint.swift
//  iTerm2
//

import Foundation

/// A compact fingerprint of the visible screen's background-color layout, used to decide when a session's
/// task has changed enough to regenerate its AI tab title. Background color is the signal that matters: a
/// program's chrome (a status bar, a tmux bar, htop's meters, a selection, a diff highlight) paints
/// characteristic backgrounds. That layout does not move with the things that churn constantly, such as
/// typed text, a moving cursor or a ticking clock, but it changes decisively when you switch programs or
/// modes. So comparing this fingerprint over time detects that the task changed without firing on ordinary
/// work. Diffing the text cannot do that, because cursor positions and clocks sit inside rows that are
/// otherwise stable.
@objc(iTermTabTitleFrameFingerprint)
class iTermTabTitleFrameFingerprint: NSObject {
    /// Histogram of background colors over the visible grid: the bucket key of a color, then the number of
    /// cells in that bucket. Compare two histograms (normalized L1 distance) to decide whether the frame
    /// changed.
    @objc(backgroundHistogramForScreen:)
    class func backgroundHistogram(for screen: VT100Screen) -> [NSNumber: NSNumber] {
        it_betaAssert(Thread.isMainThread, "The screen's state belongs to the main thread")
        // Counting in native integers creates two NSNumbers per color instead of several per cell. A grid
        // has thousands of cells but only a handful of different backgrounds.
        var counts = [UInt32: Int]()
        for lineNumber in screen.numberOfScrollbackLines()..<screen.numberOfLines() {
            let line = screen.screenCharArray(forLine: lineNumber)
            // The pointer to the cells does not keep the object they came from alive.
            withExtendedLifetime(line) {
                // SWIFT-MIGRATION-SHIM: ScreenCharArray, still in Objective-C, exposes its cells only as a C pointer.
                for cell in UnsafeBufferPointer(start: line.line, count: numericCast(line.length)) {
                    counts[bucketKey(for: cell), default: 0] += 1
                }
            }
        }
        return Dictionary(uniqueKeysWithValues: counts.map { key, count in
            (NSNumber(value: key), NSNumber(value: count))
        })
    }

    /// The histogram bucket key for a single cell. Exposed for testing. When `isImage` is true the color
    /// arguments are ignored and the result is `imageBucketKey()`. Otherwise `bgGreen` and `bgBlue` matter
    /// only in 24-bit color.
    @objc(histogramKeyForImage:backgroundColorMode:backgroundColor:bgGreen:bgBlue:)
    class func histogramKey(forImage isImage: Bool,
                            backgroundColorMode mode: Int32,
                            backgroundColor: Int32,
                            bgGreen: Int32,
                            bgBlue: Int32) -> UInt32 {
        if isImage {
            return imageBucketKey()
        }
        // Only the bits of the arguments matter, because they are packed into the key.
        return bucketKey(mode: UInt32(bitPattern: mode),
                         red: UInt32(bitPattern: backgroundColor),
                         green: UInt32(bitPattern: bgGreen),
                         blue: UInt32(bitPattern: bgBlue))
    }

    /// The reserved histogram bucket that every image cell maps to. Callers comparing two histograms may
    /// drop it so that an inline image that grows or streams in does not count as a task change.
    ///
    /// It cannot collide with a color's key, whose top byte is the color mode, a tiny enum that never
    /// reaches 0xFF.
    @objc class func imageBucketKey() -> UInt32 {
        return 0xFFFFFFFE
    }

    private class func bucketKey(for cell: screen_char_t) -> UInt32 {
        if cell.image != 0 {
            // The color fields of an image cell say which part of the image it shows, so they change from
            // frame to frame as an inline image or an animation redraws. With one bucket for all image
            // cells, an image contributes the same amount wherever its parts are. Otherwise the histogram
            // would move with every frame, and the session would be given a new title every few seconds
            // although the task had not changed.
            return imageBucketKey()
        }
        if cell.inverse != 0 {
            // The terminal exchanged the two colors when it wrote this cell in reverse video, so the
            // foreground fields hold the background color that the program had chosen.
            return bucketKey(mode: cell.foregroundColorMode,
                             red: cell.foregroundColor,
                             green: cell.fgGreen,
                             blue: cell.fgBlue)
        }
        return bucketKey(mode: cell.backgroundColorMode,
                         red: cell.backgroundColor,
                         green: cell.bgGreen,
                         blue: cell.bgBlue)
    }

    /// The key includes the mode so that colors from different color spaces do not collide. `red` is the
    /// index of the color except in 24-bit color.
    private class func bucketKey(mode: UInt32, red: UInt32, green: UInt32, blue: UInt32) -> UInt32 {
        // These shifts drop the bits that do not fit in the key.
        let modeAndRed = (mode &<< 24) | (red &<< 16)
        guard mode == ColorMode24bit.rawValue else {
            // Green and blue mean nothing in the other modes and may hold anything. Including them would
            // put backgrounds that look the same in different buckets. BackgroundColorsEqual() in
            // ScreenChar.h ignores them too.
            return modeAndRed
        }
        return modeAndRed | (green &<< 8) | blue
    }
}
