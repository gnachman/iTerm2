//
//  iTermMetalCommandQueueProvider.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/12/26.
//

import Foundation
import Metal

// Hands out one MTLCommandQueue per device, shared by every iTermMetalDriver.
//
// Why: each driver used to make its own queue. A driver is rebuilt every time a
// session turns the GPU renderer off and on, and the kernel allows a process only
// 512 queues. When drivers were rebuilt quickly and the old ones were slow to go
// away, the queue count climbed past the limit and the GPU ran out of memory for
// the whole system (issue 13284). A shared queue keeps the count at one no matter
// how often drivers come and go.
//
// Apple recommends one long-lived queue per GPU for most apps. Glyph texture pages
// are shared among drivers, and Metal guarantees that command buffers execute in
// the order they were enqueued only within a single queue, so sharing also orders
// every driver's use of those pages. All drivers already encode on one serial
// dispatch queue, so a shared command queue does not add serialization on the CPU
// side.
//
// Used only while the metalSharedCommandQueue advanced setting is on. Otherwise
// each driver creates its own queue, as before.
@objc(iTermMetalCommandQueueProvider)
class iTermMetalCommandQueueProvider: NSObject {
    // A queue blocks makeCommandBuffer once this many of its command buffers are
    // uncompleted. The default (64) was sized for one driver. Each driver keeps at
    // most iTermMetalDriverMaximumNumberOfFramesInFlight frames plus an occasional
    // keep-warm buffer, so with many visible panes across many windows the default
    // could be reached, and since drivers encode on one shared serial dispatch
    // queue, blocking there would stall every session. The count is only a limit,
    // not a preallocation.
    private static let maxCommandBufferCount = 1024

    private static let lock = NSLock()
    private static var queues = [UInt64: MTLCommandQueue]()

    @objc(commandQueueForDevice:)
    static func commandQueue(for device: MTLDevice) -> MTLCommandQueue? {
        lock.lock()
        defer {
            lock.unlock()
        }
        if let existing = queues[device.registryID] {
            return existing
        }
        guard let queue = device.makeCommandQueue(maxCommandBufferCount: maxCommandBufferCount) else {
            RLog("Failed to create the shared Metal command queue for device \(device.name)")
            return nil
        }
        queue.label = "iTerm2 shared command queue"
        queues[device.registryID] = queue
        RLog("Created the shared Metal command queue for device \(device.name)")
        return queue
    }
}
