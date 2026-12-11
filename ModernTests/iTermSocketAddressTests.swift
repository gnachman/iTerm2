//
//  iTermSocketAddressTests.swift
//  iTerm2
//
//  Unix-domain socket addresses: made from a path, made from the peer address that the kernel
//  fills in when iTermSocket accepts a connection (only as many bytes as accept() reports are
//  valid), copied, compared, and handed to the socket calls as a struct sockaddr.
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

    // MARK: - Making an address from a path

    private let unixFamily: UInt8 = numericCast(AF_UNIX)
    private let internetFamily: UInt8 = numericCast(AF_INET)

    // The bytes a caller of bind() or connect() reads through `sockaddr`.
    private func storedBytes(of address: iTermSocketAddress) -> [UInt8] {
        withExtendedLifetime(address) {
            // SWIFT-MIGRATION-SHIM: iTermSocketAddress takes and returns addresses by pointer.
            Array(UnsafeRawBufferPointer(start: address.sockaddr, count: numericCast(address.sockaddrSize)))
        }
    }

    // A sockaddr_un with the Unix-domain family, a length field of 0, and `path` padded with zeros.
    private func expectedBytes(path: [UInt8]) -> [UInt8] {
        let padding = [UInt8](repeating: 0, count: sunPathCapacity - path.count)
        return [0, unixFamily] + path + padding
    }

    func testPathIsStoredInAZeroPaddedSockaddrUn() throws {
        let path = "/tmp/\u{e9}/socket"
        let address = try XCTUnwrap(iTermSocketAddress(path: path))
        XCTAssertEqual(storedBytes(of: address), expectedBytes(path: Array(path.utf8)))
    }

    func testEmptyPathIsAccepted() throws {
        let address = try XCTUnwrap(iTermSocketAddress(path: ""))
        XCTAssertEqual(storedBytes(of: address), expectedBytes(path: []))
    }

    // A path may take up all but two of the bytes of sun_path.
    func testLongestAcceptedPathIsStoredWholeAndOneByteMoreIsRejected() throws {
        let longest = String(repeating: "x", count: sunPathCapacity - 2)
        let address = try XCTUnwrap(iTermSocketAddress(path: longest))
        XCTAssertEqual(storedBytes(of: address), expectedBytes(path: Array(longest.utf8)))
        XCTAssertNil(iTermSocketAddress(path: longest + "x"))
        XCTAssertNil(iTermSocketAddress(path: String(repeating: "x", count: 4096)))
    }

    // The limit counts UTF-8 bytes, not characters.
    func testPathLimitCountsBytes() {
        let twoByteCharacter = "\u{e9}"
        let longest = String(repeating: twoByteCharacter, count: (sunPathCapacity - 2) / 2)
        XCTAssertNotNil(iTermSocketAddress(path: longest))
        XCTAssertNil(iTermSocketAddress(path: longest + twoByteCharacter))
    }

    // The kernel reads a path up to its first NUL byte, so only the part before it is used.
    func testPathEndsAtAnEmbeddedNul() throws {
        let address = try XCTUnwrap(iTermSocketAddress(path: "/tmp/a\0" + String(repeating: "b", count: 200)))
        XCTAssertEqual(storedBytes(of: address), expectedBytes(path: Array("/tmp/a".utf8)))
    }

    // The file system tells precomposed and decomposed names apart in a path's bytes, so they are
    // kept as given.
    func testPathBytesAreNotNormalized() throws {
        let precomposed = try XCTUnwrap(iTermSocketAddress(path: "/\u{e9}"))
        let decomposed = try XCTUnwrap(iTermSocketAddress(path: "/e\u{301}"))
        XCTAssertEqual(storedBytes(of: precomposed), expectedBytes(path: [0x2f, 0xc3, 0xa9]))
        XCTAssertEqual(storedBytes(of: decomposed), expectedBytes(path: [0x2f, 0x65, 0xcc, 0x81]))
    }

    // MARK: - Making an address from a sockaddr

    // Runs `body` with a heap allocation that holds exactly `bytes`, so that the address sanitizer
    // reports a read of even one byte past them.
    private func withExactAllocation<T>(_ bytes: [UInt8],
                                        // SWIFT-MIGRATION-SHIM: iTermSocketAddress takes and returns addresses by pointer.
                                        _ body: (UnsafeMutablePointer<sockaddr>) throws -> T) rethrows -> T {
        // SWIFT-MIGRATION-SHIM: iTermSocketAddress takes and returns addresses by pointer.
        let raw = UnsafeMutableRawPointer.allocate(byteCount: bytes.count, alignment: 1)
        defer {
            raw.deallocate()
        }
        // SWIFT-MIGRATION-SHIM: iTermSocketAddress takes and returns addresses by pointer.
        raw.copyMemory(from: bytes, byteCount: bytes.count)
        // SWIFT-MIGRATION-SHIM: iTermSocketAddress takes and returns addresses by pointer.
        return try body(raw.assumingMemoryBound(to: sockaddr.self))
    }

    func testOnlyTheReportedBytesAreRead() throws {
        let path = Array("/tmp/abc".utf8)
        for count in 0...path.count {
            let bytes = [0, unixFamily] + path.prefix(count)
            let address = try XCTUnwrap(withExactAllocation(bytes) {
                iTermSocketAddress(sockaddr: $0, length: numericCast(bytes.count))
            })
            XCTAssertEqual(storedBytes(of: address), expectedBytes(path: Array(path.prefix(count))))
        }
    }

    // The length field and anything after the path's NUL byte are not carried over, and bytes that
    // are not UTF-8 are.
    func testOnlyThePathIsCopiedFromASockaddr() throws {
        let path: [UInt8] = [0x2f, 0xff, 0x80, 0x61]
        let bytes = [77, unixFamily] + path + [0, 0x62, 0x63]
        let address = try XCTUnwrap(withExactAllocation(bytes) {
            iTermSocketAddress(sockaddr: $0, length: numericCast(bytes.count))
        })
        XCTAssertEqual(storedBytes(of: address), expectedBytes(path: path))
    }

    func testPathFillingTheWholeFieldIsStoredWithANulAfterIt() throws {
        let bytes = [0, unixFamily] + [UInt8](repeating: 0x78, count: sunPathCapacity)
        let address = try XCTUnwrap(withExactAllocation(bytes) {
            iTermSocketAddress(sockaddr: $0, length: numericCast(bytes.count))
        })
        XCTAssertEqual(storedBytes(of: address),
                       expectedBytes(path: [UInt8](repeating: 0x78, count: sunPathCapacity - 1)))
    }

    // MARK: - Properties

    func testUnixDomainAddressProperties() throws {
        let address = try XCTUnwrap(iTermSocketAddress(path: "/tmp/s"))
        XCTAssertEqual(String(cString: object_getClassName(address)), "iTermSocketUnixDomainAddress")
        XCTAssertEqual(address.addressFamily, AF_UNIX)
        XCTAssertEqual(address.sockaddrSize, numericCast(MemoryLayout<sockaddr_un>.size))
        XCTAssertEqual(address.value(forKey: "port") as? NSNumber, 0)
        XCTAssertEqual(address.value(forKey: "isLoopback") as? NSNumber, false)
    }

    // The description decodes the path in the system's default C string encoding, not as UTF-8.
    func testDescriptionDecodesThePathInTheDefaultCStringEncoding() throws {
        let path = "/tmp/\u{e9}"
        let address = try XCTUnwrap(iTermSocketAddress(path: path))
        let expected = path.withCString { NSString(format: "%s", $0) as String }
        XCTAssertEqual(address.description, expected)
    }

    // MARK: - The lifetime of the pointer

    // Callers pass the pointer to bind(), so it must stay in place, with its contents, for as long
    // as the address lives.
    func testSockaddrPointerIsStableWhileTheAddressLives() throws {
        let address = try XCTUnwrap(iTermSocketAddress(path: "/tmp/stable"))
        let other = try XCTUnwrap(iTermSocketAddress(path: "/tmp/other"))
        let pointer = autoreleasepool { address.sockaddr }
        for i in 0..<1000 {
            autoreleasepool {
                let temporary = iTermSocketAddress(path: "/tmp/\(i)")
                XCTAssertNotEqual(temporary?.sockaddr, pointer)
            }
        }
        XCTAssertNotEqual(other.sockaddr, pointer)
        guard autoreleasepool(invoking: { address.sockaddr }) == pointer else {
            XCTFail("the pointer moved, so the memory it pointed to may be gone")
            return
        }
        withExtendedLifetime(address) {
            // SWIFT-MIGRATION-SHIM: iTermSocketAddress takes and returns addresses by pointer.
            XCTAssertEqual(Array(UnsafeRawBufferPointer(start: pointer, count: numericCast(address.sockaddrSize))),
                           expectedBytes(path: Array("/tmp/stable".utf8)))
        }
    }

    // MARK: - Copying

    func testCopyIsASeparateObjectThatOutlivesTheOriginal() throws {
        let path = String(repeating: "\u{e9}", count: (sunPathCapacity - 2) / 2)
        let copy: iTermSocketAddress = try autoreleasepool {
            let original = try XCTUnwrap(iTermSocketAddress(path: path))
            let copy = try XCTUnwrap(original.copy() as? iTermSocketAddress)
            XCTAssertFalse(copy === original)
            XCTAssertNotEqual(copy.sockaddr, original.sockaddr)
            XCTAssertEqual(String(cString: object_getClassName(copy)), "iTermSocketUnixDomainAddress")
            return copy
        }
        XCTAssertEqual(storedBytes(of: copy), expectedBytes(path: Array(path.utf8)))
    }

    // MARK: - Comparing with a sockaddr

    private func address(_ address: iTermSocketAddress, isEqualToBytes bytes: [UInt8]) -> Bool {
        withExactAllocation(bytes) { address.isEqual(toSockAddr: $0) }
    }

    func testEqualityComparesTheFamilyAndThePathUpToItsNul() throws {
        let address = try XCTUnwrap(iTermSocketAddress(path: "/tmp/s"))
        let path = Array("/tmp/s".utf8)
        XCTAssertTrue(self.address(address, isEqualToBytes: storedBytes(of: address)))
        // The length field and the bytes after the NUL byte do not count.
        XCTAssertTrue(self.address(address, isEqualToBytes: [99, unixFamily] + path + [0, 0x7a, 0x7a]))
        // Reading stops at the first NUL byte or difference, within these exact allocations.
        XCTAssertTrue(self.address(address, isEqualToBytes: [0, unixFamily] + path + [0]))
        XCTAssertFalse(self.address(address, isEqualToBytes: [0, unixFamily] + path + [0x74]))
        XCTAssertFalse(self.address(address, isEqualToBytes: [0, unixFamily] + path.dropLast() + [0]))
        XCTAssertFalse(self.address(address, isEqualToBytes: [0, unixFamily] + Array("/tmp/S".utf8) + [0]))
        XCTAssertFalse(self.address(address, isEqualToBytes: [0, internetFamily] + path + [0]))
    }

    // The other address may fill sun_path with no NUL byte. Its last byte still counts.
    func testEqualityReadsTheWholePathField() throws {
        let full = [0, unixFamily] + [UInt8](repeating: 0x78, count: sunPathCapacity)
        let address = try XCTUnwrap(withExactAllocation(full) {
            iTermSocketAddress(sockaddr: $0, length: numericCast(full.count))
        })
        XCTAssertFalse(self.address(address, isEqualToBytes: full))
        XCTAssertTrue(self.address(address, isEqualToBytes: full.dropLast() + [0]))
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
