//
//  iTermSocketAddressTests.swift
//  iTerm2
//
//  The address of a Unix-domain peer as iTermSocket reports it when it accepts a connection.
//  The kernel fills in the peer's address, and only as many bytes as accept() reports are valid.
//

import XCTest
import Darwin
@testable import iTerm2SharedARC

final class iTermSocketAddressTests: XCTestCase {
    private var sunPathCapacity: Int {
        MemoryLayout.size(ofValue: sockaddr_un().sun_path)
    }

    private var sunPathOffset: Int {
        MemoryLayout<sockaddr_un>.offset(of: \sockaddr_un.sun_path)!
    }

    // Builds a buffer that starts with a sockaddr_un whose sun_path holds `pathBytes`, followed by
    // `trailer`. The buffer is larger than a sockaddr_un so that an implementation that reads past
    // the valid bytes reads the trailer instead of memory the test does not own.
    private func addressBuffer(pathBytes: [UInt8], trailer: [UInt8]) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: MemoryLayout<sockaddr_un>.size + 64)
        buffer[1] = UInt8(AF_UNIX)
        for (i, byte) in pathBytes.enumerated() {
            buffer[sunPathOffset + i] = byte
        }
        let trailerStart = sunPathOffset + pathBytes.count
        for (i, byte) in trailer.enumerated() {
            buffer[trailerStart + i] = byte
        }
        return buffer
    }

    private func address(from buffer: [UInt8], length: Int) -> iTermSocketAddress? {
        buffer.withUnsafeBytes { raw in
            iTermSocketAddress(sockaddr: raw.baseAddress!.assumingMemoryBound(to: sockaddr.self),
                               length: socklen_t(length))
        }
    }

    func testPathEndingInANulByteIsReadWhole() {
        let path = "/tmp/a-path-longer-than-fourteen-bytes.sock"
        let bytes = Array(path.utf8) + [0]
        let buffer = addressBuffer(pathBytes: bytes, trailer: [])
        let result = address(from: buffer, length: sunPathOffset + bytes.count)
        XCTAssertEqual(result?.addressFamily, AF_UNIX)
        XCTAssertEqual(result?.description, path)
    }

    // Only `length` bytes are valid. Bytes after them must not become part of the path, even when
    // no NUL byte comes first.
    func testPathIsReadOnlyUpToTheReportedLength() {
        let bytes = Array("/tmp/abcdefghijklmnop".utf8)
        let buffer = addressBuffer(pathBytes: bytes, trailer: Array("ZZZZ".utf8))
        let result = address(from: buffer, length: sunPathOffset + 9)
        XCTAssertEqual(result?.description, "/tmp/abcd")
    }

    // A path that fills sun_path with no NUL byte is cut short so that it fits with one, and the
    // bytes after sun_path are not read.
    func testPathFillingTheWholeFieldIsCutShortWithoutReadingPastIt() {
        let bytes = [UInt8](repeating: UInt8(ascii: "x"), count: sunPathCapacity)
        let buffer = addressBuffer(pathBytes: bytes, trailer: Array("ZZZZ".utf8))
        let result = address(from: buffer, length: sunPathOffset + sunPathCapacity + 4)
        XCTAssertEqual(result?.description, String(repeating: "x", count: sunPathCapacity - 1))
    }

    func testUnboundPeerHasAnEmptyPath() {
        let buffer = addressBuffer(pathBytes: [], trailer: [])
        let result = address(from: buffer, length: 16)
        XCTAssertEqual(result?.addressFamily, AF_UNIX)
        XCTAssertEqual(result?.description, "")
    }

    func testAddressTooShortToHoldAFamilyIsRejected() {
        let buffer = addressBuffer(pathBytes: [], trailer: [])
        XCTAssertNil(address(from: buffer, length: 1))
    }

    // MARK: - Through the accept loop

    private func makeDirectory() throws -> String {
        // Unix-domain socket paths are limited to 103 bytes, so keep the directory name short.
        var template = Array((NSTemporaryDirectory() as NSString).appendingPathComponent("sa.XXXXXX").utf8CString)
        let result = template.withUnsafeMutableBufferPointer { mkdtemp($0.baseAddress!) }
        let directory = try XCTUnwrap(result.map { String(cString: $0) })
        addTeardownBlock {
            try? FileManager.default.removeItem(atPath: directory)
        }
        return directory
    }

    private func fill(_ address: inout sockaddr_un, path: String) {
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < sunPathCapacity else {
            XCTFail("path too long for sun_path: \(path)")
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (i, byte) in bytes.enumerated() {
                raw[i] = byte
            }
        }
        address.sun_len = UInt8(sunPathOffset + bytes.count + 1)
    }

    // Accepts one connection from a client that is bound to `clientPath`, or unbound when it is
    // nil, and returns the address the accept loop reported.
    private func acceptedAddress(clientPath: String?) throws -> iTermSocketAddress? {
        let directory = try makeDirectory()
        let serverPath = (directory as NSString).appendingPathComponent("s")
        let server = try XCTUnwrap(iTermSocket.unixDomain())
        defer {
            server.close()
        }
        XCTAssertTrue(server.bind(to: try XCTUnwrap(iTermSocketAddress(path: serverPath))))

        let accepted = expectation(description: "accepted")
        var reported: iTermSocketAddress?
        XCTAssertTrue(server.listen(withBacklog: 1) { fd, clientAddress, _ in
            reported = clientAddress
            Darwin.close(fd)
            accepted.fulfill()
        })

        let client = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(client, 0)
        defer {
            Darwin.close(client)
        }
        if let clientPath {
            var clientAddress = sockaddr_un()
            fill(&clientAddress, path: clientPath)
            let rc = withUnsafePointer(to: clientAddress) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(client, $0, socklen_t(clientAddress.sun_len))
                }
            }
            XCTAssertEqual(rc, 0, String(cString: strerror(errno)))
        }
        var serverAddress = sockaddr_un()
        fill(&serverAddress, path: serverPath)
        let rc = withUnsafePointer(to: serverAddress) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(client, $0, socklen_t(serverAddress.sun_len))
            }
        }
        XCTAssertEqual(rc, 0, String(cString: strerror(errno)))
        wait(for: [accepted], timeout: 30)
        return reported
    }

    // A client bound to a path longer than the 14 bytes that fit in a struct sockaddr gets its
    // whole path reported.
    func testAcceptLoopReportsTheWholePathOfABoundClient() throws {
        let directory = try makeDirectory()
        let clientPath = (directory as NSString).appendingPathComponent("client-peer.sock")
        XCTAssertGreaterThan(clientPath.utf8.count, 14)
        try XCTSkipUnless(clientPath.utf8.count < sunPathCapacity,
                          "the temporary directory's path is too long for a Unix-domain socket")
        let reported = try acceptedAddress(clientPath: clientPath)
        XCTAssertEqual(reported?.addressFamily, AF_UNIX)
        XCTAssertEqual(reported?.description, clientPath)
    }

    func testAcceptLoopReportsAnEmptyPathForAnUnboundClient() throws {
        let reported = try acceptedAddress(clientPath: nil)
        XCTAssertEqual(reported?.addressFamily, AF_UNIX)
        XCTAssertEqual(reported?.description, "")
    }
}
