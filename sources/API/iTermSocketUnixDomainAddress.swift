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
    // The path is the last field of sockaddr_un and no padding follows it.
    private static let pathOffset = MemoryLayout<sockaddr_un>.size - pathCapacity

    // Holds one sockaddr_un. Callers get a pointer to it from the sockaddr
    // property and pass that pointer to bind(), so the bytes must stay at one
    // address for as long as this object lives. The bytes of an immutable
    // NSData never move while the NSData exists. A struct in a stored property
    // has no fixed address, so it cannot be used here.
    private let storage: NSData

    // Returns nil if the path is too long. The path ends at its first NUL
    // character, if it has one, because the kernel reads it as a C string.
    @objc
    init?(path: String?) {
        guard let path else {
            it_fatalError("initWithPath: was given a nil path")
        }
        let bytes = path.utf8.prefix { $0 != 0 }
        guard bytes.count + 1 < Self.pathCapacity else {
            return nil
        }
        storage = Self.makeStorage(path: bytes)
        super.init()
    }

    // The kernel need not end the path with a NUL byte, and only the first `length` bytes at
    // `sockaddr` are valid, so the path is read up to the first NUL byte or the end of those bytes,
    // whichever comes first. A path too long to store with a NUL byte after it is cut short.
    // Fewer bytes than a whole sockaddr_un may be valid, so `sockaddr.pointee` must not be read.
    @objc(initWithSockaddr:length:)
    // SWIFT-MIGRATION-SHIM: iTermSocketAddress, which is in Objective-C, passes the kernel's address by pointer.
    init(sockaddr: UnsafePointer<sockaddr_un>, length: socklen_t) {
        let validLength: Int = numericCast(length)
        let validPathLength = min(max(validLength - Self.pathOffset, 0), Self.pathCapacity)
        // SWIFT-MIGRATION-SHIM: iTermSocketAddress, which is in Objective-C, passes the kernel's address by pointer.
        let validPath = UnsafeRawBufferPointer(start: UnsafeRawPointer(sockaddr).advanced(by: Self.pathOffset),
                                               count: validPathLength)
        storage = Self.makeStorage(path: validPath.prefix { $0 != 0 }.prefix(Self.pathCapacity - 1))
        super.init()
    }

    // The path must be shorter than sun_path, so that a NUL byte follows it.
    private static func makeStorage(path: some Collection<UInt8>) -> NSData {
        // Every byte starts out zero.
        var address = sockaddr_un()
        address.sun_family = family
        // SWIFT-MIGRATION-SHIM: Swift imports sun_path as a tuple, which can be filled only through a pointer.
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        // SWIFT-MIGRATION-SHIM: NSData copies the bytes it is given by pointer.
        return NSData(bytes: &address, length: MemoryLayout<sockaddr_un>.size)
    }

    // The stored path, which a NUL byte ends. Valid while this object lives.
    // SWIFT-MIGRATION-SHIM: strncmp and the %s format take the path by pointer.
    private var path: UnsafePointer<CChar> {
        // SWIFT-MIGRATION-SHIM: strncmp and the %s format take the path by pointer.
        storage.bytes.advanced(by: Self.pathOffset).assumingMemoryBound(to: CChar.self)
    }

    // %s decodes the path in the system's default C string encoding, which is
    // usually not UTF-8, so a path that is not ASCII does not read as written.
    override var description: String {
        String(format: "%s", path)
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
        // SWIFT-MIGRATION-SHIM: the initializer takes a pointer because iTermSocketAddress passes one.
        iTermSocketUnixDomainAddress(sockaddr: storage.bytes.assumingMemoryBound(to: sockaddr_un.self),
                                     length: sockaddrSize)
    }

    @objc
    func isLoopback() -> Bool {
        false
    }

    @objc
    func port() -> UInt16 {
        0
    }

    // `other` may be shorter than a sockaddr_un if a NUL byte ends its path,
    // so nothing past that byte may be read. strncmp stops there.
    override func isEqual(toSockAddr other: UnsafeMutablePointer<sockaddr>) -> Bool {
        // SWIFT-MIGRATION-SHIM: iTermSocketAddress, which is in Objective-C, declares the parameter as a pointer.
        guard other.pointee.sa_family == Self.family else {
            return false
        }
        // SWIFT-MIGRATION-SHIM: iTermSocketAddress, which is in Objective-C, declares the parameter as a pointer.
        let otherPath = UnsafeRawPointer(other).advanced(by: Self.pathOffset).assumingMemoryBound(to: CChar.self)
        return strncmp(otherPath, path, Self.pathCapacity) == 0
    }
}
