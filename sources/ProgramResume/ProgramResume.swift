//
//  ProgramResume.swift
//  iTerm2SharedARC
//
//  OSC 7577 (Program Resume Protocol) in a session: the token in the environment of the first
//  process, records kept in restorable state, and resuming them after a restart.
//
//  Resuming is meant to be effortless. After a restart that ended the programs, iTerm2 asks once,
//  for every restored session together, whether to resume them (Resume All, Don’t Resume, or Always,
//  which stops asking). The advanced setting resumeReportedPrograms holds that choice.
//
//  Each command runs as a job of the restored interactive shell: iTerm2 types
//  `ShellLauncher --resume FILE` at its first prompt, after the startup files have set up PATH.
//  FILE (mode 600, removed when read) holds the directory and the arguments as NUL-terminated
//  strings, so no shell ever parses any part of the reported command.
//

import Foundation

/// What iTerm2 keeps for a session after accepting a report: the command that brings the owner
/// back, and enough about the owner to know when it is gone.
@objc(iTermProgramResumeRecord)
final class ProgramResumeRecord: NSObject {
    let argv: [String]
    /// Where to start it. From the cwd key, or the owner's directory when the report came in.
    let directory: String?
    /// True when the directory came from the cwd key, which the spec says must exist to resume.
    let directoryIsRequired: Bool
    let pid: pid_t
    /// The owner's start time, to tell it from a later process that reuses its pid.
    let pidStartTime: TimeInterval?
    let uid: uid_t

    private enum Key {
        static let argv = "argv"
        static let directory = "directory"
        static let directoryIsRequired = "directory is required"
        static let pid = "pid"
        static let pidStartTime = "pid start time"
        static let uid = "uid"
    }

    init(argv: [String],
         directory: String?,
         directoryIsRequired: Bool,
         pid: pid_t,
         pidStartTime: TimeInterval?,
         uid: uid_t) {
        self.argv = argv
        self.directory = directory
        self.directoryIsRequired = directoryIsRequired
        self.pid = pid
        self.pidStartTime = pidStartTime
        self.uid = uid
        super.init()
    }

    @objc(initWithDictionary:)
    convenience init?(dictionary: NSDictionary) {
        guard let argv = dictionary[Key.argv] as? [String],
              let first = argv.first, !first.isEmpty,
              let pid = (dictionary[Key.pid] as? NSNumber)?.int32Value,
              let uid = (dictionary[Key.uid] as? NSNumber)?.uint32Value else {
            return nil
        }
        // Saved state is trusted no more than a report: the same rules apply.
        let noControl: (String) -> Bool = { s in
            !s.unicodeScalars.contains { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) }
        }
        guard argv.allSatisfy(noControl) else {
            return nil
        }
        let directory = dictionary[Key.directory] as? String
        if let directory, !directory.hasPrefix("/") || !noControl(directory) {
            return nil
        }
        self.init(argv: argv,
                  directory: directory,
                  directoryIsRequired: (dictionary[Key.directoryIsRequired] as? NSNumber)?.boolValue ?? false,
                  pid: pid,
                  pidStartTime: (dictionary[Key.pidStartTime] as? NSNumber)?.doubleValue,
                  uid: uid)
    }

    @objc var dictionaryValue: NSDictionary {
        var result: [String: Any] = [Key.argv: argv,
                                     Key.directoryIsRequired: directoryIsRequired,
                                     Key.pid: NSNumber(value: pid),
                                     Key.uid: NSNumber(value: uid)]
        if let directory {
            result[Key.directory] = directory
        }
        if let pidStartTime {
            result[Key.pidStartTime] = NSNumber(value: pidStartTime)
        }
        return result as NSDictionary
    }

    /// The file `ShellLauncher --resume` reads: directory, then each argument, NUL-terminated.
    var launcherFileContents: Data {
        var data = Data()
        for string in [directory ?? ""] + argv {
            data.append(contentsOf: Array(string.utf8))
            data.append(0)
        }
        return data
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ProgramResumeRecord else {
            return false
        }
        return argv == other.argv && directory == other.directory &&
            directoryIsRequired == other.directoryIsRequired && pid == other.pid &&
            pidStartTime == other.pidStartTime && uid == other.uid
    }

    override var hash: Int {
        return argv.hashValue ^ Int(pid)
    }

    /// Escaped for display, as the spec requires of a terminal that shows a command.
    var displayCommand: String {
        return argv.map { ($0 as NSString).withEscapedShellCharacters(includingNewlines: true) }
            .joined(separator: " ")
    }

    override var description: String {
        return "<ProgramResumeRecord pid=\(pid) argv=\(argv.count) items in \(directory ?? "(default)")>"
    }
}

/// The resume state of one session. PTYSession owns one.
@objc(iTermProgramResumeState)
final class ProgramResumeState: NSObject {
    /// The token in the environment of the session's current first process, or nil when none was
    /// offered. A new one for every job start, so a report from an earlier job cannot verify.
    @objc private(set) var token: String?
    /// Last-write-wins: the spec lets a terminal keep one record per pseudo-terminal.
    @objc var record: ProgramResumeRecord?
    /// Whether the session's current job is an interactive shell, the only kind of job a resume
    /// command can be typed into. A job started from the profile's command, such as the reporting
    /// program itself, comes back by itself when restoration relaunches it.
    @objc var jobIsInteractiveShell = false
    private var lastAcceptedTime = [pid_t: Int64]()
    /// Counts accepted resume reports, so that only the newest one's directory lookup is used.
    private var directoryLookupGeneration = 0

    /// A token for the environment of a new job, or nil when this session should not offer one.
    /// Calling this forgets the previous token.
    @objc(tokenForNewJobAllowed:)
    func tokenForNewJob(allowed: Bool) -> String? {
        lastAcceptedTime = [:]
        guard allowed, ProgramResumeOffers.reportsAreEnabled() else {
            token = nil
            return nil
        }
        // A record is only kept through an exit if iTerm2 knows the system is ending.
        ProgramResumeState.startObservingPowerOff()
        let newToken = ProgramResumeProtocol.makeToken()
        token = newToken
        return newToken
    }

    /// Checks a report. `rootPID` is the session's first process, `now` the clock.
    /// Returns true when the record changed. A report without a directory means the program's
    /// current one. Finding it takes a while, so the record is made without it, and
    /// `directoryDidChange` is called when the record gets it later.
    @discardableResult
    func handle(body: String,
                rootPID: pid_t,
                now: Int64 = Int64(Date().timeIntervalSince1970),
                processes: ProgramResumeProcessInspecting = ProgramResumeProcessInspector(),
                directoryDidChange: @escaping () -> Void = {}) -> Bool {
        guard let token else {
            DLog("Ignoring OSC 7577: this session offered no token")
            return false
        }
        let verdict = ProgramResumeProtocol.verify(body: Data(body.utf8),
                                                   token: token,
                                                   now: now,
                                                   lastAcceptedTime: { [lastAcceptedTime] in lastAcceptedTime[$0] })
        switch verdict {
        case .ignored(let reason):
            DLog("Ignoring OSC 7577: \(reason)")
            return false
        case .rejected(let pid, let reason):
            DLog("Rejecting OSC 7577 for pid \(pid.map(String.init) ?? "none"): \(reason)")
            return removeRecord(ownedBy: pid)
        case .accepted(let report):
            // The pid is not proof of anything, but it catches mistakes and a program started
            // with fewer rights that reports honestly.
            guard processes.uid(of: report.pid) == getuid(),
                  processes.isProcess(report.pid, descendantOf: rootPID) else {
                DLog("Rejecting OSC 7577: pid \(report.pid) is not this user's process in this session")
                return removeRecord(ownedBy: report.pid)
            }
            lastAcceptedTime[report.pid] = report.time
            switch report.action {
            case .clear:
                RLog("Program \(report.pid) cleared its resume command")
                return removeRecord(ownedBy: report.pid)
            case .resume(let argv, let cwd):
                let startTime = processes.startTime(of: report.pid)
                let newRecord = ProgramResumeRecord(argv: argv,
                                                    directory: cwd ?? foundDirectory(of: report.pid, startTime: startTime),
                                                    directoryIsRequired: cwd != nil,
                                                    pid: report.pid,
                                                    pidStartTime: startTime,
                                                    uid: getuid())
                RLog("Program \(report.pid) reported a resume command with \(argv.count) arguments")
                let changed = newRecord != record
                if changed {
                    record = newRecord
                }
                directoryLookupGeneration += 1
                if cwd == nil {
                    findDirectory(of: report.pid, processes: processes, directoryDidChange: directoryDidChange)
                }
                return changed
            }
        }
    }

    /// The directory that was found for an earlier report of the same process. It stands until the
    /// lookup for the newest report finishes, so a repeated report doesn't change the record.
    private func foundDirectory(of pid: pid_t, startTime: TimeInterval?) -> String? {
        guard let record, record.pid == pid, record.pidStartTime == startTime, !record.directoryIsRequired else {
            return nil
        }
        return record.directory
    }

    private func findDirectory(of pid: pid_t,
                               processes: ProgramResumeProcessInspecting,
                               directoryDidChange: @escaping () -> Void) {
        let generation = directoryLookupGeneration
        processes.findWorkingDirectory(of: pid) { [weak self] directory in
            // The record may be gone by now, or belong to a newer report.
            guard let self, generation == self.directoryLookupGeneration,
                  let record = self.record, record.pid == pid,
                  let directory, directory != record.directory else {
                return
            }
            self.record = ProgramResumeRecord(argv: record.argv,
                                              directory: directory,
                                              directoryIsRequired: false,
                                              pid: record.pid,
                                              pidStartTime: record.pidStartTime,
                                              uid: record.uid)
            directoryDidChange()
        }
    }

    private func removeRecord(ownedBy pid: pid_t?) -> Bool {
        guard let pid, let record, record.pid == pid else {
            return false
        }
        self.record = nil
        return true
    }

    /// Called as the foreground job changes. An owner that exits while iTerm2 runs has ended on
    /// its own, so there is nothing left to resume and the record goes, as the spec says. An owner
    /// that exits once iTerm2 has begun to quit, or the system to log out or shut down, was ended
    /// by that, so the record stays: it is what the next launch resumes. Whether iTerm2 is ending
    /// is a fact iTerm2 knows, so no clock or grace period is involved.
    /// Returns true when the record changed.
    @discardableResult
    func ownerMayHaveExited(terminalIsEnding: Bool = ProgramResumeState.terminalIsEnding(),
                            processes: ProgramResumeProcessInspecting = ProgramResumeProcessInspector()) -> Bool {
        guard let record else {
            return false
        }
        let alive = processes.uid(of: record.pid) != nil &&
            (record.pidStartTime == nil || processes.startTime(of: record.pid) == record.pidStartTime)
        guard !alive, !terminalIsEnding else {
            return false
        }
        DLog("Owner \(record.pid) of the resume record exited on its own")
        self.record = nil
        return true
    }

    /// Set when the system announces logout, restart or shutdown. iTerm2 quits after that, but
    /// programs may be ended first.
    private static var systemIsPoweringOff = false
    private static let powerOffObserver: NSObjectProtocol = {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification,
                                                          object: nil,
                                                          queue: .main) { _ in
            ProgramResumeState.systemIsPoweringOff = true
        }
    }()

    /// Starts watching for logout and shutdown. Called when launch-time restoration finishes and
    /// before a job gets a token; only the first call does anything.
    @objc static func startObservingPowerOff() {
        _ = powerOffObserver
        isObservingPowerOff = true
    }

    /// Whether startObservingPowerOff has run. For tests.
    private(set) static var isObservingPowerOff = false

    /// Whether iTerm2 is past the point of no return in quitting, or the system is logging out or
    /// shutting down. applicationIsQuitting is only set once a quit can no longer be cancelled.
    @objc static func terminalIsEnding() -> Bool {
        return systemIsPoweringOff || iTermController.sharedInstance()?.applicationIsQuitting == true
    }
}

/// Process lookups, behind a protocol for tests.
protocol ProgramResumeProcessInspecting {
    func uid(of pid: pid_t) -> uid_t?
    func isProcess(_ pid: pid_t, descendantOf root: pid_t) -> Bool
    func startTime(of pid: pid_t) -> TimeInterval?
    /// Calls `completion` on the main queue.
    func findWorkingDirectory(of pid: pid_t, completion: @escaping (String?) -> Void)
}

struct ProgramResumeProcessInspector: ProgramResumeProcessInspecting {
    func uid(of pid: pid_t) -> uid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            return nil
        }
        return info.pbi_uid
    }

    func isProcess(_ pid: pid_t, descendantOf root: pid_t) -> Bool {
        guard root > 0 else {
            return false
        }
        var current = pid
        // A cycle cannot happen, but a bound costs nothing.
        for _ in 0..<64 {
            if current == root {
                return true
            }
            if current <= 1 {
                return false
            }
            current = iTermLSOF.ppid(forPid: current)
        }
        return false
    }

    func startTime(of pid: pid_t) -> TimeInterval? {
        return iTermLSOF.startTime(forProcess: pid)?.timeIntervalSince1970
    }

    func findWorkingDirectory(of pid: pid_t, completion: @escaping (String?) -> Void) {
        iTermLSOF.asyncWorkingDirectory(ofProcess: pid, queue: .main, block: completion)
    }
}

/// Collects the sessions that can resume a program after launch-time restoration and asks once
/// for all of them.
@objc(iTermProgramResumeOffers)
final class ProgramResumeOffers: NSObject {
    @objc static let shared = ProgramResumeOffers()

    /// Values of the advanced setting resumeReportedPrograms.
    enum Mode: Int32 {
        case ask = 0
        case always = 1
        case never = 2
    }

    enum Choice {
        case resumeAll
        case dontResume
        case always
    }

    // Seams for tests.
    var mode: () -> Mode = { ProgramResumeOffers.currentMode() }
    var setMode: (Mode) -> Void = { iTermAdvancedSettingsModel.setResumeReportedPrograms($0.rawValue) }
    var ask: (_ records: [ProgramResumeRecord], _ completion: @escaping (Choice) -> Void) -> Void = { records, completion in
        ProgramResumeOffers.showPrompt(records, completion: completion)
    }
    var resumeInSession: (PTYSession, ProgramResumeRecord) -> Void = { session, record in
        ProgramResumeOffers.typeResumeCommand(record, into: session)
    }
    var isReadyForInput: (PTYSession) -> Bool = { session in
        !session.screen.shellIntegrationInstalled || session.isAtShellPrompt
    }
    var directoryExists: (String) -> Bool = { path in
        var isDirectory = ObjCBool(false)
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
    /// Runs the offer on a later pass of the main queue. Sessions settle from inside -terminate
    /// and from a launch's completion; neither may run the prompt's modal loop or type into
    /// sessions.
    var schedule: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    private struct Offer {
        let session: WeakBox<PTYSession>
        let record: ProgramResumeRecord
    }

    /// Restored sessions relaunch one by one, often seconds after restoration finished. To ask
    /// once, iTerm2 counts instead of waiting: every session restored with a record is expected
    /// here, and the prompt comes when none is left to settle. No timer guesses how slow that is.
    private var unsettled = [WeakBox<PTYSession>]()
    private var pending = [Offer]()
    private var awaitingPrompt = [Offer]()
    private var restorationFinished = false
    private var asking = false

    /// What the settings say to do. With “Disable potentially insecure escape sequences” on it is
    /// never. VT100Terminal then ignores reports, which includes a program withdrawing its command,
    /// so a command saved before that setting was turned on may be out of date.
    static func currentMode() -> Mode {
        guard !iTermAdvancedSettingsModel.disablePotentiallyInsecureEscapeSequences() else {
            return .never
        }
        return Mode(rawValue: iTermAdvancedSettingsModel.resumeReportedPrograms()) ?? .ask
    }

    /// Whether programs may report at all: not when turned off, and never as root.
    @objc static func reportsAreEnabled() -> Bool {
        guard geteuid() != 0 else {
            return false
        }
        return currentMode() != .never
    }

    /// Called when restoration gives `session` a saved record, before it attaches or relaunches.
    /// The session must later settle with sessionDidRelaunch or sessionDidNotRelaunch.
    @objc(sessionWillRestoreRecord:)
    func sessionWillRestoreRecord(_ session: PTYSession) {
        guard !unsettled.contains(where: { $0.value === session }) else {
            return
        }
        unsettled.append(WeakBox(session))
    }

    /// Called when restoring `session` started a new shell because its job was gone. Returns
    /// whether it will offer to resume a program there, so another offer can stand aside.
    @objc(sessionDidRelaunch:)
    @discardableResult
    func sessionDidRelaunch(_ session: PTYSession) -> Bool {
        // Settled already, for example closed while its launch was under way: nothing to resume
        // it in.
        guard isUnsettled(session) else {
            return false
        }
        defer {
            settle(session)
        }
        guard let record = session.programResumeState.record else {
            return false
        }
        // Whatever happens next, this record is used at most once (the spec says not to retry).
        // A resumed program that reports again makes a new one.
        session.programResumeState.record = nil
        guard session.programResumeState.jobIsInteractiveShell else {
            DLog("Not resuming \(record): the relaunched job is not an interactive shell")
            return false
        }
        guard geteuid() != 0, mode() != .never else {
            return false
        }
        guard record.uid == getuid() else {
            DLog("Discarding resume record for another user")
            return false
        }
        if record.directoryIsRequired, let directory = record.directory, !directoryExists(directory) {
            DLog("Not resuming \(record): its directory is gone")
            return false
        }
        RLog("Will offer to resume a program in \(session.guid)")
        pending.append(Offer(session: WeakBox(session), record: record))
        return true
    }

    /// Called when restoring `session` did not start a new shell: it reattached to a job that is
    /// still running (which keeps its record), or it failed. Nothing to offer.
    @objc(sessionDidNotRelaunch:)
    func sessionDidNotRelaunch(_ session: PTYSession) {
        settle(session)
    }

    /// Called once launch-time restoration has created its sessions. Also starts watching for
    /// logout and shutdown: sessions that only reattached to their jobs start none, so nothing
    /// else would.
    @objc func sessionsDidFinishRestoring() {
        ProgramResumeState.startObservingPowerOff()
        guard !restorationFinished else {
            return
        }
        restorationFinished = true
        offerIfSettled()
    }

    private func settle(_ session: PTYSession) {
        unsettled.removeAll { $0.value == nil || $0.value === session }
        offerIfSettled()
    }

    /// Asks once every restored session with a record has relaunched or not.
    private func offerIfSettled() {
        unsettled.removeAll { $0.value == nil }
        guard restorationFinished, unsettled.isEmpty else {
            return
        }
        schedule { [weak self] in
            self?.offerPending()
        }
    }

    /// Whether `session` was restored with a record that restoration has not settled yet.
    func isUnsettled(_ session: PTYSession) -> Bool {
        return unsettled.contains { $0.value === session }
    }

    /// Sessions restored with a record that have not settled yet. Internal for tests.
    var unsettledCount: Int {
        return unsettled.filter { $0.value != nil }.count
    }

    private func offerPending() {
        pending.removeAll { $0.session.value == nil }
        guard !pending.isEmpty, !asking else {
            return
        }
        switch mode() {
        case .never:
            pending = []
        case .always:
            resume(takePending())
        case .ask:
            asking = true
            let batch = takePending()
            ask(batch.map(\.record)) { [weak self] choice in
                guard let self else {
                    return
                }
                self.asking = false
                switch choice {
                case .resumeAll:
                    self.resume(batch)
                case .always:
                    self.setMode(.always)
                    self.resume(batch)
                case .dontResume:
                    RLog("User declined resuming \(batch.count) programs")
                }
                // Sessions that finished restoring while the prompt was up.
                self.offerIfSettled()
            }
        }
    }

    private func takePending() -> [Offer] {
        let result = pending
        pending = []
        return result
    }

    private func resume(_ offers: [Offer]) {
        for offer in offers {
            guard let session = offer.session.value else {
                continue
            }
            if isReadyForInput(session) {
                resumeInSession(session, offer.record)
            } else {
                awaitingPrompt.append(offer)
            }
        }
    }

    /// Called when shell integration reports that `session` finished drawing a prompt.
    @objc(sessionDidShowPrompt:)
    func sessionDidShowPrompt(_ session: PTYSession) {
        awaitingPrompt.removeAll { $0.session.value == nil }
        guard let index = awaitingPrompt.firstIndex(where: { $0.session.value === session }) else {
            return
        }
        let offer = awaitingPrompt.remove(at: index)
        resumeInSession(session, offer.record)
    }

    /// Whether a resume waits for `session`'s next prompt. Internal for tests.
    func isAwaitingPrompt(_ session: PTYSession) -> Bool {
        return awaitingPrompt.contains { $0.session.value === session }
    }

    /// For tests.
    func reset() {
        unsettled = []
        pending = []
        awaitingPrompt = []
        restorationFinished = false
        asking = false
    }

    private static func showPrompt(_ records: [ProgramResumeRecord], completion: @escaping (Choice) -> Void) {
        let warning = iTermWarning()
        warning.heading = String(localized: "ProgramResume.Prompt.Heading",
                                 defaultValue: "Resume Programs?",
                                 comment: "Heading of the one question iTerm2 asks after a restart, about resuming the programs that had reported how to resume (OSC 7577)")
        let list = records.prefix(10).map { "• " + $0.displayCommand }.joined(separator: "\n")
        let more = records.count > 10 ? "\n…" : ""
        let count = records.count
        warning.title = String(localized: "ProgramResume.Prompt.Body",
                               defaultValue: "A restart ended \(count) programs that said how to bring them back. Resume them in their sessions?",
                               comment: "Body of the question asked once after a restart. The number is how many programs; a list of their commands follows. Pluralized in the catalog.") + "\n\n" + list + more
        warning.actionLabels = [
            String(localized: "ProgramResume.Prompt.ResumeAll",
                   defaultValue: "Resume All",
                   comment: "Button that resumes every program that reported how to resume"),
            String(localized: "ProgramResume.Prompt.DontResume",
                   defaultValue: "Don’t Resume",
                   comment: "Button that resumes none of the programs. Each record is used once, so they are not offered again."),
            String(localized: "ProgramResume.Prompt.Always",
                   defaultValue: "Always Resume Without Asking",
                   comment: "Button that resumes every program now and after every later restart without asking again")
        ]
        warning.warningType = .kiTermWarningTypePersistent
        warning.runModalAsync { selection, _ in
            switch selection {
            case .kiTermWarningSelection0:
                completion(.resumeAll)
            case .kiTermWarningSelection2:
                completion(.always)
            default:
                completion(.dontResume)
            }
        }
    }

    /// Writes the launcher file and types the command that reads it.
    private static func typeResumeCommand(_ record: ProgramResumeRecord, into session: PTYSession) {
        guard let launcher = Bundle.main.path(forAuxiliaryExecutable: "ShellLauncher") else {
            RLog("Can't resume: ShellLauncher is missing")
            return
        }
        guard let path = writeLauncherFile(record) else {
            return
        }
        RLog("Resuming a program in \(session.guid)")
        let escape: (String) -> String = { ($0 as NSString).withEscapedShellCharacters(includingNewlines: true) }
        session.writeTaskNoBroadcast("\(escape(launcher)) --resume \(escape(path))\n")
    }

    private static func writeLauncherFile(_ record: ProgramResumeRecord) -> String? {
        let directory = FileManager.default.temporaryDirectory.path
        let path = (directory as NSString).appendingPathComponent("iterm2-resume-\(UUID().uuidString)")
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            RLog("Can't create a resume file: \(String(cString: strerror(errno)))")
            return nil
        }
        defer {
            close(fd)
        }
        let data = record.launcherFileContents
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        guard written == data.count else {
            RLog("Can't write the resume file")
            unlink(path)
            return nil
        }
        return path
    }
}

