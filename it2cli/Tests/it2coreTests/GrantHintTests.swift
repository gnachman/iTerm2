import XCTest
@testable import it2core

/// The marker iTerm2 leaves when it trusts the program that ran it2. Without it, it2 must not try
/// connecting without a cookie, so that iTerm2 doesn't pile up refusals (issue 13230).
final class GrantHintTests: XCTestCase {
    private var directory = ""
    private var socketPath = ""

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("GrantHintTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }
        directory = base.appendingPathComponent("hints").path
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        socketPath = base.appendingPathComponent("socket").path
        try makeSocketFile()
    }

    private func makeSocketFile() throws {
        try? FileManager.default.removeItem(atPath: socketPath)
        try Data().write(to: URL(fileURLWithPath: socketPath))
    }

    // This test process stands in for it2's parent: it is running, and has a start time.
    private func hint() throws -> GrantHint {
        return try XCTUnwrap(GrantHint(socketPath: socketPath, directory: directory, parentPID: getpid()))
    }

    // What iTerm2 does when it grants the parent.
    private func grant() throws {
        XCTAssertTrue(FileManager.default.createFile(atPath: try hint().path, contents: nil))
    }

    // iTerm2 writes these names (IT2ParentGrants.markerName and socketID), so the two must agree.
    // IT2ParentGrantsTests pins the same example.
    func testNameFormatMatchesITerm2() {
        let socketID = GrantHint.socketID(device: 6, inode: 7, birthSeconds: 8, birthNanoseconds: 9)
        XCTAssertEqual(GrantHint.markerName(pid: 123, startSeconds: 4, startMicroseconds: 5, socketID: socketID),
                       "123-4-5-6-7-8-9")
        XCTAssertEqual(GrantHint.directory(forSocketPath: "/Users/u/Library/Application Support/iTerm2-dev/private/socket"),
                       "/Users/u/Library/Application Support/iTerm2-dev/private/it2-grant-hints")
    }

    func testFoundOnlyAfterITerm2Grants() throws {
        XCTAssertFalse(try hint().exists)
        try grant()
        XCTAssertTrue(try hint().exists)
    }

    func testDefaultDirectoryIsBesideTheSocket() throws {
        let h = try XCTUnwrap(GrantHint(socketPath: socketPath, parentPID: getpid()))
        XCTAssertEqual((h.path as NSString).deletingLastPathComponent,
                       GrantHint.directory(forSocketPath: socketPath))
    }

    // A restarted iTerm2 makes a new socket and has no grants.
    func testMarkerForAnEarlierSocketDoesNotMatch() throws {
        try grant()
        try makeSocketFile()
        XCTAssertFalse(try hint().exists)
    }

    func testNoHintWithoutSocketOrParent() {
        XCTAssertNil(GrantHint(socketPath: socketPath + "-missing", directory: directory, parentPID: getpid()))
        XCTAssertNil(GrantHint(socketPath: socketPath, directory: directory, parentPID: 1),
                     "a process handed to launchd has no parent to speak of")
    }

    func testRefusalRemovesMarker() throws {
        try grant()
        let h: GrantHint? = try hint()
        XCTAssertTrue(try h.connectIfTrusted { true })
        XCTAssertTrue(h!.exists, "accepted, so still trusted")
        XCTAssertFalse(try h.connectIfTrusted { false })
        XCTAssertFalse(h!.exists, "refused, so stale")
    }

    // A timeout says nothing about whether iTerm2 trusts the program.
    func testFailureOtherThanRefusalKeepsMarker() throws {
        try grant()
        let h: GrantHint? = try hint()
        XCTAssertThrowsError(try h.connectIfTrusted { throw IT2Error.connectionError("timed out") })
        XCTAssertTrue(h!.exists)
    }

    // A burst can fill iTerm2's queue of connections waiting to be accepted. That isn't a
    // refusal, so the marker stays, and the caller asks for a cookie instead of failing.
    func testBusySocketKeepsMarkerAndFallsBack() throws {
        try grant()
        let h: GrantHint? = try hint()
        XCTAssertFalse(try h.connectIfTrusted { throw GrantHint.Unavailable() })
        XCTAssertTrue(h!.exists)
    }

    // A symlink where the marker directory belongs is never followed, so a marker-named file in
    // its target is neither found nor removed.
    func testSymlinkedDirectoryIsIgnored() throws {
        let target = (directory as NSString).deletingLastPathComponent + "/target"
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
        try FileManager.default.removeItem(atPath: directory)
        try FileManager.default.createSymbolicLink(atPath: directory, withDestinationPath: target)
        let h: GrantHint? = try hint()
        let victim = (target as NSString).appendingPathComponent(h!.name)
        XCTAssertTrue(FileManager.default.createFile(atPath: victim, contents: nil))

        XCTAssertFalse(h!.exists)
        h!.remove()
        XCTAssertFalse(try h.connectIfTrusted { false })
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim))
    }

    // The test runner isn't signed it2, so even with a marker it must not try: iTerm2 would
    // refuse it out loud and the refusal would remove the marker signed it2 relies on.
    func testUnsignedProcessDoesNotTry() throws {
        try grant()
        XCTAssertTrue(try hint().exists)
        XCTAssertFalse(GrantHint.thisProcessIsSignedIT2)
        XCTAssertFalse(try hint().shouldTry)
    }
}
