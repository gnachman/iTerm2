//
//  TmuxHistoryParser.swift
//  iTerm
//
//  Created by George Nachman on 11/29/11.
//

import Foundation

// Turns the text tmux sends in response to a history dump into screen characters: each line of
// the response becomes one buffer of screen_char_t values.
@objc(TmuxHistoryParser)
class TmuxHistoryParser: NSObject {
    private static let instance = TmuxHistoryParser()

    @objc static func sharedInstance() -> TmuxHistoryParser {
        return instance
    }

    // Splits `response` on line feeds and returns one NSMutableData of screen_char_t values per
    // line. One terminal parses every line, so graphic rendition, character sets and an
    // unfinished escape sequence carry over from one line to the next. A nil or empty response
    // gives an empty array; the result is never nil. If `rtlFoundPtr` is not nil it is set to
    // whether any line has right-to-left text.
    @objc(parseDumpHistoryResponse:ambiguousIsDoubleWidth:unicodeVersion:alternateScreen:rtlFound:)
    func parseDumpHistoryResponse(_ response: String?,
                                  ambiguousIsDoubleWidth: Bool,
                                  unicodeVersion: Int,
                                  alternateScreen: Bool,
                                  // SWIFT-MIGRATION-SHIM: -[TmuxWindowOpener dumpHistoryResponse:paneAndAlternate:], in Objective-C, receives the flag through a BOOL pointer.
                                  rtlFound rtlFoundPtr: UnsafeMutablePointer<ObjCBool>?) -> [NSData]? {
        let parsed = parse(response,
                           ambiguousIsDoubleWidth: ambiguousIsDoubleWidth,
                           unicodeVersion: unicodeVersion,
                           alternateScreen: alternateScreen)
        // SWIFT-MIGRATION-SHIM: -[TmuxWindowOpener dumpHistoryResponse:paneAndAlternate:], in Objective-C, receives the flag through a BOOL pointer.
        rtlFoundPtr?.pointee = ObjCBool(parsed.rtlFound)
        return parsed.lines
    }

    private func parse(_ response: String?,
                       ambiguousIsDoubleWidth: Bool,
                       unicodeVersion: Int,
                       alternateScreen: Bool) -> (lines: [NSData], rtlFound: Bool) {
        guard let response, !response.isEmpty else {
            return ([], false)
        }
        let terminal = VT100Terminal()
        terminal.tmuxMode = true
        terminal.encoding = String.Encoding.utf8.rawValue
        var rtlFound = false
        // The response is split on line feeds alone, so a carriage return that comes before a
        // line feed stays at the end of its line, where the terminal executes it as a control
        // code and it produces no cell.
        let lines = response.components(separatedBy: "\n").map { line in
            let parsedLine = screenChars(forHistoryLine: line,
                                         terminal: terminal,
                                         ambiguousIsDoubleWidth: ambiguousIsDoubleWidth,
                                         unicodeVersion: unicodeVersion,
                                         alternateScreen: alternateScreen)
            if parsedLine.rtlFound {
                rtlFound = true
            }
            return parsedLine.data
        }
        return (lines, rtlFound)
    }

    // Feeds one line to `terminal`, executes the tokens it yields, and returns the cells of the
    // text among them, drawn in the terminal's colors at the time each token is executed.
    private func screenChars(forHistoryLine line: String,
                             terminal: VT100Terminal,
                             ambiguousIsDoubleWidth: Bool,
                             unicodeVersion: Int,
                             alternateScreen: Bool) -> (data: NSData, rtlFound: Bool) {
        // NSString's conversion gives nil for text that UTF-8 cannot hold, such as a lone
        // surrogate, and then the line gives the parser no bytes. Swift's own UTF-8 view would
        // give the bytes of U+FFFD instead.
        let utf8 = (line as NSString).data(using: String.Encoding.utf8.rawValue) ?? Data()
        let bytes = utf8.map { CChar(bitPattern: $0) }
        // A terminal without a parser reads nothing, so the line has no cells.
        guard let parser = terminal.parser else {
            return (NSMutableData(), false)
        }
        // SWIFT-MIGRATION-SHIM: -[VT100Parser putStreamData:length:], in Objective-C, takes the bytes through a pointer.
        parser.putStreamData(bytes, length: it_narrow(bytes.count, to: Int32.self))

        var cells = [screen_char_t]()
        var rtlFound = false
        for token in takeParsedTokens(from: parser) {
            terminal.execute(token)
            var string: String? = token.isStringType ? token.string : nil
            if string == nil && (token.type == VT100_ASCIISTRING ||
                                 token.type == VT100_MIXED_ASCII_CR_LF ||
                                 token.type == VT100_GANG) {
                string = token.stringForAsciiData()
            }
            guard let string else {
                continue
            }
            // Two cells per UTF-16 code unit hold the string even if every character is
            // double-width.
            // bounded-by-type: each UTF-16 code unit of the string occupies two bytes of memory, so the count is below Int.max / 2.
            var buffer = [screen_char_t](repeating: screen_char_t(), count: 2 * string.utf16.count)
            var length = Int32(0)
            var stringHasRTL = ObjCBool(false)
            // SWIFT-MIGRATION-SHIM: StringToScreenChars, a C function in ScreenChar.m, writes the cells, their count and the right-to-left flag through pointers.
            StringToScreenChars(string,
                                // SWIFT-MIGRATION-SHIM: StringToScreenChars, a C function in ScreenChar.m, writes the cells through this pointer.
                                &buffer,
                                terminal.foregroundColorCode,
                                terminal.backgroundColorCode,
                                // SWIFT-MIGRATION-SHIM: StringToScreenChars, a C function in ScreenChar.m, writes the number of cells through this pointer.
                                &length,
                                ambiguousIsDoubleWidth,
                                nil,
                                nil,
                                iTermUnicodeNormalization.none,
                                unicodeVersion,
                                alternateScreen,
                                // The tmux server's host is not known, so assume macOS.
                                iTermDefaultJoinCrossCellSpacingMarks(),
                                // SWIFT-MIGRATION-SHIM: StringToScreenChars, a C function in ScreenChar.m, writes the right-to-left flag through this pointer.
                                &stringHasRTL)
            if stringHasRTL.boolValue {
                rtlFound = true
            }
            if token.isAscii && terminal.charset != 0 {
                // SWIFT-MIGRATION-SHIM: ConvertCharsToGraphicsCharset, a C function in ScreenChar.m, rewrites the cells in place through a pointer.
                ConvertCharsToGraphicsCharset(&buffer, length)
            }
            cells.append(contentsOf: buffer.prefix(numericCast(length)))
        }
        // SWIFT-MIGRATION-SHIM: -[VT100ScreenMutableState setHistory:], in Objective-C, reads each line's bytes as screen_char_t values and may write into them, so each line is an NSMutableData.
        let data = cells.withUnsafeBytes { NSMutableData(bytes: $0.baseAddress, length: $0.count) }
        return (data, rtlFound)
    }

    // Returns the tokens the parser has completed so far, in order, and removes them from it.
    private func takeParsedTokens(from parser: VT100Parser) -> [VT100Token] {
        var vector = CVector()
        // SWIFT-MIGRATION-SHIM: -[VT100Parser addParsedTokensToVector:], in Objective-C, hands out its tokens only in a CVector, each retained once for the caller, which the release below balances.
        CVectorCreate(&vector, 100)
        // SWIFT-MIGRATION-SHIM: -[VT100Parser addParsedTokensToVector:], in Objective-C, appends the tokens to a CVector it takes by pointer.
        _ = parser.addParsedTokens(to: &vector)
        // SWIFT-MIGRATION-SHIM: CVectorCount, an inline C function in CVector.h, reads the CVector that -[VT100Parser addParsedTokensToVector:] filled through a pointer.
        let count = CVectorCount(&vector)
        // SWIFT-MIGRATION-SHIM: CVectorGetObject, an inline C function in CVector.h, reads each token from the CVector through a pointer.
        let tokens = (0..<count).compactMap { CVectorGetObject(&vector, $0) as? VT100Token }
        CVectorReleaseObjectsAndDestroy(vector)
        return tokens
    }
}
