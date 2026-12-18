//
//  iTermSocketUnixDomainAddress.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/10/20.
//

import Foundation

// The address of a Unix-domain socket: a struct sockaddr_un holding a path.
// It never changes once made.
@objc(iTermSocketUnixDomainAddress)
class iTermSocketUnixDomainAddress: iTermSocketAddress {
    private static let family: sa_family_t = numericCast(AF_UNIX)
    private static let pathCapacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)
    private static let familyOffset = offset(of: \sockaddr_un.sun_family)
    private static let pathOffset = offset(of: \sockaddr_un.sun_path)

    private static func offset(of field: PartialKeyPath<sockaddr_un>) -> Int {
        guard let offset = MemoryLayout<sockaddr_un>.offset(of: field) else {
            it_fatalError("A field of sockaddr_un has no fixed offset")
        }
        return offset
    }

    // The bytes of the path, without a NUL byte at the end. None of them is
    // NUL, and there are at most pathCapacity - 1 of them, so a NUL byte
    // always fits after them in sun_path. Comparing, describing and copying
    // all work from this value.
    private let pathBytes: [UInt8]

    // Holds one sockaddr_un made from pathBytes. Callers get a pointer to it
    // from the sockaddr property and pass that pointer to bind(), so the
    // bytes must stay at one address for as long as this object lives. The
    // bytes of an immutable NSData never move while the NSData exists. A
    // struct or a Data in a stored property has no fixed address, so neither
    // can be used here.
    private let storage: NSData

    // Returns nil if the path is too long. The path ends at its first NUL
    // character, if it has one, because the kernel reads it as a C string.
    @objc
    init?(path: String?) {
        guard let path else {
            it_fatalError("initWithPath: was given a nil path")
        }
        let bytes = Array(path.utf8.prefix { $0 != 0 })
        guard bytes.count + 1 < Self.pathCapacity else {
            return nil
        }
        pathBytes = bytes
        storage = Self.makeStorage(path: bytes)
        super.init()
    }

    // Makes an address from the bytes of a sockaddr_un that the kernel filled
    // in, such as the peer address from accept(). The data holds only the
    // valid bytes, which may be fewer than a whole sockaddr_un. The path is
    // read up to its first NUL byte or the end of the data, whichever comes
    // first, and a path too long to store with a NUL byte after it is cut
    // short.
    @objc(initWithSockaddrData:)
    init(sockaddrData: Data) {
        let validPath = sockaddrData.dropFirst(Self.pathOffset).prefix(Self.pathCapacity)
        let bytes = Array(validPath.prefix { $0 != 0 }.prefix(Self.pathCapacity - 1))
        pathBytes = bytes
        storage = Self.makeStorage(path: bytes)
        super.init()
    }

    // Makes an address from path bytes that already hold no NUL byte and
    // number fewer than pathCapacity, as pathBytes requires. copy(with:)
    // uses it.
    private init(checkedPathBytes bytes: [UInt8]) {
        pathBytes = bytes
        storage = Self.makeStorage(path: bytes)
        super.init()
    }

    // Lays out a sockaddr_un: every byte zero, then the family and the path
    // written at their offsets. The zero bytes after the path end it. The
    // length field stays zero, because bind() does not read it.
    private static func makeStorage(path: [UInt8]) -> NSData {
        var bytes = [UInt8](repeating: 0, count: MemoryLayout<sockaddr_un>.size)
        bytes[familyOffset] = family
        bytes.replaceSubrange(pathOffset..<(pathOffset + path.count), with: path)
        return NSData(data: Data(bytes))
    }

    // The path is decoded as UTF-8. A path the kernel reported need not be
    // valid UTF-8, so each byte that cannot be decoded is shown as U+FFFD.
    override var description: String {
        String(decoding: pathBytes, as: UTF8.self)
    }

    override var sockaddr: UnsafePointer<sockaddr> {
        // SWIFT-MIGRATION-SHIM: iTermSocket, which is in Objective-C, passes this pointer to bind().
        storage.bytes.assumingMemoryBound(to: Darwin.sockaddr.self)
    }

    override var sockaddrSize: socklen_t {
        numericCast(storage.length)
    }

    override var addressFamily: Int32 {
        AF_UNIX
    }

    override func copy(with zone: NSZone? = nil) -> Any {
        iTermSocketUnixDomainAddress(checkedPathBytes: pathBytes)
    }

    @objc
    func isLoopback() -> Bool {
        false
    }

    @objc
    func port() -> UInt16 {
        0
    }
}
