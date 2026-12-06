//
//  iTermProcessCacheSharedProviderTests.swift
//  ModernTests
//
//  iTermProcessCacheSharedProvider() is how Swift code reaches the shared
//  process cache. These tests pin that it returns the one object that
//  +[iTermProcessCache sharedInstance] returns, every time.
//

import XCTest
@testable import iTerm2SharedARC

// The class method that returns the shared process cache.
@objc private protocol iTermProcessCacheSharedProviderTestsSelectors {
    @objc(sharedInstance)
    func sharedInstanceBySelector() -> AnyObject
}

final class iTermProcessCacheSharedProviderTests: XCTestCase {
    func testReturnsTheSharedProcessCache() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermProcessCache"))
        let shared = try XCTUnwrap((cls as AnyObject).sharedInstanceBySelector?())
        let provider = iTermProcessCacheSharedProvider()
        XCTAssertTrue(provider as AnyObject === shared)
        XCTAssertTrue(type(of: provider as AnyObject) === cls)
    }

    func testReturnsTheSameObjectEachTime() {
        XCTAssertTrue(iTermProcessCacheSharedProvider() as AnyObject === iTermProcessCacheSharedProvider() as AnyObject)
    }
}
