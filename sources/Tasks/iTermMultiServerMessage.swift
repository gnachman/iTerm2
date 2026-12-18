//
//  iTermMultiServerMessage.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/20.
//

import Foundation

/// One message read from an iTermServer daemon socket: a copy of its bytes, and the file descriptor that came
/// with it over the socket, if any.
///
/// Whoever reads `fileDescriptor` takes ownership of the descriptor. If the message is deallocated and nobody
/// ever read `fileDescriptor`, the message closes the descriptor itself so that it does not leak.
@objc(iTermMultiServerMessage)
class iTermMultiServerMessage: NSObject {
    @objc let data: NSData

    private let storedFileDescriptor: NSNumber?

    // Set by the first read of `fileDescriptor`. Reading the descriptor takes ownership of it, so deinit
    // closes the descriptor only while this is false.
    private var fileDescriptorAccessed = false

    @objc(initWithData:fileDescriptor:)
    init(data: NSData, fileDescriptor: NSNumber?) {
        // The message keeps its own immutable copy of the bytes, so the caller's later changes to a mutable
        // argument do not show here.
        self.data = NSData(data: data as Data)
        storedFileDescriptor = fileDescriptor
        super.init()
    }

    /// The descriptor that came with the message, or nil when none did. Reading it, by any route (including
    /// key-value coding), transfers ownership of the descriptor to the reader.
    @objc var fileDescriptor: NSNumber? {
        fileDescriptorAccessed = true
        return storedFileDescriptor
    }

    deinit {
        // A descriptor nobody took is closed here. int32Value is NSNumber's -intValue, the conversion to a C
        // int: an integer wider than 32 bits keeps its low 32 bits, so 2^32 + 5 closes descriptor 5, and 2^31
        // becomes negative. A negative value names no descriptor, so nothing is closed for it.
        guard !fileDescriptorAccessed, let number = storedFileDescriptor else {
            return
        }
        let descriptor = number.int32Value
        guard descriptor >= 0 else {
            return
        }
        RLog("File descriptor in message never accessed. Closing \(descriptor)")
        // The result is ignored: there is nothing useful to do if closing an unwanted descriptor fails.
        close(descriptor)
    }
}
