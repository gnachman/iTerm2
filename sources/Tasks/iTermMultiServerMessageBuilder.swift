//
//  iTermMultiServerMessageBuilder.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/20.
//

import Foundation

/// Accumulates one message read from an iTermServer daemon socket, which may arrive over several reads, along
/// with the file descriptor that came with it, if any, and makes an iTermMultiServerMessage from them.
///
/// The builder owns the file descriptor until its message is made; after that the message owns it. A builder
/// that is deallocated without ever making its message closes the descriptor so that it does not leak.
@objc(iTermMultiServerMessageBuilder)
class iTermMultiServerMessageBuilder: NSObject {
    private var accumulator = Data()

    // The descriptor from the last call to setFileDescriptor(_:), or nil if there was none.
    private var receivedFileDescriptor: Int32?

    // The message, once the first read of `message` has made it.
    private var cachedMessage: iTermMultiServerMessage?

    /// The message made from the bytes and descriptor received so far. It is made by the first read and the
    /// same object is returned afterward, so bytes appended later do not appear in it.
    @objc var message: iTermMultiServerMessage {
        if let cachedMessage {
            return cachedMessage
        }
        let message = iTermMultiServerMessage(data: accumulator as NSData,
                                              fileDescriptor: receivedFileDescriptor.map { NSNumber(value: $0) })
        cachedMessage = message
        return message
    }

    /// The number of bytes appended so far.
    @objc var length: Int {
        accumulator.count
    }

    deinit {
        // Once the message exists it owns the descriptor. Before that nobody else will close it. A negative
        // value names no descriptor.
        guard cachedMessage == nil, let descriptor = receivedFileDescriptor, descriptor >= 0 else {
            return
        }
        RLog("Close file descriptor \(descriptor) in message that was never decoded")
        // The result is ignored: there is nothing useful to do if closing an unwanted descriptor fails.
        close(descriptor)
    }

    /// Appends `length` bytes starting at `bytes`. The bytes are copied; the pointer is not kept.
    @objc(appendBytes:length:)
    // SWIFT-MIGRATION-SHIM: iTermFileDescriptorMultiClient (Objective-C) passes the recvmsg iovec's base pointer.
    func appendBytes(_ bytes: UnsafeMutableRawPointer, length: Int) {
        // SWIFT-MIGRATION-SHIM: the pointer from iTermFileDescriptorMultiClient is read once, here.
        accumulator.append(bytes.assumingMemoryBound(to: UInt8.self), count: length)
    }

    /// Records the descriptor that arrived with the message. A later call replaces an earlier one without
    /// closing it.
    @objc(setFileDescriptor:)
    func setFileDescriptor(_ fileDescriptor: Int32) {
        receivedFileDescriptor = fileDescriptor
    }
}
