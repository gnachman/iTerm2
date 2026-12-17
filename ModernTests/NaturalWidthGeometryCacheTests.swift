//
//  NaturalWidthGeometryCacheTests.swift
//  ModernTests
//
//  A row's natural-width geometry is computed once per distinct content and builder
//  configuration, and remembered (including "no geometry") until evicted.
//

import XCTest
@testable import iTerm2SharedARC

final class NaturalWidthGeometryCacheTests: XCTestCase {
    private let configuration = ["font", 7] as NSArray

    private func cells(_ s: String) -> [screen_char_t] {
        let nsString = s as NSString
        var buffer = [screen_char_t](repeating: screen_char_t(), count: max(nsString.length * 2 + 1, 4))
        var len = Int32(0)
        var foundDwc: ObjCBool = false
        var rtlFound: ObjCBool = false
        buffer.withUnsafeMutableBufferPointer { b in
            StringToScreenChars(s, b.baseAddress!, screen_char_t(), screen_char_t(), &len, false, nil,
                                &foundDwc, .none, 9, false, iTermDefaultJoinCrossCellSpacingMarks(), &rtlFound)
        }
        return Array(buffer[0..<Int(len)])
    }

    private func geometry(width: Int) -> ColumnGeometry {
        return ColumnGeometry(edges: (0...width).map { CGFloat($0) * 7 }, cellWidth: 7)!
    }

    // Looks the row up, counting how many times the geometry had to be computed.
    private func lookUp(_ cache: NaturalWidthGeometryCache,
                        _ line: [screen_char_t],
                        externalAttributes: iTermExternalAttributeIndexReading? = nil,
                        configuration: NSObject? = nil,
                        result: ColumnGeometry? = nil,
                        computed: inout Int) -> ColumnGeometry? {
        var count = computed
        let value = line.withUnsafeBufferPointer { b in
            cache.geometry(line: b.baseAddress!,
                           width: Int32(b.count),
                           externalAttributes: externalAttributes,
                           configuration: configuration ?? self.configuration) {
                count += 1
                return result
            }
        }
        computed = count
        return value
    }

    func testSameContentIsComputedOnce() {
        let cache = NaturalWidthGeometryCache(capacity: 256, codeReuseCounter: MonotonicCounter())
        let line = cells("ab पूरब cd")
        let expected = geometry(width: line.count)
        var computed = 0
        let first = lookUp(cache, line, result: expected, computed: &computed)
        // A copy of the row, as when it has scrolled to a different line.
        let second = lookUp(cache, Array(line), result: geometry(width: line.count), computed: &computed)
        XCTAssertEqual(computed, 1)
        XCTAssertTrue(first === expected)
        XCTAssertTrue(second === expected)
    }

    func testRowWithoutGeometryIsRememberedToo() {
        let cache = NaturalWidthGeometryCache(capacity: 256, codeReuseCounter: MonotonicCounter())
        let line = cells("आx")
        var computed = 0
        XCTAssertNil(lookUp(cache, line, computed: &computed))
        XCTAssertNil(lookUp(cache, line, computed: &computed))
        XCTAssertEqual(computed, 1)
    }

    func testDifferentContentIsComputedSeparately() {
        let cache = NaturalWidthGeometryCache(capacity: 256, codeReuseCounter: MonotonicCounter())
        var computed = 0
        _ = lookUp(cache, cells("पूरब"), computed: &computed)
        _ = lookUp(cache, cells("पूरा"), computed: &computed)
        XCTAssertEqual(computed, 2)
    }

    func testDifferentConfigurationIsComputedSeparately() {
        let cache = NaturalWidthGeometryCache(capacity: 256, codeReuseCounter: MonotonicCounter())
        let line = cells("पूरब")
        var computed = 0
        _ = lookUp(cache, line, computed: &computed)
        _ = lookUp(cache, line, configuration: ["font", 8] as NSArray, computed: &computed)
        _ = lookUp(cache, line, configuration: ["font", 7] as NSArray, computed: &computed)
        XCTAssertEqual(computed, 2, "an equal configuration finds the first entry")
    }

    func testExternalAttributesArePartOfTheKey() {
        let cache = NaturalWidthGeometryCache(capacity: 256, codeReuseCounter: MonotonicCounter())
        let line = cells("पूरब")
        let url = iTermURL(url: URL(string: "https://example.com/")!, identifier: nil, target: nil)
        let attribute = iTermExternalAttribute(underlineColor: VT100TerminalColorValue(),
                                               url: url,
                                               blockIDList: nil,
                                               controlCode: nil)
        let index = iTermExternalAttributeIndex()
        index.setAttributes(attribute, at: 0, count: 2)
        var computed = 0
        _ = lookUp(cache, line, computed: &computed)
        _ = lookUp(cache, line, externalAttributes: iTermExternalAttributeIndex(), computed: &computed)
        XCTAssertEqual(computed, 1, "empty external attributes are the same as none")
        _ = lookUp(cache, line, externalAttributes: index, computed: &computed)
        _ = lookUp(cache, line, externalAttributes: index.copy(), computed: &computed)
        XCTAssertEqual(computed, 2)
    }

    // When the registry reuses a code, the same cells may be different text, so nothing remembered
    // before is used.
    func testCodeReuseDiscardsEverything() {
        let counter = MonotonicCounter()
        let cache = NaturalWidthGeometryCache(capacity: 256, codeReuseCounter: counter)
        let line = cells("पूरब")
        var computed = 0
        _ = lookUp(cache, line, computed: &computed)
        _ = lookUp(cache, line, computed: &computed)
        XCTAssertEqual(computed, 1)
        counter.advance()
        _ = lookUp(cache, line, computed: &computed)
        XCTAssertEqual(computed, 2)
        _ = lookUp(cache, line, computed: &computed)
        XCTAssertEqual(computed, 2, "what is computed after the reuse is remembered")
    }

    // A geometry computed while codes were being reused isn't kept.
    func testGeometryComputedAcrossAReuseIsNotKept() {
        let counter = MonotonicCounter()
        let cache = NaturalWidthGeometryCache(capacity: 256, codeReuseCounter: counter)
        let line = cells("पूरब")
        var computed = 0
        line.withUnsafeBufferPointer { b in
            _ = cache.geometry(line: b.baseAddress!, width: Int32(b.count), externalAttributes: nil, configuration: configuration) {
                computed += 1
                counter.advance()
                return nil
            }
        }
        _ = lookUp(cache, line, computed: &computed)
        XCTAssertEqual(computed, 2)
    }

    // Past capacity, the least recently used rows are forgotten first.
    func testEvictsLeastRecentlyUsed() {
        let cache = NaturalWidthGeometryCache(capacity: 2, codeReuseCounter: MonotonicCounter())
        let a = cells("क")
        let b = cells("ख")
        let c = cells("ग")
        var computed = 0
        _ = lookUp(cache, a, computed: &computed)
        _ = lookUp(cache, b, computed: &computed)
        _ = lookUp(cache, a, computed: &computed)  // a is now more recent than b
        _ = lookUp(cache, c, computed: &computed)  // over capacity
        XCTAssertEqual(computed, 3)
        _ = lookUp(cache, a, computed: &computed)
        XCTAssertEqual(computed, 3, "a was used recently and is kept")
        _ = lookUp(cache, b, computed: &computed)
        XCTAssertEqual(computed, 4, "b was the least recently used and is forgotten")
    }
}
