//
//  TmuxStateParser.swift
//  iTerm
//
//  Created by George Nachman on 11/30/11.
//  Copyright (c) 2011 Georgetech. All rights reserved.
//

import Foundation

// Asks tmux for a pane's terminal state and reads its answer. The format from format() makes
// list-panes print one line per pane of name=value fields separated by tabs. The parser turns
// the line of one pane into a dictionary keyed by the kStateDict constants of
// TmuxStateParser.h, converting numeric fields to NSNumber and the tab stops to an array.
@objc(TmuxStateParser)
class TmuxStateParser: NSObject {
    // The pane_id field. The parser reads it to find the requested pane, and nothing else
    // reads it, so it has no kStateDict constant.
    private static let paneIdKey = "pane_id"

    private static let instance = TmuxStateParser()

    // The fields whose values are converted, each with the NSString method that converts it.
    // Every other field keeps tmux's text. The keys are ASCII, so looking them up by Swift
    // string equality matches exactly the keys a lookup in an NSDictionary would. The it_
    // prefix of the converters keeps them apart from methods the system frameworks add to
    // NSString, such as a -numberValue that returns nil on macOS 26.
    private static let converters: [String: (NSString) -> Any] = {
        let number: (NSString) -> Any = { $0.it_numberValue() }
        var converters: [String: (NSString) -> Any] = [:]
        for key in [kStateDictSavedGrid, kStateDictCursorX, kStateDictCursorY, kStateDictPaneWidth,
                    kStateDictPaneHeight, kStateDictAltSavedCX, kStateDictAltSavedCY,
                    kStateDictAltSavedWidth, kStateDictAltSavedHeight, kStateDictCursorMode,
                    kStateDictInsertMode, kStateDictKCursorMode, kStateDictKKeypadMode,
                    kStateDictMouseStandardMode, kStateDictMouseButtonMode, kStateDictMouseAnyMode,
                    kStateDictMouseUTF8Mode, kStateDictMouseSGRMode, kStateDictBracketedPasteMode,
                    kStateDictWrapMode, kStateDictScrollRegionUpper, kStateDictScrollRegionLower] {
            converters[key] = number
        }
        converters[paneIdKey] = { $0.it_paneIdNumberValue() }
        converters[kStateDictTabstops] = { $0.it_intlistValue() }
        return converters
    }()

    // The -F argument of list-panes that asks for every field, each as name=#{name}, separated
    // by tabs. pane_id comes first.
    @objc
    static func format() -> String {
        let names = [paneIdKey, kStateDictPaneWidth, kStateDictPaneHeight, kStateDictSavedGrid,
                     kStateDictAltSavedCX, kStateDictAltSavedCY, kStateDictCursorX, kStateDictCursorY,
                     kStateDictScrollRegionUpper, kStateDictScrollRegionLower, kStateDictTabstops,
                     kStateDictCursorMode, kStateDictInsertMode, kStateDictKCursorMode,
                     kStateDictKKeypadMode, kStateDictWrapMode, kStateDictMouseStandardMode,
                     kStateDictMouseButtonMode, kStateDictMouseAnyMode, kStateDictMouseUTF8Mode,
                     kStateDictMouseSGRMode, kStateDictBracketedPasteMode, kStateDictPaneKeyMode,
                     kStateDictScrollOnClear, kStateDictHistoryScrolled, kStateDictAltSavedWidth,
                     kStateDictAltSavedHeight]
        return names.map { "\($0)=#{\($0)}" }.joined(separator: "\t")
    }

    @objc
    static func sharedInstance() -> TmuxStateParser {
        return instance
    }

    // Parses one pane's line. Each field is name=value, split at the first "=". The line is
    // split and searched with NSString's methods, which do not match a tab or an "=" that is
    // followed by a combining mark, so such a character ends neither a field nor a name, as in
    // the Objective-C version.
    @objc(dictionaryForState:workAroundTabBug:)
    private static func dictionary(forState state: String, workAroundTabBug: Bool) -> NSMutableDictionary {
        let line = state as NSString
        var fields = line.components(separatedBy: "\t")
        if fields.count == 1 && workAroundTabBug {
            // Some versions of tmux send each tab as the two characters "\t".
            fields = line.components(separatedBy: "\\t")
        }
        let result = NSMutableDictionary()
        for field in fields {
            let kvp = field as NSString
            let equalsSign = kvp.range(of: "=")
            guard equalsSign.location != NSNotFound else {
                if kvp.length > 0 {
                    NSLog("Bogus result in control command: \"%@\"", kvp)
                }
                continue
            }
            let key = kvp.substring(to: equalsSign.location)
            let value = kvp.substring(from: equalsSign.location + 1)
            if key.isEmpty {
                // A leading "=" yields an empty key; never store that.
                continue
            }
            result[key] = converters[key].map { $0(value as NSString) } ?? value
        }
        return result
    }

    // The fields of the line, among stateLines (one line per pane), whose pane_id is paneId.
    // With no such line, or no text, the result is a new empty dictionary.
    @objc(parsedStateFromString:forPaneId:workAroundTabBug:)
    func parsedState(from stateLines: String?,
                     forPaneId paneId: Int32,
                     workAroundTabBug: Bool) -> NSMutableDictionary {
        guard let stateLines else {
            return NSMutableDictionary()
        }
        for state in stateLines.components(separatedBy: "\n") {
            let dict = Self.dictionary(forState: state, workAroundTabBug: workAroundTabBug)
            if let paneIdNumber = dict[Self.paneIdKey] as? NSNumber, paneIdNumber.int32Value == paneId {
                return dict
            }
        }
        return NSMutableDictionary()
    }
}

// The converters TmuxStateParser applies to the text of a field.
extension NSString {
    // "%12" gives 12. Text that does not start with "%" followed by at least one more
    // character is logged and gives -1.
    @objc
    func it_paneIdNumberValue() -> NSNumber {
        if hasPrefix("%") && length > 1 {
            return NSNumber(value: (substring(from: 1) as NSString).intValue)
        }
        NSLog("WARNING: Bogus pane id %@", self)
        return NSNumber(value: -1 as Int32)
    }

    // The C int that -intValue reads from the start of the text.
    @objc
    func it_numberValue() -> NSNumber {
        return NSNumber(value: intValue)
    }

    // One number for each comma-separated piece, each read as -intValue reads it.
    @objc
    func it_intlistValue() -> [NSNumber] {
        return components(separatedBy: ",").map { NSNumber(value: ($0 as NSString).intValue) }
    }
}
