//
//  TSVParser.swift
//  iTerm
//
//  Created by George Nachman on 11/27/11.
//

import Foundation

/// The parsed form of a tab-separated reply from tmux, such as the reply to
/// list-windows: one record per line, each record the line's fields.
@objc(TSVDocument)
class TSVDocument: NSObject {
    /// The field names asked for, in the order tmux gives them in each record.
    @objc var columns: [String]?

    /// One array of field values per line of the reply. Each element is an
    /// array of strings.
    @objc let records = NSMutableArray()

    /// Maps a field name to its index in a record. It is made from `columns`
    /// at the first lookup and never updated afterward.
    private var columnIndexes: [String: Int]?

    override var debugDescription: String {
        return records.description
    }

    /// Returns the value of the named field in `record`, or nil when the field
    /// is not one of the columns or the record has too few fields.
    @objc(valueInRecord:forField:)
    func value(inRecord record: [String]?, forField fieldName: String?) -> String? {
        let indexes = columnIndexes ?? makeColumnIndexes()
        guard let record, let fieldName, let index = indexes[fieldName], index < record.count else {
            return nil
        }
        return record[index]
    }

    private func makeColumnIndexes() -> [String: Int] {
        var indexes = [String: Int]()
        // When a field name repeats, its last column wins.
        for (index, column) in (columns ?? []).enumerated() {
            indexes[column] = index
        }
        columnIndexes = indexes
        return indexes
    }
}

@objc(TSVParser)
class TSVParser: NSObject {
    /// Parses `string` into records. A line with fewer fields than `fields`
    /// has is left out. When `workAroundTabBug` is true, a line with no tab is
    /// split on a backslash followed by a t, which some tmux builds (3.4-next)
    /// sent in place of each tab. Returns nil only when `string` is nil.
    @objc(documentFromString:withFields:workAroundTabBug:)
    static func document(from string: String?,
                         withFields fields: [String]?,
                         workAroundTabBug: Bool) -> TSVDocument? {
        guard let string else {
            return nil
        }
        let document = TSVDocument()
        document.columns = fields
        let minimumFieldCount = fields?.count ?? 0
        // NSString's method finds the separators. Swift's String method splits
        // differently: it would split at a tab or line feed followed by a
        // combining mark, which NSString's treats as one character that does
        // not match the bare separator.
        for row in (string as NSString).components(separatedBy: "\n") {
            var rowArray = (row as NSString).components(separatedBy: "\t")
            if workAroundTabBug && rowArray.count == 1 {
                rowArray = (row as NSString).components(separatedBy: "\\t")
            }
            if rowArray.count >= minimumFieldCount {
                document.records.add(rowArray)
            }
        }
        return document
    }
}

@objc
extension NSString {
    /// Parses the receiver as a tab-separated reply from tmux. See
    /// `TSVParser.document(from:withFields:workAroundTabBug:)`.
    @objc(tsvDocumentWithFields:workAroundTabBug:)
    func tsvDocument(withFields fields: [String]?, workAroundTabBug: Bool) -> TSVDocument? {
        return TSVParser.document(from: self as String, withFields: fields, workAroundTabBug: workAroundTabBug)
    }
}
