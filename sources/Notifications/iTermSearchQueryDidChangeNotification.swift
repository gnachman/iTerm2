//
//  iTermSearchQueryDidChangeNotification.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/22/20.
//

import Foundation

// Posted when the shared find string may have changed. It carries the object
// that asked for the post, which is often nil (for example when a window
// becomes key or the search history is erased), and whether iTerm2 itself
// made the change rather than another app writing the find pasteboard.
@objc(iTermSearchQueryDidChangeNotification)
class iTermSearchQueryDidChangeNotification: iTermBaseNotification {
    @objc var sender: AnyObject?
    @objc var internallyGenerated = false

    @objc(notificationWithSender:internallyGenerated:)
    class func notification(sender: AnyObject?, internallyGenerated: Bool) -> Self {
        let notification = self.init(private: ())
        notification.sender = sender
        notification.internallyGenerated = internallyGenerated
        return notification
    }

    // The block receives the sender and the flag as they are when the
    // notification is delivered.
    @objc(subscribe:block:)
    class func subscribe(_ owner: NSObject,
                         block: @escaping (AnyObject?, Bool) -> Void) {
        internalSubscribe(owner) { object in
            // The base class delivers only the instance that was posted, and
            // only to subscriptions made through that instance's own class,
            // which is this class or a subclass of it, so the cast succeeds.
            guard let notification = object as? iTermSearchQueryDidChangeNotification else {
                it_betaAssert(false, "Expected an iTermSearchQueryDidChangeNotification but got \(object)")
                return
            }
            block(notification.sender, notification.internallyGenerated)
        }
    }

    required override init(private: Void) {
        super.init(private: ())
    }
}
