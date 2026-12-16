import XCTest
import ArgumentParser
@testable import it2core

final class CloneTests: XCTestCase {
    func testDefaultsToATab() throws {
        let command = try XCTUnwrap(IT2.parseAsRoot(["clone"]) as? Clone)
        XCTAssertEqual(command.placement.functionArgument, "tab")
    }

    func testPlacementFlags() throws {
        let expected = ["--tab": "tab",
                        "--window": "window",
                        "--split-vertical": "vertical",
                        "--split-horizontal": "horizontal"]
        for (flag, argument) in expected {
            let command = try XCTUnwrap(IT2.parseAsRoot(["clone", flag]) as? Clone, flag)
            XCTAssertEqual(command.placement.functionArgument, argument, flag)
        }
    }

    func testPlacementsAreExclusive() {
        XCTAssertThrowsError(try IT2.parseAsRoot(["clone", "--tab", "--window"]))
    }

    /// The format Shell Integration reads: single-quoted shell words, the directory first, then
    /// NAME=VALUE.
    func testStateFormat() {
        let state = CloneState.encode(directory: "/a b'c",
                                      environment: ["B": "x=y\nz", "A": "1", "C=D": "2",
                                                    "ITERM2_CLONE_STATE": "old"])
        XCTAssertEqual(state, "'/a b'\\''c' 'A=1' 'B=x=y\nz'")
    }

    /// The words come back intact from a POSIX shell, as from zsh and bash.
    func testStateRoundTripsThroughAShell() throws {
        let environment = ["Q": "it's \"quoted\" $(not run) `nor this` \\ end", "N": "a\nb"]
        let state = CloneState.encode(directory: "/d", environment: environment)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #"eval "set -- $1"; printf '%s\0' "$@""#, "sh", state]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let words = String(decoding: data, as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: false).dropLast()
        XCTAssertEqual(Array(words), ["/d", "N=a\nb", "Q=" + environment["Q"]!])
    }
}
