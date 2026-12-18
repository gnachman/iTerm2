//
//  iTermSocketAddress.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/4/16.
//

import Foundation

// The address of a socket, as the struct sockaddr that the socket calls take. This is the base of
// a class cluster: the two factories return an instance of a subclass, which supplies the
// address's bytes and implements NSCopying. The only subclass is iTermSocketUnixDomainAddress.
@objc(iTermSocketAddress)
class iTermSocketAddress: NSObject, NSCopying {
    private static let unixFamily: sa_family_t = numericCast(AF_UNIX)

    // Where sa_family sits in a struct sockaddr. An address too short to reach the end of this
    // field has no family.
    private static let familyOffset: Int = {
        guard let offset = MemoryLayout<Darwin.sockaddr>.offset(of: \Darwin.sockaddr.sa_family) else {
            it_fatalError("sa_family has no fixed offset in struct sockaddr")
        }
        return offset
    }()
    private static let familyEnd = familyOffset + MemoryLayout<sa_family_t>.size

    // Makes the address of a Unix-domain socket at `path`. Returns nil if the path's UTF-8 bytes,
    // up to its first NUL character, are too many to fit in a sockaddr_un with a NUL after them.
    @objc(socketAddressWithPath:)
    class func socketAddress(withPath path: String?) -> iTermSocketAddress? {
        iTermSocketUnixDomainAddress(path: path)
    }

    // Makes an address from one the kernel filled in, such as the peer address from accept(). Only
    // the first `length` bytes at `sockaddr` are read. Returns nil if the address is too short to
    // hold a family or is not a Unix-domain address.
    @objc(socketAddressWithSockaddr:length:)
    class func socketAddress(
        // SWIFT-MIGRATION-SHIM: -[iTermSocket listenWithBacklog:accept:] passes accept()'s buffer by pointer.
        withSockaddr sockaddr: UnsafePointer<Darwin.sockaddr>,
        length: socklen_t) -> iTermSocketAddress? {
        // Only the first `length` bytes are valid. Copying exactly those, once, gives the address a
        // value of its own, so nothing past them is read later.
        // SWIFT-MIGRATION-SHIM: -[iTermSocket listenWithBacklog:accept:] passes accept()'s buffer by pointer.
        let data = Data(bytes: sockaddr, count: numericCast(length))
        guard data.count >= familyEnd else {
            RLog("Address of length \(length) is too short to hold an address family")
            return nil
        }
        let family = data[data.startIndex + familyOffset]
        guard family == unixFamily else {
            RLog("Unrecognized address family \(family)")
            return nil
        }
        return iTermSocketUnixDomainAddress(sockaddrData: data)
    }

    // A subclass returns a pointer to its address, which stays valid for as long as the object
    // lives. Nothing makes an instance of this class itself, which holds no address.
    // SWIFT-MIGRATION-SHIM: -[iTermSocket bindToAddress:] passes this pointer to bind().
    @objc var sockaddr: UnsafePointer<Darwin.sockaddr> {
        it_fatalError("iTermSocketAddress has no address of its own; only a subclass has one")
    }

    // The number of bytes at `sockaddr`. An instance of this class itself holds no address.
    @objc var sockaddrSize: socklen_t {
        0
    }

    // The address family, such as AF_UNIX. An instance of this class itself has none.
    @objc var addressFamily: Int32 {
        0
    }

    // Each subclass copies its own address.
    func copy(with zone: NSZone? = nil) -> Any {
        it_fatalError("iTermSocketAddress cannot be copied; only a subclass can")
    }
}
