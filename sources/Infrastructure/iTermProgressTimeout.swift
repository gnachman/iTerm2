//
//  iTermProgressTimeout.swift
//  iTerm2
//

import Foundation

/// Gives up on a long-running job only when it stops making progress. Each time the progress
/// notification is posted the clock restarts, so a job that is slow but steady is never cut
/// short, while one that stalls still times out after `interval`. The handler runs at most once.
/// Use it only on the main thread.
@objc(iTermProgressTimeout)
final class ProgressTimeout: NSObject {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    private let interval: TimeInterval
    private let scheduler: Scheduler
    private let now: () -> TimeInterval
    private let progressNotification: Notification.Name
    private let center: NotificationCenter
    private var observer: NSObjectProtocol?
    private var handler: (() -> Void)?
    private var lastProgress: TimeInterval = 0

    /// Checks run on the main queue.
    @objc
    convenience init(interval: TimeInterval,
                     progressNotification: Notification.Name,
                     handler: @escaping () -> Void) {
        self.init(interval: interval,
                  progressNotification: progressNotification,
                  center: .default,
                  now: { ProcessInfo.processInfo.systemUptime },
                  scheduler: { delay, block in
                      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
                  },
                  handler: handler)
    }

    init(interval: TimeInterval,
         progressNotification: Notification.Name,
         center: NotificationCenter,
         now: @escaping () -> TimeInterval,
         scheduler: @escaping Scheduler,
         handler: @escaping () -> Void) {
        self.interval = interval
        self.progressNotification = progressNotification
        self.center = center
        self.now = now
        self.scheduler = scheduler
        self.handler = handler
    }

    deinit {
        stopObserving()
    }

    /// Starts the clock and begins listening for progress.
    @objc
    func start() {
        it_assert(Thread.isMainThread)
        guard handler != nil, observer == nil else {
            return
        }
        // Weak so that listening alone doesn't keep this alive.
        observer = center.addObserver(forName: progressNotification,
                                      object: nil,
                                      queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                self?.noteProgress()
            } else {
                DispatchQueue.main.async {
                    self?.noteProgress()
                }
            }
        }
        lastProgress = now()
        schedule(after: interval)
    }

    /// Prevents the handler from running, for example because the job finished.
    @objc
    func cancel() {
        it_assert(Thread.isMainThread)
        handler = nil
        stopObserving()
    }

    private func stopObserving() {
        if let observer {
            center.removeObserver(observer)
            self.observer = nil
        }
    }

    // Only records the time, so progress costs nothing. The one pending check notices it.
    private func noteProgress() {
        lastProgress = now()
    }

    private func schedule(after delay: TimeInterval) {
        scheduler(delay) { [self] in
            check()
        }
    }

    private func check() {
        guard let handler else {
            return
        }
        let remaining = lastProgress + interval - now()
        if remaining > 0 {
            schedule(after: remaining)
            return
        }
        cancel()
        handler()
    }
}
