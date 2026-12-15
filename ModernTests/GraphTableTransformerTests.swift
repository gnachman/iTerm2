//
//  GraphTableTransformerTests.swift
//  ModernTests
//
//  Ported from iTerm2XCTests/iTermCodingTests.m. Covers turning Node table rows
//  back into an iTermEncoderGraphRecord tree with iTermGraphTableTransformer.
//

import XCTest
@testable import iTerm2SharedARC

final class GraphTableTransformerTests: XCTestCase {

    // MARK: - Helpers

    // Row format: [key, identifier, parent, rowid, data, generation, has_large_data]
    private func row(_ key: String,
                     _ identifier: String,
                     parent: Int,
                     rowid: Int,
                     data: Data = Data(),
                     generation: Int = 0,
                     hasLargeData: Bool = false) -> [Any] {
        return [key,
                identifier,
                NSNumber(value: parent),
                NSNumber(value: rowid),
                data,
                NSNumber(value: generation),
                NSNumber(value: hasLargeData)]
    }

    private func serialize(_ pod: [String: Any]) throws -> Data {
        // The method returns nil when archiving fails, so Swift imports it as throwing. A
        // failure fails the test instead of becoming empty data.
        return try NSData.it_data(withSecurelyArchivedObject: pod as NSDictionary)
    }

    private func record(pod: [String: Any] = [:],
                        graphs: [iTermEncoderGraphRecord] = [],
                        generation: Int = 0,
                        key: String,
                        identifier: String,
                        rowid: Int) -> iTermEncoderGraphRecord {
        return iTermEncoderGraphRecord.withPODs(pod,
                                                graphs: graphs,
                                                generation: generation,
                                                key: key,
                                                identifier: identifier,
                                                rowid: NSNumber(value: rowid))
    }

    // MARK: - Tests

    /*
     <root vk1=vv1 vk2=@123 vk3=date vk4=data>
       <k2>
         <k4[i1]>
         <k4[i2]>
           <k5 vv2=vk5>
     */
    func testHappyPathBuildsTreeFromUnorderedRows() throws {
        let data = Data("xyz".utf8)
        let date = Date(timeIntervalSince1970: 1000000000)
        let rootPOD: [String: Any] = ["vk1": "vv1", "vk2": 123, "vk3": date, "vk4": data]
        let k5POD: [String: Any] = ["vv2": "vk5"]
        let nodes: [[Any]] = [
            row("k5", "", parent: 3, rowid: 5, data: try serialize(k5POD)),
            row("k4", "i1", parent: 2, rowid: 4),
            row("k4", "i2", parent: 2, rowid: 3),
            row("k2", "", parent: 1, rowid: 2),
            row("", "", parent: 0, rowid: 1, data: try serialize(rootPOD)),
        ]

        let transformer = iTermGraphTableTransformer(nodeRows: nodes)
        let actual = try XCTUnwrap(transformer.root)
        XCTAssertNil(transformer.lastError)

        let expectedK4Children = [
            record(pod: k5POD, key: "k5", identifier: "", rowid: 5),
        ]
        let expectedK2Children = [
            record(graphs: expectedK4Children, key: "k4", identifier: "i2", rowid: 3),
            record(key: "k4", identifier: "i1", rowid: 4),
        ]
        let expectedRootGraphs = [
            record(graphs: expectedK2Children, key: "k2", identifier: "", rowid: 2),
        ]
        let expected = record(pod: rootPOD, graphs: expectedRootGraphs, key: "", identifier: "", rowid: 1)
        XCTAssertEqual(actual, expected)
    }

    func testRootIsCachedAcrossAccesses() throws {
        let transformer = iTermGraphTableTransformer(nodeRows: [row("", "", parent: 0, rowid: 1)])
        let first = try XCTUnwrap(transformer.root)
        let second = try XCTUnwrap(transformer.root)
        XCTAssertTrue(first === second)
    }

    func testGenerationColumnIsRestored() throws {
        let nodes: [[Any]] = [
            row("", "", parent: 0, rowid: 1, generation: 7),
            row("child", "", parent: 1, rowid: 2, generation: 3),
        ]
        let root = try XCTUnwrap(iTermGraphTableTransformer(nodeRows: nodes).root)
        XCTAssertEqual(root.generation, 7)
        XCTAssertEqual(root.childRecord(withKey: "child", identifier: "")?.generation, 3)
    }

    func testEmptyDataYieldsEmptyPOD() throws {
        let root = try XCTUnwrap(iTermGraphTableTransformer(nodeRows: [row("", "", parent: 0, rowid: 1)]).root)
        XCTAssertEqual(root.pod as NSDictionary, [:])
    }

    func testMissingFieldInNodeRowFails() {
        let transformer = iTermGraphTableTransformer(nodeRows: [["", ""]])
        XCTAssertNil(transformer.root)
        XCTAssertNotNil(transformer.lastError)
    }

    func testMistypedFieldInNodeRowFails() {
        let nodes: [[Any]] = [
            [NSNumber(value: 666), "", NSNumber(value: 0), NSNumber(value: 1), Data(), NSNumber(value: 0), NSNumber(value: false)],
        ]
        let transformer = iTermGraphTableTransformer(nodeRows: nodes)
        XCTAssertNil(transformer.root)
        XCTAssertNotNil(transformer.lastError)
    }

    func testTwoRootsFails() {
        let nodes: [[Any]] = [
            row("", "", parent: 0, rowid: 1),
            row("", "", parent: 0, rowid: 2),
        ]
        let transformer = iTermGraphTableTransformer(nodeRows: nodes)
        XCTAssertNil(transformer.root)
        XCTAssertNotNil(transformer.lastError)
    }

    func testNoRootFails() {
        let nodes: [[Any]] = [
            row("child", "", parent: 1, rowid: 2),
        ]
        let transformer = iTermGraphTableTransformer(nodeRows: nodes)
        XCTAssertNil(transformer.root)
    }

    func testChildWithBadParentFails() {
        let nodes: [[Any]] = [
            row("", "", parent: 0, rowid: 1),
            row("child", "", parent: 666, rowid: 2),
        ]
        let transformer = iTermGraphTableTransformer(nodeRows: nodes)
        XCTAssertNil(transformer.root)
        XCTAssertNotNil(transformer.lastError)
    }

    func testEmptyTableHasNoRoot() {
        let transformer = iTermGraphTableTransformer(nodeRows: [])
        XCTAssertNil(transformer.root)
    }

    // MARK: - Malformed rows and unusual tables

    private let errorDomain = "com.iterm2.graph-transformer"

    // The record's pod exactly as the record holds it. Reading `pod` from Swift would convert it
    // to a Swift dictionary, which loses its key order and cannot hold anything else.
    private func rawPOD(_ record: iTermEncoderGraphRecord) -> AnyObject? {
        return record.perform(#selector(getter: iTermEncoderGraphRecord.pod))?.takeUnretainedValue()
    }

    private func assertError(_ transformer: iTermGraphTableTransformer,
                             _ description: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertNil(transformer.root, file: file, line: line)
        guard let error = transformer.lastError as NSError? else {
            XCTFail("No error", file: file, line: line)
            return
        }
        XCTAssertEqual(error.domain, errorDomain, file: file, line: line)
        XCTAssertEqual(error.code, 1, file: file, line: line)
        XCTAssertEqual(error.localizedDescription, description, file: file, line: line)
    }

    func testRowWithTooFewOrTooManyItemsReportsTheRow() {
        for count in [0, 1, 6, 8] {
            let bad = NSArray(array: Array(row("k", "", parent: 1, rowid: 2) + [NSNumber(value: 9)]).prefix(count).map { $0 })
            let transformer = iTermGraphTableTransformer(nodeRows: [row("", "", parent: 0, rowid: 1), bad,
                                                                    ["also bad"]])
            assertError(transformer, String(format: "Wrong number of items in row: %@", bad))
        }
    }

    func testRowWhoseKeyIdentifierOrParentHasTheWrongTypeIsBad() {
        for index in 0..<3 {
            var items = row("k", "i", parent: 1, rowid: 2)
            items[index] = index == 2 ? "1" as Any : NSNumber(value: 1) as Any
            let bad = NSArray(array: items)
            let transformer = iTermGraphTableTransformer(nodeRows: [row("", "", parent: 0, rowid: 1), bad])
            assertError(transformer, String(format: "Bad row: %@", bad))
        }
    }

    func testOptionalColumnsWithTheWrongTypeTakeTheirDefaults() throws {
        let items: [Any] = ["", "", NSNumber(value: 0), NSNumber(value: 1), "not data", "7", "yes"]
        let transformer = iTermGraphTableTransformer(nodeRows: [items])
        let root = try XCTUnwrap(transformer.root)
        XCTAssertNil(transformer.lastError)
        XCTAssertEqual(root.generation, 0)
        XCTAssertFalse(root.hasLargeData)
        XCTAssertEqual(rawPOD(root) as? NSDictionary, NSDictionary())
    }

    func testDataThatDoesNotDecodeGivesAnEmptyPodAndNoError() throws {
        let transformer = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1, data: Data("not an archive".utf8)),
        ])
        let root = try XCTUnwrap(transformer.root)
        XCTAssertNil(transformer.lastError)
        XCTAssertEqual(rawPOD(root) as? NSDictionary, NSDictionary())
    }

    func testAnArchivedObjectThatIsNotADictionaryBecomesThePodUnchanged() throws {
        let archived = try NSData.it_data(withSecurelyArchivedObject: ["x", "y"] as NSArray)
        let root = try XCTUnwrap(iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1, data: archived),
        ]).root)
        XCTAssertEqual(rawPOD(root) as? NSArray, ["x", "y"] as NSArray)
    }

    func testPodKeepsTheKeyOrderOfTheUnarchivedDictionary() throws {
        var pod = [String: Any]()
        for i in 0..<40 {
            pod["key\(i)"] = i
        }
        let archived = try serialize(pod)
        let unarchived = try XCTUnwrap((archived as NSData).it_unarchivedObjectOfBasicClasses() as? NSDictionary)
        let root = try XCTUnwrap(iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1, data: archived),
        ]).root)
        let actual = try XCTUnwrap(rawPOD(root) as? NSDictionary)
        XCTAssertEqual(actual, unarchived)
        XCTAssertEqual(actual.allKeys as? [String], unarchived.allKeys as? [String])
    }

    func testTwoRootsReportsAnError() {
        let transformer = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1),
            row("child", "", parent: 1, rowid: 2),
            row("", "", parent: 0, rowid: 3),
        ])
        assertError(transformer, "Two roots found")
    }

    func testTheSameRootRowTwiceIsTwoRoots() {
        let transformer = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1),
            row("", "", parent: 0, rowid: 1),
        ])
        assertError(transformer, "Two roots found")
    }

    func testDanglingParentReportsParentAndNode() {
        let transformer = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1),
            row("child", "", parent: 666, rowid: 2),
        ])
        assertError(transformer, "Dangling parent pointer 666 from 2")
    }

    func testRowWithParentZeroAndAKeyIsNotARoot() {
        let withRoot = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1),
            row("k", "", parent: 0, rowid: 2),
        ])
        assertError(withRoot, "Dangling parent pointer 0 from 2")

        let alone = iTermGraphTableTransformer(nodeRows: [row("k", "", parent: 0, rowid: 2)])
        XCTAssertNil(alone.root)
        XCTAssertNil(alone.lastError)
    }

    func testRootRowKeepsItsIdentifier() throws {
        let root = try XCTUnwrap(iTermGraphTableTransformer(nodeRows: [
            row("", "abc", parent: 0, rowid: 1),
        ]).root)
        XCTAssertEqual(root.key, "")
        XCTAssertEqual(root.identifier, "abc")
        XCTAssertEqual(root.rowid, NSNumber(value: 1))
    }

    func testFractionalParentBelowOneMakesARoot() throws {
        var items = row("", "", parent: 0, rowid: 1)
        items[2] = NSNumber(value: 0.5)
        let transformer = iTermGraphTableTransformer(nodeRows: [items])
        let root = try XCTUnwrap(transformer.root)
        XCTAssertEqual(root.rowid, NSNumber(value: 1))
    }

    func testCyclesThatDoNotReachTheRootAreDropped() throws {
        let transformer = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1),
            row("a", "", parent: 3, rowid: 2),
            row("b", "", parent: 2, rowid: 3),
            row("c", "", parent: 4, rowid: 4),
            row("d", "", parent: 1, rowid: 5),
        ])
        let root = try XCTUnwrap(transformer.root)
        XCTAssertNil(transformer.lastError)
        XCTAssertEqual(root.graphRecords.map(\.key), ["d"])
    }

    func testDuplicateRowidKeepsTheLastRow() throws {
        let transformer = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1),
            row("a", "", parent: 1, rowid: 2),
            row("b", "", parent: 1, rowid: 2),
        ])
        let root = try XCTUnwrap(transformer.root)
        XCTAssertEqual(root.graphRecords.map(\.key), ["b"])
    }

    func testRowThatReplacesTheRootRowBuildsTheRootRecord() throws {
        let transformer = iTermGraphTableTransformer(nodeRows: [
            row("", "", parent: 0, rowid: 1),
            row("x", "id", parent: 7, rowid: 1),
            row("child", "", parent: 1, rowid: 2),
        ])
        let root = try XCTUnwrap(transformer.root)
        XCTAssertNil(transformer.lastError)
        XCTAssertEqual(root.key, "x")
        XCTAssertEqual(root.identifier, "id")
        XCTAssertEqual(root.graphRecords.map(\.key), ["child"])
    }

    // Siblings come out in the order in which a mutable dictionary keyed by row ID, filled in row
    // order, enumerates its keys.
    func testSiblingsFollowTheOrderOfAnNSDictionaryOfRowIDs() throws {
        let rowids = (0..<60).map { 1000 + ($0 * 7919) % 4099 }
        var nodes: [[Any]] = [row("", "", parent: 0, rowid: 1)]
        let reference = NSMutableDictionary()
        reference[NSNumber(value: 1)] = NSMutableDictionary()
        for rowid in rowids {
            nodes.append(row("k", "\(rowid)", parent: 1, rowid: rowid))
            reference[NSNumber(value: rowid)] = NSMutableDictionary()
        }
        var expected = [Int]()
        reference.enumerateKeysAndObjects { key, _, _ in
            let value = (key as? NSNumber)?.intValue ?? -1
            if value != 1 {
                expected.append(value)
            }
        }
        XCTAssertNotEqual(expected, rowids)
        XCTAssertNotEqual(expected, rowids.sorted())

        let root = try XCTUnwrap(iTermGraphTableTransformer(nodeRows: nodes).root)
        XCTAssertEqual(root.graphRecords.map { $0.rowid?.intValue ?? -1 }, expected)
    }

    func testLargeDataRowLeavesThePodUnloadedAndKeepsTheDatabase() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GraphTableTransformerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let sqlite = iTermSqliteDatabaseImpl(url: directory.appendingPathComponent("graph.sqlite"), lockName: nil)
        defer {
            sqlite.close()
        }
        let graph = iTermGraphDatabase(database: sqlite)
        graph.waitUntilReady()

        let largeKey = iTermLargeContentMetadata.largeContentKey
        let nodes: [[Any]] = [
            row("", "", parent: 0, rowid: 1),
            row(largeKey, "", parent: 1, rowid: 2, data: Data("not an archive".utf8), generation: 5,
                hasLargeData: true),
        ]
        let transformer = iTermGraphTableTransformer(nodeRows: nodes, database: graph)
        let root = try XCTUnwrap(transformer.root)
        XCTAssertTrue(root.database === graph)
        XCTAssertFalse(root.hasLargeData)
        let child = try XCTUnwrap(root.childRecord(withKey: largeKey, identifier: ""))
        XCTAssertTrue(child.hasLargeData)
        XCTAssertTrue(child.database === graph)
        XCTAssertEqual(child.databaseEpoch, graph.epoch)
        XCTAssertEqual(child.generation, 5)
        let metadata = try XCTUnwrap(child.propertyListValue as? [AnyHashable: Any])
        XCTAssertTrue(iTermLargeContentMetadata.isLargeContentMetadata(metadata))
        XCTAssertEqual(iTermLargeContentMetadata.rowid(from: metadata), NSNumber(value: 2))

        let withoutDatabase = try XCTUnwrap(iTermGraphTableTransformer(nodeRows: nodes).root)
        XCTAssertNil(withoutDatabase.database)
        XCTAssertTrue(try XCTUnwrap(withoutDatabase.childRecord(withKey: largeKey, identifier: "")).hasLargeData)
    }
}
