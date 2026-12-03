//
//  iTermInProcessAPIConnection.swift
//  iTerm2
//

import Foundation

// A connection without a websocket that lets callers inside the app, such as
// the it2 command run over SSH integration, use iTermAPIServer's request
// dispatch and subscriptions. Each message the server sends, a response or a
// notification already serialized, is handed to the response handler on the
// thread the server sends it from, before -sendBinary:completion: returns.
//
// The owner creates this object on its own queue, and the API server then
// calls it from the server's queues. The class takes no lock, so it is safe
// only because nothing in it changes after the owner registers it with the
// server: the initializer sets the key, guid and response handler, and the
// owner sets onAbort once, before registering the connection.
@objc(iTermInProcessAPIConnection)
class iTermInProcessAPIConnection: NSObject, iTermAPIServerConnection {
    @objc let key: Any?
    @objc let guid: String
    private let responseHandler: ((Data?) -> Void)?

    // Run when the API server tears the connection down, for example when the
    // API is disabled or the server stops, so that the owner can wake a thread
    // waiting for a response instead of leaving it blocked forever.
    @objc var onAbort: (() -> Void)?

    @objc(initWithKey:responseHandler:)
    init(key: Any?, responseHandler: ((Data?) -> Void)?) {
        self.key = key
        guid = UUID().uuidString
        self.responseHandler = responseHandler
        super.init()
    }

    @available(*, unavailable)
    override init() {
        it_fatalError("init() is not supported")
    }

    // The in-process runtime ships the current library, so it sends no
    // x-iterm2-library-version header, and the server's workarounds for old
    // client versions do not apply to it.
    @objc var libraryVersion: String? { nil }

    @objc(sendBinary:completion:)
    func sendBinary(_ binaryData: Data?, completion: (() -> Void)?) {
        responseHandler?(binaryData)
        completion?()
    }

    @objc(abortWithCompletion:)
    func abort(completion: (() -> Void)?) {
        onAbort?()
        completion?()
    }
}
