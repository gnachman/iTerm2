//
//  ProgramResumeReport.swift
//  iTerm2SharedARC
//
//  OSC 7577, the Program Resume Protocol: a program tells the terminal how to resume it after a
//  restart. Spec: https://superlogical.com/rex/docs/build/program-resume (revision 0.5).
//
//  This file only parses and verifies reports. It has no side effects, so the rules the spec makes
//  precise (which reports are ignored, which are rejected) are covered by unit tests.
//

import CryptoKit
import Foundation

/// What a program reported in one OSC 7577 sequence that passed every check.
struct ProgramResumeReport: Equatable {
    enum Action: Equatable {
        /// Resume with this command. The first element is the program, a bare name or an
        /// absolute path. `directory` is the `cwd` key, absolute, or nil when absent.
        case resume(argv: [String], directory: String?)
        /// The owner should no longer be resumed.
        case clear
    }

    /// The owning process.
    let pid: pid_t
    /// When the report was made, in seconds since the Unix epoch.
    let time: Int64
    let action: Action
}

/// The result of checking a report against the spec.
enum ProgramResumeVerdict: Equatable {
    /// No effect at all: the terminal can't tell who sent it (wrong or missing mac, stale time,
    /// a report that was cut short). Records are left alone.
    case ignored(String)
    /// The report proved it knows the token, but isn't acceptable. The owner's records must go,
    /// because its resume command has changed. `pid` is nil when there is no usable owner.
    case rejected(pid: pid_t?, reason: String)
    case accepted(ProgramResumeReport)
}

enum ProgramResumeProtocol {
    static let environmentVariable = "OSC7577_TOKEN"
    /// Seconds a report's time may differ from the terminal's clock.
    static let timeWindow: Int64 = 60
    /// The spec's minimums are 2048 bytes in total and 64 argv elements. A terminal may accept
    /// more; these are generous without letting a report grow without bound.
    static let maximumBodyLength = 16 * 1024
    static let maximumArguments = 1024
    /// Keys this terminal implements, for `need`.
    static let implementedKeys: Set<String> = ["pid", "time", "argv", "cwd", "clear", "need", "mac"]

    /// A new token: 32 characters of base64url from 24 random bytes, 192 bits.
    static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        it_assert(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The lowercase hex SHA-256 of `signed` + ":" + `token`.
    static func mac(signed: Data, token: String) -> String {
        var hasher = SHA256()
        hasher.update(data: signed)
        hasher.update(data: Data((":" + token).utf8))
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Checks `body`, the bytes between "7577;" and the terminator, as received.
    /// `lastAcceptedTime` gives the time of the last report accepted for a pid, if any.
    static func verify(body: Data,
                       token: String,
                       now: Int64,
                       lastAcceptedTime: (pid_t) -> Int64?) -> ProgramResumeVerdict {
        guard body.count <= maximumBodyLength else {
            return .ignored("too long to verify")
        }
        // The mac must be the last key.
        let marker = Data(":mac=".utf8)
        guard let range = body.range(of: marker, options: .backwards) else {
            return .ignored("no mac")
        }
        let signed = body.subdata(in: body.startIndex..<range.lowerBound)
        let macBytes = body.subdata(in: range.upperBound..<body.endIndex)
        guard let macString = String(data: macBytes, encoding: .ascii),
              macString.count == 64,
              macString.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            return .ignored("mac is not the last key or is not 64 lowercase hex digits")
        }
        guard constantTimeEqual(mac(signed: signed, token: token), macString) else {
            return .ignored("mac does not match")
        }
        // The signed part is ASCII if it fits the grammar; anything else fails the strict parse
        // below, but only after the time check.
        let signedString = String(decoding: signed, as: UTF8.self)
        let pairs = signedString.split(separator: ":", omittingEmptySubsequences: false)

        // Time is checked before anything else is decoded. Find it without trusting the rest.
        let timeValues = pairs.compactMap { pair -> Substring? in
            pair.hasPrefix("time=") ? pair.dropFirst("time=".count) : nil
        }
        guard timeValues.count == 1,
              let timeValue = timeValues.first,
              isDecimal(timeValue),
              let time = Int64(timeValue) else {
            return .ignored("no usable time")
        }
        guard abs(time - now) <= timeWindow else {
            return .ignored("time is outside the window")
        }
        // A pid that can be read is needed to apply the per-pid ordering rule and to say whose
        // records a rejection removes.
        let pidValues = pairs.compactMap { pair -> Substring? in
            pair.hasPrefix("pid=") ? pair.dropFirst("pid=".count) : nil
        }
        let pid: pid_t? = pidValues.count == 1 && isDecimal(pidValues[0]) ? pid_t(pidValues[0]) : nil
        if let pid, let last = lastAcceptedTime(pid), time < last {
            return .ignored("time is earlier than the last accepted report for this pid")
        }
        return parse(pairs: pairs, pid: pid, time: time)
    }

    private static func parse(pairs: [Substring], pid: pid_t?, time: Int64) -> ProgramResumeVerdict {
        func reject(_ reason: String) -> ProgramResumeVerdict {
            return .rejected(pid: pid, reason: reason)
        }
        var values = [String: Substring]()
        for pair in pairs {
            guard let equals = pair.firstIndex(of: "=") else {
                return reject("malformed pair")
            }
            let key = pair[pair.startIndex..<equals]
            let value = pair[pair.index(after: equals)...]
            guard !key.isEmpty, key.allSatisfy({ ("a"..."z").contains($0) }) else {
                return reject("malformed key")
            }
            guard value.allSatisfy(isValueCharacter) else {
                return reject("value has a character outside the grammar")
            }
            guard values[String(key)] == nil else {
                return reject("repeated key \(key)")
            }
            values[String(key)] = value
        }
        guard let pid else {
            return reject("no usable pid")
        }
        guard pid > 0 else {
            return reject("pid must be positive")
        }
        if let need = values["need"] {
            let needed = need.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard !needed.contains(where: \.isEmpty) else {
                return reject("malformed need")
            }
            if let missing = needed.first(where: { !implementedKeys.contains($0) }) {
                return reject("needs unimplemented key \(missing)")
            }
        }
        switch (values["argv"], values["clear"]) {
        case (nil, nil):
            return reject("neither argv nor clear")
        case (.some, .some):
            return reject("both argv and clear")
        case (nil, .some(let clear)):
            guard clear == "1" else {
                return reject("clear must be 1")
            }
            return .accepted(ProgramResumeReport(pid: pid, time: time, action: .clear))
        case (.some(let argvValue), nil):
            let elements = argvValue.split(separator: ",", omittingEmptySubsequences: false)
            guard elements.count <= maximumArguments else {
                return reject("too many arguments")
            }
            var argv = [String]()
            for element in elements {
                guard let text = decodeText(element) else {
                    return reject("argv element is not base64 of UTF-8 text without control characters")
                }
                argv.append(text)
            }
            guard let program = argv.first, !program.isEmpty else {
                return reject("no program")
            }
            if program.contains("/") {
                guard program.hasPrefix("/") else {
                    return reject("program is a relative path")
                }
            } else if program.hasPrefix("-") {
                return reject("program name starts with -")
            }
            var directory: String?
            if let cwd = values["cwd"] {
                guard let text = decodeText(cwd), text.hasPrefix("/") else {
                    return reject("cwd is not an absolute path")
                }
                directory = text
            }
            return .accepted(ProgramResumeReport(pid: pid,
                                                 time: time,
                                                 action: .resume(argv: argv, directory: directory)))
        }
    }

    private static func isDecimal(_ s: Substring) -> Bool {
        guard let first = s.first, first != "0" else {
            return false
        }
        return s.allSatisfy { ("0"..."9").contains($0) }
    }

    private static func isValueCharacter(_ c: Character) -> Bool {
        return ("A"..."Z").contains(c) || ("a"..."z").contains(c) || ("0"..."9").contains(c) ||
            "_.,+/=-".contains(c)
    }

    /// Standard base64, padding optional but correct when present, decoding to UTF-8 text with
    /// no C0, DEL, or C1 control characters.
    static func decodeText(_ value: Substring) -> String? {
        guard !value.contains(",") else {
            return nil
        }
        var s = String(value)
        if let firstPad = s.firstIndex(of: "=") {
            // Padding only at the end, and exactly the right amount.
            guard s[firstPad...].allSatisfy({ $0 == "=" }), s.count % 4 == 0 else {
                return nil
            }
        } else {
            guard s.count % 4 != 1 else {
                return nil
            }
            s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        }
        guard let data = Data(base64Encoded: s),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        let hasControl = text.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || (0x7f...0x9f).contains(scalar.value)
        }
        return hasControl ? nil : text
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else {
            return false
        }
        var difference: UInt8 = 0
        for i in 0..<x.count {
            difference |= x[i] ^ y[i]
        }
        return difference == 0
    }
}
