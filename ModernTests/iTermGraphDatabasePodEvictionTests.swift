//
//  iTermGraphDatabasePodEvictionTests.swift
//  ModernTests
//
//  Verifies that iTermGraphDatabase releases the pods of saved records once a
//  save commits, that later delta saves don't load them back, that reading a
//  record's pod reloads it from the database, that a record whose row a save
//  gave away or deleted never reads it or hands out lazy-load metadata for it,
//  that a pod the row reader couldn't decode, or one nested too deep or
//  reaching too many objects to check, is kept, that recovery copies pods
//  that aren't in memory from the old database before replacing it, and that
//  lazy-load metadata from before a recovery still loads its own row, or
//  nothing if recovery didn't copy that row.
//

import XCTest
@testable import iTerm2SharedARC

private final class FailableEvictionTestDatabase: iTermSqliteDatabaseImpl {
    var failNextTransaction = false

    override func transaction(_ block: () -> Bool) -> Bool {
        if failNextTransaction {
            failNextTransaction = false
            return false
        }
        return super.transaction(block)
    }
}

// Records whether the thread loading a record's pod holds the record's lock.
private final class LockCheckingGraphDatabase: iTermGraphDatabase {
    var checkedRecord: iTermEncoderGraphRecord?
    private(set) var lockHeldDuringLoad = [Bool]()

    override func loadData(forRowID rowid: NSNumber) -> [String: Any]? {
        if let record = checkedRecord {
            // objc_sync_exit fails unless this thread holds the lock. If it did, take it back.
            let held = objc_sync_exit(record) == 0
            if held {
                objc_sync_enter(record)
            }
            lockHeldDuringLoad.append(held)
        }
        return super.loadData(forRowID: rowid)
    }
}

// Runs `willLoad` once, on the thread reading a record's pod, after -pod has decided to load it.
private final class HookedGraphDatabase: iTermGraphDatabase {
    var willLoad: (() -> Void)?

    override func loadData(forRowID rowid: NSNumber) -> [String: Any]? {
        let hook = willLoad
        willLoad = nil
        hook?()
        return super.loadData(forRowID: rowid)
    }
}

private final class WeakReference {
    weak var object: AnyObject?

    init(_ object: AnyObject) {
        self.object = object
    }
}

final class iTermGraphDatabasePodEvictionTests: XCTestCase {
    private var tempDir: URL!
    private var url: URL!
    private var db: FailableEvictionTestDatabase!
    private var gdb: iTermGraphDatabase!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("graph-db-eviction-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        url = tempDir.appendingPathComponent("graph.sqlite")
        db = FailableEvictionTestDatabase(url: url, lockName: nil)
        gdb = iTermGraphDatabase(database: db)
        XCTAssertNotNil(gdb)
        gdb.waitUntilReady()
    }

    override func tearDownWithError() throws {
        gdb = nil
        db?.close()
        db = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
        url = nil
        try super.tearDownWithError()
    }

    // An immutable NSData whose bytes depend on `seed`. encodeData:forKey: stores it without
    // copying, so a weak reference to it shows whether a record still holds it.
    private func makePayload(seed: Int, length: Int) -> NSData {
        let data = NSMutableData(length: length)!
        memset(data.mutableBytes, Int32(truncatingIfNeeded: seed % 251 + 1), length)
        var header = UInt64(seed)
        data.replaceBytes(in: NSRange(location: 0, length: MemoryLayout<UInt64>.size), withBytes: &header)
        return data.copy() as! NSData
    }

    // Recovery puts the old root under a new empty root.
    private func findNode(_ root: iTermEncoderGraphRecord?, key: String, id: String) -> iTermEncoderGraphRecord? {
        guard let root else {
            return nil
        }
        if let direct = root.childRecord(withKey: key, identifier: id) {
            return direct
        }
        return root.childRecord(withKey: "", identifier: "")?.childRecord(withKey: key, identifier: id)
    }

    func testSaveReleasesEncodedPayloads() {
        let sessionCount = 8
        let payloadLength = 256 * 1024
        var payloads = [WeakReference]()
        autoreleasepool {
            _ = gdb.updateSynchronously(true, block: { encoder in
                for i in 0..<sessionCount {
                    let payload = makePayload(seed: i, length: payloadLength)
                    payloads.append(WeakReference(payload))
                    encoder.encodeChild(withKey: "session", identifier: "s\(i)", generation: 1) { sub in
                        XCTAssertTrue(sub.encode(payload, key: "contents"))
                        return true
                    }
                }
            }, completion: nil)
        }

        let live = payloads.filter { $0.object != nil }.count
        XCTAssertEqual(live, 0, "\(live) of \(sessionCount) saved payloads are still in memory after the save")

        for i in 0..<sessionCount {
            let record = gdb.record.childRecord(withKey: "session", identifier: "s\(i)")
            XCTAssertEqual(record?.pod["contents"] as? NSData,
                           makePayload(seed: i, length: payloadLength),
                           "payload \(i) must read back from the database")
        }
    }

    func testSaveEvictsPersistedPodsAndLazyLoadsOnAccess() {
        let payload = String(repeating: "scrollback-line-", count: 256)
        let largePayload = String(repeating: "large-content-", count: 256)
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                sub.encode(payload, forKey: "contents")
                sub.encodeChild(withKey: iTermLargeContentMetadata.largeContentKey,
                                identifier: "lc1",
                                generation: 1) { large in
                    large.encode(largePayload, forKey: "blob")
                    return true
                }
                return true
            }
        }, completion: nil)

        guard let session = gdb.record.childRecord(withKey: "session", identifier: "s1"),
              let large = session.childRecord(withKey: iTermLargeContentMetadata.largeContentKey,
                                              identifier: "lc1") else {
            XCTFail("expected saved session and large-content records")
            return
        }

        XCTAssertFalse(session.isPodLoaded, "regular persisted node POD must be evicted after save")
        XCTAssertFalse(large.isPodLoaded, "large_data node POD must be evicted after save")
        XCTAssertTrue(large.hasLargeData)
        XCTAssertTrue(gdb.record.isPodLoaded, "a record with an empty pod has nothing to evict")

        // Logging a record must not load its pod.
        XCTAssertTrue(session.description.contains("pod=<evicted>"))
        XCTAssertFalse(session.isPodLoaded, "description must not reload an evicted pod")

        // A follow-up delta save touching a sibling must leave the unchanged node evicted.
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { _ in
                XCTFail("unchanged generation must not re-encode")
                return true
            }
            encoder.encodeChild(withKey: "session", identifier: "s2", generation: 2) { sub in
                sub.encode("second", forKey: "contents")
                return true
            }
        }, completion: nil)

        let unchangedAfterDelta = gdb.record.childRecord(withKey: "session", identifier: "s1")
        XCTAssertTrue(unchangedAfterDelta === session, "the unchanged record is reused")
        XCTAssertFalse(unchangedAfterDelta?.isPodLoaded ?? true,
                       "unchanged node must stay evicted across delta saves")
        XCTAssertFalse(large.isPodLoaded, "unchanged large_data node must stay evicted across delta saves")

        // Lazy reload transparently restores both regular and large_data PODs.
        XCTAssertEqual(unchangedAfterDelta?.pod["contents"] as? String, payload)
        XCTAssertEqual(large.pod["blob"] as? String, largePayload)
        XCTAssertTrue(large.isPodLoaded)
    }

    func testAccessorsReadEvictedPods() {
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                sub.encode("hello", forKey: "name")
                return true
            }
            // An array whose items are in its own pod rather than in child records.
            encoder.encodeChild(withKey: "__array", identifier: "list", generation: 1) { sub in
                sub.encode("a\tb", forKey: "__order")
                sub.encode("x", forKey: "a")
                sub.encode("y", forKey: "b")
                return true
            }
        }, completion: nil)

        let session = gdb.record.childRecord(withKey: "session", identifier: "s1")
        let list = gdb.record.childRecord(withKey: "__array", identifier: "list")
        XCTAssertFalse(session?.isPodLoaded ?? true)
        XCTAssertFalse(list?.isPodLoaded ?? true)
        XCTAssertEqual(session?.string(withKey: "name"), "hello")
        XCTAssertEqual(gdb.record.array(withKey: "list") as? [String], ["x", "y"])
    }

    func testRecordsTheSaveDidNotWriteKeepTheirPods() {
        // The save keys siblings by (key, identifier), so only the first of two duplicates gets a
        // row. The integrity check would abort on the other one, which has no rowid.
        let previousValue = getenv("ITERM2_SKIP_GRAPH_INTEGRITY_ASSERT").map { String(cString: $0) }
        setenv("ITERM2_SKIP_GRAPH_INTEGRITY_ASSERT", "1", 1)
        defer {
            if let previousValue {
                setenv("ITERM2_SKIP_GRAPH_INTEGRITY_ASSERT", previousValue, 1)
            } else {
                unsetenv("ITERM2_SKIP_GRAPH_INTEGRITY_ASSERT")
            }
        }
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "leaf", identifier: "1", generation: 6) { sub in
                sub.encode("first", forKey: "value")
                return true
            }
            encoder.encodeChild(withKey: "leaf", identifier: "1", generation: 7) { sub in
                sub.encode("second", forKey: "value")
                return true
            }
        }, completion: nil)

        let leaves = gdb.record.graphRecords.filter { $0.key == "leaf" }
        XCTAssertEqual(leaves.count, 2)
        guard let unsaved = leaves.first(where: { $0.rowid == nil }) else {
            XCTFail("expected one duplicate without a rowid")
            return
        }
        XCTAssertTrue(unsaved.isPodLoaded, "a record without a row can't be reloaded, so it keeps its pod")
        XCTAssertEqual(unsaved.pod["value"] as? String, "second")
    }

    func testLazyLoadDoesNotHoldRecordLockWhileWaitingForDatabaseThread() {
        // The database thread takes each record's lock to evict its pod, so a thread that held the
        // lock while waiting for that thread to load the pod could deadlock with it.
        let checkedDB = iTermSqliteDatabaseImpl(url: tempDir.appendingPathComponent("checked.sqlite"), lockName: nil)
        let checked = LockCheckingGraphDatabase(database: checkedDB)
        checked.waitUntilReady()
        defer {
            checkedDB.close()
        }
        checked.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                sub.encode("payload", forKey: "contents")
                return true
            }
        }, completion: nil)

        guard let session = checked.record.childRecord(withKey: "session", identifier: "s1") else {
            XCTFail("expected saved session record")
            return
        }
        XCTAssertFalse(session.isPodLoaded)
        checked.checkedRecord = session
        XCTAssertEqual(session.pod["contents"] as? String, "payload")
        XCTAssertEqual(checked.lockHeldDuringLoad, [false],
                       "the record's lock must not be held while its pod loads")
    }

    func testRecoveryRestoresEvictedPodsFromDatabase() {
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { sub in
                sub.encode("keep-me", forKey: "text")
                sub.encodeChild(withKey: iTermLargeContentMetadata.largeContentKey,
                                identifier: "big1",
                                generation: 1) { large in
                    large.encode("keep-big", forKey: "blob")
                    return true
                }
                return true
            }
            encoder.encodeChild(withKey: "changing", identifier: "c1", generation: 1) { sub in
                sub.encode("v1", forKey: "text")
                return true
            }
        }, completion: nil)

        XCTAssertFalse(gdb.record.childRecord(withKey: "unchanged", identifier: "u1")!.isPodLoaded)

        // Force the next save transaction to fail so trySaveEncoder copies the tree on the
        // database thread and rebuilds SQLite from scratch.
        db.failNextTransaction = true
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { _ in
                XCTFail("unchanged subtree should be aliased from previous revision")
                return true
            }
            encoder.encodeChild(withKey: "changing", identifier: "c1", generation: 2) { sub in
                sub.encode("v2", forKey: "text")
                return true
            }
        }, completion: nil)

        // The recovered records are evicted too and reload from the new database.
        let recU1 = findNode(gdb.record, key: "unchanged", id: "u1")
        XCTAssertNotNil(recU1, "recovered graph must contain unchanged node")
        XCTAssertFalse(recU1?.isPodLoaded ?? true, "recovered node must be evicted after recovery save")
        XCTAssertEqual(recU1?.pod["text"] as? String, "keep-me")
        let recBig1 = recU1?.childRecord(withKey: iTermLargeContentMetadata.largeContentKey, identifier: "big1")
        XCTAssertEqual(recBig1?.pod["blob"] as? String, "keep-big")
        let recC1 = findNode(gdb.record, key: "changing", id: "c1")
        XCTAssertEqual(recC1?.pod["text"] as? String, "v2")

        // Also close and reopen from disk to confirm SQLite rows persisted every payload.
        gdb = nil
        db.close()
        db = nil
        let reopenedDB = iTermSqliteDatabaseImpl(url: url, lockName: nil)
        let reopened = iTermGraphDatabase(database: reopenedDB)
        reopened.waitUntilReady()
        defer {
            reopenedDB.close()
        }

        let u1 = findNode(reopened.record, key: "unchanged", id: "u1")
        let big1 = u1?.childRecord(withKey: iTermLargeContentMetadata.largeContentKey, identifier: "big1")
        let c1 = findNode(reopened.record, key: "changing", id: "c1")
        XCTAssertEqual(u1?.pod["text"] as? String, "keep-me")
        XCTAssertEqual(big1?.pod["blob"] as? String, "keep-big")
        XCTAssertEqual(c1?.pod["text"] as? String, "v2")
    }

    func testRecoveryReadsLargeContentNotLoadedSinceLaunch() {
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { sub in
                sub.encode("keep-me", forKey: "text")
                sub.encodeChild(withKey: iTermLargeContentMetadata.largeContentKey,
                                identifier: "big1",
                                generation: 1) { large in
                    large.encode("keep-big", forKey: "blob")
                    return true
                }
                return true
            }
        }, completion: nil)

        // Reopen, as after a relaunch. Loading leaves large_data in the database until it's read.
        gdb = nil
        db.close()
        db = FailableEvictionTestDatabase(url: url, lockName: nil)
        gdb = iTermGraphDatabase(database: db)
        gdb.waitUntilReady()

        // Reuse the loaded subtree in a save that fails, so recovery copies it on the database thread.
        db.failNextTransaction = true
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { _ in
                XCTFail("unchanged subtree should be reused from the loaded record")
                return true
            }
        }, completion: nil)

        let u1 = findNode(gdb.record, key: "unchanged", id: "u1")
        let big1 = u1?.childRecord(withKey: iTermLargeContentMetadata.largeContentKey, identifier: "big1")
        XCTAssertEqual(u1?.pod["text"] as? String, "keep-me")
        XCTAssertEqual(big1?.pod["blob"] as? String, "keep-big")
    }

    func testRecordsWhoseRowsASaveGaveAwayOrDeletedDoNotReadThem() {
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                sub.encode("v1", forKey: "contents")
                sub.encodeChild(withKey: "child", identifier: "c1", generation: 1) { child in
                    child.encode("kept", forKey: "contents")
                    return true
                }
                return true
            }
            encoder.encodeChild(withKey: "session", identifier: "s2", generation: 1) { sub in
                sub.encode("removed", forKey: "contents")
                return true
            }
        }, completion: nil)

        guard let old1 = gdb.record.childRecord(withKey: "session", identifier: "s1"),
              let child = old1.childRecord(withKey: "child", identifier: "c1"),
              let old2 = gdb.record.childRecord(withKey: "session", identifier: "s2") else {
            XCTFail("expected saved session records")
            return
        }
        XCTAssertFalse(old1.isPodLoaded)
        XCTAssertFalse(old2.isPodLoaded)

        // s1 is encoded again, so its row is rewritten for the new record. s2 is gone, so its row
        // is deleted, and SQLite gives its rowid to s3, the next row inserted.
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 2) { sub in
                sub.encode("v2", forKey: "contents")
                sub.encodeChild(withKey: "child", identifier: "c1", generation: 1) { _ in
                    XCTFail("unchanged child must be reused")
                    return true
                }
                return true
            }
            encoder.encodeChild(withKey: "session", identifier: "s3", generation: 1) { sub in
                sub.encode("newcomer", forKey: "contents")
                return true
            }
        }, completion: nil)

        let new1 = gdb.record.childRecord(withKey: "session", identifier: "s1")
        let new3 = gdb.record.childRecord(withKey: "session", identifier: "s3")
        XCTAssertFalse(new1 === old1, "s1 was encoded again")
        XCTAssertEqual(new1?.rowid, old1.rowid)
        XCTAssertEqual(new3?.rowid, old2.rowid, "SQLite reuses the deleted row's rowid")
        XCTAssertTrue(old1.pod.isEmpty, "the replaced record must not read its successor's row: \(old1.pod)")
        XCTAssertTrue(old2.pod.isEmpty, "the deleted record must not read the row that took its rowid: \(old2.pod)")
        XCTAssertEqual(new1?.pod["contents"] as? String, "v2")
        XCTAssertEqual(new3?.pod["contents"] as? String, "newcomer")

        // The unchanged child moved into the new s1 and keeps reloading from its own row.
        XCTAssertTrue(new1?.childRecord(withKey: "child", identifier: "c1") === child)
        XCTAssertFalse(child.isPodLoaded)
        XCTAssertEqual(child.pod["contents"] as? String, "kept")
    }

    func testLoadOverlappingASaveThatGivesTheRowAwayReadsNothing() {
        let hookedDB = iTermSqliteDatabaseImpl(url: tempDir.appendingPathComponent("hooked.sqlite"), lockName: nil)
        let hooked = HookedGraphDatabase(database: hookedDB)
        hooked.waitUntilReady()
        defer {
            hookedDB.close()
        }
        hooked.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                sub.encode("v1", forKey: "contents")
                return true
            }
        }, completion: nil)

        guard let old = hooked.record.childRecord(withKey: "session", identifier: "s1") else {
            XCTFail("expected saved session record")
            return
        }
        XCTAssertFalse(old.isPodLoaded)

        // -pod has decided to load the row when a save gives it to a new s1, so the load reads v2.
        hooked.willLoad = { [unowned hooked] in
            hooked.updateSynchronously(true, block: { encoder in
                encoder.encodeChild(withKey: "session", identifier: "s1", generation: 2) { sub in
                    sub.encode("v2", forKey: "contents")
                    return true
                }
            }, completion: nil)
        }
        XCTAssertTrue(old.pod.isEmpty, "a record detached during its load must not keep the row: \(old.pod)")
        XCTAssertNil(hooked.willLoad, "the save must run during the load")
        XCTAssertEqual(hooked.record.childRecord(withKey: "session", identifier: "s1")?.pod["contents"] as? String, "v2")
    }

    func testRecoveryDetachesTheOldTreeFromTheReplacedDatabase() {
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                sub.encode("first", forKey: "contents")
                return true
            }
            encoder.encodeChild(withKey: "session", identifier: "s2", generation: 1) { sub in
                sub.encode("second", forKey: "contents")
                return true
            }
        }, completion: nil)

        guard let old2 = gdb.record.childRecord(withKey: "session", identifier: "s2") else {
            XCTFail("expected saved session record")
            return
        }
        XCTAssertFalse(old2.isPodLoaded)

        db.failNextTransaction = true
        gdb.updateSynchronously(true, block: { encoder in
            for id in ["s1", "s2"] {
                encoder.encodeChild(withKey: "session", identifier: id, generation: 1) { _ in
                    XCTFail("unchanged session should be reused")
                    return true
                }
            }
        }, completion: nil)

        // The new database numbers rows from 1 under a new root, so new s1 has old s2's rowid.
        let new1 = findNode(gdb.record, key: "session", id: "s1")
        let new2 = findNode(gdb.record, key: "session", id: "s2")
        XCTAssertEqual(new1?.rowid, old2.rowid)
        XCTAssertTrue(old2.pod.isEmpty, "a record from the replaced database must not read the new one: \(old2.pod)")
        XCTAssertEqual(new1?.pod["contents"] as? String, "first")
        XCTAssertEqual(new2?.pod["contents"] as? String, "second")
    }

    func testReusedAlwaysEncodedRecordIsNotReloadedByDeltaSave() {
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                sub.alwaysEncoded = true
                sub.encode("payload", forKey: "contents")
                return true
            }
        }, completion: nil)

        guard let saved = gdb.record.childRecord(withKey: "session", identifier: "s1") else {
            XCTFail("expected saved session record")
            return
        }
        XCTAssertTrue(saved.alwaysEncoded)
        XCTAssertFalse(saved.isPodLoaded)

        // The same generation again, so the save reuses the record. If the save didn't skip a
        // reused record, it would detach the record from its own row and then write the released
        // (empty) pod over that row.
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { _ in
                XCTFail("unchanged generation must not re-encode")
                return true
            }
        }, completion: nil)

        XCTAssertTrue(gdb.record.childRecord(withKey: "session", identifier: "s1") === saved)
        XCTAssertFalse(saved.isPodLoaded, "the delta save must not reload the reused record")
        XCTAssertEqual(saved.pod["contents"] as? String, "payload")
    }

    func testRowThatIsNotADictionaryReadsAsEmptyPod() throws {
        gdb.updateSynchronously(true, block: { encoder in
            for id in ["s1", "s2", "s3"] {
                encoder.encodeChild(withKey: "session", identifier: id, generation: 1) { sub in
                    sub.encode("payload-\(id)", forKey: "contents")
                    return true
                }
            }
        }, completion: nil)

        guard let s2 = gdb.record.childRecord(withKey: "session", identifier: "s2"),
              let s3 = gdb.record.childRecord(withKey: "session", identifier: "s3"),
              let rowid2 = s2.rowid,
              let rowid3 = s3.rowid else {
            XCTFail("expected saved session records")
            return
        }
        XCTAssertFalse(s2.isPodLoaded)
        XCTAssertFalse(s3.isPodLoaded)

        // A valid archive whose root is a string, which the row reader's unarchiver accepts. The
        // database thread is idle between saves, so the test can write through its connection.
        let notAPod = try NSKeyedArchiver.archivedData(withRootObject: "not a pod" as NSString,
                                                       requiringSecureCoding: true)
        for rowid in [rowid2, rowid3] {
            try db.executeUpdate("update Node set data = ? where rowid = ?",
                                 withNonOptionalArguments: [notAPod, rowid])
        }

        XCTAssertTrue(s2.pod.isEmpty)

        // Recovery reads s3's row with the same reader on the database thread.
        db.failNextTransaction = true
        gdb.updateSynchronously(true, block: { encoder in
            for id in ["s1", "s2", "s3"] {
                encoder.encodeChild(withKey: "session", identifier: id, generation: 1) { _ in
                    XCTFail("unchanged session should be reused")
                    return true
                }
            }
        }, completion: nil)

        XCTAssertNotNil(gdb.record, "recovery must succeed")
        XCTAssertEqual(findNode(gdb.record, key: "session", id: "s1")?.pod["contents"] as? String, "payload-s1")
        XCTAssertTrue(findNode(gdb.record, key: "session", id: "s3")?.pod.isEmpty ?? false)
    }

    func testDetachedLargeContentRecordHandsOutNoLazyMetadata() {
        let largeKey = iTermLargeContentMetadata.largeContentKey
        func save(_ blobs: [(String, String)], generation: Int) {
            gdb.updateSynchronously(true, block: { encoder in
                encoder.encodeChild(withKey: "session", identifier: "s1", generation: generation) { sub in
                    sub.encode("text", forKey: "contents")
                    for (id, blob) in blobs {
                        sub.encodeChild(withKey: largeKey, identifier: id, generation: generation) { large in
                            large.encode(blob, forKey: "blob")
                            return true
                        }
                    }
                    return true
                }
            }, completion: nil)
        }
        func loadedBlob(_ record: iTermEncoderGraphRecord?) -> String? {
            guard let metadata = record?.propertyListValue as? [AnyHashable: Any],
                  iTermLargeContentMetadata.isLargeContentMetadata(metadata) else {
                return nil
            }
            return gdb.loadLargeContent(withMetadata: metadata)?["blob"] as? String
        }

        save([("lc1", "v1"), ("lc2", "removed")], generation: 1)
        let session = gdb.record.childRecord(withKey: "session", identifier: "s1")
        guard let old1 = session?.childRecord(withKey: largeKey, identifier: "lc1"),
              let old2 = session?.childRecord(withKey: largeKey, identifier: "lc2") else {
            XCTFail("expected saved large-content records")
            return
        }
        // While a record has its row, its lazy metadata loads its own blob.
        XCTAssertEqual(loadedBlob(old1), "v1")
        XCTAssertEqual(loadedBlob(old2), "removed")

        // lc1 is encoded again, so its row is rewritten for the new record. lc2 is gone, so its
        // row is deleted, and SQLite gives its rowid to lc3.
        save([("lc1", "v2"), ("lc3", "newcomer")], generation: 2)
        let newSession = gdb.record.childRecord(withKey: "session", identifier: "s1")
        let new1 = newSession?.childRecord(withKey: largeKey, identifier: "lc1")
        let new3 = newSession?.childRecord(withKey: largeKey, identifier: "lc3")
        XCTAssertEqual(new1?.rowid, old1.rowid)
        XCTAssertEqual(new3?.rowid, old2.rowid, "SQLite reuses the deleted row's rowid")

        for (old, what) in [(old1, "replaced"), (old2, "deleted")] {
            XCTAssertNil(old.propertyListValue,
                         "the \(what) record's lazy metadata loads another record's blob: \(loadedBlob(old) ?? "nil")")
            XCTAssertFalse(old.hasLargeData)
            XCTAssertTrue(old.pod.isEmpty)
        }
        XCTAssertEqual(loadedBlob(new1), "v2")
        XCTAssertEqual(loadedBlob(new3), "newcomer")
    }

    // Saves u1 with two large-content children, reopens the database as after a relaunch, takes
    // each child's lazy-load metadata the way restoring a fold does, and then fails a save that
    // reuses the loaded tree so that recovery rebuilds the database. Rows before recovery: root 1,
    // u1 2, bigA 3, bigB 4. After: new root 1, old root 2, u1 3, bigA 4, bigB 5. With
    // `droppingBigB` the failed save encodes u1 again and reuses only bigA, so there is no bigB
    // afterwards. With `deletingBigBFirst` a save that succeeds does that, which deletes bigB's
    // row, and the failed save reuses its u1.
    private func metadataFromBeforeRecovery(droppingBigB: Bool = false,
                                            deletingBigBFirst: Bool = false) -> (a: [AnyHashable: Any], b: [AnyHashable: Any])? {
        let largeKey = iTermLargeContentMetadata.largeContentKey
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { sub in
                sub.encode("keep-me", forKey: "text")
                for id in ["bigA", "bigB"] {
                    sub.encodeChild(withKey: largeKey, identifier: id, generation: 1) { large in
                        large.encode("keep-\(id)", forKey: "blob")
                        return true
                    }
                }
                return true
            }
        }, completion: nil)

        gdb = nil
        db.close()
        db = FailableEvictionTestDatabase(url: url, lockName: nil)
        gdb = iTermGraphDatabase(database: db)
        gdb.waitUntilReady()

        let u1 = gdb.record.childRecord(withKey: "unchanged", identifier: "u1")
        guard let a = u1?.childRecord(withKey: largeKey, identifier: "bigA")?.propertyListValue as? [AnyHashable: Any],
              let b = u1?.childRecord(withKey: largeKey, identifier: "bigB")?.propertyListValue as? [AnyHashable: Any],
              iTermLargeContentMetadata.isLargeContentMetadata(a),
              iTermLargeContentMetadata.isLargeContentMetadata(b) else {
            XCTFail("expected lazy-load metadata for large content that hasn't been read")
            return nil
        }
        XCTAssertEqual(iTermLargeContentMetadata.rowid(from: a), 3)
        XCTAssertEqual(iTermLargeContentMetadata.rowid(from: b), 4)

        for fails in deletingBigBFirst ? [false, true] : [true] {
            db.failNextTransaction = fails
            gdb.updateSynchronously(true, block: { encoder in
                encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: droppingBigB || deletingBigBFirst ? 2 : 1) { sub in
                    guard droppingBigB || (deletingBigBFirst && !fails) else {
                        XCTFail("unchanged subtree should be reused")
                        return true
                    }
                    sub.encode("keep-me", forKey: "text")
                    sub.encodeChild(withKey: largeKey, identifier: "bigA", generation: 1) { _ in
                        XCTFail("bigA should be reused from the loaded record")
                        return true
                    }
                    return true
                }
            }, completion: nil)
        }
        let recoveredA = findNode(gdb.record, key: "unchanged", id: "u1")?.childRecord(withKey: largeKey, identifier: "bigA")
        XCTAssertEqual(recoveredA?.rowid, 4, "recovery renumbers the rows, so bigA has bigB's old rowid")
        return (a, b)
    }

    private func blob(_ metadata: [AnyHashable: Any]) -> String? {
        return gdb.loadLargeContent(withMetadata: metadata)?["blob"] as? String
    }

    // Makes the next save fail after a recovery. Recovery replaced the connection setUp made, so
    // failNextTransaction no longer reaches the database. Every save updates the root row, the
    // trigger doesn't affect reads, and recovery deletes the file it is in.
    private func failNextSaveAfterRecovery() throws {
        let side = iTermSqliteDatabaseImpl(url: url, lockName: nil)
        XCTAssertTrue(side.open())
        defer {
            side.close()
        }
        try side.executeUpdate("create trigger fail_save before update on Node begin select raise(abort, 'forced failure'); end",
                               withNonOptionalArguments: [])
    }

    func testLazyMetadataFromBeforeRecoveryLoadsTheRowRecoveryMovedItTo() {
        guard let metadata = metadataFromBeforeRecovery() else {
            return
        }
        XCTAssertEqual(blob(metadata.a), "keep-bigA")
        XCTAssertEqual(blob(metadata.b), "keep-bigB")

        // The records recovery published read their own rows, which have other records' old rowids.
        let u1 = findNode(gdb.record, key: "unchanged", id: "u1")
        XCTAssertEqual(u1?.pod["text"] as? String, "keep-me")
        XCTAssertEqual(u1?.childRecord(withKey: iTermLargeContentMetadata.largeContentKey, identifier: "bigA")?.pod["blob"] as? String,
                       "keep-bigA")

        // The next save encodes everything again, because recovery put the old root under a new
        // one. A fold whose lines haven't been read gets them from the database while it encodes.
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { sub in
                sub.encode("keep-me", forKey: "text")
                for (id, lazy) in [("bigA", metadata.a), ("bigB", metadata.b)] {
                    sub.encodeChild(withKey: iTermLargeContentMetadata.largeContentKey, identifier: id, generation: 1) { large in
                        large.merge(self.gdb.loadLargeContent(withMetadata: lazy) ?? [:])
                        return true
                    }
                }
                return true
            }
        }, completion: nil)

        gdb = nil
        db.close()
        db = nil
        let reopenedDB = iTermSqliteDatabaseImpl(url: url, lockName: nil)
        let reopened = iTermGraphDatabase(database: reopenedDB)
        reopened.waitUntilReady()
        defer {
            reopenedDB.close()
        }
        let saved = reopened.record.childRecord(withKey: "unchanged", identifier: "u1")
        for id in ["bigA", "bigB"] {
            XCTAssertEqual(saved?.childRecord(withKey: iTermLargeContentMetadata.largeContentKey, identifier: id)?.pod["blob"] as? String,
                           "keep-\(id)",
                           "the save after recovery must keep \(id)'s content")
        }
    }

    func testLazyMetadataFromBeforeTwoRecoveriesStillLoadsItsRow() throws {
        guard let metadata = metadataFromBeforeRecovery(),
              let nested = gdb.record.childRecord(withKey: "", identifier: "") else {
            XCTFail("expected the old root under the recovered root")
            return
        }
        // Reuse everything recovery published in a save that fails too. The second recovery moves
        // bigA to the rowid bigB had after the first one.
        try failNextSaveAfterRecovery()
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "", identifier: "", generation: nested.generation) { _ in
                XCTFail("the recovered tree should be reused")
                return true
            }
        }, completion: nil)
        XCTAssertFalse(gdb.record.childRecord(withKey: "", identifier: "") === nested, "the save went through recovery again")

        XCTAssertEqual(blob(metadata.a), "keep-bigA")
        XCTAssertEqual(blob(metadata.b), "keep-bigB")
    }

    func testLazyMetadataFromBeforeRecoveryReadsNothingOnceItsRowIsGone() throws {
        guard let metadata = metadataFromBeforeRecovery() else {
            return
        }
        // Replace everything recovery published. Its rows are deleted and the new rows take their
        // rowids: u1 2, bigA 3, bigB 4. The row recovery moved bigA to (4) is the new bigB's now.
        func save(reusing: Bool) {
            gdb.updateSynchronously(true, block: { encoder in
                encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { sub in
                    if reusing {
                        XCTFail("unchanged subtree should be reused")
                    }
                    sub.encode("keep-me", forKey: "text")
                    for id in ["bigA", "bigB"] {
                        sub.encodeChild(withKey: iTermLargeContentMetadata.largeContentKey, identifier: id, generation: 1) { large in
                            large.encode("new-\(id)", forKey: "blob")
                            return true
                        }
                    }
                    return true
                }
            }, completion: nil)
        }
        save(reusing: false)
        let newB = gdb.record.childRecord(withKey: "unchanged", identifier: "u1")?
            .childRecord(withKey: iTermLargeContentMetadata.largeContentKey, identifier: "bigB")
        XCTAssertEqual(newB?.rowid, 4)
        XCTAssertEqual(newB?.pod["blob"] as? String, "new-bigB")
        XCTAssertNil(blob(metadata.a), "metadata for a row that is gone must not load the row that took its rowid")
        XCTAssertNil(blob(metadata.b))

        // A second recovery copies the new bigB from rowid 4. It must not take over the entry
        // for the old bigA, whose row recovery had moved to rowid 4.
        try failNextSaveAfterRecovery()
        save(reusing: true)
        XCTAssertNotNil(gdb.record.childRecord(withKey: "", identifier: ""), "the save went through recovery")
        XCTAssertEqual(findNode(gdb.record, key: "unchanged", id: "u1")?
            .childRecord(withKey: iTermLargeContentMetadata.largeContentKey, identifier: "bigB")?.pod["blob"] as? String,
                       "new-bigB")
        XCTAssertNil(blob(metadata.a), "metadata for a row that is gone must not load another record's row after a later recovery")
    }

    func testLazyMetadataForARowRecoveryDidNotCopyLoadsNothing() throws {
        // The failed save keeps bigA and leaves bigB out. Recovery moves bigA to rowid 4, which
        // was bigB's, and no row has bigB's content.
        guard let metadata = metadataFromBeforeRecovery(droppingBigB: true),
              let nested = gdb.record.childRecord(withKey: "", identifier: "") else {
            XCTFail("expected the old root under the recovered root")
            return
        }
        XCTAssertEqual(blob(metadata.a), "keep-bigA")
        XCTAssertEqual(gdb.loadLargeContent(withMetadata: metadata.b) as NSDictionary?, [:] as NSDictionary,
                       "metadata for a row recovery didn't copy must not load the row that took its rowid")

        // A second recovery moves bigA to rowid 5. bigB's old rowid is the one bigA had in
        // between, and it must still load nothing rather than follow bigA.
        try failNextSaveAfterRecovery()
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "", identifier: "", generation: nested.generation) { _ in
                XCTFail("the recovered tree should be reused")
                return true
            }
        }, completion: nil)
        XCTAssertFalse(gdb.record.childRecord(withKey: "", identifier: "") === nested, "the save went through recovery again")
        XCTAssertEqual(blob(metadata.a), "keep-bigA")
        XCTAssertEqual(gdb.loadLargeContent(withMetadata: metadata.b) as NSDictionary?, [:] as NSDictionary,
                       "metadata for a row recovery didn't copy must not load another row after a later recovery")
    }

    func testLazyMetadataForARowASaveDeletedBeforeRecoveryLoadsNothing() {
        // A save that succeeds deletes bigB's row. Recovery then moves bigA to rowid 4, which was bigB's.
        guard let metadata = metadataFromBeforeRecovery(deletingBigBFirst: true) else {
            return
        }
        XCTAssertEqual(blob(metadata.a), "keep-bigA")
        XCTAssertEqual(gdb.loadLargeContent(withMetadata: metadata.b) as NSDictionary?, [:] as NSDictionary,
                       "metadata for a row a save deleted must not load the row that took its rowid in recovery")
    }

    func testLargeContentPodThatStaysInMemoryLoadsThroughOldMetadataAfterRecovery() throws {
        // The row reader decodes iTermTuple, but the check that decides whether a pod can be
        // released doesn't look inside one, so this pod stays in memory after every save.
        let largeKey = iTermLargeContentMetadata.largeContentKey
        let pair = iTermTuple<NSString, NSString>(object: "left", andObject: "right")
        // Each recovery puts the previous root under a new one.
        func big() -> iTermEncoderGraphRecord? {
            var root: iTermEncoderGraphRecord = gdb.record
            while let nested = root.childRecord(withKey: "", identifier: "") {
                root = nested
            }
            return root.childRecord(withKey: "unchanged", identifier: "u1")?.childRecord(withKey: largeKey, identifier: "big")
        }
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { sub in
                sub.encode("keep-me", forKey: "text")
                sub.encodeChild(withKey: largeKey, identifier: "big", generation: 1) { large in
                    XCTAssertTrue(large.encode(pair, key: "pair"))
                    return true
                }
                return true
            }
        }, completion: nil)
        XCTAssertTrue(big()?.isPodLoaded ?? false, "a pod holding an iTermTuple stays in memory after the save")

        gdb = nil
        db.close()
        db = FailableEvictionTestDatabase(url: url, lockName: nil)
        gdb = iTermGraphDatabase(database: db)
        gdb.waitUntilReady()
        guard let metadata = big()?.propertyListValue as? [AnyHashable: Any],
              iTermLargeContentMetadata.isLargeContentMetadata(metadata) else {
            XCTFail("expected lazy-load metadata for large content that hasn't been read")
            return
        }
        XCTAssertEqual(iTermLargeContentMetadata.rowid(from: metadata), 3)

        // Recovery moves the row to rowid 4. Its record keeps the pod in memory, and the old
        // metadata must still find the row.
        db.failNextTransaction = true
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "unchanged", identifier: "u1", generation: 1) { _ in
                XCTFail("unchanged subtree should be reused from the loaded record")
                return true
            }
        }, completion: nil)
        guard let nested = gdb.record.childRecord(withKey: "", identifier: "") else {
            XCTFail("expected the old root under the recovered root")
            return
        }
        XCTAssertEqual(big()?.rowid, 4)
        XCTAssertTrue(big()?.isPodLoaded ?? false, "the recovered record keeps its pod in memory")
        XCTAssertEqual(gdb.loadLargeContent(withMetadata: metadata)?["pair"] as? NSObject, pair as NSObject,
                       "metadata from before recovery must load the row of a record whose pod stayed in memory")

        // A second recovery copies that record, which was never released, and moves the row again.
        try failNextSaveAfterRecovery()
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "", identifier: "", generation: nested.generation) { _ in
                XCTFail("the recovered tree should be reused")
                return true
            }
        }, completion: nil)
        XCTAssertEqual(big()?.rowid, 5, "the save went through recovery again")
        XCTAssertTrue(big()?.isPodLoaded ?? false)
        XCTAssertEqual(gdb.loadLargeContent(withMetadata: metadata)?["pair"] as? NSObject, pair as NSObject,
                       "metadata from before two recoveries must load the row of a record whose pod stayed in memory")
    }

    func testPodHoldingAValueTheRowReaderCannotDecodeStaysInMemory() {
        // NSURL supports secure coding, so encodeObject:key: accepts it, but the row reader only
        // decodes property-list classes, NSSet, NSNull, NSValue and iTermTuple.
        let link = NSURL(string: "https://example.com/a")!
        func save() {
            gdb.updateSynchronously(true, block: { encoder in
                encoder.encodeChild(withKey: "session", identifier: "direct", generation: 1) { sub in
                    sub.encode("kept", forKey: "name")
                    XCTAssertTrue(sub.encode(link, key: "link"))
                    return true
                }
                encoder.encodeChild(withKey: "session", identifier: "nested", generation: 1) { sub in
                    sub.encode("kept", forKey: "name")
                    XCTAssertTrue(sub.encode(["list": [link]] as NSDictionary, key: "links"))
                    return true
                }
                encoder.encodeChild(withKey: "session", identifier: "keyed", generation: 1) { sub in
                    sub.encode("kept", forKey: "name")
                    XCTAssertTrue(sub.encode([link: "value"] as NSDictionary, key: "byLink"))
                    return true
                }
                encoder.encodeChild(withKey: "session", identifier: "plain", generation: 1) { sub in
                    sub.encode("released", forKey: "name")
                    return true
                }
            }, completion: nil)
        }
        save()
        // A delta save that reuses the records leaves them as they are.
        save()

        guard let direct = gdb.record.childRecord(withKey: "session", identifier: "direct"),
              let nested = gdb.record.childRecord(withKey: "session", identifier: "nested"),
              let keyed = gdb.record.childRecord(withKey: "session", identifier: "keyed"),
              let plain = gdb.record.childRecord(withKey: "session", identifier: "plain") else {
            XCTFail("expected saved session records")
            return
        }
        XCTAssertNotNil(direct.rowid)
        XCTAssertTrue(direct.isPodLoaded, "a pod with a value the row reader can't decode must stay in memory")
        XCTAssertTrue(nested.isPodLoaded, "a pod with such a value inside an array must stay in memory")
        XCTAssertTrue(keyed.isPodLoaded, "a pod with such a value as a dictionary key must stay in memory")
        XCTAssertFalse(plain.isPodLoaded)
        for record in [direct, nested, keyed] {
            XCTAssertEqual(record.pod["name"] as? String, "kept")
        }
        XCTAssertEqual(direct.pod["link"] as? NSURL, link)
        XCTAssertEqual((nested.pod["links"] as? NSDictionary)?["list"] as? [NSURL], [link])
        XCTAssertEqual((keyed.pod["byLink"] as? NSDictionary)?[link] as? String, "value")
        XCTAssertEqual(plain.pod["name"] as? String, "released")
    }

    func testPodWithCollectionsNestedMoreThan32DeepStaysInMemory() {
        // `levels` arrays, one inside the other, around a string.
        func nested(_ levels: Int) -> NSArray {
            var value: NSArray = ["leaf"]
            for _ in 1..<levels {
                value = [value]
            }
            return value
        }
        gdb.updateSynchronously(true, block: { encoder in
            for levels in [31, 32] {
                encoder.encodeChild(withKey: "session", identifier: "deep\(levels)", generation: 1) { sub in
                    XCTAssertTrue(sub.encode(nested(levels), key: "value"))
                    return true
                }
            }
        }, completion: nil)

        guard let deep31 = gdb.record.childRecord(withKey: "session", identifier: "deep31"),
              let deep32 = gdb.record.childRecord(withKey: "session", identifier: "deep32") else {
            XCTFail("expected saved session records")
            return
        }
        // The pod itself is the first level.
        XCTAssertFalse(deep31.isPodLoaded, "a pod with collections 32 levels deep is released")
        XCTAssertTrue(deep32.isPodLoaded, "a pod with collections 33 levels deep must stay in memory")
        XCTAssertEqual(deep31.pod["value"] as? NSArray, nested(31))
        XCTAssertEqual(deep32.pod["value"] as? NSArray, nested(32))
    }

    func testPodWithACollectionThatContainsItselfStaysInMemory() {
        // The archiver writes an array that contains itself, so the save commits. The check that
        // decides whether the pod can be released must still come back, and keep the pod.
        let loop = NSMutableArray(array: ["leaf"])
        loop.add(loop)
        defer {
            loop.removeAllObjects()
        }
        func save() {
            gdb.updateSynchronously(true, block: { encoder in
                encoder.encodeChild(withKey: "session", identifier: "loop", generation: 1) { sub in
                    sub.encode("kept", forKey: "name")
                    XCTAssertTrue(sub.encode(loop, key: "value"))
                    return true
                }
                encoder.encodeChild(withKey: "session", identifier: "plain", generation: 1) { sub in
                    sub.encode("released", forKey: "name")
                    return true
                }
            }, completion: nil)
        }
        save()
        // A delta save that reuses the records leaves them as they are.
        save()

        guard let record = gdb.record.childRecord(withKey: "session", identifier: "loop"),
              let plain = gdb.record.childRecord(withKey: "session", identifier: "plain") else {
            XCTFail("expected saved session records")
            return
        }
        XCTAssertNotNil(record.rowid, "the save must commit")
        XCTAssertTrue(record.isPodLoaded, "a pod with a collection that contains itself must stay in memory")
        XCTAssertFalse(plain.isPodLoaded)
        XCTAssertEqual(record.pod["name"] as? String, "kept")
        XCTAssertTrue((record.pod["value"] as? NSMutableArray) === loop, "the pod must still hold the array itself")
        XCTAssertEqual(loop.count, 2)
        XCTAssertTrue((loop[1] as? NSMutableArray) === loop)
    }

    func testPodThatReachesTheSameArraysOverAndOverStaysInMemory() {
        // Stop at the first failure: if the check walked every path through the deeper pod below,
        // the save would take hours.
        continueAfterFailure = false
        // Each array holds the one below it twice, so there are 2^(levels - 1) paths to the string.
        func shared(_ levels: Int) -> NSArray {
            var value: NSArray = ["leaf"]
            for _ in 1..<levels {
                value = [value, value]
            }
            return value
        }
        for levels in [18, 30] {
            let value = shared(levels)
            gdb.updateSynchronously(true, block: { encoder in
                encoder.encodeChild(withKey: "session", identifier: "shared", generation: levels) { sub in
                    // encodeObject:key: walks every path itself before it stores a value, so merge it in.
                    sub.merge(["value": value])
                    return true
                }
                encoder.encodeChild(withKey: "session", identifier: "plain", generation: levels) { sub in
                    sub.encode("released", forKey: "name")
                    return true
                }
            }, completion: nil)

            guard let record = gdb.record.childRecord(withKey: "session", identifier: "shared"),
                  let plain = gdb.record.childRecord(withKey: "session", identifier: "plain") else {
                XCTFail("expected saved session records")
                return
            }
            XCTAssertNotNil(record.rowid, "the save must commit")
            XCTAssertFalse(plain.isPodLoaded)
            XCTAssertTrue(record.isPodLoaded, "a pod the check reaches more than 2^18 objects in must stay in memory (\(levels) levels)")
            XCTAssertTrue((record.pod["value"] as? NSArray) === value, "the pod must still hold the array itself")
        }
    }

    func testScrollbackBlockOfOneCharacterLinesIsReleased() {
        // A block's pod has a number and an array of 11 values for every line, so a block of the
        // usual size full of one-character lines has about 123000 objects for the check to count.
        let block = LineBlock(rawBufferSize: 8192, absoluteBlockNumber: 0)
        var continuation = screen_char_t()
        continuation.code = unichar(EOL_HARD)
        let line = iTermLineString(content: iTermASCIIString(data: Data("y".utf8), style: screen_char_t(), ea: nil),
                                   eol: EOL_HARD,
                                   continuation: continuation,
                                   metadata: iTermLineStringMetadata(timestamp: 0, rtlFound: false),
                                   bidi: nil,
                                   dirty: false)
        while block.appendLineString(line, width: 80) {
        }
        XCTAssertEqual(block.numRawLines(), 8192)
        let dictionary = block.dictionary()
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "block", identifier: "b1", generation: 1) { sub in
                sub.merge(dictionary)
                return true
            }
        }, completion: nil)

        guard let record = gdb.record.childRecord(withKey: "block", identifier: "b1") else {
            XCTFail("expected a saved block record")
            return
        }
        XCTAssertFalse(record.isPodLoaded, "a full block of one-character lines must be released")
        XCTAssertEqual(record.pod as NSDictionary, dictionary as NSDictionary)
    }

    func testPodsMadeOfClassesTheRowReaderDecodesAreReleasedAndReadBack() {
        let values: [String: Any] = [
            "string": "text",
            "number": NSNumber(value: 42),
            "date": NSDate(timeIntervalSinceReferenceDate: 12345),
            "data": NSData(bytes: [1, 2, 3] as [UInt8], length: 3),
            "null": NSNull(),
            "set": NSSet(array: ["a", NSNull()]),
            "array": ["x", NSNumber(value: 1), ["nested": NSNull()]] as NSArray,
            "dictionary": [NSNumber(value: 7): "numeric key", "set": NSSet(array: [NSNumber(value: 2)])] as NSDictionary,
        ]
        gdb.updateSynchronously(true, block: { encoder in
            encoder.encodeChild(withKey: "session", identifier: "s1", generation: 1) { sub in
                for (key, value) in values {
                    XCTAssertTrue(sub.encode(value, key: key), key)
                }
                return true
            }
        }, completion: nil)

        guard let session = gdb.record.childRecord(withKey: "session", identifier: "s1") else {
            XCTFail("expected saved session record")
            return
        }
        XCTAssertFalse(session.isPodLoaded, "a pod made only of classes the row reader decodes must be released")
        XCTAssertEqual(session.pod as NSDictionary, values as NSDictionary)
    }
}
