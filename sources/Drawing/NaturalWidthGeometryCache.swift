//
//  NaturalWidthGeometryCache.swift
//  iTerm2
//
//  Remembers the natural-width geometry computed for a row's content.
//
//  Computing a row's geometry builds and shapes its complex-script text, which is as much work as
//  drawing it. A row's geometry depends only on its cells, its external attributes, and the
//  attributed-string builder's font settings, so this keeps the result for content it has seen:
//  an unchanged row costs a hash and a compare per frame, and a scrolled row is found under its
//  new line number. The legacy renderer, the GPU renderer, and the cursor redraw share one cache
//  per text view, so they also share one result.
//
//  The cells hold a complex character's registry code, not its string. When the registry reuses a
//  code for a different string, every entry is discarded, since identical cells may now be
//  different text.
//
//  The GPU renderer builds its frames on another thread, so access is locked. The lock is not
//  held while a geometry is computed.
//

import Foundation

@objc(iTermNaturalWidthGeometryCache)
final class NaturalWidthGeometryCache: NSObject {
    private struct Entry {
        let cells: Data
        let externalAttributes: iTermExternalAttributeIndexReading?
        let configuration: NSObject
        // nil when the row has no words that change, which is worth remembering too.
        let geometry: ColumnGeometry?
        var lastUse: UInt64
    }

    private let capacity: Int
    private let codeReuseCounter: MonotonicCounter
    // codeReuseCounter's value when the entries were made.
    private var codeReuseGeneration: Int
    private let lock = NSLock()
    private var buckets = [Int: [Entry]]()
    private var count = 0
    private var clock: UInt64 = 0

    @objc override convenience init() {
        // Several screens' worth of rows, while keeping the stored cells to a few megabytes.
        self.init(capacity: 256, codeReuseCounter: ComplexCharRegistry.codeReuseCounter)
    }

    init(capacity: Int, codeReuseCounter: MonotonicCounter) {
        self.capacity = max(1, capacity)
        self.codeReuseCounter = codeReuseCounter
        codeReuseGeneration = codeReuseCounter.value
    }

    // The geometry for the row: a remembered one, or else the result of `compute`, which is then
    // remembered. `configuration` must compare equal exactly when the builder would lay the row
    // out the same way; see -[iTermAttributedStringBuilder naturalWidthConfigurationHidingBlinkingText:].
    @objc(geometryForLine:width:externalAttributes:configuration:compute:)
    func geometry(line: UnsafePointer<screen_char_t>,
                  width: Int32,
                  externalAttributes: iTermExternalAttributeIndexReading?,
                  configuration: NSObject,
                  compute: () -> ColumnGeometry?) -> ColumnGeometry? {
        guard width > 0 else {
            return compute()
        }
        let cells = UnsafeRawBufferPointer(start: UnsafeRawPointer(line),
                                           count: Int(width) * MemoryLayout<screen_char_t>.stride)
        let ea = Self.normalized(externalAttributes)
        var hasher = Hasher()
        hasher.combine(bytes: cells)
        hasher.combine(configuration.hash)
        let hash = hasher.finalize()

        let generation = codeReuseCounter.value
        if let found = lookUp(hash: hash, cells: cells, externalAttributes: ea, configuration: configuration, generation: generation) {
            return found
        }
        let geometry = compute()
        store(generation: generation,
              hash: hash,
              entry: Entry(cells: Data(cells),
                           externalAttributes: ea?.copy(),
                           configuration: configuration,
                           geometry: geometry,
                           lastUse: 0))
        return geometry
    }

    // Empty external attributes lay a row out the same as none.
    private static func normalized(_ ea: iTermExternalAttributeIndexReading?) -> iTermExternalAttributeIndexReading? {
        guard let ea, !ea.isEmpty else {
            return nil
        }
        return ea
    }

    // A found entry's geometry, which may itself be nil, or nil (the outer optional) on a miss.
    private func lookUp(hash: Int,
                        cells: UnsafeRawBufferPointer,
                        externalAttributes: iTermExternalAttributeIndexReading?,
                        configuration: NSObject,
                        generation: Int) -> ColumnGeometry?? {
        lock.lock()
        defer { lock.unlock() }
        if generation != codeReuseGeneration {
            DLog("Complex character codes were reused; discarding \(count) natural-width geometries")
            buckets.removeAll()
            count = 0
            codeReuseGeneration = generation
            return nil
        }
        // Find the entry without holding a copy of the bucket, so that updating its use time below
        // mutates the dictionary's storage in place instead of copying the array.
        guard let i = buckets[hash]?.firstIndex(where: { entry in
            entry.cells.count == cells.count &&
            entry.configuration.isEqual(configuration) &&
            iTermExternalAttributeIndex.externalAttributeIndex(entry.externalAttributes, isEqualToIndex: externalAttributes) &&
            entry.cells.withUnsafeBytes { memcmp($0.baseAddress!, cells.baseAddress!, cells.count) == 0 }
        }) else {
            return nil
        }
        clock += 1
        buckets[hash]![i].lastUse = clock
        return .some(buckets[hash]![i].geometry)
    }

    // `generation` is codeReuseCounter's value before the geometry was computed. If codes were
    // reused since, the geometry may have been computed from strings that no longer match the
    // cells, so it isn't kept.
    private func store(generation: Int, hash: Int, entry: Entry) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == codeReuseGeneration, generation == codeReuseCounter.value else {
            return
        }
        clock += 1
        var entry = entry
        entry.lastUse = clock
        buckets[hash, default: []].append(entry)
        count += 1
        if count > capacity {
            evictLeastRecentlyUsedHalf()
        }
    }

    // Dropping half at once keeps eviction's cost proportional to the insertions that caused it.
    private func evictLeastRecentlyUsedHalf() {
        let uses = buckets.values.flatMap { $0.map(\.lastUse) }.sorted()
        let threshold = uses[uses.count / 2]
        var remaining = 0
        buckets = buckets.compactMapValues { bucket in
            let kept = bucket.filter { $0.lastUse >= threshold }
            remaining += kept.count
            return kept.isEmpty ? nil : kept
        }
        count = remaining
        DLog("Evicted natural-width geometries; \(count) remain")
    }
}
