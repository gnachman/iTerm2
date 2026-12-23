//
//  ResilientCoordinateNotifications.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/28/26.
//

import Foundation

// MARK: - Notification Names

// These notifications are posted with the data source's rcGuid as the object,
// allowing ResilientCoordinate instances to filter by guid.

@objc(iTermRCNotificationNames)
class RCNotificationNames: NSObject {
    /// Lines were shifted (fold/unfold/porthole add/remove/resize).
    /// This reuses the existing LinesShiftedNotification.name.
    @objc static let linesShifted = LinesShiftedNotification.name

    /// A resize occurred and resilient coordinates should be converted.
    @objc static let resize = NSNotification.Name("iTermRCResize")

    /// Screen was cleared from an absolute line to the end.
    @objc static let clearToEnd = NSNotification.Name("iTermRCClearToEnd")
}

// MARK: - Observer Registry

/// Lock-protected, per-GUID weak observer registry for ResilientCoordinate.
///
/// Replaces per-coordinate NotificationCenter.default registrations (which created
/// 3 CoreFoundation observer entries per coordinate and exhibited O(N^2) registration
/// and O(N^2) linear singly linked list removal traversals) with O(1) register,
/// O(1) unregister, and O(k) per-GUID dispatch.
///
/// A constant 3-observer singleton bridge on NotificationCenter.default routes
/// notifications posted directly to NotificationCenter.default (iTermLinesWereShifted,
/// iTermRCResize, and iTermRCClearToEnd) into the registry in O(k) time.
/// RCResizeNotification.post and RCClearToEndNotification.post dispatch directly
/// to the registry without allocating NSNotification or NSDictionary instances
/// and without duplicate delivery.
internal final class ResilientCoordinateRegistry: NSObject {
    static let shared = ResilientCoordinateRegistry()

    private struct WeakCoordinate {
        weak var value: ResilientCoordinate?
    }

    // Class-backed per-GUID bucket avoids Swift Dictionary copy-on-write on
    // nested mutations, providing O(1) in-place register and unregister.
    private final class Bucket {
        var entries: [ObjectIdentifier: WeakCoordinate] = [:]
    }

    private let mutex = Mutex()
    private var buckets: [String: Bucket] = [:]

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self,
                           selector: #selector(bridgeLinesDidShift(_:)),
                           name: RCNotificationNames.linesShifted,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(bridgeResize(_:)),
                           name: RCNotificationNames.resize,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(bridgeClearToEnd(_:)),
                           name: RCNotificationNames.clearToEnd,
                           object: nil)
    }

    func register(_ coordinate: ResilientCoordinate, forGuid guid: String) {
        let id = ObjectIdentifier(coordinate)
        mutex.sync {
            let bucket: Bucket
            if let existing = buckets[guid] {
                bucket = existing
            } else {
                bucket = Bucket()
                buckets[guid] = bucket
            }
            bucket.entries[id] = WeakCoordinate(value: coordinate)
        }
    }

    func unregister(id: ObjectIdentifier, forGuid guid: String) {
        mutex.sync {
            guard let bucket = buckets[guid] else {
                return
            }
            bucket.entries.removeValue(forKey: id)
            if bucket.entries.isEmpty {
                buckets.removeValue(forKey: guid)
            }
        }
    }

    private func snapshotObservers(forGuid guid: String) -> [ResilientCoordinate] {
        return mutex.sync {
            guard let bucket = buckets[guid], !bucket.entries.isEmpty else {
                return []
            }
            var live = [ResilientCoordinate]()
            live.reserveCapacity(bucket.entries.count)
            var expiredKeys: [ObjectIdentifier]?
            for (id, weakRef) in bucket.entries {
                if let coordinate = weakRef.value {
                    live.append(coordinate)
                } else {
                    if expiredKeys == nil {
                        expiredKeys = []
                    }
                    expiredKeys!.append(id)
                }
            }
            if let expiredKeys {
                for id in expiredKeys {
                    bucket.entries.removeValue(forKey: id)
                }
                if bucket.entries.isEmpty {
                    buckets.removeValue(forKey: guid)
                }
            }
            return live
        }
    }

    func postResize(guid: String, converter: Any) {
        let observers = snapshotObservers(forGuid: guid)
        for rc in observers {
            rc.handleResize(guid: guid, converter: converter)
        }
    }

    func postClearToEnd(guid: String,
                        absY: Int64,
                        kept: RCClearToEndNotification.KeptLines?,
                        intervalConverter: Any?) {
        let observers = snapshotObservers(forGuid: guid)
        for rc in observers {
            rc.handleClearFromLineToEnd(guid: guid,
                                        absY: absY,
                                        kept: kept,
                                        intervalConverter: intervalConverter)
        }
    }

    func postLinesShifted(guid: String,
                          absLine: Int64,
                          delta: Int32,
                          mark: iTermMark?,
                          reason: iTermLinesShiftedReason,
                          replacedRange: Range<Int>?,
                          converter: Any?) {
        let observers = snapshotObservers(forGuid: guid)
        for rc in observers {
            rc.handleLinesShifted(guid: guid,
                                  absLine: absLine,
                                  delta: delta,
                                  mark: mark,
                                  reason: reason,
                                  replacedRange: replacedRange,
                                  converter: converter)
        }
    }

    // MARK: - Test Inspection Helpers

    func observerCount(forGuid guid: String) -> Int {
        return mutex.sync {
            buckets[guid]?.entries.count ?? 0
        }
    }

    var totalObserverCount: Int {
        return mutex.sync {
            buckets.values.reduce(0) { $0 + $1.entries.count }
        }
    }

    var bucketCount: Int {
        return mutex.sync {
            buckets.count
        }
    }

    // MARK: - NotificationCenter Compatibility Bridge

    @objc
    private func bridgeResize(_ notification: NSNotification) {
        guard let guid = notification.object as? String else {
            DLog("Invalid notification object \(d(notification.object))")
            return
        }
        guard let convertObj = notification.userInfo?[RCResizeNotification.convertKey] else {
            return
        }
        postResize(guid: guid, converter: convertObj)
    }

    @objc
    private func bridgeClearToEnd(_ notification: NSNotification) {
        guard let guid = notification.object as? String else {
            DLog("Invalid notification object \(d(notification.object))")
            return
        }
        guard let absY = (notification.userInfo?[RCClearToEndNotification.absYKey] as? NSNumber)?.int64Value else {
            it_fatalError("No absY in user info \(d(notification.userInfo))")
        }
        let intervalConverterObj = notification.userInfo?[RCClearToEndNotification.intervalConverterKey]
        let kept = RCClearToEndNotification.KeptLines(userInfo: notification.userInfo)
        postClearToEnd(guid: guid,
                       absY: absY,
                       kept: kept,
                       intervalConverter: intervalConverterObj)
    }

    @objc
    private func bridgeLinesDidShift(_ notification: NSNotification) {
        guard let guid = notification.object as? String else {
            DLog("Invalid notification object \(d(notification.object))")
            return
        }
        guard let reasonRaw = (notification.userInfo?[LinesShiftedNotification.reasonKey] as? NSNumber)?.intValue,
              let reason = iTermLinesShiftedReason(rawValue: reasonRaw),
              let absLine = (notification.userInfo?[LinesShiftedNotification.absLineKey] as? NSNumber)?.int64Value,
              let delta = (notification.userInfo?[LinesShiftedNotification.deltaKey] as? NSNumber)?.int32Value else {
            DLog("Bad user info \(d(notification.userInfo))")
            return
        }
        let genericMark = notification.userInfo?[LinesShiftedNotification.markKey] as? iTermMark
        let converterObj = notification.userInfo?[LinesShiftedNotification.converterKey]
        let replacedRange: Range<Int>?
        if let replacedNSRange = (notification.userInfo?[LinesShiftedNotification.replacedRangeKey] as? NSValue)?.rangeValue {
            replacedRange = Range(replacedNSRange)
        } else {
            replacedRange = nil
        }
        postLinesShifted(guid: guid,
                         absLine: absLine,
                         delta: delta,
                         mark: genericMark,
                         reason: reason,
                         replacedRange: replacedRange,
                         converter: converterObj)
    }
}

// MARK: - Posting Helpers

/// Helpers for posting resize notifications to ResilientCoordinate.
@objc(iTermRCResizeNotification)
class RCResizeNotification: NSObject {
    @objc static let convertKey = "convert"

    /// Posts a resize notification.
    /// - Parameters:
    ///   - guid: The data source's rcGuid.
    ///   - converter: A block `(VT100GridAbsCoord) -> VT100GridAbsCoord`, passed as `id`.
    ///                Returns VT100GridAbsCoordInvalid if the coord can't be converted.
    ///                The block must already be heap-allocated (copied) before calling.
    @objc static func post(guid: String, converter: Any) {
        ResilientCoordinateRegistry.shared.postResize(guid: guid, converter: converter)
    }
}

/// Helpers for posting clear-to-end notifications to ResilientCoordinate.
@objc(iTermRCClearToEndNotification)
class RCClearToEndNotification: NSObject {
    @objc static let absYKey = "absY"
    @objc static let intervalConverterKey = "intervalConverter"
    @objc static let keptFromAbsYKey = "keptFromAbsY"
    @objc static let keptThroughAbsYKey = "keptThroughAbsY"
    @objc static let keptLinesMovedUpByKey = "keptLinesMovedUpBy"

    /// Posts a clear-to-end notification.
    /// - Parameters:
    ///   - guid: The data source's rcGuid.
    ///   - absY: The absolute line from which the clear starts.
    ///   - keptFromAbsY: The first of a range of lines at or below `absY` whose text was not lost
    ///                   but put back `keptLinesMovedUpBy` lines higher, or -1 when there is none.
    ///   - keptThroughAbsY: The last line of that range.
    ///   - keptLinesMovedUpBy: How many lines the kept range moved up. Zero when it stayed put.
    ///   - intervalConverter: A block that converts an IntervalTreeImmutableObject to its
    ///                        VT100GridAbsCoordRange, passed as `id`. May be nil.
    @objc static func post(guid: String,
                           absY: Int64,
                           keptFromAbsY: Int64,
                           keptThroughAbsY: Int64,
                           keptLinesMovedUpBy: Int64,
                           intervalConverter: Any?) {
        let kept: KeptLines?
        if keptFromAbsY >= 0 && keptThroughAbsY >= keptFromAbsY {
            kept = KeptLines(lines: keptFromAbsY...keptThroughAbsY,
                             movedUpBy: keptLinesMovedUpBy)
        } else {
            kept = nil
        }
        ResilientCoordinateRegistry.shared.postClearToEnd(
            guid: guid,
            absY: absY,
            kept: kept,
            intervalConverter: intervalConverter)
    }

    /// The lines at or below the cleared line whose text was put back, read from a posted
    /// notification's user info.
    struct KeptLines {
        /// The lines' absolute line numbers before the clear.
        var lines: ClosedRange<Int64>
        /// How many lines up the text was put back.
        var movedUpBy: Int64

        init(lines: ClosedRange<Int64>, movedUpBy: Int64) {
            self.lines = lines
            self.movedUpBy = movedUpBy
        }

        init?(userInfo: [AnyHashable: Any]?) {
            guard let from = (userInfo?[RCClearToEndNotification.keptFromAbsYKey] as? NSNumber)?.int64Value,
                  let through = (userInfo?[RCClearToEndNotification.keptThroughAbsYKey] as? NSNumber)?.int64Value,
                  let movedUpBy = (userInfo?[RCClearToEndNotification.keptLinesMovedUpByKey] as? NSNumber)?.int64Value,
                  from <= through else {
                return nil
            }
            lines = from...through
            self.movedUpBy = movedUpBy
        }
    }
}

