//
//  TSVParserTests.swift
//  ModernTests
//
//  Characterization tests for TSVParser, TSVDocument and the NSString(TSV)
//  category, which parse the tab-separated replies tmux gives to
//  list-windows. Each line of a reply is a record and each tab separates
//  two fields; a record with fewer fields than were asked for is dropped.
//  Some tmux builds (3.4-next) sent a backslash and a t in place of each
//  tab, so a caller can ask for those to be split on too.
//

import XCTest
@testable import iTerm2SharedARC

final class TSVParserTests: XCTestCase {
    private func records(of document: TSVDocument) -> [[String]]? {
        return document.records as? [[String]]
    }

    // MARK: - +documentFromString:withFields:workAroundTabBug:

    func testNilStringGivesNoDocument() {
        XCTAssertNil(TSVParser.document(from: nil, withFields: ["a"], workAroundTabBug: false))
        XCTAssertNil(TSVParser.document(from: nil, withFields: ["a"], workAroundTabBug: true))
    }

    func testLinesAreRecordsAndTabsSeparateFields() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "1\tone\n2\ttwo",
                                                        withFields: ["id", "name"],
                                                        workAroundTabBug: false))
        XCTAssertEqual(records(of: document), [["1", "one"], ["2", "two"]])
    }

    func testRecordsWithTooFewFieldsAreDroppedAndExtraFieldsKept() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "a\tb\nc\nd\te\tf\n",
                                                        withFields: ["x", "y"],
                                                        workAroundTabBug: false))
        // "c" and the empty line after the last line feed have one field each.
        XCTAssertEqual(records(of: document), [["a", "b"], ["d", "e", "f"]])
    }

    func testAnEmptyLineIsARecordOfOneEmptyField() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "",
                                                        withFields: ["x"],
                                                        workAroundTabBug: false))
        XCTAssertEqual(records(of: document), [[""]])
        let trailing = try XCTUnwrap(TSVParser.document(from: "a\n",
                                                        withFields: ["x"],
                                                        workAroundTabBug: true))
        XCTAssertEqual(records(of: trailing), [["a"], [""]])
    }

    func testTheTabBugWorkaroundSplitsOnBackslashTOnlyWhenALineHasNoTab() throws {
        let reply = "a\\tb\nc\td\\te"
        let worked = try XCTUnwrap(TSVParser.document(from: reply,
                                                      withFields: ["x", "y"],
                                                      workAroundTabBug: true))
        // The second line has a real tab, so its backslash and t stay in the field.
        XCTAssertEqual(records(of: worked), [["a", "b"], ["c", "d\\te"]])

        let plain = try XCTUnwrap(TSVParser.document(from: reply,
                                                     withFields: ["x", "y"],
                                                     workAroundTabBug: false))
        XCTAssertEqual(records(of: plain), [["c", "d\\te"]])
    }

    func testTheTabBugWorkaroundKeepsALineWithNeitherSeparatorWhole() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "a\\b",
                                                        withFields: ["x"],
                                                        workAroundTabBug: true))
        XCTAssertEqual(records(of: document), [["a\\b"]])
    }

    func testATabOrLineFeedFollowedByACombiningMarkDoesNotSeparate() throws {
        // The separators are found the way -[NSString componentsSeparatedByString:]
        // finds them, which treats a tab or line feed followed by a combining
        // mark as one character that does not match the bare separator.
        let document = try XCTUnwrap(TSVParser.document(from: "a\t\u{301}b\tc\nd\n\u{301}e\tf",
                                                        withFields: ["x", "y"],
                                                        workAroundTabBug: false))
        XCTAssertEqual(records(of: document), [["a\t\u{301}b", "c"], ["d\n\u{301}e", "f"]])
    }

    func testNilFieldsKeepEveryLineAndLeaveNoColumns() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "a\n\tb",
                                                        withFields: nil,
                                                        workAroundTabBug: false))
        XCTAssertNil(document.columns)
        XCTAssertEqual(records(of: document), [["a"], ["", "b"]])
        XCTAssertNil(document.value(inRecord: ["a"], forField: "a"))
    }

    func testColumnsAreTheFieldsAskedFor() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "1\t2",
                                                        withFields: ["first", "second"],
                                                        workAroundTabBug: false))
        XCTAssertEqual(document.columns?.count, 2)
        let record = try XCTUnwrap(records(of: document)?.first)
        XCTAssertEqual(document.value(inRecord: record, forField: "first"), "1")
        XCTAssertEqual(document.value(inRecord: record, forField: "second"), "2")
    }

    // MARK: - TSVDocument

    func testANewDocumentHasNoRecordsAndNoColumns() {
        let document = TSVDocument()
        XCTAssertNil(document.columns)
        XCTAssertEqual(document.records.count, 0)
    }

    func testValueInRecordLooksUpTheFieldsColumn() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "",
                                                        withFields: ["a", "b", "c"],
                                                        workAroundTabBug: false))
        XCTAssertEqual(document.value(inRecord: ["1", "2", "3"], forField: "a"), "1")
        XCTAssertEqual(document.value(inRecord: ["1", "2", "3"], forField: "c"), "3")
        XCTAssertNil(document.value(inRecord: ["1", "2", "3"], forField: "d"))
        // A record shorter than the field's column gives nil.
        XCTAssertNil(document.value(inRecord: ["1", "2"], forField: "c"))
        XCTAssertNil(document.value(inRecord: nil, forField: "a"))
    }

    func testValueInRecordUsesTheLastColumnOfARepeatedField() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "",
                                                        withFields: ["a", "b", "a"],
                                                        workAroundTabBug: false))
        XCTAssertEqual(document.value(inRecord: ["1", "2", "3"], forField: "a"), "3")
    }

    func testTheColumnMapIsBuiltOnceAtTheFirstLookup() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "",
                                                        withFields: ["a", "b"],
                                                        workAroundTabBug: false))
        XCTAssertEqual(document.value(inRecord: ["1", "2"], forField: "b"), "2")
        // Columns set after the first lookup are not seen by later lookups.
        document.setValue(["b", "a"], forKey: "columns")
        XCTAssertEqual(document.columns?.count, 2)
        XCTAssertEqual(document.value(inRecord: ["1", "2"], forField: "b"), "2")
    }

    func testDebugDescriptionIsTheRecordsDescription() throws {
        let document = try XCTUnwrap(TSVParser.document(from: "a\tb\nc\td",
                                                        withFields: ["x", "y"],
                                                        workAroundTabBug: false))
        let records: NSArray = document.records
        XCTAssertEqual(document.debugDescription, records.description)
        XCTAssertTrue(document.debugDescription.contains("c"))
    }

    func testDescriptionNamesTheClass() {
        XCTAssertTrue(TSVDocument().description.hasPrefix("<TSVDocument: "))
    }

    // MARK: - NSString(TSV)

    func testTheStringCategoryParsesItsReceiver() throws {
        let reply = "a\\tb\nc\td" as NSString
        let worked = try XCTUnwrap(reply.tsvDocument(withFields: ["x", "y"], workAroundTabBug: true))
        XCTAssertEqual(records(of: worked), [["a", "b"], ["c", "d"]])
        XCTAssertEqual(worked.columns?.count, 2)
        let plain = try XCTUnwrap(reply.tsvDocument(withFields: ["x", "y"], workAroundTabBug: false))
        XCTAssertEqual(records(of: plain), [["c", "d"]])
    }
}
