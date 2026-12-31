//
//  MetalLineCacheLRUTests.swift
//  iTerm2
//

import AppKit
import CoreText
import XCTest
@testable import iTerm2SharedARC

// The Metal renderer keeps a static iTermUntypedLRUDictionary of CTLines built from attributed
// strings (iTermMetalPerFrameState.m). For each line it makes an iTermAttributedStringProxy of the
// line's attributed string, looks the proxy up with -objectForKey:, and on a miss creates the
// CTLine, inserts it with -addObjectWithKey:value:cost: at a cost of 1, and releases its own
// reference, so the dictionary is left as the line's only owner. These tests use the dictionary
// the same way: proxy keys, CTLine values, a cost of 1 for every entry, and lookups sent by
// selector so that the key and the result cross the Objective-C boundary as they do in the
// renderer.
final class MetalLineCacheLRUTests: XCTestCase {
    private func attributedString(_ text: String) -> NSAttributedString {
        return NSAttributedString(string: text,
                                  attributes: [.font: NSFont.systemFont(ofSize: 12)])
    }

    // iTermAttributedStringProxy is not visible to Swift, so it is made through the runtime with
    // the same class method the renderer calls.
    private func proxy(_ text: String) throws -> NSObject {
        // A class object answers NSObject's instance methods, so it can be sent a message by name.
        let proxyClass = try XCTUnwrap(NSClassFromString("iTermAttributedStringProxy") as AnyObject as? NSObjectProtocol)
        let made = proxyClass.perform(NSSelectorFromString("withAttributedString:"),
                                      with: attributedString(text))
        return try XCTUnwrap(made?.takeUnretainedValue() as? NSObject)
    }

    private func line(_ text: String) -> CTLine {
        return CTLineCreateWithAttributedString(attributedString(text))
    }

    // Sends -objectForKey:, the message the renderer sends for each line.
    private func lookUp(_ cache: UntypedLRUDictionary, _ key: NSObject) -> AnyObject? {
        return cache.perform(NSSelectorFromString("objectForKey:"), with: key)?.takeUnretainedValue()
    }

    func testLookingUpAMissingKeyFindsNothing() throws {
        let cache = UntypedLRUDictionary(maximumSize: 10000)
        cache.insert(key: try proxy("abc"), value: line("abc"), cost: 1)
        XCTAssertNil(lookUp(cache, try proxy("xyz")))
    }

    func testAnEqualProxyFindsTheInsertedLine() throws {
        let cache = UntypedLRUDictionary(maximumSize: 10000)
        let inserted = line("hello")
        cache.insert(key: try proxy("hello"), value: inserted, cost: 1)
        // A proxy made afresh from an equal string is the key the renderer has on its next frame.
        let found = lookUp(cache, try proxy("hello"))
        XCTAssertTrue(found === inserted, "the very line that was inserted is returned")
    }

    func testTheLeastRecentlyUsedLineIsEvictedFirst() throws {
        let cache = UntypedLRUDictionary(maximumSize: 2)
        cache.insert(key: try proxy("a"), value: line("a"), cost: 1)
        cache.insert(key: try proxy("b"), value: line("b"), cost: 1)
        // Looking "a" up makes "b" the least recently used entry.
        XCTAssertNotNil(lookUp(cache, try proxy("a")))
        cache.insert(key: try proxy("c"), value: line("c"), cost: 1)
        XCTAssertNil(lookUp(cache, try proxy("b")), "b was used least recently")
        XCTAssertNotNil(lookUp(cache, try proxy("a")))
        XCTAssertNotNil(lookUp(cache, try proxy("c")))
    }

    func testTheCacheHoldsAtMostItsMaximumSizeOfLines() throws {
        let maximumSize = 5
        let cache = UntypedLRUDictionary(maximumSize: maximumSize)
        for i in 0...maximumSize {
            cache.insert(key: try proxy("line \(i)"), value: line("line \(i)"), cost: 1)
        }
        XCTAssertNil(lookUp(cache, try proxy("line 0")), "one line more than the maximum evicts the oldest")
        for i in 1...maximumSize {
            XCTAssertNotNil(lookUp(cache, try proxy("line \(i)")), "line \(i) is still cached")
        }
    }

    // The renderer releases its own reference right after inserting, so the dictionary must keep
    // the line alive while the line is cached and let it go when the line is evicted. Each step
    // runs in its own autorelease pool so that no autoreleased reference outlives the step.
    func testTheCacheKeepsALineAliveUntilItIsEvicted() throws {
        let cache = UntypedLRUDictionary(maximumSize: 1)
        weak var weakLine: CTLine?
        try autoreleasepool {
            let first = line("first")
            weakLine = first
            cache.insert(key: try proxy("first"), value: first, cost: 1)
        }
        XCTAssertNotNil(weakLine, "the cache keeps the line alive after its creator lets go")
        try autoreleasepool {
            cache.insert(key: try proxy("second"), value: line("second"), cost: 1)
        }
        XCTAssertNil(weakLine, "eviction releases the cache's reference, the line's last")
    }
}
