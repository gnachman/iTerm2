//
//  SecretServer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/25/22.
//

import Foundation

/// What claiming a secret found.
@objc(iTermSecretClaim)
enum SecretClaim: Int {
    /// Not a secret given out here, or already claimed.
    case invalid
    /// it2ssh on this Mac asked for it, but whoever claims it may have chosen the arguments:
    /// it2ssh sends the secret to the host, which prints it back.
    case claimed
    /// As claimed, and with the arguments it2ssh on this Mac bound to it.
    case claimedWithBoundArguments
}

@objc(iTermSecretServer)
class SecretServer: NSObject {
    enum Exception: Error {
        case badAddress
        case bindFailed
        case listenFailed
    }
    /// Which secrets a socket gives out.
    private enum Pool {
        /// it2ssh sends these to the host it connects to.
        case tokens
        /// it2ssh keeps these on this Mac. See bind(_:key:arguments:).
        case bindKeys
    }
    private let socketURL: URL
    private let bindKeySocketURL: URL
    private let unixSocket: iTermSocket
    private let bindKeySocket: iTermSocket
    // Accessed from the accept queues and the main thread.
    private let mutex = Mutex()
    private var secrets = Set<String>()
    // From the bind-key socket, which only an it2ssh that binds asks. No token can be one.
    private var bindKeys = Set<String>()
    // The arguments bound to a secret that hasn't been claimed. See bind(_:key:arguments:).
    private var boundArguments = [String: String]()
    private static let defaultURLBase = URL(fileURLWithPath: FileManager.default.homeDirectoryDotDir() ?? NSHomeDirectory())
    private static let defaultURL = defaultURLBase.appendingPathComponents(["sockets", "secrets"])
    @objc static let instance = SecretServer(socketURL: defaultURL)
    @objc init?(socketURL: URL) {
        self.socketURL = socketURL
        bindKeySocketURL = socketURL.deletingLastPathComponent().appendingPathComponent("bindkeys")
        guard let socket = iTermSocket.unixDomain(),
              let keySocket = iTermSocket.unixDomain() else {
            return nil
        }
        unixSocket = socket
        bindKeySocket = keySocket
    }

    @objc func listen() throws {
        do {
            try FileManager.default.createDirectory(atPath: socketURL.deletingLastPathComponent().path,
                                                    withIntermediateDirectories: true,
                                                    attributes: [ FileAttributeKey.posixPermissions: S_IRWXU ])
        } catch {
            RLog("\(error)")
        }
        try listen(on: unixSocket, at: socketURL, pool: .tokens)
        do {
            try listen(on: bindKeySocket, at: bindKeySocketURL, pool: .bindKeys)
        } catch {
            // Tokens still work, but no it2ssh can bind, so no connection is local: Duplicate
            // Session, Split Pane, Clone Session and workgroup peers won't reconnect.
            RLog("Can’t serve bind keys at \(redacted: bindKeySocketURL.path): \(error). SSH Integration connections won’t be reconnected from this Mac.")
        }
    }

    private func listen(on socket: iTermSocket, at url: URL, pool: Pool) throws {
        guard let address = iTermSocketAddress.socketAddress(withPath: url.path) else {
            throw Exception.badAddress
        }
        unlink(url.path)
        guard socket.bind(to: address) else {
            throw Exception.bindFailed
        }
        chmod(url.path, S_IRUSR | S_IWUSR)
        guard socket.listen(withBacklog: 5, accept: { [weak self] fd, clientAddress, euid in
            self?.didAccept(fd, pool: pool)
        }) else {
            throw Exception.listenFailed
        }
    }

    /// it2ssh sends `secret` to the host, which prints it back to claim it, so the host could
    /// also print a binding for it with arguments of its own. So a binding needs a bind key, from
    /// the other socket, that it2ssh never sends anywhere, which it uses up. Tokens come from a
    /// different socket, so no token the host has seen is a key. An it2ssh from before binding
    /// gets no key, and its secret stays unbound. Returns whether it was bound.
    @objc(bindSecret:key:arguments:)
    func bind(_ secret: String, key: String, arguments: String) -> Bool {
        return mutex.sync {
            guard secrets.contains(secret),
                  boundArguments[secret] == nil,
                  bindKeys.remove(key) != nil else {
                return false
            }
            boundArguments[secret] = arguments
            return true
        }
    }

    /// For an it2ssh whose SSH Integration won't start, such as when the terminal isn't trusted.
    /// Uses up `secret` and `key`, if both were given out here and are unused, which proves it2ssh
    /// on this Mac printed them: the key never leaves this Mac. Returns whether they were.
    @objc(forgoSecret:key:)
    func forgo(_ secret: String, key: String) -> Bool {
        return mutex.sync {
            guard secrets.contains(secret), bindKeys.contains(key) else {
                return false
            }
            secrets.remove(secret)
            bindKeys.remove(key)
            boundArguments.removeValue(forKey: secret)
            return true
        }
    }

    /// Each secret can be claimed only once. `arguments` are what the claimant says it2ssh ran
    /// with.
    @objc(claimSecret:arguments:)
    func claim(_ secret: String, arguments: String) -> SecretClaim {
        return mutex.sync {
            guard secrets.remove(secret) != nil else {
                return .invalid
            }
            let bound = boundArguments.removeValue(forKey: secret)
            return bound == arguments ? .claimedWithBoundArguments : .claimed
        }
    }

    /// As if an it2ssh on this Mac had asked for `secret`. Only for tests.
    func addSecretForTesting(_ secret: String) {
        mutex.sync {
            _ = secrets.insert(secret)
        }
    }

    /// As if an it2ssh on this Mac had asked for bind key `key`. Only for tests.
    func addBindKeyForTesting(_ key: String) {
        mutex.sync {
            _ = bindKeys.insert(key)
        }
    }

    private func didAccept(_ fd: Int32, pool: Pool) {
        autoreleasepool {
            let fileHandle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard let secret = makeSecret() else {
                return
            }
            mutex.sync {
                switch pool {
                case .tokens:
                    _ = secrets.insert(secret)
                case .bindKeys:
                    _ = bindKeys.insert(secret)
                }
            }
            try? ObjCTry {
                fileHandle.write(secret.data(using: .utf8)!)
            }
        }
    }

    private func makeSecret() -> String? {
        let count = 16
        var bytes = [Int8](repeating: 0, count: count)

        // Fill bytes with secure random data
        let status = SecRandomCopyBytes(
            kSecRandomDefault,
            count,
            &bytes
        )

        // A status of errSecSuccess indicates success
        if status == errSecSuccess {
            let data = Data(bytes: bytes, count: count)
            return (data as NSData).it_hexEncoded()
        }

        return nil
    }
}

extension URL {
    func appendingPathComponents<T>(_ components: T) -> URL where T: Collection, T.Element == String {
        guard let first = components.first else {
            return self
        }
        return appendingPathComponent(first).appendingPathComponents(components.dropFirst())
    }
}
