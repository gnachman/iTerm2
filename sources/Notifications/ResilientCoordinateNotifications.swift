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
        NotificationCenter.default.post(
            name: RCNotificationNames.resize,
            object: guid,
            userInfo: [convertKey: converter])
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
        var userInfo: [String: Any] = [absYKey: NSNumber(value: absY)]
        if keptFromAbsY >= 0 && keptThroughAbsY >= keptFromAbsY {
            userInfo[keptFromAbsYKey] = NSNumber(value: keptFromAbsY)
            userInfo[keptThroughAbsYKey] = NSNumber(value: keptThroughAbsY)
            userInfo[keptLinesMovedUpByKey] = NSNumber(value: keptLinesMovedUpBy)
        }
        if let intervalConverter {
            userInfo[intervalConverterKey] = intervalConverter
        }
        NotificationCenter.default.post(
            name: RCNotificationNames.clearToEnd,
            object: guid,
            userInfo: userInfo)
    }

    /// The lines at or below the cleared line whose text was put back, read from a posted
    /// notification's user info.
    struct KeptLines {
        /// The lines' absolute line numbers before the clear.
        var lines: ClosedRange<Int64>
        /// How many lines up the text was put back.
        var movedUpBy: Int64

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

