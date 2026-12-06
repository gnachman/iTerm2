//
//  IT2ParentGrantsTests.swift
//  iTerm2 ModernTests
//
//  Only an Apple Event from signed it2 grants its parent anything, and only signed it2 can use a
//  grant. The test host is neither, so these check the refusals. That signed it2 is accepted needs
//  a real it2 and a running iTerm2, so it is checked by hand.
//

import XCTest
import notify
@testable import iTerm2SharedARC

final class IT2ParentGrantsTests: XCTestCase {
    // The test host's own audit token, as the peer of one end of a socket pair.
    private func ownAuditToken() throws -> Data {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer {
            close(fds[0])
            close(fds[1])
        }
        return try XCTUnwrap(PeerProcess.auditToken(ofPeerOfSocket: fds[0]))
    }

    func testMissingOrMalformedTokensAreRefused() {
        let grants = IT2ParentGrants()
        grants.noteCookieRequest(senderAuditToken: nil)
        grants.noteCookieRequest(senderAuditToken: Data([1, 2, 3]))
        XCTAssertFalse(grants.isGranted(peerAuditToken: nil))
        XCTAssertFalse(grants.isGranted(peerAuditToken: Data([1, 2, 3])))
    }

    // The test host's Apple Event would not be from it2, so its parent gets nothing, and the
    // host's next connection, from a process with the same parent, is refused.
    func testSenderThatIsNotIT2GrantsNothing() throws {
        let grants = IT2ParentGrants()
        let token = try ownAuditToken()
        grants.noteCookieRequest(senderAuditToken: token)
        XCTAssertFalse(grants.isGranted(peerAuditToken: token))
    }

    // Only signed it2 may ask that its refusal not be logged, so the test host, asking for the
    // signature check, is told it isn't signed it2.
    func testSignatureCheckedOnRequestAndHostIsNotIT2() throws {
        let grants = IT2ParentGrants()
        let verdict = grants.evaluate(peerAuditToken: try ownAuditToken(), needSignature: true)
        XCTAssertFalse(verdict.granted)
        XCTAssertFalse(verdict.peerIsSignedIT2)
    }

    // Checks under which the sender counts as signed it2 whose parent is the test host.
    private func checks(sandboxed: Bool) throws -> IT2ParentGrants.Checks {
        let me = try XCTUnwrap(IT2ParentGrants.identity(of: getpid()))
        return IT2ParentGrants.Checks(isSandboxed: { _ in sandboxed },
                                      parentIfSignedIT2: { _ in me })
    }

    func testSignedIT2SenderGrantsItsParent() throws {
        let grants = IT2ParentGrants(checks: try checks(sandboxed: false))
        let token = try ownAuditToken()
        grants.noteCookieRequest(senderAuditToken: token)
        XCTAssertFalse(grants.isEmpty)
        XCTAssertTrue(grants.isGranted(peerAuditToken: token))
    }

    // Its it2 children would be sandboxed too, and refused, so a grant (and its marker) would
    // only make each one try in vain to connect without a cookie.
    func testSandboxedSenderGrantsNothing() throws {
        let grants = IT2ParentGrants(checks: try checks(sandboxed: true))
        let directory = try bindFakeSocket(grants)
        grants.noteCookieRequest(senderAuditToken: try ownAuditToken())
        XCTAssertTrue(grants.isEmpty)
        XCTAssertEqual(markers(in: directory), [])
    }

    // The checks run off the main thread, and the reply waits for them.
    func testAsyncRequestGrantsAndCompletesOnMainThread() throws {
        let grants = IT2ParentGrants(checks: try checks(sandboxed: false))
        let done = expectation(description: "completion")
        grants.noteCookieRequest(senderAuditToken: try ownAuditToken()) {
            XCTAssertTrue(Thread.isMainThread)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertFalse(grants.isEmpty)
    }

    // A check under way when grants are forgotten (as when TCC permissions change) must not add
    // a grant afterwards.
    func testGrantsForgottenDuringCheckStayForgotten() throws {
        let me = try XCTUnwrap(IT2ParentGrants.identity(of: getpid()))
        let started = DispatchSemaphore(value: 0)
        let proceed = DispatchSemaphore(value: 0)
        let grants = IT2ParentGrants(checks: IT2ParentGrants.Checks(
            isSandboxed: { _ in false },
            parentIfSignedIT2: { _ in
                started.signal()
                proceed.wait()
                return me
            }))
        let done = expectation(description: "completion")
        grants.noteCookieRequest(senderAuditToken: try ownAuditToken()) {
            done.fulfill()
        }
        started.wait()
        grants.forgetAll()
        proceed.signal()
        wait(for: [done], timeout: 10)
        XCTAssertTrue(grants.isEmpty)
    }

    func testForgetAll() {
        let grants = IT2ParentGrants()
        grants.grantForTesting(pid: getpid())
        XCTAssertFalse(grants.isEmpty)
        grants.forgetAll()
        XCTAssertTrue(grants.isEmpty)
    }

    // MARK: - Markers

    // it2 reads these names (GrantHint.markerName and socketID), so the two must agree.
    // GrantHintTests pins the same example.
    func testMarkerNameFormatMatchesIT2() {
        let socketID = IT2ParentGrants.socketID(device: 6, inode: 7, birthSeconds: 8, birthNanoseconds: 9)
        XCTAssertEqual(IT2ParentGrants.markerName(pid: 123, startSeconds: 4, startMicroseconds: 5, socketID: socketID),
                       "123-4-5-6-7-8-9")
        XCTAssertEqual(IT2ParentGrants.markerDirectory(forSocketPath: "/Users/u/Library/Application Support/iTerm2-dev/private/socket"),
                       "/Users/u/Library/Application Support/iTerm2-dev/private/it2-grant-hints")
    }

    // A fake socket in a folder of its own. Returns the marker directory.
    private func bindFakeSocket(_ grants: IT2ParentGrants) throws -> String {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("IT2ParentGrantsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }
        let socketPath = base.appendingPathComponent("socket").path
        try Data().write(to: URL(fileURLWithPath: socketPath))
        grants.didBindSocket(atPath: socketPath)
        return IT2ParentGrants.markerDirectory(forSocketPath: socketPath)
    }

    private func markers(in directory: String) -> [String] {
        return ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted()
    }

    // The markers are exactly the grants: written when granting, gone when forgotten, and nothing
    // else is left in the folder.
    func testMarkersMirrorGrants() throws {
        let grants = IT2ParentGrants()
        let directory = try bindFakeSocket(grants)
        XCTAssertEqual(markers(in: directory), [])

        grants.grantForTesting(pid: getpid())
        let written = markers(in: directory)
        XCTAssertEqual(written.count, 1)
        XCTAssertTrue(written.first?.hasPrefix("\(getpid())-") ?? false)
        let mode = try FileManager.default.attributesOfItem(atPath: directory)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700)

        // it2 removes a marker when refused; granting again puts it back.
        try FileManager.default.removeItem(atPath: (directory as NSString).appendingPathComponent(written[0]))
        grants.grantForTesting(pid: getpid())
        XCTAssertEqual(markers(in: directory), written)

        // A stale marker, as from a parent that has exited, goes at the next change. A file that
        // isn't named like a marker is left alone.
        let stale = (directory as NSString).appendingPathComponent("1-2-3-4-5-6-7")
        let other = (directory as NSString).appendingPathComponent("notes.txt")
        XCTAssertTrue(FileManager.default.createFile(atPath: stale, contents: nil))
        XCTAssertTrue(FileManager.default.createFile(atPath: other, contents: nil))
        grants.grantForTesting(pid: getpid())
        XCTAssertEqual(markers(in: directory), (written + ["notes.txt"]).sorted())

        grants.forgetAll()
        XCTAssertEqual(markers(in: directory), ["notes.txt"])
    }

    func testMarkerNamesAreRecognized() {
        XCTAssertTrue(IT2ParentGrants.isMarkerName("123-4-5-6-7-8-9"))
        XCTAssertFalse(IT2ParentGrants.isMarkerName("1-2-3-stale"))
        XCTAssertFalse(IT2ParentGrants.isMarkerName("1-2-3-4-5-6"))
        XCTAssertFalse(IT2ParentGrants.isMarkerName("1-2-3-4-5-6-7-8"))
        XCTAssertFalse(IT2ParentGrants.isMarkerName("1-2-3--5-6-7"))
        XCTAssertFalse(IT2ParentGrants.isMarkerName("notes.txt"))
    }

    // A symlink where the marker directory belongs is never followed, so nothing in its target
    // is deleted, even files named like markers, and no marker is written there.
    func testSymlinkedMarkerDirectoryIsLeftAlone() throws {
        let grants = IT2ParentGrants()
        let directory = try bindFakeSocket(grants)
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("IT2ParentGrantsTests-target-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(atPath: target)
        }
        let precious = ["1-2-3-4-5-6-7", "document.txt"]
        for name in precious {
            XCTAssertTrue(FileManager.default.createFile(atPath: (target as NSString).appendingPathComponent(name),
                                                         contents: nil))
        }
        try FileManager.default.createSymbolicLink(atPath: directory, withDestinationPath: target)

        grants.grantForTesting(pid: getpid())
        grants.forgetAll()
        XCTAssertEqual(markers(in: target), precious)
    }

    func testStoppingServerRemovesMarkersAndStopsWritingThem() throws {
        let grants = IT2ParentGrants()
        let directory = try bindFakeSocket(grants)
        grants.grantForTesting(pid: getpid())
        XCTAssertEqual(markers(in: directory).count, 1)
        grants.didStopServer()
        XCTAssertEqual(markers(in: directory), [])
        grants.grantForTesting(pid: getpid())
        XCTAssertEqual(markers(in: directory), [], "no server, so no socket for it2 to match")
    }

    // A new server forgets the old one's grants and their markers.
    func testBindingAgainForgetsGrants() throws {
        let grants = IT2ParentGrants()
        let directory = try bindFakeSocket(grants)
        grants.grantForTesting(pid: getpid())
        let socketPath = ((directory as NSString).deletingLastPathComponent as NSString).appendingPathComponent("socket")
        grants.didBindSocket(atPath: socketPath)
        XCTAssertTrue(grants.isEmpty)
        XCTAssertEqual(markers(in: directory), [])
    }

    // MARK: - Revocation

    private func waitForMainQueue() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    // The real notification, com.apple.tcc.access.changed, arrives through notify(3); a name of
    // the test's own stands in for it so the test doesn't announce a TCC change to the system.
    func testTCCChangeForgetsGrants() {
        let grants = IT2ParentGrants()
        let name = "com.iterm2.test.tcc-changed.\(UUID().uuidString)"
        let revocation = IT2ParentGrantRevocation(grants: grants,
                                                  tccNotificationName: name,
                                                  notificationCenter: NotificationCenter(),
                                                  setCookie: { false })
        grants.grantForTesting(pid: getpid())
        XCTAssertFalse(grants.isEmpty)
        let forgotten = expectation(for: NSPredicate { _, _ in grants.isEmpty }, evaluatedWith: nil)
        notify_post(name)
        wait(for: [forgotten], timeout: 10)
        withExtendedLifetime(revocation) {}
    }

    func testSetCookieChangeForgetsGrantsAndOtherSettingsDoNot() {
        let grants = IT2ParentGrants()
        let center = NotificationCenter()
        var setCookie = false
        let revocation = IT2ParentGrantRevocation(grants: grants,
                                                  tccNotificationName: "com.iterm2.test.unused.\(UUID().uuidString)",
                                                  notificationCenter: center,
                                                  setCookie: { setCookie })
        grants.grantForTesting(pid: getpid())
        center.post(name: NSNotification.Name(iTermAdvancedSettingsDidChange), object: nil)
        XCTAssertFalse(grants.isEmpty, "some other advanced setting changed")
        setCookie = true
        center.post(name: NSNotification.Name(iTermAdvancedSettingsDidChange), object: nil)
        XCTAssertTrue(grants.isEmpty)
        withExtendedLifetime(revocation) {}
    }

    func testServerStopForgetsGrants() throws {
        let grants = IT2ParentGrants.shared
        grants.grantForTesting(pid: getpid())
        defer { grants.forgetAll() }
        XCTAssertFalse(grants.isEmpty)
        let server = try XCTUnwrap(iTermAPIServer(outListening: ()))
        server.stop()
        XCTAssertTrue(grants.isEmpty)
    }

    func testPeerTokenOfSocketPair() throws {
        let token = try ownAuditToken()
        XCTAssertEqual(token.count, MemoryLayout<audit_token_t>.size)
    }
}
