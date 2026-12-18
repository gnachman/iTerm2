//
//  GraphDatabaseStorageLifecycleTests.swift
//  ModernTests
//
//  How long the graph database keeps data around, on disk and in memory:
//  - Fold content loaded at launch outlives the rows a save removes, until the next launch.
//  - Rowids still name their rows after the launch-time vacuum.
//  - A failed save recreates the database, and the next save encodes everything.
//  - Fold metadata from before a recovery loads nothing. (iTermGraphDatabaseRecoveryTests.m checks
//    that the driver saves again when the save that recovered asks for it.)
//  - A save drops the pods of the tree it saved.
//

import XCTest
@testable import iTerm2SharedARC

// Fails its next transaction, which makes a save fail and sends iTermGraphDatabase into recovery.
private final class FailableDatabase: iTermSqliteDatabaseImpl {
    var failNextTransaction = false

    override func transaction(_ block: () -> Bool) -> Bool {
        if failNextTransaction {
            failNextTransaction = false
            return false
        }
        return super.transaction(block)
    }
}

private final class WeakReference {
    weak var object: AnyObject?

    init(_ object: AnyObject) {
        self.object = object
    }
}

final class GraphDatabaseStorageLifecycleTests: XCTestCase {
    private var tempDir: URL!
    private var sqlite: FailableDatabase?
    private var graphDatabase: iTermGraphDatabase?

    private var databaseURL: URL {
        return tempDir.appendingPathComponent("graph.sqlite")
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GraphDatabaseStorageLifecycleTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        closeGraphDatabase()
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private struct Row: Equatable, CustomStringConvertible {
        var rowid: Int64
        var key: String
        var identifier: String
        var parent: Int64
        var hasLargeData: Bool

        var description: String {
            return "\(rowid):\(key)[\(identifier)] parent=\(parent)\(hasLargeData ? " large" : "")"
        }
    }

    private func closeGraphDatabase() {
        // Recovery replaces the database the test opened, so close the one in use too.
        if let current = graphDatabase?.db, current !== sqlite {
            current.close()
        }
        graphDatabase = nil
        sqlite?.close()
        sqlite = nil
    }

    // Opens (or reopens, as after a relaunch) a graph database on the per-test file.
    private func openGraphDatabase() -> iTermGraphDatabase {
        closeGraphDatabase()
        let db = FailableDatabase(url: databaseURL, lockName: nil)
        sqlite = db
        let graph = iTermGraphDatabase(database: db)
        graph.waitUntilReady()
        graphDatabase = graph
        return graph
    }

    private func update(_ graph: iTermGraphDatabase,
                        file: StaticString = #filePath,
                        line: UInt = #line,
                        _ block: (iTermGraphEncoder) -> Void) {
        let accepted = graph.updateSynchronously(true, block: block, completion: nil)
        XCTAssertTrue(accepted, "update was rejected", file: file, line: line)
    }

    // Encodes session[id] { name } with an optional fold content child, as FoldMark's interval
    // tree entry does.
    private func encodeSession(_ encoder: iTermGraphEncoder,
                               id: String,
                               generation: Int,
                               fold: String? = nil,
                               didEncode: (() -> Void)? = nil) {
        _ = encoder.encodeChild(withKey: "session", identifier: id, generation: generation) { sub in
            didEncode?()
            sub.encode("name-\(id)", forKey: "name")
            if let fold {
                _ = sub.encodeChild(withKey: iTermLargeContentMetadata.largeContentKey,
                                    identifier: "",
                                    generation: generation) { large in
                    large.encode(fold, forKey: "lines")
                    return true
                }
            }
            return true
        }
    }

    // The database the graph database uses now. Recovery replaces the one the test opened.
    private func currentDatabase() throws -> iTermDatabase {
        if let graphDatabase {
            return try XCTUnwrap(graphDatabase.db)
        }
        return try XCTUnwrap(sqlite)
    }

    private func rows() throws -> [Row] {
        let rs = try XCTUnwrap(try currentDatabase().executeQuery(
            "select rowid, key, identifier, parent, (large_data is not null) as has_large from Node order by rowid",
            withNonOptionalArguments: []))
        defer { rs.close() }
        var result = [Row]()
        while rs.next() {
            result.append(Row(rowid: rs.longLongInt(forColumn: "rowid"),
                              key: rs.string(forColumn: "key") ?? "",
                              identifier: rs.string(forColumn: "identifier") ?? "",
                              parent: rs.longLongInt(forColumn: "parent"),
                              hasLargeData: rs.longLongInt(forColumn: "has_large") != 0))
        }
        return result
    }

    private func session(_ graph: iTermGraphDatabase, _ id: String) -> iTermEncoderGraphRecord? {
        return graph.record?.childRecord(withKey: "session", identifier: id)
    }

    // The lazy-load metadata a fold restored from this database would hold.
    private func foldMetadata(_ graph: iTermGraphDatabase, _ id: String) throws -> [AnyHashable: Any] {
        let record = try XCTUnwrap(session(graph, id))
        let large = try XCTUnwrap(record.childRecord(withKey: iTermLargeContentMetadata.largeContentKey,
                                                     identifier: ""))
        let metadata = try XCTUnwrap(large.propertyListValue as? [AnyHashable: Any])
        XCTAssertTrue(iTermLargeContentMetadata.isLargeContentMetadata(metadata),
                      "a fold loaded from the database should get lazy-load metadata, not its content")
        return metadata
    }

    private func names(_ graph: iTermGraphDatabase) -> [String: String] {
        var result = [String: String]()
        for child in graph.record?.graphRecords ?? [] where child.key == "session" {
            result[child.identifier] = child.pod["name"] as? String
        }
        return result
    }

    private func forEachRecord(_ root: iTermEncoderGraphRecord?, _ block: (iTermEncoderGraphRecord) -> Void) {
        guard let root else {
            return
        }
        block(root)
        for child in root.graphRecords {
            forEachRecord(child, block)
        }
    }

    // MARK: - Fold content outlives its rows until the next launch

    func testRemovingFoldContentLoadedAtLaunchOrphansItsRow() throws {
        update(openGraphDatabase()) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "folded lines")
            encodeSession(encoder, id: "s2", generation: 1)
        }
        let relaunched = openGraphDatabase()
        let foldRowID = try XCTUnwrap(try rows().first { $0.hasLargeData }?.rowid)

        // Close s1.
        update(relaunched) { encoder in
            encodeSession(encoder, id: "s2", generation: 1)
        }

        let after = try rows()
        XCTAssertNil(after.first { $0.key == "session" && $0.identifier == "s1" },
                     "the closed session's own row is deleted")
        XCTAssertEqual(after.first { $0.rowid == foldRowID }?.parent, -1,
                       "the fold content row is kept, detached from the tree: \(after)")
    }

    // A fold created in this run holds its content in memory, so nothing reads its row again.
    func testRemovingFoldContentWrittenThisRunDeletesItsRow() throws {
        let graph = openGraphDatabase()
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "folded lines")
            encodeSession(encoder, id: "s2", generation: 1)
        }

        update(graph) { encoder in
            encodeSession(encoder, id: "s2", generation: 1)
        }

        XCTAssertEqual(try rows().filter { $0.hasLargeData || $0.parent == -1 }, [])
    }

    // A session restored at launch, closed, and saved before undo: its folds still expand.
    func testDeferredFoldContentStillLoadsAfterItsSessionIsSavedAway() throws {
        update(openGraphDatabase()) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "folded lines")
        }

        let relaunched = openGraphDatabase()
        let metadata = try foldMetadata(relaunched, "s1")
        // Close s1. Add another fold so the next insert would take a free rowid.
        update(relaunched) { encoder in
            encodeSession(encoder, id: "s2", generation: 2, fold: "other lines")
        }

        let content = relaunched.loadLargeContent(withMetadata: metadata)
        XCTAssertEqual(content?["lines"] as? String, "folded lines")
    }

    func testOpeningDeletesOrphanedFoldContent() throws {
        update(openGraphDatabase()) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "folded lines")
        }
        let relaunched = openGraphDatabase()
        update(relaunched) { _ in }
        XCTAssertTrue(try rows().contains { $0.parent == -1 }, "precondition: a fold row was orphaned")

        _ = openGraphDatabase()

        XCTAssertEqual(try rows().filter { $0.hasLargeData || $0.parent == -1 }, [])
    }

    // MARK: - Vacuum

    // A launch after rows were deleted vacuums, then a save changes and deletes records. VACUUM
    // keeps rowids here only because Node has an index; the parent column depends on that too.
    func testSaveAfterRelaunchUpdatesTheRightRows() throws {
        let graph = openGraphDatabase()
        update(graph) { encoder in
            for id in ["a", "b", "c", "d"] {
                encodeSession(encoder, id: id, generation: 1)
            }
        }
        // Delete b, leaving a gap in the rowids.
        update(graph) { encoder in
            for id in ["a", "c", "d"] {
                encodeSession(encoder, id: id, generation: 1)
            }
        }

        let relaunched = openGraphDatabase()
        relaunched.doHousekeeping()
        // Change c and delete d.
        update(relaunched) { encoder in
            encodeSession(encoder, id: "a", generation: 1)
            _ = encoder.encodeChild(withKey: "session", identifier: "c", generation: 2) { sub in
                sub.encode("changed", forKey: "name")
                return true
            }
        }

        XCTAssertEqual(names(openGraphDatabase()), ["a": "name-a", "c": "changed"])
    }

    // MARK: - Recovery

    func testFailedSaveRecreatesDatabaseAndNextSaveEncodesEverything() throws {
        let graph = openGraphDatabase()
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1)
            encodeSession(encoder, id: "s2", generation: 1)
        }

        // An asynchronous save, like the ones made while the app runs. The driver saves again
        // when it finishes.
        sqlite?.failNextTransaction = true
        XCTAssertTrue(graph.updateSynchronously(false, block: { encoder in
            encodeSession(encoder, id: "s1", generation: 1)
            encodeSession(encoder, id: "s2", generation: 2)
        }, completion: nil))
        graph.thread.dispatchSync { _ in }

        XCTAssertNil(graph.record, "a failed save leaves no saved tree to diff against")
        XCTAssertTrue(graph.needsFullSave)
        XCTAssertEqual(try rows(), [], "recovery recreates an empty database")

        var unchangedSessionEncoded = false
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, didEncode: { unchangedSessionEncoded = true })
            encodeSession(encoder, id: "s2", generation: 2)
        }

        XCTAssertTrue(unchangedSessionEncoded, "the save after recovery encodes from live objects")
        XCTAssertFalse(graph.needsFullSave)
        XCTAssertEqual(names(openGraphDatabase()), ["s1": "name-s1", "s2": "name-s2"])
    }

    // The final save at quit is synchronous, and nothing runs after it to save again.
    func testSynchronousSaveThatRecoversSavesEverythingBeforeReturning() throws {
        let graph = openGraphDatabase()
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1)
        }

        sqlite?.failNextTransaction = true
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1)
            encodeSession(encoder, id: "s2", generation: 2)
        }

        XCTAssertFalse(graph.needsFullSave)
        XCTAssertEqual(names(openGraphDatabase()), ["s1": "name-s1", "s2": "name-s2"])
    }

    func testRecoveryMakesEarlierFoldMetadataLoadNothing() throws {
        update(openGraphDatabase()) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "old lines")
        }

        let relaunched = openGraphDatabase()
        let metadata = try foldMetadata(relaunched, "s1")
        let oldRowID = try XCTUnwrap(iTermLargeContentMetadata.rowid(from: metadata))
        XCTAssertEqual(relaunched.loadLargeContent(withMetadata: metadata)?["lines"] as? String, "old lines")

        sqlite?.failNextTransaction = true
        update(relaunched) { encoder in
            encodeSession(encoder, id: "s1", generation: 2, fold: "old lines")
        }
        // The full save gives the old rowid to different fold content.
        update(relaunched) { encoder in
            encodeSession(encoder, id: "s9", generation: 3, fold: "new lines")
        }
        XCTAssertEqual(try rows().first { $0.rowid == oldRowID.int64Value }?.hasLargeData, true,
                       "precondition: the old rowid names another fold's row in the new database")

        XCTAssertNil(relaunched.loadLargeContent(withMetadata: metadata))
    }

    func testMetadataFromTheCurrentDatabaseStillLoadsAfterSaves() throws {
        update(openGraphDatabase()) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "lines")
        }
        let relaunched = openGraphDatabase()
        let metadata = try foldMetadata(relaunched, "s1")
        update(relaunched) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "lines")
            encodeSession(encoder, id: "s2", generation: 2)
        }

        XCTAssertEqual(relaunched.loadLargeContent(withMetadata: metadata)?["lines"] as? String, "lines")
    }

    // MARK: - Dropping pods after a save

    func testSaveDropsThePodsItSaved() throws {
        let graph = openGraphDatabase()
        var payloads = [WeakReference]()
        autoreleasepool {
            update(graph) { encoder in
                for i in 0..<4 {
                    _ = encoder.encodeChild(withKey: "session", identifier: "s\(i)", generation: 1) { sub in
                        let payload = NSData(data: Data(repeating: UInt8(i), count: 64 * 1024))
                        payloads.append(WeakReference(payload))
                        // encodeObject:key: stores this NSData as is, so the weak reference shows
                        // whether the record still holds it.
                        XCTAssertTrue(sub.encode(payload, key: "contents"))
                        return true
                    }
                }
            }
        }

        XCTAssertEqual(payloads.filter { $0.object != nil }.count, 0, "saved payloads are still in memory")
        forEachRecord(graph.record) { record in
            XCTAssertTrue(record.isPodDropped, "\(record.compactDescription) kept its pod")
        }
    }

    func testUnchangedRecordsAreNotReencodedOrReadAfterTheirPodsAreDropped() throws {
        let graph = openGraphDatabase()
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1)
        }
        let s1 = try XCTUnwrap(session(graph, "s1"))

        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, didEncode: {
                XCTFail("an unchanged session must not be encoded again")
            })
            encodeSession(encoder, id: "s2", generation: 2)
        }

        XCTAssertTrue(session(graph, "s1") === s1, "the unchanged record is reused")
        XCTAssertTrue(s1.isPodDropped)
        XCTAssertEqual(names(openGraphDatabase()), ["s1": "name-s1", "s2": "name-s2"])
    }

    func testFirstSaveAfterLaunchDropsTheLoadedPods() throws {
        update(openGraphDatabase()) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "lines")
        }

        let relaunched = openGraphDatabase()
        let s1 = try XCTUnwrap(session(relaunched, "s1"))
        XCTAssertFalse(s1.isPodDropped, "restoration reads the loaded tree, so loading keeps its pods")
        XCTAssertEqual(s1.pod["name"] as? String, "name-s1")

        update(relaunched) { encoder in
            encodeSession(encoder, id: "s1", generation: 1, fold: "lines")
        }

        forEachRecord(relaunched.record) { record in
            XCTAssertTrue(record.isPodDropped, "\(record.compactDescription) kept its pod")
        }
        XCTAssertEqual(names(openGraphDatabase()), ["s1": "name-s1"])
    }

    func testDroppedRecordsAreEqualOnlyToThemselves() throws {
        let graph = openGraphDatabase()
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1)
        }
        let s1 = try XCTUnwrap(session(graph, "s1"))
        let twin = iTermEncoderGraphRecord.withPODs(["name": "something else"],
                                                    graphs: [],
                                                    generation: s1.generation,
                                                    key: s1.key,
                                                    identifier: s1.identifier,
                                                    rowid: s1.rowid)
        twin.dropPod()

        XCTAssertTrue(s1.isEqual(s1))
        XCTAssertFalse(s1.isEqual(twin), "a dropped pod can't be compared, so it can't be called equal")
    }

    func testDescriptionOfDroppedRecordDoesNotReadItsPod() throws {
        let graph = openGraphDatabase()
        update(graph) { encoder in
            encodeSession(encoder, id: "s1", generation: 1)
        }
        let s1 = try XCTUnwrap(session(graph, "s1"))

        XCTAssertTrue(s1.description.contains("pod=<dropped>"), s1.description)
    }
}
