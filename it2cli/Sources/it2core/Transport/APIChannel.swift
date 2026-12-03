import Foundation
#if canImport(ProtobufRuntime)
import ProtobufRuntime  // standalone SwiftPM build; in-app the types come via the bridging header
#endif

/// A bidirectional channel that carries API messages between the CLI and iTerm2.
///
/// `SocketChannel` talks to a running iTerm2 over its local unix domain socket.
/// A future in-process implementation will hand messages straight to
/// iTermAPIServer when the command tree is embedded inside the app (so `it2`
/// can work over SSH integration).
public protocol APIChannel {
    /// Send a request. The caller assigns `id_p`; the channel only transports.
    func send(_ request: ITMClientOriginatedMessage) throws
    /// Block until the next server message is available and return it.
    func receiveMessage() throws -> ITMServerOriginatedMessage
    func disconnect()
}

/// `APIChannel` backed by a WebSocket over iTerm2's local unix domain socket.
///
/// When the environment has no cookie, it first tries to connect without one, which iTerm2 accepts
/// when it trusts the program that ran this process (iTerm2's IT2ParentGrants), and gets a cookie
/// the usual way only if that is refused. Getting a cookie with an Apple Event is also what earns
/// the program that trust, so a program that runs it2 often, like Claude Code from its hooks, sends
/// one Apple Event rather than one per call.
final class SocketChannel: APIChannel {
    private let ws: WebSocketClient

    private init(ws: WebSocketClient) {
        self.ws = ws
    }

    static func connect() throws -> SocketChannel {
        let path = SocketConnection.resolvePath()
        var trusted: SocketChannel?
        // Credentials before the socket: getting them can wait for the user to answer a consent
        // prompt, and iTerm2 drops a connection that sends nothing for 30 seconds.
        let outcome = try CookieAuth.getCredentials(localSocketPath: path, connectIfTrusted: {
            trusted = try connectWithoutCookie(path: path)
            return trusted != nil
        })
        let cookie: String?
        let key: String?
        var refusalExplanation: String?
        switch outcome {
        case .connected:
            guard let trusted else {
                throw IT2Error.connectionError("Lost the connection to iTerm2")
            }
            return trusted
        case .credentials(let c, let k):
            cookie = c
            key = k
        case .withoutCookie(let failure):
            cookie = nil
            key = nil
            refusalExplanation = failure
        }
        let socket = try SocketConnection.connect(toPath: path)
        let ws = WebSocketClient(socket: socket)

        do {
            try ws.handshake(cookie: cookie, key: key, refusalExplanation: refusalExplanation)
        } catch {
            socket.disconnect()
            throw error
        }

        return SocketChannel(ws: ws)
    }

    /// Nil if iTerm2 refuses a connection without a cookie. Throws GrantHint.Unavailable if the
    /// socket itself refuses the connection, as it does when a burst of connections fills iTerm2's
    /// queue of ones waiting to be accepted; the caller then asks for a cookie, which takes long
    /// enough for the burst to pass. Throws on any other failure (the handshake times out or gets
    /// an unexpected answer): that isn't a refusal, so the hint that iTerm2 trusts this program
    /// stays, and nobody sends an Apple Event for a cookie that couldn't be used.
    private static func connectWithoutCookie(path: String) throws -> SocketChannel? {
        let socket = try SocketConnection.connect(toPath: path, refused: { GrantHint.Unavailable() })
        let ws = WebSocketClient(socket: socket)
        do {
            try ws.handshake(cookie: nil, key: nil, quietIfRefused: true)
        } catch is WebSocketClient.Refused {
            socket.disconnect()
            return nil
        } catch {
            socket.disconnect()
            throw error
        }
        return SocketChannel(ws: ws)
    }

    func send(_ request: ITMClientOriginatedMessage) throws {
        guard let data = request.data() else {
            throw IT2Error.apiError("Failed to serialize request")
        }
        try ws.sendBinary(data)
    }

    func receiveMessage() throws -> ITMServerOriginatedMessage {
        let data = try ws.receiveBinary()
        return try ITMServerOriginatedMessage.parse(from: data)
    }

    func disconnect() {
        ws.disconnect()
    }
}
