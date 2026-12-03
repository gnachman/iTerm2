//
//  TemporaryNumberAllocator.swift
//  iTerm
//
//  Created by George Nachman on 12/26/13.
//
//

import Foundation

// Hands out the smallest non-negative number not currently allocated, and
// takes numbers back when they are freed. It has no lock, so each instance
// must be used from one thread.
@objc(TemporaryNumberAllocator)
class TemporaryNumberAllocator: NSObject {
    private static let shared = TemporaryNumberAllocator()

    private var numbers = Set<Int32>()

    @objc
    class func sharedInstance() -> TemporaryNumberAllocator {
        return shared
    }

    @objc
    func allocateNumber() -> Int32 {
        var n: Int32 = 0
        while numbers.contains(n) {
            n = it_add(n, 1)
        }
        numbers.insert(n)
        return n
    }

    @objc
    func deallocateNumber(_ n: Int32) {
        numbers.remove(n)
    }
}
