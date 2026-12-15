//
//  iTermWebSocketFrameBuilder.swift
//  iTerm2
//
//  Created by George Nachman on 11/4/16.
//

import Foundation

// Collects the bytes a WebSocket client sends, which arrive in reads of any size, and cuts them
// into frames. The fragments of a fragmented message are joined into one frame, which is reported
// when its last fragment arrives. Control frames that arrive between fragments are reported at
// once.
@objc(iTermWebSocketFrameBuilder)
class iTermWebSocketFrameBuilder: NSObject {
    // The bytes received and not yet consumed by a complete frame. +[iTermWebSocketFrame
    // frameWithDataSource:] reads a frame through pointers into these bytes and unmasks the
    // payload in place, so they are kept in an NSMutableData, which hands Objective-C a
    // mutable pointer directly. Nothing changes the buffer while a frame is parsed.
    private let buffer = NSMutableData()

    // The first frame of a fragmented message while the message is in progress, with the
    // payloads of the fragments received so far appended to it.
    private var fragment: iTermWebSocketFrame?

    // Appends `data` to the bytes received so far and reports every frame they now complete, in
    // order. `frameBlock` gets each complete frame, each completed fragmented message, and nil for
    // a protocol error, after which nothing more is read in this call. When `frameBlock` sets its
    // second argument to true, this returns at once and the bytes of the frames after the one
    // just reported stay buffered for the next call.
    @objc(addData:frame:)
    func add(_ data: Data?,
             // SWIFT-MIGRATION-SHIM: -[iTermWebSocketConnection didReceiveData:], which is in Objective-C, passes a block that takes its stop flag as a BOOL pointer.
             frame frameBlock: (iTermWebSocketFrame?, UnsafeMutablePointer<ObjCBool>) -> Void) {
        if let data {
            buffer.append(data)
        }

        while true {
            var offset = 0
            var eof = false
            let frame = iTermWebSocketFrame(dataSource: { [buffer] bytesWanted in
                it_betaAssert(bytesWanted >= 0, "A frame asked for \(bytesWanted) bytes")
                // The subtraction cannot overflow because the offset never passes the end of the
                // buffer. Comparing with the bytes left, instead of adding the request to the
                // offset, keeps a request near Int64.max, which a frame's 64-bit length can make,
                // from overflowing.
                let available: Int64 = numericCast(buffer.length - offset)
                guard bytesWanted <= available else {
                    eof = true
                    return nil
                }
                // SWIFT-MIGRATION-SHIM: +[iTermWebSocketFrame frameWithDataSource:], which is in Objective-C, reads the frame through a pointer into the buffer and unmasks the payload in place.
                let result = buffer.mutableBytes.advanced(by: offset).assumingMemoryBound(to: UInt8.self)
                offset += numericCast(bytesWanted)
                return result
            })
            if !eof {
                // The bytes the parser read are dropped: a whole frame, or the part of a
                // malformed frame read before the parser rejected it.
                buffer.replaceBytes(in: NSRange(location: 0, length: offset), withBytes: nil, length: 0)
            }
            guard let frame else {
                if !eof {
                    // The parser returned no frame although the data had not run out, so the
                    // frame was malformed. The error is reported and nothing more is read in this
                    // call.
                    _ = report(nil, to: frameBlock)
                }
                return
            }

            if let fragment {
                if frame.opcode.rawValue & 0x08 != 0 {
                    // Opcodes with the 0x08 bit set are control frames (close, ping, pong). RFC
                    // 6455 section 5.4 lets them arrive between the fragments of a message and
                    // requires handling them when they arrive, so each is reported at once and
                    // the message stays in progress.
                    if report(frame, to: frameBlock) {
                        return
                    }
                } else {
                    guard fragment.appendFragment(frame) else {
                        _ = report(nil, to: frameBlock)
                        return
                    }
                    if fragment.fin {
                        let stop = report(fragment, to: frameBlock)
                        self.fragment = nil
                        if stop {
                            return
                        }
                    }
                }
            } else if frame.fin {
                if report(frame, to: frameBlock) {
                    return
                }
            } else {
                fragment = frame
            }
        }
    }

    // Passes `frame` to `frameBlock` and returns whether the block asked to stop.
    private func report(_ frame: iTermWebSocketFrame?,
                        // SWIFT-MIGRATION-SHIM: -[iTermWebSocketConnection didReceiveData:], which is in Objective-C, passes a block that takes its stop flag as a BOOL pointer.
                        to frameBlock: (iTermWebSocketFrame?, UnsafeMutablePointer<ObjCBool>) -> Void) -> Bool {
        var stop = ObjCBool(false)
        // SWIFT-MIGRATION-SHIM: -[iTermWebSocketConnection didReceiveData:], which is in Objective-C, passes a block that takes its stop flag as a BOOL pointer.
        frameBlock(frame, &stop)
        return stop.boolValue
    }
}
