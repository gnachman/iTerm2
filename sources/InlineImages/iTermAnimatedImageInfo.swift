//
//  iTermAnimatedImageInfo.swift
//  iTerm2
//
//  Created by George Nachman on 5/11/15.
//
//

import AppKit

/// Breaks out the frames of an animated GIF. A helper for iTermImageInfo.
///
/// The animation starts when the object is created and repeats with a
/// period equal to the image's last delay. The image's delays are
/// cumulative: delays[i] is the time after the start of a period at which
/// frame i stops being shown.
///
/// An instance is not thread-safe. Its owner, iTermImageInfo, calls it from
/// the main thread and from the Metal renderer's queue. Every call that
/// reads or changes the paused state or the remembered frame is made while
/// holding the owner's `@synchronized` lock. `imageForFrame(_:)` reads only
/// state fixed at creation, so it is safe without the lock. Any other
/// caller must serialize its calls on one instance the same way.
@objc(iTermAnimatedImageInfo)
final class iTermAnimatedImageInfo: NSObject {
    private let image: iTermImage

    /// The image's cumulative delays, copied when this object is created.
    /// Nothing changes an iTermImage's delays once it has been decoded.
    private let delays: [Double]

    /// The length of one period of the animation: the last delay.
    private let maxDelay: TimeInterval

    /// The time this object was created, when the animation starts.
    private let creationTime: TimeInterval

    /// The frame most recently computed, which is the frame shown while
    /// the animation is paused.
    private var lastFrameNumber: Int32 = 0

    @objc var paused = false

    /// Returns nil when there is no image or the image is not animated,
    /// which is when it has no delays.
    @objc(initWithImage:)
    init?(image: iTermImage?) {
        // The delays are nil only for an image decoded from an archive
        // that lacked them, which is treated as an image with no delays.
        // Secure decoding and the decoder admit only NSNumber elements, so
        // the cast to [NSNumber] does not fail for a real image. Each number
        // is read with doubleValue because bridging an NSNumber to Double
        // fails for a number that a Double cannot represent exactly.
        guard let image,
              let delayNumbers = image.delays as? [NSNumber],
              !delayNumbers.isEmpty else {
            return nil
        }
        let delays = delayNumbers.map { $0.doubleValue }
        self.image = image
        self.delays = delays
        maxDelay = delays[delays.count - 1]
        creationTime = Date.timeIntervalSinceReferenceDate
        super.init()
    }

    /// Returns the frame to show at `timestamp`, a time interval since the
    /// reference date. While paused this is the frame most recently
    /// computed, or 0 if none was. A frame is shown up to and including its
    /// delay. A timestamp before the creation time gives frame 0, and so
    /// does any timestamp when the period is 0 or the timestamp is not
    /// finite, because the remainder is then NaN, which matches no delay.
    @objc(frameForTimestamp:)
    func frame(forTimestamp timestamp: TimeInterval) -> Int32 {
        if paused {
            return lastFrameNumber
        }
        let offset = timestamp - creationTime
        // truncatingRemainder has the sign of the dividend, so an offset
        // before the creation time stays negative and selects frame 0.
        let delay = offset.truncatingRemainder(dividingBy: maxDelay)
        // This runs once or twice per image run on every visible line of
        // each redraw. A while loop over indices is used instead of
        // firstIndex(where:) because in unoptimized builds the closure
        // made each call several times slower; optimized builds compile
        // both to the same loop.
        var index = 0
        let count = delays.count
        while index < count {
            if delays[index] >= delay {
                let frame = it_narrow(index, to: Int32.self)
                lastFrameNumber = frame
                return frame
            }
            index += 1
        }
        lastFrameNumber = 0
        return 0
    }

    /// The frame to show now. Prefer frame(forTimestamp:) for more
    /// predictable behavior.
    @objc var currentFrame: Int32 {
        if paused {
            return lastFrameNumber
        }
        return frame(forTimestamp: Date.timeIntervalSinceReferenceDate)
    }

    @objc var currentImage: NSImage? {
        return imageForFrame(currentFrame)
    }

    /// Returns the image of frame `frame`, which must be in range. The
    /// decoder fills an image's frames with NSImage objects only, so the
    /// result is nil only for an element of some other class.
    @objc(imageForFrame:)
    func imageForFrame(_ frame: Int32) -> NSImage? {
        // An iTermImage always has an images array; were it missing, there
        // would be no image to return.
        guard let images = image.images else {
            return nil
        }
        return images[numericCast(frame)] as? NSImage
    }
}
