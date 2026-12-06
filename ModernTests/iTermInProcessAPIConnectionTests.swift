//
//  iTermInProcessAPIConnectionTests.swift
//  ModernTests
//
//  Characterization tests for iTermInProcessAPIConnection, the connection
//  object that lets the it2 command run over SSH integration use the API
//  server's request dispatch without a socket. It conforms to the protocol
//  iTermAPIServerConnection, through which the server reads its key, guid and
//  library version, sends it each serialized response or notification with
//  -sendBinary:completion:, and tears it down with -abortWithCompletion:. The
//  connection hands each message to the response handler given to its
//  initializer, and calls its onAbort block when the server aborts it, on
//  whatever thread the server calls from.
//
//  Everything goes through the Objective-C runtime: the class is found by
//  name, made with +alloc and -initWithKey:responseHandler:, and every member
//  is sent by its selector, as the API server and iTermInProcessIt2.m reach
//  them.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The connection's selectors, sent by name through AnyObject.
@objc private protocol InProcessAPIConnectionSelectors {
    @objc(initWithKey:responseHandler:)
    func initBySelector(key: Any?, responseHandler: ((NSData?) -> Void)?) -> NSObject

    @objc(key)
    func keyBySelector() -> Any?

    @objc(guid)
    func guidBySelector() -> NSString?

    @objc(libraryVersion)
    func libraryVersionBySelector() -> NSString?

    @objc(sendBinary:completion:)
    func sendBinaryBySelector(_ data: NSData?, completion: (() -> Void)?)

    @objc(abortWithCompletion:)
    func abortBySelector(completion: (() -> Void)?)

    @objc(onAbort)
    func onAbortBySelector() -> (() -> Void)?

    @objc(setOnAbort:)
    func setOnAbortBySelector(_ block: (() -> Void)?)
}

// An object that the tests watch with a weak reference to see when the
// connection lets go of a block that captured it.
private final class InProcessAPIConnectionWitness: NSObject {}

// The threads on which a send ran, recorded by the sending thread and read
// by the test after the semaphore is signaled.
private final class InProcessAPIConnectionThreads: @unchecked Sendable {
    var sender: Thread?
    var handler: Thread?
    var completion: Thread?
    let done = DispatchSemaphore(value: 0)
}

// A thread that sends one message on a connection by selector and records
// which thread ran the response handler and the completion block.
private final class InProcessAPIConnectionSender: Thread {
    private let connection: NSObject
    private let threads: InProcessAPIConnectionThreads

    init(connection: NSObject, threads: InProcessAPIConnectionThreads) {
        self.connection = connection
        self.threads = threads
        super.init()
    }

    override func main() {
        threads.sender = Thread.current
        let threads = self.threads
        (connection as AnyObject).sendBinaryBySelector?(Data([7]) as NSData) {
            threads.completion = Thread.current
        }
        threads.done.signal()
    }
}

final class iTermInProcessAPIConnectionTests: XCTestCase {
    private let unitClassName = "iTermInProcessAPIConnection"

    private func connectionClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    // Sends +alloc and then -initWithKey:responseHandler: by selector, as
    // Objective-C callers do. +alloc returns an object the caller owns, so
    // its result is taken as retained.
    private func makeConnection(key: Any?,
                                responseHandler: ((NSData?) -> Void)?) throws -> NSObject {
        let cls: AnyClass = try connectionClass()
        let allocated = try XCTUnwrap((cls as AnyObject).perform(NSSelectorFromString("alloc"))?
            .takeRetainedValue())
        return allocated.initBySelector(key: key, responseHandler: responseHandler)
    }

    private func key(_ connection: NSObject) -> Any? {
        return (connection as AnyObject).keyBySelector?() ?? nil
    }

    private func guid(_ connection: NSObject) -> NSString? {
        return (connection as AnyObject).guidBySelector?() ?? nil
    }

    private func libraryVersion(_ connection: NSObject) -> NSString? {
        return (connection as AnyObject).libraryVersionBySelector?() ?? nil
    }

    private func sendBinary(_ connection: NSObject, _ data: NSData?, completion: (() -> Void)?) {
        (connection as AnyObject).sendBinaryBySelector?(data, completion: completion)
    }

    private func abort(_ connection: NSObject, completion: (() -> Void)?) {
        (connection as AnyObject).abortBySelector?(completion: completion)
    }

    private func onAbort(_ connection: NSObject) -> (() -> Void)? {
        return (connection as AnyObject).onAbortBySelector?() ?? nil
    }

    private func setOnAbort(_ connection: NSObject, _ block: (() -> Void)?) {
        (connection as AnyObject).setOnAbortBySelector?(block)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try connectionClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    // The API server holds connections as id<iTermAPIServerConnection>.
    func testConformsToTheServerConnectionProtocol() throws {
        let cls: AnyClass = try connectionClass()
        let proto = try XCTUnwrap(objc_getProtocol("iTermAPIServerConnection"))
        XCTAssertTrue(class_conformsToProtocol(cls, proto))
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        XCTAssertTrue(connection.conforms(to: proto))
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try connectionClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "initWithKey:responseHandler:"), "@32@0:8@16@?24")
        XCTAssertEqual(instanceMethodEncoding(cls, "key"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "guid"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "libraryVersion"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "sendBinary:completion:"), "v32@0:8@16@?24")
        XCTAssertEqual(instanceMethodEncoding(cls, "abortWithCompletion:"), "v24@0:8@?16")
        XCTAssertEqual(instanceMethodEncoding(cls, "onAbort"), "@?16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setOnAbort:"), "v24@0:8@?16")
    }

    // onAbort is a readwrite, nonatomic, copied block property.
    func testOnAbortPropertyAttributes() throws {
        let cls: AnyClass = try connectionClass()
        let property = try XCTUnwrap(class_getProperty(cls, "onAbort"))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        let parts = String(cString: attributes).split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "T@?")
        XCTAssertTrue(parts.contains("C"), parts.joined(separator: ","))
        XCTAssertTrue(parts.contains("N"), parts.joined(separator: ","))
        XCTAssertFalse(parts.contains("R"), parts.joined(separator: ","))
    }

    // MARK: - Identity

    // The key is the very object the connection was made with.
    // iTermInProcessIt2.m passes the identifier object that
    // iTermAPIConnectionIdentifierController made for the origin.
    func testKeyIsTheObjectGivenToTheInitializer() throws {
        let identifier = InProcessAPIConnectionWitness()
        let connection = try makeConnection(key: identifier, responseHandler: nil)
        XCTAssertTrue(key(connection) as AnyObject === identifier)
        XCTAssertTrue(key(connection) as AnyObject === identifier)

        let stringKey = try makeConnection(key: "origin-1" as NSString, responseHandler: nil)
        XCTAssertEqual(key(stringKey) as? NSString, "origin-1")
    }

    // A nil key is kept and returned as nil.
    func testNilKeyIsReturnedAsNil() throws {
        let connection = try makeConnection(key: nil, responseHandler: nil)
        XCTAssertNil(key(connection))
    }

    // The guid is a UUID string chosen when the connection is made. The
    // server files the connection under it, so it does not change.
    func testGuidIsAStableUUIDString() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        let first = try XCTUnwrap(guid(connection))
        let uuid = try XCTUnwrap(NSUUID(uuidString: first as String))
        XCTAssertEqual(uuid.uuidString, first as String)
        XCTAssertEqual(guid(connection), first)
    }

    func testEachConnectionHasItsOwnGuid() throws {
        let one = try makeConnection(key: "k" as NSString, responseHandler: nil)
        let two = try makeConnection(key: "k" as NSString, responseHandler: nil)
        XCTAssertNotNil(guid(one))
        XCTAssertNotEqual(guid(one), guid(two))
    }

    // The in-process client reports no library version, so the server's
    // workarounds for old clients do not apply to it.
    func testLibraryVersionIsNil() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        XCTAssertNil(libraryVersion(connection))
    }

    // MARK: - Sending

    // Each message is handed to the response handler before the completion
    // block runs, and before -sendBinary:completion: returns.
    func testSendBinaryHandsTheDataToTheHandlerThenCallsCompletion() throws {
        var events: [String] = []
        let connection = try makeConnection(key: "k" as NSString) { data in
            events.append("handler " + String(decoding: (data ?? NSData()) as Data, as: UTF8.self))
        }
        sendBinary(connection, Data("hello".utf8) as NSData) {
            events.append("completion")
        }
        XCTAssertEqual(events, ["handler hello", "completion"])
    }

    func testSendBinaryDeliversEachMessageInOrder() throws {
        var received: [Data] = []
        let connection = try makeConnection(key: "k" as NSString) { data in
            received.append((data ?? NSData()) as Data)
        }
        sendBinary(connection, Data([1, 2, 3]) as NSData, completion: nil)
        sendBinary(connection, Data() as NSData, completion: nil)
        sendBinary(connection, Data([0xff]) as NSData, completion: nil)
        XCTAssertEqual(received, [Data([1, 2, 3]), Data(), Data([0xff])])
    }

    // A nil data object reaches the handler as nil.
    func testSendBinaryPassesNilDataToTheHandler() throws {
        var calls = 0
        var sawNil = false
        let connection = try makeConnection(key: "k" as NSString) { data in
            calls += 1
            sawNil = (data == nil)
        }
        sendBinary(connection, nil, completion: nil)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(sawNil)
    }

    // With no response handler, sending only runs the completion block.
    func testSendBinaryWithoutAHandlerStillCallsCompletion() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        var completions = 0
        sendBinary(connection, Data([1]) as NSData) {
            completions += 1
        }
        XCTAssertEqual(completions, 1)
        sendBinary(connection, Data([1]) as NSData, completion: nil)
    }

    // The API server sends from its own queues; the handler runs on the
    // sending thread, synchronously, with no hop to another queue.
    func testSendBinaryRunsTheHandlerOnTheSendingThread() throws {
        let threads = InProcessAPIConnectionThreads()
        let connection = try makeConnection(key: "k" as NSString) { _ in
            threads.handler = Thread.current
        }
        let thread = InProcessAPIConnectionSender(connection: connection, threads: threads)
        thread.qualityOfService = .userInteractive
        thread.start()
        XCTAssertEqual(threads.done.wait(timeout: .now() + 30), .success)
        let sender = try XCTUnwrap(threads.sender)
        XCTAssertFalse(sender.isMainThread)
        XCTAssertTrue(threads.handler === sender)
        XCTAssertTrue(threads.completion === sender)
    }

    // MARK: - Aborting

    func testOnAbortIsNilInitially() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        XCTAssertNil(onAbort(connection))
    }

    func testOnAbortRoundTripsAndCanBeCleared() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        var calls = 0
        setOnAbort(connection) { calls += 1 }
        let block = try XCTUnwrap(onAbort(connection))
        block()
        XCTAssertEqual(calls, 1)
        setOnAbort(connection, nil)
        XCTAssertNil(onAbort(connection))
    }

    // Aborting runs onAbort, which wakes a receiver waiting for a response,
    // and then the completion block.
    func testAbortRunsOnAbortThenCompletion() throws {
        var events: [String] = []
        let connection = try makeConnection(key: "k" as NSString) { _ in
            events.append("handler")
        }
        setOnAbort(connection) { events.append("onAbort") }
        abort(connection) { events.append("completion") }
        XCTAssertEqual(events, ["onAbort", "completion"])
    }

    func testAbortWithoutOnAbortStillCallsCompletion() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        var completions = 0
        abort(connection) { completions += 1 }
        XCTAssertEqual(completions, 1)
    }

    // A nil completion is allowed; onAbort still runs. Aborting twice runs
    // onAbort twice: the connection keeps no state about having aborted.
    func testAbortWithNilCompletionRunsOnAbortEveryTime() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        var calls = 0
        setOnAbort(connection) { calls += 1 }
        abort(connection, completion: nil)
        abort(connection, completion: nil)
        XCTAssertEqual(calls, 2)
    }

    // Aborting does not stop later messages from reaching the handler.
    func testSendingAfterAbortStillReachesTheHandler() throws {
        var received = 0
        let connection = try makeConnection(key: "k" as NSString) { _ in
            received += 1
        }
        abort(connection, completion: nil)
        sendBinary(connection, Data([1]) as NSData, completion: nil)
        XCTAssertEqual(received, 1)
    }

    // MARK: - Lifetime

    // The connection keeps its response handler and onAbort block, and what
    // they captured, for as long as it lives, and releases them with itself.
    func testBlocksAreHeldUntilTheConnectionGoesAway() throws {
        weak var weakConnection: NSObject?
        weak var weakHandlerWitness: InProcessAPIConnectionWitness?
        weak var weakAbortWitness: InProcessAPIConnectionWitness?
        try autoreleasepool {
            let handlerWitness = InProcessAPIConnectionWitness()
            let abortWitness = InProcessAPIConnectionWitness()
            weakHandlerWitness = handlerWitness
            weakAbortWitness = abortWitness
            let connection = try makeConnection(key: "k" as NSString) { _ in
                _ = handlerWitness
            }
            setOnAbort(connection) { _ = abortWitness }
            weakConnection = connection
            XCTAssertNotNil(weakHandlerWitness)
            XCTAssertNotNil(weakAbortWitness)
        }
        XCTAssertNil(weakConnection)
        XCTAssertNil(weakHandlerWitness)
        XCTAssertNil(weakAbortWitness)
    }

    // Replacing onAbort releases the block it replaces.
    func testReplacedOnAbortIsReleased() throws {
        let connection = try makeConnection(key: "k" as NSString, responseHandler: nil)
        weak var weakWitness: InProcessAPIConnectionWitness?
        autoreleasepool {
            let witness = InProcessAPIConnectionWitness()
            weakWitness = witness
            setOnAbort(connection) { _ = witness }
            setOnAbort(connection) {}
        }
        XCTAssertNil(weakWitness)
    }
}
