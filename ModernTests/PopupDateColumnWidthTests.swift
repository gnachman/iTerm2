//
//  PopupDateColumnWidthTests.swift
//  ModernTests
//
//  QA finding F-312: in German the Command History popup clipped its relative
//  dates (“Vor 12 Sekunde”) because the date column had a fixed width sized
//  for English. These give the popup the relative dates each shipped
//  language produces and check that the date column grows to fit them.
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

// A command history popup whose rows are the given relative dates, with
// “ls” in the value column, so the date column can be sized for them. The
// dates are nil until a test sets them, after the popup has loaded its
// table, and until then the table has no rows.
private final class PopupDateColumnWidthTestPopup: CommandHistoryPopupWindowController {
    var dates: [String]?

    override func numberOfRows(in tableView: NSTableView!) -> Int {
        return dates?.count ?? 0
    }

    override func tableView(_ tableView: NSTableView!,
                            objectValueFor column: NSTableColumn!,
                            row: Int) -> Any! {
        if column.identifier.rawValue == "date" {
            return dates?[row]
        }
        return "ls"
    }
}

final class PopupDateColumnWidthTests: XCTestCase {
    // What NSDateFormatter+Extras shows for a non-English UI, for a spread of
    // ages.
    private func relativeDates(forLanguage language: String) -> [String] {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        formatter.locale = Locale(identifier: language)
        let now = Date()
        let ages: [TimeInterval] = [12, 58, 59 * 60, 23 * 3600, 5 * 86400, 3 * 7 * 86400,
                                    11 * 30 * 86400, 5 * 365 * 86400]
        return ages.map { age in
            let string = formatter.localizedString(for: now.addingTimeInterval(-age), relativeTo: now) as NSString
            return string.replacingCharacters(in: NSRange(location: 0, length: 1),
                                              with: string.substring(to: 1).localizedUppercase)
        }
    }

    private func table(of popup: PopupDateColumnWidthTestPopup,
                       file: StaticString = #filePath,
                       line: UInt = #line) throws -> NSTableView {
        return try XCTUnwrap(popup.value(forKey: "_tableView") as? NSTableView, file: file, line: line)
    }

    private func makePopup() throws -> PopupDateColumnWidthTestPopup {
        return try XCTUnwrap(PopupDateColumnWidthTestPopup(forAutoComplete: false))
    }

    func testGermanSecondsNeedMoreThanTheNibWidth() throws {
        // Guards the premise: the string QA saw clipped doesn't fit the column
        // the nib gives it.
        let popup = try makePopup()
        defer { popup.shutdown() }
        let column = try XCTUnwrap(try table(of: popup).tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("date")))
        let cell = try XCTUnwrap((column.dataCell as? NSCell)?.copy() as? NSCell)
        cell.objectValue = relativeDates(forLanguage: "de")[0]
        XCTAssertGreaterThan(ceil(cell.cellSize.width), column.width)
    }

    func testDateColumnFitsEveryLanguage() throws {
        for language in ["ca", "cs", "da", "de", "el", "en-AU", "en-CA", "en-GB", "en-IN", "es", "es-419",
                         "en-PH", "es-US", "fi", "fr", "fr-CA", "hi", "hr", "hu", "id", "it", "ja", "ms",
                         "nb", "nl", "pl", "pt-BR", "pt-PT", "ro", "ru", "sk", "sl", "sv", "th", "tr", "uk",
                         "vi", "yue-Hans", "zh-HK", "zh-Hans", "zh-Hant"] {
            let popup = try makePopup()
            defer { popup.shutdown() }
            popup.dates = relativeDates(forLanguage: language)
            let table = try table(of: popup)
            let dateColumn = try XCTUnwrap(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("date")))
            let valueColumn = try XCTUnwrap(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("value")))
            let totalBefore = dateColumn.width + valueColumn.width

            popup.sizeDateColumnToFit()

            let cell = try XCTUnwrap((dateColumn.dataCell as? NSCell)?.copy() as? NSCell)
            for date in popup.dates ?? [] {
                cell.objectValue = date
                XCTAssertGreaterThanOrEqual(dateColumn.width, ceil(cell.cellSize.width), "\(language): \(date)")
            }
            XCTAssertEqual(dateColumn.width + valueColumn.width, totalBefore, accuracy: 0.5,
                           "\(language): the table's columns changed total width")
        }
    }

    func testDatesThatFitLeaveTheColumnsAlone() throws {
        let popup = try makePopup()
        defer { popup.shutdown() }
        let table = try table(of: popup)
        let dateColumn = try XCTUnwrap(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("date")))
        let valueColumn = try XCTUnwrap(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("value")))
        let dateWidth = dateColumn.width
        let valueWidth = valueColumn.width
        popup.dates = ["Yesterday", "1 hour ago"]
        popup.sizeDateColumnToFit()
        XCTAssertEqual(dateColumn.width, dateWidth)
        XCTAssertEqual(valueColumn.width, valueWidth)
    }
}
