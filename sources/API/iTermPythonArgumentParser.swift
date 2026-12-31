//
//  iTermPythonArgumentParser.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/11/18.
//

import Foundation

/// Reads a Python interpreter's command line and finds what it will run: a script, a module
/// given with -m, a statement given with -c, or the aioconsole REPL. Everything is worked out in
/// the initializer, and the object does not change afterward.
@objc(iTermPythonArgumentParser)
class iTermPythonArgumentParser: NSObject {
    /// The arguments that follow the interpreter's path.
    @objc let args: [String]

    /// The script Python will run, or nil when the command line names none.
    @objc let script: String?

    /// The module given with -m and every argument after it, joined with spaces, or nil when
    /// there is no module or the module is the aioconsole REPL.
    @objc let module: String?

    /// The statement given with -c, or nil when there is none.
    @objc let statement: String?

    /// The first element of the command line, which is the interpreter's path.
    @objc let fullPythonPath: String

    /// The same words as `module`, each escaped for the shell, joined with spaces.
    @objc let escapedModule: String?

    /// True when the module is aioconsole run with no arguments or with the arguments iTerm2
    /// gives its own REPL.
    @objc let repl: Bool

    @objc var escapedScript: String? {
        return script.map(Self.shellEscaped)
    }

    @objc var escapedStatement: String? {
        return statement.map(Self.shellEscaped)
    }

    @objc var escapedFullPythonPath: String {
        return Self.shellEscaped(fullPythonPath)
    }

    /// `args` is the whole command line, starting with the interpreter's path. It must not be
    /// empty.
    @objc(initWithArgs:)
    init(args: [String]) {
        it_betaAssert(!args.isEmpty, "iTermPythonArgumentParser needs at least the interpreter's path")
        fullPythonPath = args[0]
        let remaining = Array(args.dropFirst())
        self.args = remaining

        let parsed = Self.parse(remaining)
        script = parsed.script
        module = parsed.module
        escapedModule = parsed.escapedModule
        statement = parsed.statement
        repl = parsed.repl
        super.init()
    }

    private static func shellEscaped(_ string: String) -> String {
        return (string as NSString).withBackslashEscapedShellCharacters(includingNewlines: true)
    }

    // MARK: - Parsing

    private struct Parsed {
        var script: String?
        var module: String?
        var escapedModule: String?
        var statement: String?
        var repl = false
    }

    /// What the previous argument says about how to read the current one.
    private enum Pending {
        /// The previous argument does not affect how this one is read.
        case nothing
        /// The previous argument was -m, so this one starts the module's arguments.
        case module
        /// The previous argument was -c, so this one is the statement.
        case statement
        /// The previous argument was -Q or -W, so this one is its parameter and is skipped.
        case parameter
    }

    private static func parse(_ args: [String]) -> Parsed {
        var parsed = Parsed()
        var pending = Pending.nothing
        for (i, arg) in args.enumerated() {
            switch pending {
            case .nothing:
                break
            case .module:
                handleModule(Array(args[i...]), into: &parsed)
                return parsed
            case .statement:
                parsed.statement = arg
                return parsed
            case .parameter:
                pending = .nothing
                continue
            }

            // A prefix is tested with NSString's hasPrefix: because a string made by Foundation
            // compares by UTF-16 code unit while a string made by Swift compares by canonical
            // equivalence, and the remainder is taken by UTF-16 offset. Swift's String would
            // compare by character for both kinds and split by character.
            let nsArg = arg as NSString
            if arg == "-m" {
                pending = .module
            } else if nsArg.hasPrefix("-m") {
                handleModule([nsArg.substring(from: 2)] + args[(i + 1)...], into: &parsed)
                return parsed
            } else if arg == "-Q" || arg == "-W" {
                pending = .parameter
            } else if arg == "-c" {
                pending = .statement
            } else if nsArg.hasPrefix("-c") {
                parsed.statement = nsArg.substring(from: 2)
                return parsed
            } else if arg == "-" {
                return parsed
            } else if nsArg.hasPrefix("-") {
                pending = .nothing
            } else {
                parsed.script = arg
                return parsed
            }
        }
        return parsed
    }

    /// `moduleArgs` is the module's name followed by its arguments, and is never empty.
    private static func handleModule(_ moduleArgs: [String], into parsed: inout Parsed) {
        // A module can change how Python reads the rest of its command line, so nothing after
        // it is parsed. The one exception recognized is aioconsole with the arguments of
        // iTerm2's REPL.
        if argsLookLikeRepl(moduleArgs) {
            parsed.repl = true
            return
        }
        parsed.module = moduleArgs.joined(separator: " ")
        parsed.escapedModule = moduleArgs.map(shellEscaped).joined(separator: " ")
    }

    private static func argsLookLikeRepl(_ args: [String]) -> Bool {
        guard args[0] == "aioconsole" else {
            return false
        }
        // As above, the banner's prefix is compared by NSString's rules.
        switch args.count {
        case 1:
            return true
        case 3:
            return args[1] == "--no-readline" && (args[2] as NSString).hasPrefix("--banner=")
        case 4:
            return (args[1] == "--no-readline" &&
                    args[2] == "--prompt-control" &&
                    (args[3] as NSString).hasPrefix("--banner="))
        default:
            return false
        }
    }
}
