//
//  iTermLargeContent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/18/26.
//

import Foundation

private let kLazyMarkerKey = "__lazy"
private let kLazyRowIDKey = "__lazy_rowid"
private let kLazyEpochKey = "__lazy_epoch"

/// Helper class for creating and parsing large content metadata.
@objcMembers
class iTermLargeContentMetadata: NSObject {
    /// Key used for large content nodes in graph encoding.
    @objc static let largeContentKey = "__large_content"

    /// Check if metadata represents deferred large content.
    @objc(isLargeContentMetadata:)
    static func isLargeContentMetadata(_ dict: [AnyHashable: Any]) -> Bool {
        (dict[kLazyMarkerKey] as? Bool) ?? false
    }

    /// Create metadata for lazy loading from the first epoch of a database.
    @objc(metadataForRowID:)
    static func metadata(forRowID rowid: NSNumber?) -> [AnyHashable: Any] {
        metadata(forRowID: rowid, epoch: 0)
    }

    /// Create metadata for lazy loading. `epoch` is the database's epoch when the row got its
    /// rowid. Recovery starts a new epoch, after which the rowid may name a different row.
    @objc(metadataForRowID:epoch:)
    static func metadata(forRowID rowid: NSNumber?, epoch: Int) -> [AnyHashable: Any] {
        [kLazyMarkerKey: true, kLazyRowIDKey: rowid ?? 0, kLazyEpochKey: epoch]
    }

    /// Extract the epoch from metadata. Metadata without one is from the first epoch.
    @objc(epochFromMetadata:)
    static func epoch(from metadata: [AnyHashable: Any]) -> Int {
        (metadata[kLazyEpochKey] as? NSNumber)?.intValue ?? 0
    }

    /// Extract rowid from metadata.
    @objc(rowidFromMetadata:)
    static func rowid(from metadata: [AnyHashable: Any]) -> NSNumber? {
        metadata[kLazyRowIDKey] as? NSNumber
    }
}
