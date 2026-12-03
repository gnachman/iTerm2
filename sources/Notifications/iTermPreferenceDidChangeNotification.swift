//
//  iTermPreferenceDidChangeNotification.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/22/20.
//

import Foundation

// Posted when a global setting changes. It carries the setting's key and its
// new value, which is nil when the setting was removed.
@objc(iTermPreferenceDidChangeNotification)
class iTermPreferenceDidChangeNotification: iTermBaseNotification {
    @objc private(set) var key = ""
    @objc private(set) var value: AnyObject?

    @objc(notificationWithKey:value:)
    class func notification(key: String, value: AnyObject?) -> Self {
        let notification = self.init(private: ())
        notification.key = key
        notification.value = value
        return notification
    }

    @objc(subscribe:block:)
    class func subscribe(_ owner: NSObject,
                         block: @escaping (iTermPreferenceDidChangeNotification) -> Void) {
        internalSubscribe(owner) { object in
            // The base class delivers only the instance that was posted, and
            // only to subscriptions made through that instance's own class,
            // which is this class or a subclass of it, so the cast succeeds.
            guard let notification = object as? iTermPreferenceDidChangeNotification else {
                it_betaAssert(false, "Expected an iTermPreferenceDidChangeNotification but got \(object)")
                return
            }
            block(notification)
        }
    }

    required override init(private: Void) {
        super.init(private: ())
    }
}
