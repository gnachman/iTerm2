//
//  iTermInitialDirectory+Tmux.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/14/19.
//

import Foundation

// Builds the tmux commands that make a new window or split a pane, with the -c argument that gives
// the new pane's directory.
extension iTermInitialDirectory {
    @objc(tmuxNewWindowCommandInSessionNumber:recyclingSupported:scope:completion:)
    func tmuxNewWindowCommand(inSessionNumber sessionNumber: NSNumber?,
                              recyclingSupported: Bool,
                              scope: iTermVariableScope,
                              completion: @escaping (String) -> Void) {
        var args = ["new-window", "-PF '#{window_id}'"]
        if let sessionNumber {
            // The session number is a C int, so only its low 32 bits are used.
            args += ["-a", "-t", "\"$\(sessionNumber.int32Value):+\""]
        }
        tmuxCommandByAddingCustomDirectory(withArgs: args,
                                           recyclingSupported: recyclingSupported,
                                           scope: scope,
                                           completion: completion)
    }

    @objc(tmuxNewWindowCommandRecyclingSupported:scope:completion:)
    func tmuxNewWindowCommandRecyclingSupported(_ recyclingSupported: Bool,
                                                scope: iTermVariableScope,
                                                completion: @escaping (String) -> Void) {
        tmuxNewWindowCommand(inSessionNumber: nil,
                             recyclingSupported: recyclingSupported,
                             scope: scope,
                             completion: completion)
    }

    @objc(tmuxSplitWindowCommand:vertically:recyclingSupported:scope:completion:)
    func tmuxSplitWindowCommand(_ wp: Int32,
                                vertically splitVertically: Bool,
                                recyclingSupported: Bool,
                                scope: iTermVariableScope,
                                completion: @escaping (String) -> Void) {
        let args = ["split-window",
                    splitVertically ? "-h" : "-v",
                    "-t",
                    "\"%\(wp)\""]
        tmuxCommandByAddingCustomDirectory(withArgs: args,
                                           recyclingSupported: recyclingSupported,
                                           scope: scope,
                                           completion: completion)
    }

    // An unpaired # just before an expression would join its value to make a tmux format, so pair it. This
    // does not apply to strings within an expression because the expression's whole value gets escaped.
    private func directoryFormatByPairingHashesBeforeExpressions(_ format: String?) -> String? {
        guard let format else {
            return nil
        }
        // The indexes the enumeration gives count UTF-16 code units, so the format is cut up as an
        // NSString.
        let nsFormat = format as NSString
        let result = NSMutableString()
        var end = 0
        var precedingLiteral = ""
        nsFormat.enumerateSwiftySubstrings { index, substring, isLiteral, _ in
            if isLiteral {
                // A # can be encoded, as in \u0023.
                precedingLiteral = (substring as NSString).it_stringByExpandingBackslashEscapedCharacters()
                return
            }
            // The index is that of the first character after the \(.
            let start: Int = numericCast(index) - 2
            // Count the # characters (UTF-16 code unit 0x23) that end the literal.
            let hashes = precedingLiteral.utf16.reversed().prefix { $0 == 0x23 }.count
            precedingLiteral = ""
            result.append(nsFormat.substring(with: NSRange(location: end, length: start - end)))
            if hashes % 2 == 1 {
                result.append("#")
            }
            end = start
        }
        result.append(nsFormat.substring(from: end))
        return result as String
    }

    private func tmuxCustomDirectoryParameter(recyclingSupported: Bool,
                                              scope: iTermVariableScope,
                                              completion: @escaping (String?) -> Void) {
        switch mode {
        case .home:
            completion(nil)
            return
        case .custom:
            break
        case .recycle:
            completion(recyclingSupported ? "#{pane_current_path}" : nil)
            return
        }
        // Custom
        //
        // tmux expands formats in the directory. Those in the setting are there on purpose, but the
        // value of an expression in it could come from anywhere, so it must be taken literally.
        let format = customDirectoryFormat
        let escape: (String?) -> String? = { string in
            string.map { ($0 as NSString).escapingTmuxFormats() }
        }
        if iTermExpressionParser.functionCallsAreDisabled(inInterpolatedString: format) {
            // The setting itself is not trusted.
            iTermInitialDirectory.evaluateCustomDirectoryFormat(format,
                                                                scope: scope,
                                                                escapingFunction: nil) { result in
                completion(escape(result))
            }
            return
        }
        let safeFormat = directoryFormatByPairingHashesBeforeExpressions(format)
        iTermInitialDirectory.evaluateCustomDirectoryFormat(safeFormat,
                                                            scope: scope,
                                                            escapingFunction: escape,
                                                            completion: completion)
    }

    private func tmuxCommandByAddingCustomDirectory(withArgs defaultArgs: [String],
                                                    recyclingSupported: Bool,
                                                    scope: iTermVariableScope,
                                                    completion: @escaping (String) -> Void) {
        tmuxCustomDirectoryParameter(recyclingSupported: recyclingSupported, scope: scope) { customDirectory in
            var args = defaultArgs
            if let customDirectory {
                let escapedCustomDirectory = (customDirectory as NSString).escapingForTmuxSingleQuotes()
                args.append("-c '\(escapedCustomDirectory)'")
            }
            completion(args.joined(separator: " "))
        }
    }
}
