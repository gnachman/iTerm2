//
//  iTermMemoryUtilization.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/21/18.
//

import Foundation

/// Samples how much of the system's physical memory is in use and publishes
/// it to subscribers as a fraction of physical memory. While anyone
/// subscribes, a timer takes a sample every `cadence` seconds. The last 120
/// samples are kept.
@objc(iTermMemoryUtilization)
class iTermMemoryUtilization: NSObject, iTermPublisherDelegate {
    private static let shared = iTermMemoryUtilization()

    // The number of 32-bit integers in the first revision of
    // vm_statistics64, which ends just before swapped_count. Every field read
    // below is in that revision. A kernel given a count larger than the
    // revision it supports logs a warning on every call, and the SDK's
    // HOST_VM_INFO64_COUNT, the whole structure, is larger than some kernels
    // support. Swift cannot import the SDK's HOST_VM_INFO64_REV1_COUNT macro,
    // so this computes it as the macro does: the offset of swapped_count
    // divided by the size of an integer.
    static let vmStatisticsRevision1Count: mach_msg_type_number_t = {
        guard let offset = MemoryLayout<vm_statistics64_data_t>.offset(of: \.swapped_count) else {
            it_fatalError("vm_statistics64_data_t has no stored swapped_count field")
        }
        return it_narrow(offset / MemoryLayout<integer_t>.size, to: mach_msg_type_number_t.self)
    }()

    // The host's page size in bytes, asked of the kernel once. It stays 0
    // if the kernel does not answer.
    private static let pageSize: Int64 = {
        var size: vm_size_t = 0
        let hostPort = mach_host_self()
        // SWIFT-MIGRATION-UNSAFE(system): host_page_size, a Mach call with no Swift equivalent, returns the size through a pointer.
        host_page_size(hostPort, &size)
        mach_port_deallocate(mach_task_self_, hostPort)
        return it_narrow(size, to: Int64.self)
    }()

    /// Seconds between samples while anyone subscribes. A change takes
    /// effect the next time the timer is started, when the number of
    /// subscribers goes from zero to one.
    @objc var cadence: TimeInterval = 1

    private let publisher = iTermPublisher<NSNumber>(capacity: 120)

    // Repeats every `cadence` seconds while the publisher has subscribers.
    // It retains this object until it is invalidated.
    private var timer: Timer?

    @objc static func sharedInstance() -> iTermMemoryUtilization {
        shared
    }

    override init() {
        super.init()
        publisher.delegate = self
    }

    /// Calls `block` with each sample published from now on, for as long as
    /// `subscriber` lives. `block` is also called at once with the last
    /// sample, or with a new one when there is none yet.
    @objc(addSubscriber:block:)
    func addSubscriber(_ subscriber: Any, block: @escaping (Double) -> Void) {
        publisher.addSubscriber(subscriber) { payload in
            block(payload.doubleValue)
        }
        if let last = publisher.historicalValues?.last {
            block(last.doubleValue)
        } else {
            update()
        }
    }

    /// The samples kept, oldest first, each a fraction of physical memory.
    @objc var samples: [NSNumber]? {
        publisher.historicalValues
    }

    /// The size of physical memory in bytes.
    @objc var availableMemory: Int64 {
        it_narrow(ProcessInfo.processInfo.physicalMemory, to: Int64.self)
    }

    // Takes one sample and publishes it. The timer calls this by selector.
    @objc private func update() {
        publisher.publish(NSNumber(value: Double(memoryUsage()) / Double(availableMemory)))
    }

    // Command-line vm_stat program     vm_stat struct
    // Pages free:                      free_count
    // Pages active:                    active_count
    // Pages inactive:                  inactive_count
    // Pages speculative:               speculative_count
    // Pages throttled:                 throttled_count
    // Pages wired down:                wire_count
    // Pages purgeable:                 purgeable_count (maybe?)
    // "Translation faults":            faults
    // Pages copy-on-write:             cow_faults
    // Pages zero filled:               zero_fill_count
    // Pages reactivated:               reactivations
    // Pages purged:                    purges
    // File-backed pages:               external_page_count
    // Anonymous pages:                 internal_page_count
    // Pages stored in compressor:      total_uncompressed_pages_in_compressor
    // Pages occupied by compressor:    compressor_page_count
    // Decompressions:                  decompressions
    // Compressions:                    compressions
    // Pageins:                         pageins
    // Pageouts:                        pageouts
    // Swapins:                         swapins
    // Swapouts:                        swapouts

    // The bytes of memory in use: anonymous, wired and compressor pages. It
    // is 0 when the kernel does not answer.
    private func memoryUsage() -> Int64 {
        let hostPort = mach_host_self()
        var statistics = vm_statistics64_data_t()
        var count = Self.vmStatisticsRevision1Count
        let capacity = MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        // SWIFT-MIGRATION-UNSAFE(system): host_statistics64, a Mach call with no Swift equivalent, fills the structure through a pointer to integers.
        let status = withUnsafeMutablePointer(to: &statistics) { pointer in
            // SWIFT-MIGRATION-UNSAFE(system): host_statistics64 takes the structure as an array of integers.
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) { integers in
                // SWIFT-MIGRATION-UNSAFE(system): host_statistics64 returns the number of integers it wrote through a pointer.
                host_statistics64(hostPort, HOST_VM_INFO64, integers, &count)
            }
        }
        mach_port_deallocate(mach_task_self_, hostPort)
        guard status == KERN_SUCCESS else {
            return 0
        }
        // Each count is at most the number of physical pages, and no Mac has
        // anywhere near 2^32 pages (16 TiB of 4 KiB pages), so a sum of the
        // three in 32 bits would not wrap and the sum in 64 bits is the same.
        let internalPages: Int64 = numericCast(statistics.internal_page_count)
        let wiredPages: Int64 = numericCast(statistics.wire_count)
        let compressorPages: Int64 = numericCast(statistics.compressor_page_count)
        // bounded-by-type: the sum of three UInt32 counts is below 2^34 and the page size is a few kilobytes, so the product is far below Int64.max.
        return Self.pageSize * (internalPages + wiredPages + compressorPages)
    }

    // MARK: - iTermPublisherDelegate

    func publisherDidChangeNumber(ofSubscribers sender: iTermPublisher<AnyObject>) {
        if !publisher.hasAnySubscribers {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let newTimer = Timer.scheduledTimer(timeInterval: cadence,
                                                target: self,
                                                selector: #selector(update),
                                                userInfo: nil,
                                                repeats: true)
            newTimer.tolerance = 0.2
            timer = newTimer
        }
    }
}
