//
//  IT2ParentGrants.swift
//  iTerm2SharedARC
//
//  Lets it2 use the API without asking for a cookie each time, once the program that runs it has
//  shown it may get one.
//

import Foundation
import Security
import notify

/// Programs whose it2 children may connect to the API without a cookie.
///
/// it2 normally asks for a cookie with a “request cookie” Apple Event for every call, and a program
/// such as Claude Code runs it many times a minute from its hooks. macOS lets that event through
/// when the sender's responsible app may control iTerm2, and for a program in a session that app is
/// iTerm2 itself. So once one of a program's it2 children has had its event delivered, its later
/// it2 children could have theirs delivered too, without a prompt. Letting them connect without one
/// gives nothing that the event wouldn't.
///
/// So when signed it2 sends that event, its parent is remembered, and later connections from
/// signed it2 whose parent is that same process need no cookie. Only it2's own parent, never a
/// further ancestor: it2 is short-lived, and its parent is the program that ran it. Claude Code
/// runs a hook command with /bin/sh -c, which execs a single simple command, so the parent of
/// iTerm2's hooks is Claude Code itself and the grant lasts the whole Claude session. A program is
/// remembered by its PID and start time, so a process that later gets its PID isn't mistaken for
/// it. Nothing is saved, so a grant ends when iTerm2 quits.
///
/// Signed means signed by the team that signed iTerm2, with the identifier it2. Any program can run
/// it2 with any arguments, so this doesn't limit what a granted program can do; it pins down what
/// “parent” means. A sandboxed peer is never let in: a sandbox may block Apple Events while
/// allowing the socket, and the grant must not get around that. Nor is a sandboxed sender's parent
/// granted, since its it2 children would be sandboxed too and so refused.
///
/// Grants are also forgotten when what they rest on changes: the API server stops or restarts,
/// the authentication settings change, or TCC permissions change (see IT2ParentGrantRevocation).
///
/// Each grant is mirrored by an empty marker file beside the API socket, which it2 reads (its
/// GrantHint) to decide whether to try connecting without a cookie at all. Only a hint: a refused
/// attempt costs a connection, which under load is what issue 13230 was about, so it2 shouldn't
/// try unless a grant was really made. Whether to accept is decided here, not by the marker.
@objc(iTermIT2ParentGrants)
final class IT2ParentGrants: NSObject {
    @objc static let shared = IT2ParentGrants()

    struct ProcessIdentity: Hashable {
        var pid: pid_t
        var startSeconds: UInt64
        var startMicroseconds: UInt64
    }

    /// How a process is judged. Replaceable so tests can stand in for signed it2 and a sandbox,
    /// which the test host is neither of.
    struct Checks {
        /// Whether the process with the token is sandboxed.
        var isSandboxed: (audit_token_t) -> Bool
        /// The identity of the parent of the process with the token, if it is signed it2.
        var parentIfSignedIT2: (audit_token_t) -> ProcessIdentity?

        static let real = Checks(isSandboxed: IT2ParentGrants.isSandboxed,
                                 parentIfSignedIT2: IT2ParentGrants.parentIfSignedIT2)
    }

    private let checks: Checks
    private let lock = NSLock()
    private var granted = Set<ProcessIdentity>()
    // Counts calls to forgetAll, so a check that was under way when grants were forgotten doesn't
    // add one afterwards.
    private var generation = 0
    // Checks run here, one at a time, rather than on the main thread: each costs a code signature
    // check, which can wait on trustd. One at a time so that a flood of requests can't tie up a
    // thread apiece.
    private let checkQueue = DispatchQueue(label: "com.iterm2.it2-parent-grants", qos: .userInitiated)
    // Where markers go, and the socket they are for. Nil until a socket is bound.
    private var markers: (directory: String, socketID: String)?

    init(checks: Checks = .real) {
        self.checks = checks
        super.init()
    }

    /// Call when the API server has bound its socket at `path`. Grants made for an earlier socket
    /// are forgotten, and from now on are mirrored by markers beside this one.
    @objc(didBindSocketAtPath:)
    func didBindSocket(atPath path: String) {
        lock.lock()
        if let socketID = Self.socketID(ofPath: path) {
            markers = (Self.markerDirectory(forSocketPath: path), socketID)
        } else {
            DLog("Can’t identify socket \(path)")
            markers = nil
        }
        lock.unlock()
        forgetAll()
    }

    /// Call when the API server stops. Forgets every grant and removes their markers.
    @objc
    func didStopServer() {
        forgetAll()
        lock.lock()
        markers = nil
        lock.unlock()
    }

    /// Call for a “request cookie” Apple Event that is getting a single-use cookie. If signed it2
    /// sent it, remembers its parent. The checks run in the background, and `completion` is
    /// called on the main thread when they are done. Reply to the event then, not before: the
    /// signature check needs the sender to be running, and it waits for the reply.
    @objc(noteCookieRequestFromSenderWithAuditToken:completion:)
    func noteCookieRequest(senderAuditToken: Data?, completion: @escaping () -> Void) {
        let generation = currentGeneration
        checkQueue.async {
            self.noteCookieRequest(senderAuditToken: senderAuditToken, generation: generation)
            DispatchQueue.main.async(execute: completion)
        }
    }

    /// The same, synchronously.
    func noteCookieRequest(senderAuditToken: Data?) {
        noteCookieRequest(senderAuditToken: senderAuditToken, generation: currentGeneration)
    }

    private var currentGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    // Grants nothing if grants were forgotten since `generation`.
    private func noteCookieRequest(senderAuditToken: Data?, generation: Int) {
        guard let token = senderAuditToken.flatMap(Self.auditToken(from:)) else {
            DLog("No sender audit token")
            return
        }
        // A sandboxed program's it2 children are sandboxed too and would be refused (see evaluate),
        // so a grant would only make it2 try, and fail, to connect without a cookie on every call.
        guard !checks.isSandboxed(token) else {
            DLog("Sender is sandboxed")
            return
        }
        guard let parent = checks.parentIfSignedIT2(token) else {
            return
        }
        let isNew = insert(parent, ifGeneration: generation)
        if isNew {
            RLog("it2 run by pid \(parent.pid) may now connect to the API without a cookie")
        }
    }

    /// Forget every grant.
    @objc
    func forgetAll() {
        lock.lock()
        let count = granted.count
        granted.removeAll()
        generation += 1
        syncMarkersLocked()
        lock.unlock()
        if count > 0 {
            RLog("Forgot \(count) it2 parent grant(s)")
        }
    }

    /// Whether any grant exists.
    @objc
    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return granted.isEmpty
    }

    /// What is known about the peer of a connection.
    @objc(iTermIT2PeerVerdict)
    final class Verdict: NSObject {
        /// May use the API without a cookie.
        @objc let granted: Bool
        /// Is signed it2. False when that wasn't checked.
        @objc let peerIsSignedIT2: Bool

        init(granted: Bool, peerIsSignedIT2: Bool) {
            self.granted = granted
            self.peerIsSignedIT2 = peerIsSignedIT2
        }
    }

    /// Whether the peer of a connection, with audit token `peerAuditToken`, may use the API without a
    /// cookie, and whether it is signed it2. The signature is checked only if something is granted
    /// or `needSignature` is true, since it costs a trip to the kernel and the code signing
    /// machinery.
    @objc(evaluatePeerWithAuditToken:needSignature:)
    func evaluate(peerAuditToken: Data?, needSignature: Bool) -> Verdict {
        guard let token = peerAuditToken.flatMap(Self.auditToken(from:)) else {
            return Verdict(granted: false, peerIsSignedIT2: false)
        }
        var signedIT2 = false
        if !isEmpty {
            if checks.isSandboxed(token) {
                DLog("Peer is sandboxed")
            } else if let parent = checks.parentIfSignedIT2(token) {
                lock.lock()
                let granted = granted.contains(parent)
                lock.unlock()
                return Verdict(granted: granted, peerIsSignedIT2: true)
            }
        }
        if needSignature {
            signedIT2 = Self.isSignedIT2(token)
        }
        return Verdict(granted: false, peerIsSignedIT2: signedIT2)
    }

    /// Whether the peer of a connection may use the API without a cookie.
    func isGranted(peerAuditToken: Data?) -> Bool {
        return evaluate(peerAuditToken: peerAuditToken, needSignature: false).granted
    }

    /// Grants the process with `pid` outright, skipping the checks. For tests only.
    func grantForTesting(pid: pid_t) {
        guard let identity = Self.identity(of: pid) else {
            it_fatalError("No such process \(pid)")
        }
        _ = insert(identity, ifGeneration: nil)
    }

    // Returns whether `parent` is newly granted. Writes its marker either way: it2 removes a
    // marker when it is refused, which can happen for reasons that have since passed. Does
    // nothing if `generation` is given and grants were forgotten since then.
    private func insert(_ parent: ProcessIdentity, ifGeneration generation: Int?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let generation, generation != self.generation {
            DLog("Grants were forgotten while checking \(parent.pid)")
            return false
        }
        // Forget programs that have exited, so the set doesn't grow without end.
        granted = granted.filter { Self.identity(of: $0.pid) == $0 }
        let isNew = granted.insert(parent).inserted
        syncMarkersLocked()
        return isNew
    }

    // MARK: - Markers

    // `<suite>/private/it2-grant-hints` for `<suite>/private/socket`. Must match
    // GrantHint.directory(forSocketPath:) in it2.
    static func markerDirectory(forSocketPath socketPath: String) -> String {
        return ((socketPath as NSString).deletingLastPathComponent as NSString)
            .appendingPathComponent("it2-grant-hints")
    }

    // Must match GrantHint.socketID in it2. iTerm2 makes a new socket file each time its server
    // starts, so this tells one server from the next.
    static func socketID(device: Int32, inode: UInt64, birthSeconds: Int, birthNanoseconds: Int) -> String {
        return "\(device)-\(inode)-\(birthSeconds)-\(birthNanoseconds)"
    }

    private static func socketID(ofPath path: String) -> String? {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return nil
        }
        return socketID(device: info.st_dev,
                        inode: info.st_ino,
                        birthSeconds: info.st_birthtimespec.tv_sec,
                        birthNanoseconds: info.st_birthtimespec.tv_nsec)
    }

    // Must match GrantHint.markerName in it2.
    static func markerName(pid: pid_t, startSeconds: UInt64, startMicroseconds: UInt64, socketID: String) -> String {
        return "\(pid)-\(startSeconds)-\(startMicroseconds)-\(socketID)"
    }

    // Whether `name` has the form of a marker name, whatever its socket.
    static func isMarkerName(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 7 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    // Makes the marker directory hold exactly one marker per grant. The directory is only for
    // markers, and only this instance writes to it (the socket lock keeps out another instance
    // with the same suite), so any other marker in it is stale. Files that aren't named like
    // markers are left alone.
    //
    // Everything is done relative to a descriptor for the directory, opened without following a
    // symlink and checked to be a directory of this user's, so that a link planted at its path
    // can't make this delete files elsewhere.
    private func syncMarkersLocked() {
        guard let markers else {
            return
        }
        let expected = Set(granted.map {
            Self.markerName(pid: $0.pid,
                            startSeconds: $0.startSeconds,
                            startMicroseconds: $0.startMicroseconds,
                            socketID: markers.socketID)
        })
        guard let directory = Self.openMarkerDirectory(markers.directory, create: !expected.isEmpty) else {
            return
        }
        defer { close(directory) }
        let existing = Self.names(inDirectory: directory)
        for name in existing.subtracting(expected) where Self.isMarkerName(name) {
            if unlinkat(directory, name, 0) != 0 {
                DLog("Can’t remove marker \(name): \(String(cString: strerror(errno)))")
            }
        }
        for name in expected.subtracting(existing) {
            let fd = openat(directory, name, O_WRONLY | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
            if fd >= 0 {
                close(fd)
            } else {
                DLog("Can’t write marker \(name): \(String(cString: strerror(errno)))")
            }
        }
    }

    // A descriptor for the marker directory at `path`, or nil if it is missing (and
    // `create` is false or it can't be made) or isn't a real directory owned by this user.
    private static func openMarkerDirectory(_ path: String, create: Bool) -> Int32? {
        var fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 && errno == ENOENT {
            guard create else {
                return nil
            }
            // The socket's own directory exists, since the socket was just bound in it.
            if mkdir(path, 0o700) != 0 && errno != EEXIST {
                DLog("Can’t create \(path): \(String(cString: strerror(errno)))")
                return nil
            }
            fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard fd >= 0 else {
            DLog("Can’t open \(path), which may be a symlink: \(String(cString: strerror(errno)))")
            return nil
        }
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid() else {
            DLog("\(path) isn’t a directory of this user’s")
            close(fd)
            return nil
        }
        return fd
    }

    // The names in the directory open as `fd`, which stays open.
    private static func names(inDirectory fd: Int32) -> Set<String> {
        let copy = dup(fd)
        guard copy >= 0, let dir = fdopendir(copy) else {
            if copy >= 0 {
                close(copy)
            }
            return []
        }
        defer { closedir(dir) }
        var result = Set<String>()
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
                String(decoding: bytes.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != "." && name != ".." {
                result.insert(name)
            }
        }
        return result
    }

    // MARK: - Processes

    // The identity of the parent of the process with `token`, if that process is signed it2 and
    // still running.
    private static func parentIfSignedIT2(_ token: audit_token_t) -> ProcessIdentity? {
        // val[5] is the PID (see audit_token_to_pid, in libbsm, which iTerm2 doesn't link).
        let pid = pid_t(bitPattern: token.val.5)
        // Read the parent, then its identity, then the parent again. If the parent is unchanged, it
        // was still running when its identity was read, so that identity is its own and not that
        // of a process that took its PID. A child whose parent exits gets a new parent.
        guard let parentPID = parentPID(of: pid), parentPID > 1,
              let parent = identity(of: parentPID),
              Self.parentPID(of: pid) == parentPID else {
            return nil
        }
        // Last, so that if it passes the process with `token` was running throughout, and `pid`
        // was its PID, not a later process's. The check fails for a process that has exited.
        guard isSignedIT2(token) else {
            return nil
        }
        return parent
    }

    private static func bsdInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            return nil
        }
        return info
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        return bsdInfo(pid).map { pid_t(bitPattern: $0.pbi_ppid) }
    }

    static func identity(of pid: pid_t) -> ProcessIdentity? {
        guard let info = bsdInfo(pid) else {
            return nil
        }
        return ProcessIdentity(pid: pid,
                               startSeconds: info.pbi_start_tvsec,
                               startMicroseconds: info.pbi_start_tvusec)
    }

    private static func auditToken(from data: Data) -> audit_token_t? {
        guard data.count == MemoryLayout<audit_token_t>.size else {
            return nil
        }
        var token = audit_token_t()
        _ = withUnsafeMutableBytes(of: &token) { data.copyBytes(to: $0) }
        return token
    }

    // MARK: - Code signing

    // it2 signed by the team that signed iTerm2. Nil when iTerm2 has no team (an unsigned or
    // ad hoc signed build), which turns grants off.
    private static let it2Requirement: SecRequirement? = {
        var me: SecCode?
        var staticMe: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe,
              SecCodeCopySigningInformation(staticMe, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              team.allSatisfy({ $0.isLetter || $0.isNumber }) else {
            DLog("iTerm2 has no team identifier, so it2 can’t be recognized")
            return nil
        }
        var requirement: SecRequirement?
        let text = "identifier \"it2\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else {
            return nil
        }
        return requirement
    }()

    private static func isSignedIT2(_ token: audit_token_t) -> Bool {
        guard let it2Requirement else {
            return false
        }
        var token = token
        let tokenData = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
        let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else {
            return false
        }
        let status = SecCodeCheckValidity(code, [], it2Requirement)
        if status != errSecSuccess {
            DLog("Not signed it2: \(status)")
        }
        return status == errSecSuccess
    }

    // MARK: - Sandbox

    private typealias SandboxCheckByAuditToken = @convention(c) (audit_token_t, UnsafePointer<CChar>?, Int32) -> Int32

    // sandbox_check_by_audit_token is private, so look it up at runtime. It is variadic, but with
    // no filter (type 0) nothing follows the fixed arguments, so calling it through this
    // non-variadic type is safe.
    private static let sandboxCheck: SandboxCheckByAuditToken? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check_by_audit_token") else {
            return nil
        }
        return unsafeBitCast(symbol, to: SandboxCheckByAuditToken.self)
    }()

    // Whether the process with `token` is sandboxed. True if that can't be determined, to fail
    // closed. Tested on macOS 27: false for an unsandboxed process; true under sandbox-exec, even
    // with a profile that allows everything, and for its children and grandchildren.
    private static func isSandboxed(_ token: audit_token_t) -> Bool {
        guard let sandboxCheck else {
            DLog("sandbox_check_by_audit_token not found")
            return true
        }
        // Nonzero means the operation is denied, which with no operation means sandboxed.
        return sandboxCheck(token, nil, 0) != 0
    }
}

/// Forgets every grant when TCC permissions or the API's authentication settings change, since a
/// grant stands in for an Apple Event that macOS might no longer deliver, under settings that may
/// no longer hold. The API server forgets them itself when it stops or starts.
@objc(iTermIT2ParentGrantRevocation)
final class IT2ParentGrantRevocation: NSObject {
    private static var shared: IT2ParentGrantRevocation?

    /// Start watching for the app's lifetime. Main thread only.
    @objc static func start() {
        guard shared == nil else {
            return
        }
        shared = IT2ParentGrantRevocation(grants: .shared,
                                          tccNotificationName: tccAccessChanged,
                                          notificationCenter: .default,
                                          setCookie: { iTermAdvancedSettingsModel.setCookie() })
    }

    /// Posted through notify(3), not as a distributed notification, when any app's TCC permissions
    /// change (as with `tccutil reset`, or a switch in Privacy & Security settings). AE.framework
    /// clears its own cache of permitted senders when it arrives. See
    /// tests/tcc_access_changed_probe.swift.
    static let tccAccessChanged = "com.apple.tcc.access.changed"

    private let grants: IT2ParentGrants
    private let setCookie: () -> Bool
    private var lastSetCookie: Bool
    private var notifyToken: Int32 = NOTIFY_TOKEN_INVALID
    private var observer: NSObjectProtocol?
    private let notificationCenter: NotificationCenter

    init(grants: IT2ParentGrants,
         tccNotificationName: String,
         notificationCenter: NotificationCenter,
         setCookie: @escaping () -> Bool) {
        self.grants = grants
        self.setCookie = setCookie
        self.notificationCenter = notificationCenter
        lastSetCookie = setCookie()
        super.init()
        let status = notify_register_dispatch(tccNotificationName, &notifyToken, .main) { [weak grants] _ in
            DLog("TCC permissions changed")
            grants?.forgetAll()
        }
        if status != NOTIFY_STATUS_OK {
            DLog("notify_register_dispatch failed: \(status)")
        }
        observer = notificationCenter.addObserver(forName: NSNotification.Name(iTermAdvancedSettingsDidChange),
                                                  object: nil,
                                                  queue: nil) { [weak self] _ in
            self?.advancedSettingsDidChange()
        }
    }

    deinit {
        if notifyToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(notifyToken)
        }
        if let observer {
            notificationCenter.removeObserver(observer)
        }
    }

    private func advancedSettingsDidChange() {
        let value = setCookie()
        guard value != lastSetCookie else {
            return
        }
        lastSetCookie = value
        DLog("setCookie changed")
        grants.forgetAll()
    }
}

/// Facts about the process at the other end of a Unix domain socket.
@objc(iTermPeerProcess)
final class PeerProcess: NSObject {
    /// The audit token of the peer of the socket `fd`, or nil if it can't be had (as for a socket
    /// that isn't a Unix domain socket).
    @objc(auditTokenOfPeerOfSocket:)
    static func auditToken(ofPeerOfSocket fd: Int32) -> Data? {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            DLog("getsockopt(LOCAL_PEERTOKEN) failed: \(String(cString: strerror(errno)))")
            return nil
        }
        return Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
    }
}
