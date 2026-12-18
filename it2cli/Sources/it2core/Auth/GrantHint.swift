import Foundation
import Security

/// iTerm2's word that it trusts the program that ran this process, so it2 may connect without a
/// cookie.
///
/// iTerm2 lets it2 connect without a cookie when the program that ran it (its parent) has already
/// had a “request cookie” Apple Event from signed it2 delivered (iTerm2's IT2ParentGrants). Trying
/// that connection costs iTerm2 a refusal whenever it isn't so, and under load refusals are what
/// issue 13230 was about. So it2 tries only when iTerm2 has left a marker saying it granted this
/// parent. iTerm2 writes the markers and deletes them when it forgets its grants; it2 only reads
/// them, and removes one when iTerm2 refuses anyway. An iTerm2 that never grants, such as an older
/// version or a build without a team identifier, never writes one, so it2 never tries.
///
/// A marker names the parent by PID and start time and the iTerm2 server by the identity of its
/// socket file, which iTerm2 creates afresh each time its server starts. So a new parent with a
/// recycled PID, or a marker left by a server that has since crashed, doesn't match.
///
/// Only a hint: whether the connection is accepted is entirely up to iTerm2.
struct GrantHint {
    /// The socket refused the connection itself, as it does when iTerm2's queue of connections
    /// waiting to be accepted is full. Not a refusal of trust, so the hint stays and the caller
    /// asks for a cookie instead.
    struct Unavailable: Error {}

    /// `<Application Support>/<suite>/private/it2-grant-hints` for the socket
    /// `<Application Support>/<suite>/private/socket`: beside the socket of the instance it2
    /// talks to, whose suite comes from IT2_SUITE or the tmux advertised record (see
    /// SocketConnection). Must match IT2ParentGrants.markerDirectory(forSocketPath:) in iTerm2.
    static func directory(forSocketPath socketPath: String) -> String {
        return ((socketPath as NSString).deletingLastPathComponent as NSString)
            .appendingPathComponent("it2-grant-hints")
    }

    /// Must match IT2ParentGrants.socketID in iTerm2.
    static func socketID(device: Int32, inode: UInt64, birthSeconds: Int, birthNanoseconds: Int) -> String {
        return "\(device)-\(inode)-\(birthSeconds)-\(birthNanoseconds)"
    }

    /// Must match IT2ParentGrants.markerName in iTerm2.
    static func markerName(pid: pid_t, startSeconds: UInt64, startMicroseconds: UInt64, socketID: String) -> String {
        return "\(pid)-\(startSeconds)-\(startMicroseconds)-\(socketID)"
    }

    /// The marker directory and the marker's name in it.
    let directory: String
    let name: String

    var path: String {
        return (directory as NSString).appendingPathComponent(name)
    }

    /// nil if this process's parent or the socket can't be identified, or the parent has exited
    /// (so this process was handed to launchd).
    /// - Parameter directory: where markers are; by default, beside the socket.
    init?(socketPath: String,
          directory: String? = nil,
          parentPID: pid_t = getppid()) {
        guard parentPID > 1 else {
            return nil
        }
        var process = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(parentPID, PROC_PIDTBSDINFO, 0, &process, size) == size else {
            return nil
        }
        var socket = stat()
        guard stat(socketPath, &socket) == 0 else {
            return nil
        }
        let socketID = Self.socketID(device: socket.st_dev,
                                     inode: socket.st_ino,
                                     birthSeconds: socket.st_birthtimespec.tv_sec,
                                     birthNanoseconds: socket.st_birthtimespec.tv_nsec)
        let name = Self.markerName(pid: parentPID,
                                   startSeconds: process.pbi_start_tvsec,
                                   startMicroseconds: process.pbi_start_tvusec,
                                   socketID: socketID)
        self.directory = directory ?? Self.directory(forSocketPath: socketPath)
        self.name = name
    }

    /// Whether iTerm2 has left this marker.
    var exists: Bool {
        guard let fd = openDirectory() else {
            return false
        }
        defer { close(fd) }
        return faccessat(fd, name, F_OK, AT_SYMLINK_NOFOLLOW) == 0
    }

    /// Whether to try connecting without a cookie: iTerm2 has left this marker, and this is signed
    /// it2. iTerm2 accepts only signed it2, and would refuse any other (such as one built from
    /// source) out loud, and that refusal would remove the marker that signed it2 relies on.
    var shouldTry: Bool {
        return exists && Self.thisProcessIsSignedIT2
    }

    func remove() {
        guard let fd = openDirectory() else {
            return
        }
        defer { close(fd) }
        unlinkat(fd, name, 0)
    }

    // The marker directory, if it is a real directory owned by this user. Never through a
    // symlink, so a link planted where the directory belongs can't send `remove` elsewhere.
    private func openDirectory() -> Int32? {
        let fd = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            return nil
        }
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid() else {
            close(fd)
            return nil
        }
        return fd
    }

    /// Signed with the identifier it2 by some team. iTerm2 also requires that it be its own team,
    /// which can't be learned here; this rules out the common case, an unsigned or ad hoc build.
    static let thisProcessIsSignedIT2: Bool = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode,
                                            SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let info = info as? [String: Any] else {
            return false
        }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        return info[kSecCodeInfoIdentifier as String] as? String == "it2" && !(team ?? "").isEmpty
    }()
}

extension Optional where Wrapped == GrantHint {
    /// Runs `attempt`, a connection without a cookie, and removes the hint if iTerm2 refused it.
    /// A thrown error isn't a refusal, so the hint stays. GrantHint.Unavailable means the socket
    /// was too busy to take the connection, so this returns false for the caller to ask for a
    /// cookie instead; anything else is rethrown.
    func connectIfTrusted(_ attempt: () throws -> Bool) throws -> Bool {
        let accepted: Bool
        do {
            accepted = try attempt()
        } catch is GrantHint.Unavailable {
            return false
        }
        if !accepted {
            self?.remove()
        }
        return accepted
    }
}
