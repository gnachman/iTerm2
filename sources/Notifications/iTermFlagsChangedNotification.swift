//
//  iTermFlagsChangedNotification.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/22/20.
//

import AppKit

// Posted by iTermApplication for each flags-changed event, that is, when a
// modifier key goes down or up. It carries the event.
@objc(iTermFlagsChangedNotification)
class iTermFlagsChangedNotification: iTermBaseNotification {
    @objc private(set) var event: NSEvent

    @objc(notificationWithEvent:)
    class func notification(event: NSEvent) -> Self {
        return self.init(event: event)
    }

    @objc(subscribe:block:)
    class func subscribe(_ owner: NSObject,
                         block: @escaping (iTermFlagsChangedNotification) -> Void) {
        internalSubscribe(owner) { object in
            // The base class delivers only the instance that was posted, and
            // only to subscriptions made through that instance's own class,
            // which is this class or a subclass of it, so the cast succeeds.
            guard let notification = object as? iTermFlagsChangedNotification else {
                it_betaAssert(false, "Expected an iTermFlagsChangedNotification but got \(object)")
                return
            }
            block(notification)
        }
    }

    required init(event: NSEvent) {
        self.event = event
        super.init(private: ())
    }
}
