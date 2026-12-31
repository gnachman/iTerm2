//
//  iTermClientServerProtocolMessageBox.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/20.
//

import Foundation

/// One message read from an iTermServer daemon socket, held both as the `iTermMultiServerMessage` that was read
/// and as a copy of its bytes and file descriptor in the C form that the multi-server protocol's parser reads.
///
/// `decoded` parses the copy the first time it is read and keeps the result at one address for as long as the
/// box lives. A parse that fails gives nil, and the next read of `decoded` tries again. When the box is
/// deallocated it frees its copy of the message, and the parsed result if a parse succeeded.
@objc(iTermClientServerProtocolMessageBox)
class iTermClientServerProtocolMessageBox: NSObject {
    @objc var message: iTermMultiServerMessage

    // The copy of the message that the parser reads. The C struct points into itself (its msghdr's iovec and
    // control buffer pointers), so it lives in an allocation of its own whose address never changes.
    // SWIFT-MIGRATION-SHIM: iTermClientServerProtocolMessageInitialize, iTermClientServerProtocolMessageEnsureSpace, iTermClientServerProtocolMessageFree and iTermMultiServerProtocolParseMessageFromServer, the app's C in sources/Tasks, take the message by pointer.
    private let protocolMessage: UnsafeMutablePointer<iTermClientServerProtocolMessage>

    // Where the parser writes its result. `decoded` returns this address, and callers read the result through it.
    // SWIFT-MIGRATION-SHIM: iTermFileDescriptorMultiClient, in Objective-C, reads the parsed message through the pointer `decoded` returns.
    private let decodedMessage: UnsafeMutablePointer<iTermMultiServerServerOriginatedMessage>

    // True once a parse has succeeded; only then does deinit free the parsed message. A parse that fails partway can leave strings in `decodedMessage` that nothing frees.
    private var haveDecodedMessage = false

    @objc(withMessage:)
    static func withMessage(_ message: iTermMultiServerMessage) -> iTermClientServerProtocolMessageBox {
        return iTermClientServerProtocolMessageBox(message: message)
    }

    private init(message: iTermMultiServerMessage) {
        // SWIFT-MIGRATION-SHIM: iTermClientServerProtocolMessageInitialize, the app's C, sets up the message in memory the caller provides.
        protocolMessage = UnsafeMutablePointer<iTermClientServerProtocolMessage>.allocate(capacity: 1)
        iTermClientServerProtocolMessageInitialize(protocolMessage)

        // Reading fileDescriptor takes ownership of the descriptor from the message, so the message will not close
        // it. The client that reads the decoded message closes it or hands it on.
        if let fileDescriptor = message.fileDescriptor {
            // int32Value is -[NSNumber intValue]: a value wider than 32 bits keeps its low 32 bits.
            // SWIFT-MIGRATION-SHIM: iTermMultiServerProtocolGetFileDescriptor, the app's C, reads the descriptor from the control buffer inside the message it is given by pointer.
            Self.attach(fileDescriptor: fileDescriptor.int32Value, to: &protocolMessage.pointee.controlBuffer)
        }

        let data = message.data as Data
        iTermClientServerProtocolMessageEnsureSpace(protocolMessage, data.count)
        // iTermClientServerProtocolMessageInitialize pointed the msghdr's iovec at ioVectors, so this is the buffer
        // that iTermClientServerProtocolMessageEnsureSpace just sized for the data.
        // SWIFT-MIGRATION-SHIM: iTermClientServerProtocolMessageEnsureSpace, the app's C, allocates the buffer the parser reads, and the struct holds it as a raw pointer.
        let buffer = UnsafeMutableRawBufferPointer(start: protocolMessage.pointee.ioVectors.iov_base,
                                                   count: data.count)
        buffer.copyBytes(from: data)

        // SWIFT-MIGRATION-SHIM: iTermMultiServerProtocolParseMessageFromServer, the app's C, writes its result through a pointer, and iTermFileDescriptorMultiClient, in Objective-C, reads it through the pointer `decoded` returns.
        decodedMessage = UnsafeMutablePointer<iTermMultiServerServerOriginatedMessage>.allocate(capacity: 1)
        decodedMessage.initialize(to: iTermMultiServerServerOriginatedMessage())

        self.message = message
        super.init()
    }

    // Fills in the message's control buffer as recvmsg would for a descriptor passed with SCM_RIGHTS, which is
    // where iTermMultiServerProtocolGetFileDescriptor looks for it.
    private static func attach(fileDescriptor: Int32,
                               to controlBuffer: inout iTermFileDescriptorControlMessage) {
        // CMSG_DATA and CMSG_LEN are C macros, which Swift does not import. A control message's data starts after
        // its header, at the header's size rounded up to a multiple of 4 bytes (__DARWIN_ALIGN32), and CMSG_LEN is
        // that offset plus the length of the data.
        let dataOffset = (MemoryLayout<cmsghdr>.size + 3) & ~3
        controlBuffer.cm.cmsg_len = numericCast(dataOffset + MemoryLayout<Int32>.size)
        controlBuffer.cm.cmsg_level = SOL_SOCKET
        controlBuffer.cm.cmsg_type = SCM_RIGHTS
        // SWIFT-MIGRATION-SHIM: iTermMultiServerProtocolGetFileDescriptor, the app's C, reads the descriptor from the control buffer's bytes at CMSG_DATA's offset.
        withUnsafeMutableBytes(of: &controlBuffer) { bytes in
            bytes.storeBytes(of: fileDescriptor, toByteOffset: dataOffset, as: Int32.self)
        }
    }

    // The parsed message, or nil if the message could not be parsed. The first successful parse is kept, and
    // every later read returns the same address. A failed parse is tried again on the next read.
    // SWIFT-MIGRATION-SHIM: iTermFileDescriptorMultiClient, in Objective-C, reads the parsed message through this pointer.
    @objc var decoded: UnsafeMutablePointer<iTermMultiServerServerOriginatedMessage>? {
        if haveDecodedMessage {
            return decodedMessage
        }
        let status = iTermMultiServerProtocolParseMessageFromServer(protocolMessage, decodedMessage)
        // A child report is not dumped, because it can hold Clone Session's keys and states. It is logged below
        // field by field, with the state's length only.
        // SWIFT-MIGRATION-SHIM: iTermMultiServerProtocolParseMessageFromServer, the app's C, writes the message's type through the pointer it is given.
        if gDebugLogging.boolValue && decodedMessage.pointee.type != iTermMultiServerRPCTypeReportChild {
            // SWIFT-MIGRATION-SHIM: iTermClientServerProtocolMessageEnsureSpace, the app's C, allocates the buffer that holds the message's bytes inside a struct it takes by pointer.
            let vector = protocolMessage.pointee.ioVectors
            // SWIFT-MIGRATION-SHIM: iTermClientServerProtocolMessage, the app's C, holds the message's bytes as a raw pointer and a length.
            Self.hexDump(Array(UnsafeRawBufferPointer(start: vector.iov_base, count: vector.iov_len)))
        }
        if status != 0 {
            RLog("Failed to decode message from server with status \(status)")
            return nil
        }
        haveDecodedMessage = true
        DLog("Decoded message from server:")
        iTermMultiServerProtocolLogMessageFromServer(decodedMessage)
        return decodedMessage
    }

    // Writes the bytes to the debug log in hexadecimal, 16 to a line, each line starting with the decimal offset
    // of its first byte.
    private static func hexDump(_ bytes: [UInt8]) {
        var dest = ""
        var addr = 0
        DLog("- Begin hex dump of inbound message -")
        for (i, byte) in bytes.enumerated() {
            if i % 16 == 0 && i > 0 {
                DLog("\(String(format: "%4ld", addr))  \(dest)")
                addr = i
                dest = ""
            }
            dest += String(format: "%02x ", byte)
        }
        if !dest.isEmpty {
            DLog("\(String(format: "%04ld", addr))  \(dest)")
        }
        DLog("- End hex dump of inbound message -")
    }

    deinit {
        iTermClientServerProtocolMessageFree(protocolMessage)
        if haveDecodedMessage {
            iTermMultiServerServerOriginatedMessageFree(decodedMessage)
        }
        protocolMessage.deallocate()
        decodedMessage.deallocate()
    }
}
