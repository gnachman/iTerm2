//
//  ProgramResumeTests.swift
//  iTerm2
//
//  OSC 7577 (Program Resume Protocol). The vectors come from the spec's Examples section:
//  https://superlogical.com/rex/docs/build/program-resume (revision 0.5).
//

import XCTest
@testable import iTerm2SharedARC

private let specToken = "dummy-token-replace-me"
private let specTime: Int64 = 1795543200
private let insecureKey = "DisablePotentiallyInsecureEscapeSequences"

private func verify(_ body: String,
                    now: Int64 = specTime,
                    lastAccepted: [pid_t: Int64] = [:]) -> ProgramResumeVerdict {
    return ProgramResumeProtocol.verify(body: Data(body.utf8),
                                        token: specToken,
                                        now: now,
                                        lastAcceptedTime: { lastAccepted[$0] })
}

/// `body` followed by its correct mac.
private func signed(_ body: String) -> String {
    return body + ":mac=" + ProgramResumeProtocol.mac(signed: Data(body.utf8), token: specToken)
}

private func isIgnored(_ verdict: ProgramResumeVerdict) -> Bool {
    if case .ignored = verdict { return true }
    return false
}

private func rejectedPID(_ verdict: ProgramResumeVerdict) -> pid_t?? {
    if case .rejected(let pid, _) = verdict { return .some(pid) }
    return nil
}

final class ProgramResumeProtocolTests: XCTestCase {
    // MARK: - Valid reports from the spec

    func testNeovimReport() {
        let body = "pid=74877:time=1795543200:argv=bnZpbQ==,LVM=,L2hvbWUvdXNlci8ubG9jYWwvc3RhdGUvbnZpbS9zZXNzaW9ucy84ZjJjMWQudmlt:mac=9dbb99bfb856749a87563839d7ce9062818d78cf25909db93f309e0cd3b1909b"
        XCTAssertEqual(verify(body),
                       .accepted(ProgramResumeReport(pid: 74877,
                                                     time: specTime,
                                                     action: .resume(argv: ["nvim", "-S", "/home/user/.local/state/nvim/sessions/8f2c1d.vim"],
                                                                     directory: nil))))
    }

    func testNeovimClear() {
        let body = "pid=74877:time=1795543200:clear=1:mac=c30603369f98fef581a4098be889175b0c74f0641e49f8b25f4326cb38f97c93"
        XCTAssertEqual(verify(body), .accepted(ProgramResumeReport(pid: 74877, time: specTime, action: .clear)))
    }

    func testLazygitWithDirectory() {
        let body = "pid=74877:time=1795543200:argv=bGF6eWdpdA==:cwd=L2hvbWUvdXNlci9zcmMvcHJvamVjdA==:mac=35cb909805c380336efd3689a125acc774a9dec8422a1d21492ebec06ca758e1"
        XCTAssertEqual(verify(body),
                       .accepted(ProgramResumeReport(pid: 74877,
                                                     time: specTime,
                                                     action: .resume(argv: ["lazygit"], directory: "/home/user/src/project"))))
    }

    func testResumeWrap() {
        let body = "pid=90412:time=1795543200:argv=cmVzdW1lLXdyYXA=,c3No,ZGV2Ym94:mac=e76149d0ba54a83570ffab0583867dacdfa23928ba9d18604f0badea88b62b65"
        XCTAssertEqual(verify(body),
                       .accepted(ProgramResumeReport(pid: 90412,
                                                     time: specTime,
                                                     action: .resume(argv: ["resume-wrap", "ssh", "devbox"], directory: nil))))
    }

    // MARK: - The spec's table of invalid reports

    func testWrongMacIsIgnored() {
        XCTAssertEqual(verify("pid=74877:time=1795543200:argv=bnZpbQ==:mac=" + String(repeating: "0", count: 64)),
                       .ignored("mac does not match"))
    }

    func testMissingMacIsIgnored() {
        XCTAssertTrue(isIgnored(verify("pid=74877:time=1795543200:argv=bnZpbQ==")))
    }

    func testMacNotLastIsIgnored() {
        XCTAssertTrue(isIgnored(verify("mac=" + String(repeating: "0", count: 64) + ":pid=74877:time=1795543200:argv=bnZpbQ==")))
    }

    func testStaleTimeIsIgnored() {
        XCTAssertEqual(verify(signed("pid=74877:time=1000000000:argv=bnZpbQ==")), .ignored("time is outside the window"))
    }

    func testMissingTimeIsIgnored() {
        XCTAssertTrue(isIgnored(verify(signed("pid=74877:argv=bnZpbQ=="))))
    }

    func testRelativeProgramIsRejected() {
        XCTAssertEqual(rejectedPID(verify(signed("pid=74877:time=1795543200:argv=Li9ydW4uc2g="))), .some(74877))
    }

    func testArgvAndClearIsRejected() {
        XCTAssertEqual(rejectedPID(verify(signed("pid=74877:time=1795543200:argv=bnZpbQ==:clear=1"))), .some(74877))
    }

    func testRelativeDirectoryIsRejected() {
        XCTAssertEqual(rejectedPID(verify(signed("pid=74877:time=1795543200:argv=bnZpbQ==:cwd=cHJvamVjdA=="))), .some(74877))
    }

    func testUnimplementedNeedIsRejected() {
        XCTAssertEqual(rejectedPID(verify(signed("pid=74877:time=1795543200:argv=bnZpbQ==:need=later"))), .some(74877))
    }

    // MARK: - Other rules of the spec

    func testTimeWindowIsSixtySeconds() {
        let body = signed("pid=1:time=1795543200:argv=bnZpbQ==")
        XCTAssertFalse(isIgnored(verify(body, now: specTime + 60)))
        XCTAssertTrue(isIgnored(verify(body, now: specTime + 61)))
        XCTAssertTrue(isIgnored(verify(body, now: specTime - 61)))
    }

    func testEarlierThanLastAcceptedForThePidIsIgnored() {
        let body = signed("pid=7:time=1795543200:argv=bnZpbQ==")
        XCTAssertTrue(isIgnored(verify(body, lastAccepted: [7: specTime + 1])))
        XCTAssertFalse(isIgnored(verify(body, lastAccepted: [7: specTime])))
        XCTAssertFalse(isIgnored(verify(body, lastAccepted: [8: specTime + 1])))
    }

    func testEmptyArgumentIsKeptButEmptyProgramIsRejected() {
        guard case .accepted(let report) = verify(signed("pid=1:time=1795543200:argv=bnZpbQ==,,eA")) else {
            return XCTFail()
        }
        XCTAssertEqual(report.action, .resume(argv: ["nvim", "", "x"], directory: nil))
        XCTAssertNotNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv="))))
    }

    func testPaddingIsOptionalButMustBeRight() {
        XCTAssertFalse(isIgnored(verify(signed("pid=1:time=1795543200:argv=bnZpbQ"))))
        XCTAssertNotNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv=bnZpbQ="))))
    }

    func testControlCharactersAreRejected() {
        // "a\nb"
        XCTAssertNotNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv=bnZpbQ==,YQpi"))))
        // U+0085 (C1)
        XCTAssertNotNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv=bnZpbQ==,woU="))))
    }

    func testInvalidUTF8IsRejected() {
        XCTAssertNotNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv=bnZpbQ==,/w=="))))
    }

    func testProgramStartingWithDashIsRejected() {
        XCTAssertNotNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv=LWw="))))
    }

    func testUnknownKeysAreIgnoredAndKnownNeedsAccepted() {
        XCTAssertFalse(isIgnored(verify(signed("pid=1:time=1795543200:argv=bnZpbQ==:later=1"))))
        XCTAssertNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv=bnZpbQ==:need=cwd,clear"))))
    }

    func testRepeatedKeyIsRejected() {
        XCTAssertNotNil(rejectedPID(verify(signed("pid=1:time=1795543200:argv=bnZpbQ==:argv=bnZpbQ=="))))
    }

    func testRejectionWithoutUsablePidHasNoOwner() {
        XCTAssertEqual(rejectedPID(verify(signed("pid=0:time=1795543200:argv=bnZpbQ=="))), .some(nil))
        XCTAssertEqual(rejectedPID(verify(signed("time=1795543200:argv=bnZpbQ=="))), .some(nil))
    }

    func testQuestionMarkIsIgnored() {
        XCTAssertTrue(isIgnored(verify("?")))
    }

    func testOverlongReportIsIgnored() {
        let long = String(repeating: "A", count: ProgramResumeProtocol.maximumBodyLength)
        XCTAssertTrue(isIgnored(verify(signed("pid=1:time=1795543200:argv=" + long))))
    }

    func testTokenFormat() {
        let token = ProgramResumeProtocol.makeToken()
        XCTAssertTrue((22...64).contains(token.count))
        XCTAssertTrue(token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        XCTAssertNotEqual(token, ProgramResumeProtocol.makeToken())
    }
}

/// Directory lookups that finish when a test says so.
private final class PendingDirectoryLookups {
    var completions = [(String?) -> Void]()
}

private struct FakeProcesses: ProgramResumeProcessInspecting {
    var uids: [pid_t: uid_t] = [:]
    var parents: [pid_t: pid_t] = [:]
    var startTimes: [pid_t: TimeInterval] = [:]
    var directories: [pid_t: String] = [:]
    /// When set, lookups wait here. Otherwise they finish at once.
    var pendingLookups: PendingDirectoryLookups?

    func uid(of pid: pid_t) -> uid_t? { uids[pid] }
    func isProcess(_ pid: pid_t, descendantOf root: pid_t) -> Bool {
        var current = pid
        while true {
            if current == root { return true }
            guard let parent = parents[current] else { return false }
            current = parent
        }
    }
    func startTime(of pid: pid_t) -> TimeInterval? { startTimes[pid] }
    func findWorkingDirectory(of pid: pid_t, completion: @escaping (String?) -> Void) {
        if let pendingLookups {
            pendingLookups.completions.append(completion)
        } else {
            completion(directories[pid])
        }
    }
}

final class ProgramResumeStateTests: XCTestCase {
    private let root: pid_t = 100
    private let owner: pid_t = 200
    private var processes: FakeProcesses!
    private var state: ProgramResumeState!
    private var directoryChanges = 0

    override func setUp() {
        super.setUp()
        directoryChanges = 0
        processes = FakeProcesses(uids: [owner: getuid(), root: getuid()],
                                  parents: [owner: root],
                                  startTimes: [owner: 1000],
                                  directories: [owner: "/tmp"])
        state = ProgramResumeState()
        XCTAssertNotNil(state.tokenForNewJob(allowed: true))
    }

    private func report(_ fields: String, time: Int64 = 1795543200) -> String {
        let body = "pid=\(owner):time=\(time):" + fields
        return body + ":mac=" + ProgramResumeProtocol.mac(signed: Data(body.utf8), token: state.token!)
    }

    @discardableResult
    private func handle(_ body: String, now: Int64 = 1795543200) -> Bool {
        return state.handle(body: body, rootPID: root, now: now, processes: processes) {
            self.directoryChanges += 1
        }
    }

    func testAcceptedReportBecomesTheRecordWithTheOwnersDirectory() {
        XCTAssertTrue(handle(report("argv=amNvZGU=,LS1yZXN1bWU=,YWJj")))
        XCTAssertEqual(state.record?.argv, ["jcode", "--resume", "abc"])
        XCTAssertEqual(state.record?.directory, "/tmp")
        XCTAssertEqual(state.record?.directoryIsRequired, false)
        XCTAssertEqual(state.record?.pidStartTime, 1000)
    }

    func testDirectoryIsAddedToTheRecordWhenItIsFound() {
        let lookups = PendingDirectoryLookups()
        processes.pendingLookups = lookups
        XCTAssertTrue(handle(report("argv=amNvZGU=")))
        XCTAssertEqual(state.record?.argv, ["jcode"], "the record must not wait for the directory")
        XCTAssertNil(state.record?.directory)
        XCTAssertEqual(directoryChanges, 0)

        lookups.completions[0]("/tmp")
        XCTAssertEqual(state.record?.argv, ["jcode"])
        XCTAssertEqual(state.record?.directory, "/tmp")
        XCTAssertEqual(state.record?.directoryIsRequired, false)
        XCTAssertEqual(directoryChanges, 1, "the record has to be saved again")
    }

    func testRepeatedReportKeepsTheDirectoryAndChangesNothing() {
        handle(report("argv=amNvZGU="))
        XCTAssertEqual(directoryChanges, 1)
        XCTAssertFalse(handle(report("argv=amNvZGU=", time: 1795543201), now: 1795543201))
        XCTAssertEqual(state.record?.directory, "/tmp")
        XCTAssertEqual(directoryChanges, 1)
    }

    func testOnlyTheNewestReportsDirectoryLookupCounts() {
        let lookups = PendingDirectoryLookups()
        processes.pendingLookups = lookups
        handle(report("argv=amNvZGU="))
        handle(report("argv=amNvZGU=", time: 1795543201), now: 1795543201)
        lookups.completions[1]("/tmp")
        lookups.completions[0]("/old")
        XCTAssertEqual(state.record?.directory, "/tmp")

        // L3RtcA== is /tmp. The same directory, but now the program needs it.
        handle(report("argv=amNvZGU=", time: 1795543202), now: 1795543202)
        handle(report("argv=amNvZGU=:cwd=L3RtcA==", time: 1795543203), now: 1795543203)
        lookups.completions[2]("/old")
        XCTAssertEqual(state.record?.directory, "/tmp")
        XCTAssertEqual(state.record?.directoryIsRequired, true)
    }

    func testDirectoryFoundAfterTheRecordWasClearedIsDropped() {
        let lookups = PendingDirectoryLookups()
        processes.pendingLookups = lookups
        handle(report("argv=amNvZGU="))
        handle(report("clear=1"))
        lookups.completions[0]("/tmp")
        XCTAssertNil(state.record)
        XCTAssertEqual(directoryChanges, 0)
    }

    func testInspectorFindsTheDirectoryOfARunningProcess() {
        let found = expectation(description: "found")
        var directory: String?
        ProgramResumeProcessInspector().findWorkingDirectory(of: getpid()) {
            XCTAssertTrue(Thread.isMainThread)
            directory = $0
            found.fulfill()
        }
        wait(for: [found], timeout: 10)
        XCTAssertEqual(directory.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path)
    }

    func testNoTokenMeansEverythingIsIgnored() {
        let body = report("argv=amNvZGU=")
        XCTAssertNil(state.tokenForNewJob(allowed: false))
        XCTAssertFalse(handle(body))
        XCTAssertNil(state.record)
    }

    /// With “Disable potentially insecure escape sequences” on, programs can see that they can't
    /// report.
    func testNoTokenIsOfferedWhenInsecureEscapeSequencesAreDisabled() {
        pinAdvancedSetting(insecureKey, to: true)
        XCTAssertNil(state.tokenForNewJob(allowed: true))
        pinAdvancedSetting(insecureKey, to: false)
        XCTAssertNotNil(state.tokenForNewJob(allowed: true))
    }

    func testANewJobGetsANewTokenSoOldReportsNoLongerVerify() {
        let body = report("argv=amNvZGU=")
        _ = state.tokenForNewJob(allowed: true)
        XCTAssertFalse(handle(body))
    }

    func testClearRemovesTheRecord() {
        handle(report("argv=amNvZGU="))
        XCTAssertTrue(handle(report("clear=1")))
        XCTAssertNil(state.record)
    }

    func testRejectionRemovesTheOwnersRecordButIgnoredReportsChangeNothing() {
        handle(report("argv=amNvZGU="))
        XCTAssertFalse(handle(report("argv=amNvZGU=", time: 1000000000)))
        XCTAssertNotNil(state.record)
        XCTAssertTrue(handle(report("argv=Li9ydW4uc2g=")))
        XCTAssertNil(state.record)
    }

    func testProcessOutsideTheSessionIsRejected() {
        processes.parents = [:]
        XCTAssertFalse(handle(report("argv=amNvZGU=")))
        XCTAssertNil(state.record)
    }

    func testAnotherUsersProcessIsRejected() {
        processes.uids[owner] = getuid() &+ 1
        handle(report("argv=amNvZGU="))
        XCTAssertNil(state.record)
    }

    func testOwnerThatExitsOnItsOwnTakesItsRecordWithIt() {
        handle(report("argv=amNvZGU="))
        XCTAssertFalse(state.ownerMayHaveExited(terminalIsEnding: false, processes: processes))
        XCTAssertNotNil(state.record, "a running owner keeps its record")
        processes.uids[owner] = nil
        XCTAssertTrue(state.ownerMayHaveExited(terminalIsEnding: false, processes: processes))
        XCTAssertNil(state.record)
    }

    func testOwnerEndedByQuitLogoutOrShutdownKeepsItsRecord() {
        handle(report("argv=amNvZGU="))
        processes.uids[owner] = nil
        XCTAssertFalse(state.ownerMayHaveExited(terminalIsEnding: true, processes: processes))
        XCTAssertNotNil(state.record, "this is the record the next launch resumes")
    }

    func testPidReuseCountsAsExit() {
        handle(report("argv=amNvZGU="))
        processes.startTimes[owner] = 2000
        XCTAssertTrue(state.ownerMayHaveExited(terminalIsEnding: false, processes: processes))
        XCTAssertNil(state.record)
    }

    func testResumedProgramThatReportsAgainOwnsANewRecord() {
        // After a resume the old record is gone (used once). The resumed program confirms itself
        // by reporting, which is a new record that the next restart resumes.
        XCTAssertNil(state.record)
        handle(report("argv=amNvZGU=,LS1yZXN1bWU=,YWJj"))
        XCTAssertEqual(state.record?.argv, ["jcode", "--resume", "abc"])
        handle(report("clear=1", time: 1795543201), now: 1795543201)
        XCTAssertNil(state.record, "a resumed program that clears is not resumed again")
    }

    func testRecordRoundTripsThroughRestorableState() throws {
        handle(report("argv=amNvZGU=,LS1yZXN1bWU=:cwd=L3RtcA=="))
        let record = try XCTUnwrap(state.record)
        let copy = try XCTUnwrap(ProgramResumeRecord(dictionary: record.dictionaryValue))
        XCTAssertEqual(copy, record)
        XCTAssertTrue(copy.directoryIsRequired)
    }

    func testSavedStateWithControlCharactersOrRelativeDirectoryIsDropped() {
        let uid = NSNumber(value: getuid())
        XCTAssertNil(ProgramResumeRecord(dictionary: ["argv": ["a\nb"], "pid": 1, "uid": uid]))
        XCTAssertNil(ProgramResumeRecord(dictionary: ["argv": ["a"], "pid": 1, "uid": uid, "directory": "rel"]))
        XCTAssertNil(ProgramResumeRecord(dictionary: ["argv": [""], "pid": 1, "uid": uid]))
    }

    func testLauncherFileIsNulSeparated() {
        let record = ProgramResumeRecord(argv: ["a b", "", "$(x)"], directory: "/d", directoryIsRequired: false,
                                         pid: 1, pidStartTime: nil, uid: getuid())
        XCTAssertEqual(record.launcherFileContents, Data("/d\0a b\0\0$(x)\0".utf8))
    }
}

final class ProgramResumeOffersTests: XCTestCase {
    private var offers: ProgramResumeOffers!
    private var mode = ProgramResumeOffers.Mode.ask
    private var asked = [[ProgramResumeRecord]]()
    private var answer: ProgramResumeOffers.Choice?
    private var pendingAnswer: ((ProgramResumeOffers.Choice) -> Void)?
    private var resumed = [(PTYSession, ProgramResumeRecord)]()

    override func setUp() {
        super.setUp()
        offers = ProgramResumeOffers()
        offers.mode = { [unowned self] in self.mode }
        offers.setMode = { [unowned self] in self.mode = $0 }
        offers.ask = { [unowned self] records, completion in
            self.asked.append(records)
            if let answer = self.answer {
                completion(answer)
            } else {
                self.pendingAnswer = completion
            }
        }
        offers.resumeInSession = { [unowned self] in self.resumed.append(($0, $1)) }
        offers.isReadyForInput = { _ in true }
        offers.directoryExists = { _ in true }
        offers.schedule = { $0() }
    }

    /// A session as restoration makes it: with a saved record, announced to `offers`.
    private func session(with argv: [String] = ["jcode"], directoryIsRequired: Bool = false, in offers: ProgramResumeOffers? = nil) -> PTYSession {
        let session = PTYSession(synthetic: false)!
        session.programResumeState.jobIsInteractiveShell = true
        session.programResumeState.record = ProgramResumeRecord(argv: argv,
                                                                directory: "/tmp",
                                                                directoryIsRequired: directoryIsRequired,
                                                                pid: 1,
                                                                pidStartTime: nil,
                                                                uid: getuid())
        (offers ?? self.offers).sessionWillRestoreRecord(session)
        return session
    }

    func testAsksOnceForEverySessionAfterRestoration() {
        answer = .resumeAll
        let sessions = (0..<5).map { session(with: ["p\($0)"]) }
        for s in sessions {
            offers.sessionDidRelaunch(s)
        }
        XCTAssertTrue(asked.isEmpty, "waits for restoration to finish")
        offers.sessionsDidFinishRestoring()
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].count, 5)
        XCTAssertEqual(resumed.map { $0.1.argv[0] }, ["p0", "p1", "p2", "p3", "p4"])
        XCTAssertTrue(sessions.allSatisfy { $0.programResumeState.record == nil }, "each record is used once")
    }

    func testAlwaysResumesNowAndStopsAsking() {
        answer = .always
        let a = session()
        offers.sessionDidRelaunch(a)
        offers.sessionsDidFinishRestoring()
        XCTAssertEqual(mode, .always)
        XCTAssertEqual(resumed.count, 1)

        let later = ProgramResumeOffers()
        later.mode = { [unowned self] in self.mode }
        later.ask = { _, _ in XCTFail("asked in always mode") }
        var resumedLater = 0
        later.resumeInSession = { _, _ in resumedLater += 1 }
        later.isReadyForInput = { _ in true }
        later.directoryExists = { _ in true }
        later.schedule = { $0() }
        later.sessionDidRelaunch(session(in: later))
        later.sessionsDidFinishRestoring()
        XCTAssertEqual(resumedLater, 1)
    }

    func testDontResumeResumesNothing() {
        answer = .dontResume
        offers.sessionDidRelaunch(session())
        offers.sessionsDidFinishRestoring()
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(resumed.isEmpty)
        XCTAssertEqual(mode, .ask)
    }

    func testNeverDoesNotAsk() {
        mode = .never
        offers.sessionDidRelaunch(session())
        offers.sessionsDidFinishRestoring()
        XCTAssertTrue(asked.isEmpty)
        XCTAssertTrue(resumed.isEmpty)
    }

    /// “Disable potentially insecure escape sequences” means never, whatever resumeReportedPrograms
    /// says.
    func testModeIsNeverWhenInsecureEscapeSequencesAreDisabled() {
        for value in [ProgramResumeOffers.Mode.ask, .always, .never] {
            pinAdvancedSetting("ResumeReportedPrograms", to: Int(value.rawValue))
            pinAdvancedSetting(insecureKey, to: false)
            XCTAssertEqual(ProgramResumeOffers.currentMode(), value)
            pinAdvancedSetting(insecureKey, to: true)
            XCTAssertEqual(ProgramResumeOffers.currentMode(), .never)
        }
    }

    /// A command saved before the setting was turned on may have been withdrawn since, so it isn't
    /// resumed, even when resuming needs no question. It is dropped, as with never.
    func testASavedCommandIsNotResumedWhenInsecureEscapeSequencesAreDisabled() {
        pinAdvancedSetting("ResumeReportedPrograms", to: Int(ProgramResumeOffers.Mode.always.rawValue))
        offers.mode = ProgramResumeOffers().mode
        for insecureSequencesAreDisabled in [false, true] {
            pinAdvancedSetting(insecureKey, to: insecureSequencesAreDisabled)
            resumed = []
            let restored = session()
            offers.sessionDidRelaunch(restored)
            offers.sessionsDidFinishRestoring()
            XCTAssertEqual(resumed.count, insecureSequencesAreDisabled ? 0 : 1)
            XCTAssertTrue(asked.isEmpty)
            XCTAssertNil(restored.programResumeState.record)
        }
    }

    func testSessionsThatArriveWhileThePromptIsUpAreAskedAboutAfterIt() {
        // A session restored later, such as from a second arrangement, while the prompt is up.
        offers.sessionDidRelaunch(session(with: ["first"]))
        offers.sessionsDidFinishRestoring()
        XCTAssertEqual(asked.count, 1)
        offers.sessionDidRelaunch(session(with: ["late"]))
        XCTAssertEqual(asked.count, 1)
        answer = .resumeAll
        pendingAnswer?(.resumeAll)
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(asked[1].map { $0.argv[0] }, ["late"])
        XCTAssertEqual(resumed.map { $0.1.argv[0] }, ["first", "late"])
    }

    func testMissingRequiredDirectoryIsNotResumed() {
        answer = .resumeAll
        offers.directoryExists = { _ in false }
        offers.sessionDidRelaunch(session(directoryIsRequired: true))
        offers.sessionDidRelaunch(session(with: ["noCwd"]))
        offers.sessionsDidFinishRestoring()
        XCTAssertEqual(resumed.map { $0.1.argv[0] }, ["noCwd"])
    }

    func testWaitsForThePromptWhenTheShellIsNotReady() {
        answer = .resumeAll
        offers.isReadyForInput = { _ in false }
        let s = session()
        offers.sessionDidRelaunch(s)
        offers.sessionsDidFinishRestoring()
        XCTAssertTrue(resumed.isEmpty)
        XCTAssertTrue(offers.isAwaitingPrompt(s))
        offers.sessionDidShowPrompt(s)
        XCTAssertEqual(resumed.count, 1)
        XCTAssertFalse(offers.isAwaitingPrompt(s))
    }

    func testSessionsThatRelaunchOneByOneAfterRestorationShareOnePrompt() {
        // What a real restart looks like: restoration finishes first, then each restored session
        // finds its job gone and relaunches a moment later.
        answer = .resumeAll
        let sessions = (0..<7).map { session(with: ["p\($0)"]) }
        offers.sessionsDidFinishRestoring()
        for (i, s) in sessions.enumerated() {
            XCTAssertTrue(asked.isEmpty, "\(7 - i) sessions have not settled")
            offers.sessionDidRelaunch(s)
        }
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].count, 7)
        XCTAssertEqual(resumed.count, 7)
    }

    func testASessionThatReattachesSettlesWithoutAnOffer() {
        // Its job survived (the job server outlived iTerm2), so its program is still running.
        answer = .resumeAll
        let relaunched = session(with: ["gone"])
        let reattached = session(with: ["alive"])
        offers.sessionsDidFinishRestoring()
        offers.sessionDidRelaunch(relaunched)
        XCTAssertTrue(asked.isEmpty, "waits for the reattaching session")
        offers.sessionDidNotRelaunch(reattached)
        XCTAssertEqual(asked.map { $0.map { $0.argv[0] } }, [["gone"]])
        XCTAssertNotNil(reattached.programResumeState.record, "settling leaves the record to the attach path")
    }

    // After reattaching, the program's token is gone, so its record could no longer be updated or
    // cleared. It is dropped rather than resumed after a later restart.
    func testAttachingDropsTheRecord() {
        let s = session()
        s.programResumeDidAttach()
        XCTAssertNil(s.programResumeState.record)
        offers.sessionDidNotRelaunch(s)
    }

    func testASessionThatFailsOrIsClosedDoesNotHoldUpThePrompt() {
        answer = .resumeAll
        let good = session(with: ["good"])
        let failed = session(with: ["failed"])
        offers.sessionsDidFinishRestoring()
        offers.sessionDidRelaunch(good)
        offers.sessionDidNotRelaunch(failed)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(offers.unsettledCount, 0)
    }

    func testNothingToOfferMeansNoPrompt() {
        let s = session()
        offers.sessionsDidFinishRestoring()
        offers.sessionDidNotRelaunch(s)
        XCTAssertTrue(asked.isEmpty)
    }

    func testARestoredRecordIsUnsettledUntilRestorationDecides() {
        // Its owner is a process of the previous launch, gone by now. The foreground-job check
        // must not drop the record before restoration has offered it.
        let s = session()
        XCTAssertTrue(offers.isUnsettled(s))
        offers.sessionDidNotRelaunch(s)
        XCTAssertFalse(offers.isUnsettled(s))
    }

    func testSettlingTwiceCountsOnce() {
        answer = .resumeAll
        let a = session(with: ["a"])
        let b = session(with: ["b"])
        offers.sessionsDidFinishRestoring()
        offers.sessionDidRelaunch(a)
        offers.sessionDidNotRelaunch(a)
        XCTAssertTrue(asked.isEmpty, "b has not settled")
        offers.sessionDidRelaunch(b)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].count, 2)
    }
    // A session whose profile command is the reporting program itself relaunches that program,
    // not a shell. Nothing can be typed into it; the relaunch already brought the program back.
    func testARelaunchedJobThatIsNotAShellIsNotResumed() {
        answer = .resumeAll
        let s = session(with: ["nvim"])
        s.programResumeState.jobIsInteractiveShell = false
        offers.sessionDidRelaunch(s)
        offers.sessionsDidFinishRestoring()
        XCTAssertTrue(asked.isEmpty)
        XCTAssertTrue(resumed.isEmpty)
        XCTAssertNil(s.programResumeState.record, "used once, even when not resumed")
        XCTAssertEqual(offers.unsettledCount, 0)
    }

    // Sessions settle from inside -terminate and from a launch's completion. The prompt (a modal
    // alert) and the typing come on a later pass of the main queue, not on their stack.
    func testTheOfferComesOnALaterPass() {
        var later = [() -> Void]()
        offers.schedule = { later.append($0) }
        answer = .resumeAll
        let s = session()
        offers.sessionsDidFinishRestoring()
        offers.sessionDidRelaunch(s)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertTrue(resumed.isEmpty)
        later.forEach { $0() }
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(resumed.count, 1)
    }

    // A session closed while its launch was under way settles when it is closed. A launch
    // completion that arrives after that must not offer to resume in it.
    func testARelaunchAfterTheSessionSettledOffersNothing() {
        answer = .resumeAll
        let s = session()
        offers.sessionsDidFinishRestoring()
        offers.sessionDidNotRelaunch(s)
        offers.sessionDidRelaunch(s)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertTrue(resumed.isEmpty)
    }

    // An archive (for example a closed session kept for undo) runs no job, so it would never
    // settle. It keeps no record, and doesn't hold up the prompt.
    func testAnArchiveKeepsNoRecord() {
        let record = ProgramResumeRecord(argv: ["jcode"], directory: "/tmp", directoryIsRequired: false,
                                         pid: 1, pidStartTime: nil, uid: getuid())
        let archive = PTYSession(synthetic: false)!
        archive.restoreProgramResumeRecord(fromArrangementValue: record.dictionaryValue, isArchive: true)
        XCTAssertNil(archive.programResumeState.record)
        XCTAssertFalse(ProgramResumeOffers.shared.isUnsettled(archive))

        let restored = PTYSession(synthetic: false)!
        restored.restoreProgramResumeRecord(fromArrangementValue: record.dictionaryValue, isArchive: false)
        XCTAssertEqual(restored.programResumeState.record, record)
        XCTAssertTrue(ProgramResumeOffers.shared.isUnsettled(restored))
        ProgramResumeOffers.shared.sessionDidNotRelaunch(restored)
        XCTAssertFalse(ProgramResumeOffers.shared.isUnsettled(restored))
    }

    // Sessions that only reattach to their jobs start none, so restoration finishing is what
    // starts watching for logout and shutdown, which keep records through their owners' exits.
    func testRestorationFinishingWatchesForPowerOff() {
        ProgramResumeOffers().sessionsDidFinishRestoring()
        XCTAssertTrue(ProgramResumeState.isObservingPowerOff)
    }

    // A session restored with both an OSC 7577 record and an agent conversation must get one
    // offer, not two. The program's own record wins when it will be offered.
    func testRelaunchSaysWhetherItWillOffer() {
        XCTAssertTrue(offers.sessionDidRelaunch(session()))
        let notAShell = session()
        notAShell.programResumeState.jobIsInteractiveShell = false
        XCTAssertFalse(offers.sessionDidRelaunch(notAShell))
        let withoutRecord = PTYSession(synthetic: false)!
        XCTAssertFalse(offers.sessionDidRelaunch(withoutRecord))
        mode = .never
        XCTAssertFalse(offers.sessionDidRelaunch(session()))
    }
}
