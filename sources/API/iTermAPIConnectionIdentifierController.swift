//
//  iTermAPIConnectionIdentifierController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/20/18.
//

import Foundation

// Gives each API connection key a short identifier: the decimal string of a
// counter that starts at 0 and goes up by one for each key not seen before.
// A key seen before gets the identifier it got the first time.
@objc(iTermAPIConnectionIdentifierController)
class iTermAPIConnectionIdentifierController: NSObject {
    private static let shared = iTermAPIConnectionIdentifierController()

    // Keys are NSStrings so that they compare code unit by code unit, as
    // NSDictionary does; a Swift String key would treat canonically
    // equivalent keys as one.
    private let map = NSMutableDictionary()
    private var nextIdentifier = 0

    @objc(sharedInstance)
    class func sharedInstance() -> iTermAPIConnectionIdentifierController {
        return shared
    }

    // Callers run on several queues (the main thread, the API server's
    // private queue, and the it2-over-ssh background queue), so this
    // read-modify-write is serialized; otherwise concurrent calls could
    // corrupt the map or hand two connections the same identifier.
    @objc(identifierForKey:)
    func identifier(forKey key: String?) -> Any? {
        guard let key else {
            it_fatalError("identifierForKey: was given a nil key")
        }
        let nsKey = key as NSString
        do {
            let lock: AnyObject = self
            objc_sync_enter(lock)
            defer { objc_sync_exit(lock) }
            if let identifier = map[nsKey] {
                return identifier
            }
            let identifier = String(nextIdentifier) as NSString
            map[nsKey] = identifier
            nextIdentifier = it_add(nextIdentifier, 1)
            return identifier
        }
    }
}
