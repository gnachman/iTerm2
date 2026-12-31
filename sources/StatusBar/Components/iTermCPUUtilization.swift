//
//  iTermCPUUtilization.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/19/18.
//

import Foundation

// The design:
//
// Source publisher:                  iTermCPUUtilization:  Router:            Consumer:
// One per data source                One per session       One per session    One per data sink
//
// [Local publisher singleton] -----> [forwards] --------> router ----------> consumer
//                              \                                  `--------> consumer
//                               `--> [forwards] --------> router ----------> consumer
//                                                                 `--------> consumer
// [example1.com publisher] --------> [forwards] --------> router ----------> consumer
//                                                                 `--------> consumer
// [example2.com publisher] --------> [forwards] --------> router ----------> consumer
//                                                                 `--------> consumer

/// One session's view of CPU utilization. It subscribes to a source
/// publisher (this machine's, or a remote host's for an ssh session) and
/// forwards each value to the session's own subscribers, so that the
/// session can switch sources without its subscribers noticing.
@objc(iTermCPUUtilization)
class iTermCPUUtilization: NSObject {
    // Each session's instance, by session ID.
    private static var sessionInstances = [String: iTermCPUUtilization]()

    private var publisherStorage: iTermPublisher<NSNumber>

    // Forwards each value from the source to this instance's subscribers.
    private let router: iTermPublisher<NSNumber>

    /// The values the source has published, oldest first.
    @objc var samples: [NSNumber]? {
        publisherStorage.historicalValues
    }

    /// The source of values. Setting a different one unsubscribes from the
    /// old source and subscribes to the new one.
    @objc var publisher: iTermPublisher<NSNumber> {
        get {
            publisherStorage
        }
        set {
            if newValue === publisherStorage {
                return
            }
            publisherStorage.removeSubscriber(self)
            publisherStorage = newValue
            subscribe(to: newValue)
        }
    }

    /// Returns the session's instance, making one on this machine's
    /// publisher the first time a session asks. A nil ID has no instance.
    @objc(instanceForSessionID:)
    @discardableResult
    static func instance(forSessionID sessionID: String?) -> iTermCPUUtilization? {
        guard let sessionID else {
            return nil
        }
        if let instance = sessionInstances[sessionID] {
            return instance
        }
        let instance = iTermCPUUtilization(publisher: iTermLocalCPUUtilizationPublisher.sharedInstance())
        setInstance(instance, forSessionID: sessionID)
        return instance
    }

    /// Registers `instance` for the session, replacing any earlier one, or
    /// removes the session's instance when `instance` is nil.
    @objc(setInstance:forSessionID:)
    static func setInstance(_ instance: iTermCPUUtilization?, forSessionID sessionID: String) {
        if let instance {
            sessionInstances[sessionID] = instance
        } else {
            sessionInstances.removeValue(forKey: sessionID)
        }
    }

    @objc(initWithPublisher:)
    init(publisher: iTermPublisher<NSNumber>) {
        router = iTermPublisher<NSNumber>(capacity: publisher.capacity)
        publisherStorage = publisher
        super.init()
        subscribe(to: publisher)
    }

    override convenience init() {
        self.init(publisher: iTermLocalCPUUtilizationPublisher.sharedInstance())
    }

    // The source keeps this closure until the subscription ends, when the
    // publisher is replaced or after this instance is deallocated. A strong
    // capture would keep this instance alive for as long as the source
    // lives, which for this machine's source is the whole run. The closure
    // passes each value from the source to the router.
    private func subscribe(to publisher: iTermPublisher<NSNumber>) {
        publisher.addSubscriber(self) { [weak self] payload in
            self?.router.publish(payload)
        }
    }

    /// Calls `block` with each value the source publishes from now on, for
    /// as long as `subscriber` lives, and at once with the source's last
    /// value if it has one.
    @objc(addSubscriber:block:)
    func addSubscriber(_ subscriber: Any, block: @escaping (Double) -> Void) {
        router.addSubscriber(subscriber) { payload in
            block(payload.doubleValue)
        }
        if let last = publisherStorage.historicalValues?.last {
            block(last.doubleValue)
        }
    }
}
