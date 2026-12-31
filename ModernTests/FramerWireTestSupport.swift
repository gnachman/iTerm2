//
//  FramerWireTestSupport.swift
//  iTerm2 ModernTests
//

import Foundation
@testable import iTerm2SharedARC

extension String {
    /// The lines conductor.sh or framer.py reads when this is written to their tty. They read in
    /// canonical mode, where the kill character (^U) erases what came before it on the line, so
    /// Conductor.lineSafetyPrefix never reaches them.
    var framerTTYLines: [String] {
        return components(separatedBy: "\n").map { line in
            guard let kill = line.lastIndex(of: "\u{15}") else {
                return line
            }
            return String(line[line.index(after: kill)...])
        }
    }
}

extension VT100Screen {
    /// The hook conductor.sh prints once this session has sent it the conductor: it repeats the
    /// nonce the terminal made for it, followed by `parameters` (the it2ssh unique ID, boolean
    /// arguments, separator, and ssh arguments). Each call makes a new nonce.
    func sshHookForTesting(_ parameters: String) -> String {
        var nonce = ""
        performBlock(joinedThreads: { terminal, _, _ in
            nonce = terminal?.sshHookExpectations.makeNonce(hookArguments: parameters) ?? ""
        })
        return "\u{1b}P2000p\(nonce) \(parameters)\n"
    }
}
