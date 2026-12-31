//
//  iTermHiddenRedrawLimiter.swift
//  iTerm2SharedARC
//

import AppKit

/// Caps how often a session redraws while its window is hidden (see iTermWindowVisibility),
/// without losing any request.
///
/// A hidden window can still be on screen: Mission Control, Stage Manager, Dock thumbnails and
/// screen sharing show windows that count as occluded, and during a Space-switch slide or a
/// deminiaturize animation the window is shown before NSWindowDidChangeOcclusionStateNotification
/// arrives. So a hidden window keeps drawing, but at most once per `minimumInterval`, and this adds
/// at most that much lag to its content.
///
/// The first request draws at once. Requests that come within `minimumInterval` of the last draw
/// are merged into one draw when the interval has passed. An empty rect means the whole view, as
/// in -[PTYSession textViewNeedsDisplayInRect:], and wins over any other rect when merged.
@objc(iTermHiddenRedrawLimiter)
final class HiddenRedrawLimiter: NSObject {
    /// Draws the given rect now; an empty rect means the whole view. Called on the main queue.
    @objc var draw: ((NSRect) -> Void)?

    /// The shortest time between two draws, the same as the background update cadence
    /// (kBackgroundUpdateCadence in iTermUpdateCadenceController.m).
    let minimumInterval: TimeInterval

    /// The rect waiting to be drawn when the interval has passed, or nil when none is.
    private(set) var pendingRect: NSRect?

    /// The time on `clock` of the last draw made for a request, or nil before the first.
    private var lastDraw: TimeInterval?
    private let clock: () -> TimeInterval
    /// Sets the one wake-up to come after the given delay, replacing any earlier one. When it
    /// comes, wakeDidFire() must be called. nil to use `timer`.
    private let setWakeOverride: ((TimeInterval) -> Void)?
    /// Made on the first wake-up, since most sessions are never in a hidden window.
    private var timer: DispatchSourceTimer?

    @objc override convenience init() {
        self.init(minimumInterval: 1)
    }

    /// Uses the real clock and a timer on the main queue.
    convenience init(minimumInterval: TimeInterval) {
        self.init(minimumInterval: minimumInterval,
                  clock: { ProcessInfo.processInfo.systemUptime },
                  setWakeOverride: nil)
    }

    /// Tests pass their own clock and a `setWake` that lets them call wakeDidFire() when they
    /// choose, instead of waiting on real time.
    convenience init(minimumInterval: TimeInterval,
                     clock: @escaping () -> TimeInterval,
                     setWake: @escaping (TimeInterval) -> Void) {
        self.init(minimumInterval: minimumInterval, clock: clock, setWakeOverride: setWake)
    }

    private init(minimumInterval: TimeInterval,
                 clock: @escaping () -> TimeInterval,
                 setWakeOverride: ((TimeInterval) -> Void)?) {
        self.minimumInterval = minimumInterval
        self.clock = clock
        self.setWakeOverride = setWakeOverride
    }

    deinit {
        timer?.cancel()
    }

    private func setWake(_ delay: TimeInterval) {
        if let setWakeOverride {
            setWakeOverride(delay)
            return
        }
        let timer = self.timer ?? makeTimer()
        // As the cadence timer does for slow cadences, allow 10% of the period so the system can
        // combine timer wake-ups. The draw is never early.
        let leeway = DispatchTimeInterval.microseconds(Int(min(delay * 0.1, 1) * 1_000_000))
        timer.schedule(deadline: .now() + delay, leeway: leeway)
    }

    private func makeTimer() -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler { [weak self] in
            self?.wakeDidFire()
        }
        timer.activate()
        self.timer = timer
        return timer
    }

    /// For a hidden window: draws `rect` now if the last draw was at least `minimumInterval` ago,
    /// and otherwise adds it to the draw that comes when the interval has passed.
    @objc(requestRedrawInRect:)
    func requestRedraw(in rect: NSRect) {
        if let pendingRect {
            self.pendingRect = Self.merged(pendingRect, rect)
            return
        }
        let now = clock()
        if let lastDraw, now - lastDraw < minimumInterval {
            pendingRect = rect
            setWake(lastDraw + minimumInterval - now)
            return
        }
        lastDraw = now
        draw?(rect)
    }

    /// For a window that shows its content: draws `rect` now, together with any pending rect,
    /// which is then no longer drawn later.
    @objc(drawNowInRect:)
    func drawNow(in rect: NSRect) {
        guard let pendingRect else {
            draw?(rect)
            return
        }
        self.pendingRect = nil
        draw?(Self.merged(pendingRect, rect))
    }

    func wakeDidFire() {
        guard let rect = pendingRect else {
            // drawNow(in:) already drew it.
            return
        }
        pendingRect = nil
        lastDraw = clock()
        draw?(rect)
    }

    /// The union of two rects, where an empty rect means the whole view.
    static func merged(_ a: NSRect, _ b: NSRect) -> NSRect {
        if NSIsEmptyRect(a) || NSIsEmptyRect(b) {
            return .zero
        }
        return a.union(b)
    }
}
