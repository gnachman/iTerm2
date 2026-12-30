//
//  DefaultAppLookupCoordinator.swift
//  pidinfo
//
//  Schedules pidinfo's default-app lookups (issue 13327). Compiled into pidinfo, which does the
//  lookups, and into iTerm2SharedARC so tests can drive it.
//

import Foundation

// The app asks on every ⌘-hover over a file URL. For a file URL LaunchServices reads the file's
// extended attributes, so on a hung network mount each lookup strands a thread until pidinfo
// runs out and restarts. Sliding the pointer down a listing of files on a dead share would burn
// them quickly, so lookups are scheduled like this:
//
// - There is the lookup in progress and the latest request waiting to start. A new request
//   replaces the waiting one, whose replies get nil: the hover that sent it has moved on.
// - A request for a URL already being looked up, or already waiting, shares that lookup. Each
//   mouse move over a link asks again.
// - The waiting request starts when the lookup in progress returns, or once that lookup has run
//   for `minimumInterval`, whichever is first. A healthy lookup takes milliseconds; a hung one
//   then strands at most one thread per interval.
@objc(iTermDefaultAppLookupCoordinator)
public final class DefaultAppLookupCoordinator: NSObject {
    public typealias Reply = (URL?) -> Void
    // Performs the lookup of the URL, then calls finishLookup(token:) and
    // answerReplies(for:with:).
    public typealias StartLookup = (URL, Int) -> Void
    public typealias Schedule = (TimeInterval, @escaping () -> Void) -> Void

    private struct Waiting {
        var url: URL
        var replies: [Reply]
    }

    private let minimumInterval: TimeInterval
    private let clock: () -> TimeInterval
    private let schedule: Schedule
    private let startLookup: StartLookup
    private let lock = NSLock()
    // Replies for each lookup that has started and hasn't been answered.
    private var replies = [URL: [Reply]]()
    private var waiting: Waiting?
    private var nextToken = 1
    private var currentToken = 0
    private var currentStart: TimeInterval = 0
    private var currentIsRunning = false
    private var timerIsScheduled = false

    // `schedule` runs a block after a delay; `startLookup` is called without the lock held.
    public init(minimumInterval: TimeInterval,
                clock: @escaping () -> TimeInterval,
                schedule: @escaping Schedule,
                startLookup: @escaping StartLookup) {
        self.minimumInterval = minimumInterval
        self.clock = clock
        self.schedule = schedule
        self.startLookup = startLookup
    }

    @objc(initWithStartLookup:)
    public convenience init(startLookup: @escaping StartLookup) {
        self.init(minimumInterval: 1,
                  clock: { ProcessInfo.processInfo.systemUptime },
                  schedule: { delay, block in
                      DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: block)
                  },
                  startLookup: startLookup)
    }

    @objc(requestLookupForURL:reply:)
    public func requestLookup(for url: URL, reply: @escaping Reply) {
        lock.lock()
        if replies[url] != nil {
            replies[url]?.append(reply)
            lock.unlock()
            return
        }
        if waiting?.url == url {
            waiting?.replies.append(reply)
            lock.unlock()
            return
        }
        let superseded = waiting?.replies ?? []
        waiting = Waiting(url: url, replies: [reply])
        let start = startWaitingIfAllowed()
        lock.unlock()
        for reply in superseded {
            reply(nil)
        }
        start?()
    }

    // Call when the lookup started with `token` returns, even if it was given up on.
    @objc(finishLookupWithToken:)
    public func finishLookup(token: Int) {
        lock.lock()
        if token == currentToken {
            currentIsRunning = false
        }
        let start = startWaitingIfAllowed()
        lock.unlock()
        start?()
    }

    // Answers every reply waiting for the lookup of `url` with `appURL`. Call it when the lookup
    // returns or is given up on; a later request then starts a new lookup.
    @objc(answerRepliesForURL:withAppURL:)
    public func answerReplies(for url: URL, with appURL: URL?) {
        lock.lock()
        let answered = replies.removeValue(forKey: url) ?? []
        lock.unlock()
        for reply in answered {
            reply(appURL)
        }
    }

    // Call with the lock held. Promotes the waiting request to the lookup in progress if it may
    // start now and returns the block that starts it, to call after unlocking. Otherwise makes
    // sure a timer will try again when it may.
    private func startWaitingIfAllowed() -> (() -> Void)? {
        guard let next = waiting else {
            return nil
        }
        let now = clock()
        let age = now - currentStart
        if currentIsRunning && age < minimumInterval {
            if !timerIsScheduled {
                timerIsScheduled = true
                schedule(minimumInterval - age) { [weak self] in
                    self?.timerFired()
                }
            }
            return nil
        }
        waiting = nil
        let token = nextToken
        nextToken += 1
        currentToken = token
        currentStart = now
        currentIsRunning = true
        replies[next.url] = next.replies
        let startLookup = self.startLookup
        return { startLookup(next.url, token) }
    }

    private func timerFired() {
        lock.lock()
        timerIsScheduled = false
        let start = startWaitingIfAllowed()
        lock.unlock()
        start?()
    }
}
