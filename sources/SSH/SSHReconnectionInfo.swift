//
//  SSHReconnectionInfo.swift
//  iTerm2
//
//  Created by George Nachman on 7/1/25.
//

struct SSHReconnectionInfo: Codable {
    var sshargs: String
    var initialDirectory: String?
    var boolargs: String
    /// These arguments may run again on the previous host (or, for the first hop, on this Mac):
    /// an it2ssh on this Mac bound them, or the user agreed to them (see
    /// Conductor.argumentsMayBeReplayed). nil when saved by a version that didn't record it, which
    /// is untrusted too. Only the first hops up to the first untrusted one are ever replayed.
    var argumentsTrusted: Bool? = nil
}

extension SSHReconnectionInfo {
    /// The jumps that may be replayed: those before the first one whose arguments aren't trusted.
    /// A hop after an untrusted one would run on a host the user never agreed to reach.
    static func replayablePrefix(_ jumps: [SSHReconnectionInfo]) -> [SSHReconnectionInfo] {
        return Array(jumps.prefix { $0.argumentsTrusted == true })
    }
}

@objc(iTermSSHReconnectionInfo)
class SSHReconnectionInfoObjC: NSObject {
    private(set) var state: SSHReconnectionInfo
    init(_ info: SSHReconnectionInfo) {
        self.state = info
    }

    @objc(initWithData:) init?(serialized: Data) {
        do {
            state = try JSONDecoder().decode(SSHReconnectionInfo.self, from: serialized)
        } catch {
            return nil
        }
    }

    @objc var sshargs: String { state.sshargs }
    @objc var initialDirectory: String? { state.initialDirectory }
    @objc var boolargs: String { state.boolargs }
    @objc var argumentsTrusted: Bool { state.argumentsTrusted == true }

    @objc var serialized: Data {
        return try! JSONEncoder().encode(state)
    }
}
