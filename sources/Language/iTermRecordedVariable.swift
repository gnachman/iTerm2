//
//  iTermRecordedVariable.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/5/19.
//

import Foundation

// One variable name that iTermVariableHistory remembers for autocompletion. A terminal record
// names a value. A nonterminal record names a scope, and nonterminalContext is the suggestion
// context that the scope leads to. Records are immutable, and iTermVariableHistory keeps them in
// sets and saves them in user defaults in the form that dictionaryValue makes.
@objc(iTermRecordedVariable)
class iTermRecordedVariable: NSObject {
    @objc let name: String
    @objc let isTerminal: Bool
    @objc let nonterminalContext: iTermVariablesSuggestionContext

    @objc(initTerminalWithName:)
    init(terminalWithName name: String) {
        self.name = name
        isTerminal = true
        nonterminalContext = []
        super.init()
    }

    @objc(initNonterminalWithName:context:)
    init(nonterminalWithName name: String, context: iTermVariablesSuggestionContext) {
        self.name = name
        isTerminal = false
        nonterminalContext = context
        super.init()
    }

    // Reads a dictionary that dictionaryValue made, possibly saved by an earlier version.
    // isTerminal is read as -boolValue reads it, so a missing value is false and any nonzero
    // number is true. A terminal record ignores the saved context. nonterminalContext is read as
    // -unsignedIntegerValue reads it, so a missing value is 0 and a fraction is truncated.
    // A dictionary without a string name, which only a hand-edited preference can hold, gives
    // a record whose name is empty, so that the record can still be saved again.
    @objc(initWithDictionary:)
    convenience init(dictionary: [AnyHashable: Any]) {
        let name = dictionary["name"] as? String ?? ""
        if Self.boolValue(dictionary["isTerminal"]) {
            self.init(terminalWithName: name)
        } else {
            self.init(nonterminalWithName: name,
                      context: iTermVariablesSuggestionContext(rawValue: Self.unsignedIntegerValue(dictionary["nonterminalContext"])))
        }
    }

    // A value of any other type than a number or a string reads as false.
    private static func boolValue(_ value: Any?) -> Bool {
        switch value {
        case let number as NSNumber:
            return number.boolValue
        case let string as NSString:
            return string.boolValue
        default:
            return false
        }
    }

    // A value that is not a number reads as 0.
    private static func unsignedIntegerValue(_ value: Any?) -> UInt {
        guard let number = value as? NSNumber else {
            return 0
        }
        return number.uintValue
    }

    // Returns a new record whose name is the path followed by this record's name, of the same
    // kind and with the same context.
    @objc(recordByPrependingPath:)
    func record(byPrependingPath path: String) -> iTermRecordedVariable {
        let prefixedName = path + name
        if isTerminal {
            return iTermRecordedVariable(terminalWithName: prefixedName)
        }
        return iTermRecordedVariable(nonterminalWithName: prefixedName, context: nonterminalContext)
    }

    // The saved form: isTerminal is a boolean and nonterminalContext an unsigned integer, so
    // that a property list holds <true/> or <false/> and an <integer>.
    @objc
    func dictionaryValue() -> [AnyHashable: Any] {
        return ["name": name,
                "isTerminal": NSNumber(value: isTerminal),
                "nonterminalContext": NSNumber(value: nonterminalContext.rawValue)]
    }

    override var description: String {
        let className = NSStringFromClass(type(of: self))
        if isTerminal {
            return String(format: "<%@: %p name=%@ terminal>", className, self, name)
        }
        let context = iTermVariableHistory.string(for: nonterminalContext)
        return String(format: "<%@: %p name=%@ nonterminal %@>", className, self, name, context)
    }

    // Names are hashed and compared as NSString does, code unit by code unit, so that a
    // precomposed and a decomposed spelling of the same text are different records with
    // different hashes. Swift's == on String would call them equal.
    override var hash: Int {
        return (name as NSString).hash
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? iTermRecordedVariable else {
            return false
        }
        return (name as NSString).isEqual(to: other.name) &&
            isTerminal == other.isTerminal &&
            nonterminalContext == other.nonterminalContext
    }
}
