//
//  iTermCachingFileManager.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/19.
//

import Foundation

/// A file manager that remembers each answer of -fileExistsAtPath: for ten
/// seconds of time since boot, so that semantic history can test many
/// candidate paths without asking the file system about each one every time.
/// Only -fileExistsAtPath: is cached; every other method, including the
/// variant that also reports whether the path is a directory, asks the file
/// system.
@objc(iTermCachingFileManager)
class iTermCachingFileManager: FileManager {
    /// One remembered answer and the time since boot at which it stops being
    /// used.
    private final class Entry {
        private static let timeToLive: TimeInterval = 10

        let exists: Bool
        let expiration: TimeInterval

        init(exists: Bool) {
            self.exists = exists
            expiration = NSDate.it_timeSinceBoot() + Self.timeToLive
        }

        var isValid: Bool {
            NSDate.it_timeSinceBoot() < expiration
        }
    }

    // The shared instance is made by whichever class receives
    // +cachingFileManager first, which may be a subclass, and every later
    // receiver gets that same instance. A static let cannot depend on the
    // receiver, so the instance is made under a lock instead.
    private static let sharedInstanceLock = NSLock()
    private static var sharedInstance: iTermCachingFileManager?

    // NSCache is safe to use from several threads without a lock. Once it
    // holds more than 1000 answers it drops some of them; NSCache decides
    // which.
    private let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 1000
        return cache
    }()

    @objc(cachingFileManager)
    class func cachingFileManager() -> iTermCachingFileManager {
        sharedInstanceLock.withLock {
            if let sharedInstance {
                return sharedInstance
            }
            let instance = self.init()
            sharedInstance = instance
            return instance
        }
    }

    required override init() {
        super.init()
    }

    // An Objective-C caller may pass nil, which arrives here as the empty
    // string. Nothing exists at the empty path, so the answer is false,
    // the same answer the file system gives for nil.
    override func fileExists(atPath path: String) -> Bool {
        let key = path as NSString
        if let entry = cache.object(forKey: key), entry.isValid {
            return entry.exists
        }
        let exists = super.fileExists(atPath: path)
        cache.setObject(Entry(exists: exists), forKey: key)
        return exists
    }
}
