//
//  iTermGraphDatabase+Migrations.swift
//  iTerm2SharedARC
//

import Foundation

extension iTermGraphDatabase {
    // The database's PRAGMA user_version after every migration below has run. Bump it when adding
    // one. It is stored in the database file, so a database that is recreated (as recovery does)
    // starts at 0 and runs them again, which is cheap on an empty table.
    private static let currentSchemaVersion: Int64 = 1

    // One-time cleanups of data written by older versions. Each runs only while the database's
    // user_version is below the version that introduced it, so they don't cost a table scan on
    // every launch.
    @objc(migrateDatabase:)
    func migrate(_ db: iTermDatabase) {
        let version = Self.schemaVersion(of: db)
        DLog("Graph database user_version is \(version), current is \(Self.currentSchemaVersion)")
        if version >= Self.currentSchemaVersion {
            return
        }
        if version < 1 && !Self.dropLegacyURLStoreValues(db) {
            return
        }
        do {
            try db.executeUpdate("PRAGMA user_version = \(Self.currentSchemaVersion)", withArguments: [])
        } catch {
            DLog("Failed to set user_version: \(error)")
        }
    }

    private static func schemaVersion(of db: iTermDatabase) -> Int64 {
        do {
            guard let rs = try db.executeQuery("PRAGMA user_version", withArguments: []) else {
                DLog("Failed to read user_version: \(db.lastError())")
                return 0
            }
            defer { rs.close() }
            guard rs.next() else {
                DLog("No row reading user_version: \(db.lastError())")
                return 0
            }
            return rs.longLongInt(forColumn: "user_version")
        } catch {
            DLog("Failed to read user_version: \(error)")
            return 0
        }
    }

    // iTerm2 3.4 and earlier saved the URL store as values on its own node, a dictionary whose keys
    // are {url, param} dictionaries. Nothing has read those values since: 3.5 saved the URL store
    // as child records, and once links came to be stored directly in each line's attributes, the
    // store stopped saving anything and only loads link codes from older child records. The values
    // are never rewritten because the store's generation doesn't change. Loading still unarchives
    // them, and every key hashes to 2 (an NSDictionary's hash is its count), so a store with tens
    // of thousands of links takes minutes to load. Drop them.
    private static func dropLegacyURLStoreValues(_ db: iTermDatabase) -> Bool {
        do {
            try db.executeUpdate("update Node set data = X'' where key = 'kURLStoreRestorableStateKey' and length(data) > 0",
                                 withArguments: [])
            DLog("Dropped legacy URL store values")
            return true
        } catch {
            DLog("Failed to drop legacy URL store values: \(error)")
            return false
        }
    }
}
