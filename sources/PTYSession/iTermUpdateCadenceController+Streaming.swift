//
//  iTermUpdateCadenceController+Streaming.swift
//  iTerm2SharedARC
//
//  A session the companion app streams is being watched even when the Mac is
//  not showing it (a background tab, a covered window, a locked screen). The
//  stream sends a frame only when a cadence update finds new content, so the
//  session's cadence must keep up with the stream.
//

import Foundation

@objc
extension iTermUpdateCadenceController {
    /// The longest period between updates of a streamed session that is not idle (15 fps).
    @objc static let streamingMaximumInterval: TimeInterval = 1.0 / 15.0

    /// Returns `interval`, shortened to at most `streamingMaximumInterval` when the companion
    /// app is streaming the session.
    @objc(intervalCappedForStreaming:state:)
    static func intervalCapped(forStreaming interval: TimeInterval,
                               state: iTermUpdateCadenceState) -> TimeInterval {
        guard state.streaming.boolValue else {
            return interval
        }
        return min(interval, streamingMaximumInterval)
    }
}
