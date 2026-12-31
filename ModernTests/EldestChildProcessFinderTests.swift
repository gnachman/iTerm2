//
//  EldestChildProcessFinderTests.swift
//  ModernTests
//
//  The eldest child of a session's root (normally the login shell under /usr/bin/login) is where
//  its working directory is read when the root's can't be. Finding it must not read the whole
//  process table, which can stall for minutes (issue 13326).
//

import XCTest
@testable import iTerm2SharedARC

private struct FakeInspector: EldestChildProcessInspecting {
    var children: [pid_t: [pid_t]] = [:]
    var info: [pid_t: EldestChildProcessInfo] = [:]

    func childPIDs(of pid: pid_t) -> [pid_t] {
        return children[pid] ?? []
    }

    func info(of pid: pid_t) -> EldestChildProcessInfo? {
        return info[pid]
    }
}

private func info(parent: pid_t, seconds: UInt64, microseconds: UInt64 = 0) -> EldestChildProcessInfo {
    return EldestChildProcessInfo(parent: parent, startSeconds: seconds, startMicroseconds: microseconds)
}

final class EldestChildProcessFinderTests: XCTestCase {
    func testPicksChildThatStartedFirst() {
        var inspector = FakeInspector()
        inspector.children[100] = [201, 202, 203]
        inspector.info[201] = info(parent: 100, seconds: 50)
        inspector.info[202] = info(parent: 100, seconds: 10)
        inspector.info[203] = info(parent: 100, seconds: 30)
        XCTAssertEqual(EldestChildProcessFinder(inspector: inspector).eldestChild(of: 100), 202)
    }

    func testComparesMicroseconds() {
        var inspector = FakeInspector()
        inspector.children[100] = [201, 202]
        inspector.info[201] = info(parent: 100, seconds: 10, microseconds: 900)
        inspector.info[202] = info(parent: 100, seconds: 10, microseconds: 100)
        XCTAssertEqual(EldestChildProcessFinder(inspector: inspector).eldestChild(of: 100), 202)
    }

    // The pid may have exited and been reused, or the child reparented, since the list was read.
    func testIgnoresChildWhoseParentChanged() {
        var inspector = FakeInspector()
        inspector.children[100] = [201, 202]
        inspector.info[201] = info(parent: 1, seconds: 1)
        inspector.info[202] = info(parent: 100, seconds: 20)
        XCTAssertEqual(EldestChildProcessFinder(inspector: inspector).eldestChild(of: 100), 202)
    }

    // A child that exited after the list was read can't be inspected.
    func testIgnoresChildThatCannotBeInspected() {
        var inspector = FakeInspector()
        inspector.children[100] = [201, 202]
        inspector.info[202] = info(parent: 100, seconds: 20)
        XCTAssertEqual(EldestChildProcessFinder(inspector: inspector).eldestChild(of: 100), 202)
    }

    func testChildlessProcessHasNoEldestChild() {
        XCTAssertEqual(EldestChildProcessFinder(inspector: FakeInspector()).eldestChild(of: 100), -1)
    }

    func testNoInspectableChildMeansNone() {
        var inspector = FakeInspector()
        inspector.children[100] = [201]
        XCTAssertEqual(EldestChildProcessFinder(inspector: inspector).eldestChild(of: 100), -1)
    }

    // Exercises the real kernel calls: a process started by this one is its child.
    func testFindsRealChild() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["60"]
        try process.run()
        defer {
            process.terminate()
            process.waitUntilExit()
        }
        let finder = EldestChildProcessFinder(inspector: SystemEldestChildProcessInspector())
        let children = SystemEldestChildProcessInspector().childPIDs(of: getpid())
        XCTAssertTrue(children.contains(process.processIdentifier))
        let eldest = finder.eldestChild(of: getpid())
        XCTAssertGreaterThan(eldest, 0)
        // Something else this process started earlier may be older, but it must be a child.
        XCTAssertTrue(children.contains(eldest))
    }
}
