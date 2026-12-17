//
//  CloneHintCommandTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class CloneHintCommandTests: XCTestCase {
    private func activated(_ command: String,
                           in directory: String? = "/work/proj",
                           home: String? = "/Users/me") -> String? {
        return CloneHintCommand.activatedEnvironment(command: command, directory: directory, home: home)
    }

    func testSourcingActivateScriptsOfEachShell() {
        XCTAssertEqual(activated("source .venv/bin/activate"), "/work/proj/.venv")
        XCTAssertEqual(activated(". .venv/bin/activate"), "/work/proj/.venv")
        XCTAssertEqual(activated("source .venv/bin/activate.fish"), "/work/proj/.venv")
        XCTAssertEqual(activated("source .venv/bin/activate.csh"), "/work/proj/.venv")
        XCTAssertEqual(activated("overlay use .venv/bin/activate.nu"), "/work/proj/.venv")
    }

    func testPathsAreResolved() {
        XCTAssertEqual(activated("source /opt/env/bin/activate"), "/opt/env")
        XCTAssertEqual(activated("source ~/envs/a/bin/activate"), "/Users/me/envs/a")
        XCTAssertEqual(activated("source ../other/venv/bin/activate"), "/work/other/venv")
        XCTAssertEqual(activated("source ./venv/./bin/activate"), "/work/proj/venv")
        XCTAssertEqual(activated("source 'my env/bin/activate'"), "/work/proj/my env")
        XCTAssertEqual(activated("source my\\ env/bin/activate"), "/work/proj/my env")
    }

    /// The same venv activated from different directories is the same venv.
    func testSameEnvironmentFromAnotherDirectory() {
        XCTAssertEqual(activated("source proj/.venv/bin/activate", in: "/work"),
                       activated("source .venv/bin/activate", in: "/work/proj"))
    }

    func testCdEarlierInTheLineCounts() {
        XCTAssertEqual(activated("cd /work/proj && source .venv/bin/activate", in: "/"), "/work/proj/.venv")
        XCTAssertEqual(activated("cd proj; source .venv/bin/activate", in: "/work"), "/work/proj/.venv")
        XCTAssertEqual(activated("cd && source .venv/bin/activate", in: "/work"), "/Users/me/.venv")
        // Where cd - goes isn't known, so neither is a relative path after it.
        XCTAssertNil(activated("cd - && source .venv/bin/activate"))
    }

    /// On another host ~ isn't known: it's left as written, so it still matches itself.
    func testTildeWithoutAHome() {
        XCTAssertEqual(activated("source ~/env/bin/activate", home: nil), "~/env")
    }

    func testRelativePathWithoutADirectory() {
        XCTAssertNil(activated("source .venv/bin/activate", in: nil))
        XCTAssertEqual(activated("source /opt/env/bin/activate", in: nil), "/opt/env")
    }

    func testWorkon() {
        XCTAssertEqual(activated("workon myproject"), "workon:myproject")
    }

    func testCommandsThatActivateNothing() {
        XCTAssertNil(activated("ls"))
        XCTAssertNil(activated("source ~/.zshrc"))
        XCTAssertNil(activated("source bin/activate-not"))
        XCTAssertNil(activated("echo source .venv/bin/activate"))
        XCTAssertNil(activated("source"))
        XCTAssertNil(activated(""))
    }

    func testTheLastActivationWins() {
        XCTAssertEqual(activated("source a/bin/activate; source b/bin/activate"), "/work/proj/b")
    }

    func testDeactivate() {
        XCTAssertTrue(CloneHintCommand.deactivates("deactivate"))
        XCTAssertTrue(CloneHintCommand.deactivates("ls && deactivate"))
        XCTAssertFalse(CloneHintCommand.deactivates("echo deactivate"))
    }

    func testSegments() {
        XCTAssertEqual(CloneHintCommand.segments(of: "a 'b c' \"d\\\"e\" f\\ g | h;i&&j"),
                       [["a", "b c", "d\"e", "f g"], ["h"], ["i"], ["j"]])
        XCTAssertEqual(CloneHintCommand.segments(of: "a ''"), [["a", ""]])
    }
}
