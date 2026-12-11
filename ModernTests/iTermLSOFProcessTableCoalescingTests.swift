//
//  iTermLSOFProcessTableCoalescingTests.swift
//  ModernTests
//
//  Working directory polls across many sessions used to each start a thread that read the whole
//  process table (KERN_PROC_ALL), so with many sessions a burst of polls ran many reads at once.
//  Walks now run one at a time on a serial queue and share tables read within the last second.
//

import XCTest
import os
@testable import iTerm2SharedARC

private typealias ForegroundShellWalk = @convention(c) (AnyClass, Selector, pid_t, pid_t) -> pid_t
private let walkSelector = NSSelectorFromString("foregroundShellPidWithRootPid:foregroundProcessGroup:")

final class iTermLSOFProcessTableCoalescingTests: XCTestCase {
    func testForegroundShellWalksRunOneAtATime() throws {
        let method = try XCTUnwrap(class_getClassMethod(iTermLSOF.self, walkSelector))
        let original = method_getImplementation(method)
        let originalWalk = unsafeBitCast(original, to: ForegroundShellWalk.self)
        let root = getpid()
        let lock = NSLock()
        var running = 0
        var mostRunning = 0
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        // Holds this test's walks until released and counts how many run at once. Walks for
        // other roots, which this test didn't start, run as usual.
        let walk: @convention(block) (AnyObject, pid_t, pid_t) -> pid_t = { _, rootPid, pgrp in
            guard rootPid == root else {
                return originalWalk(iTermLSOF.self, walkSelector, rootPid, pgrp)
            }
            lock.withLock {
                running += 1
                mostRunning = max(mostRunning, running)
            }
            entered.signal()
            _ = release.wait(timeout: .now() + 10)
            lock.withLock {
                running -= 1
            }
            return -1
        }
        method_setImplementation(method, imp_implementationWithBlock(walk))
        defer {
            method_setImplementation(method, original)
        }

        let walks = 16
        let done = DispatchGroup()
        let completions = DispatchQueue(label: "com.iterm2.tests.walk-completions")
        for i in 0..<walks {
            done.enter()
            iTermLSOF.asyncWorkingDirectoryOfForegroundShell(withRootPid: root,
                                                             foregroundProcessGroup: pid_t(i + 1),
                                                             queue: completions) { pwd in
                XCTAssertNil(pwd)
                done.leave()
            }
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 10), .success, "No walk started")
        // One walk is held. No other may start until it finishes.
        XCTAssertEqual(entered.wait(timeout: .now() + 0.5), .timedOut, "Two walks ran at once")
        for _ in 0..<walks {
            release.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success, "Not every walk finished")
        XCTAssertEqual(lock.withLock { mostRunning }, 1)
    }

    // The synchronous lookup gives up after half a second, so it must not wait for other
    // sessions' walks.
    func testSynchronousLookupDoesNotWaitBehindAsyncWalk() throws {
        let method = try XCTUnwrap(class_getClassMethod(iTermLSOF.self, walkSelector))
        let original = method_getImplementation(method)
        let originalWalk = unsafeBitCast(original, to: ForegroundShellWalk.self)
        let root = getpid()
        let heldGroup: pid_t = 1
        let synchronousGroup: pid_t = 2
        let held = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let synchronousWalked = DispatchSemaphore(value: 0)
        let walk: @convention(block) (AnyObject, pid_t, pid_t) -> pid_t = { _, rootPid, pgrp in
            guard rootPid == root else {
                return originalWalk(iTermLSOF.self, walkSelector, rootPid, pgrp)
            }
            if pgrp == heldGroup {
                held.signal()
                _ = release.wait(timeout: .now() + 30)
            } else if pgrp == synchronousGroup {
                synchronousWalked.signal()
            }
            return -1
        }
        method_setImplementation(method, imp_implementationWithBlock(walk))
        defer {
            release.signal()
            method_setImplementation(method, original)
        }

        let done = DispatchSemaphore(value: 0)
        iTermLSOF.asyncWorkingDirectoryOfForegroundShell(withRootPid: root,
                                                         foregroundProcessGroup: heldGroup,
                                                         queue: DispatchQueue(label: "com.iterm2.tests.held-walk")) { _ in
            done.signal()
        }
        XCTAssertEqual(held.wait(timeout: .now() + 10), .success, "The async walk didn't start")
        XCTAssertNil(iTermLSOF.workingDirectoryOfForegroundShell(withRootPid: root,
                                                                 foregroundProcessGroup: synchronousGroup))
        // The async walk is still held.
        XCTAssertEqual(synchronousWalked.wait(timeout: .now() + 10), .success,
                       "The synchronous lookup waited for the async walk")
        release.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success, "The async walk didn't finish")
    }

    // The process cache reads its own table, so it never misses that a job exited after a walk
    // read one.
    func testProcessCacheNeverGetsStaleWalkTableAfterJobExit() throws {
        let job = try spawnJob()
        var reaped = false
        defer {
            if !reaped {
                reap([job])
            }
        }
        let done = DispatchSemaphore(value: 0)
        iTermLSOF.asyncWorkingDirectoryOfForegroundShell(withRootPid: getpid(),
                                                         foregroundProcessGroup: job,
                                                         queue: DispatchQueue(label: "com.iterm2.tests.walk")) { _ in
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success, "The walk didn't finish")
        XCTAssertTrue(processCacheSees(job))

        reap([job])
        reaped = true
        XCTAssertFalse(processCacheSees(job))
    }

    // Measures bursts in which 16 sessions running jobs poll at once.
    func testPerformanceOfConcurrentAsyncWalks() {
        let callers = 16
        let completions = DispatchQueue(label: "com.iterm2.tests.walk-completions")
        var jobs = [pid_t]()
        defer {
            reap(jobs)
        }
        let options = XCTMeasureOptions()
        options.iterationCount = 10
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        measure(metrics: [XCTClockMetric(), XCTCPUMetric()], options: options) {
            // Each burst polls new jobs, so it can't reuse the last burst's table.
            reap(jobs)
            jobs = (0..<callers).compactMap { _ in try? spawnJob() }
            XCTAssertEqual(jobs.count, callers)
            let ready = DispatchGroup()
            let go = DispatchSemaphore(value: 0)
            let done = DispatchGroup()
            for job in jobs {
                ready.enter()
                done.enter()
                Thread.detachNewThread {
                    ready.leave()
                    go.wait()
                    iTermLSOF.asyncWorkingDirectoryOfForegroundShell(withRootPid: getpid(),
                                                                     foregroundProcessGroup: job,
                                                                     queue: completions) { _ in
                        done.leave()
                    }
                }
            }
            ready.wait()
            startMeasuring()
            for _ in jobs {
                go.signal()
            }
            XCTAssertEqual(done.wait(timeout: .now() + 30), .success, "Not every walk finished")
            stopMeasuring()
        }
    }
}

// Whether +[iTermLSOF enumerateProcessTable:], which the process cache uses, lists pid.
private func processCacheSees(_ pid: pid_t) -> Bool {
    var saw = false
    XCTAssertTrue(iTermLSOF.enumerateProcessTable { candidate, _, _, _ in
        if candidate == pid {
            saw = true
        }
    })
    return saw
}

// Starts /bin/sleep in a new process group, as a shell starts a job. Its parent is this process.
private func spawnJob() throws -> pid_t {
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer {
        posix_spawnattr_destroy(&attributes)
    }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
    posix_spawnattr_setpgroup(&attributes, 0)
    let arguments: [String] = ["/bin/sleep", "30"]
    let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
    defer {
        argv.forEach { free($0) }
    }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, "/bin/sleep", nil, &attributes, argv, environ)
    guard result == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(result))
    }
    return pid
}

private func reap(_ jobs: [pid_t]) {
    for job in jobs {
        kill(job, SIGKILL)
        var status: Int32 = 0
        waitpid(job, &status, 0)
    }
}

// One KERN_PROC_ALL read, as iTermLSOF does it.
private func readProcessTable() -> Data? {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else {
        return nil
    }
    size += size / 8 + 64 * MemoryLayout<kinfo_proc>.size
    var table = Data(count: size)
    let result = table.withUnsafeMutableBytes { buffer in
        sysctl(&mib, 3, buffer.baseAddress, &size, nil, 0)
    }
    return result == 0 ? table.prefix(size) : nil
}

// MARK: - Tables shared by walks

// Walks started through the async API, with the walk queue's table reader and clock replaced.
final class iTermLSOFWalkTableCacheTests: XCTestCase {
    private let tables = ScriptedTables()
    private var jobs = [pid_t]()
    private var recorder: WalkRecorder?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let tables = self.tables
        XCTAssertTrue(iTermLSOF.setForegroundShellWalkTableReader({ _ in tables.read() }, clock: { tables.now }))
        recorder = try WalkRecorder()
    }

    override func tearDown() {
        recorder?.restore()
        XCTAssertTrue(iTermLSOF.setForegroundShellWalkTableReader(nil, clock: nil))
        reap(jobs)
        super.tearDown()
    }

    private func job() throws -> pid_t {
        let job = try spawnJob()
        jobs.append(job)
        return job
    }

    // The pid the walk for job found, or -1. This process started the job, so it's the answer
    // when the walk's table has the job.
    private func walk(_ job: pid_t) throws -> pid_t {
        return try XCTUnwrap(recorder).walk(job)
    }

    func testWalksReuseTableWithinOneSecondAndRereadAfterExpiry() throws {
        let job = try job()
        tables.now = 5 * NSEC_PER_SEC
        XCTAssertEqual(try walk(job), getpid())
        XCTAssertEqual(tables.reads, 1)

        tables.now += NSEC_PER_SEC / 2
        XCTAssertEqual(try walk(job), getpid())
        XCTAssertEqual(tables.reads, 1)

        tables.now += NSEC_PER_SEC / 2
        XCTAssertEqual(try walk(job), getpid())
        XCTAssertEqual(tables.reads, 2)
    }

    // A job the shell just started isn't in a table read before it. The walk must not report
    // nothing because of that.
    func testWalkRereadsCachedTableWhenForegroundGroupMissing() throws {
        let first = try job()
        tables.now = 5 * NSEC_PER_SEC
        XCTAssertEqual(try walk(first), getpid())
        XCTAssertEqual(tables.reads, 1)

        let second = try job()
        tables.now += NSEC_PER_SEC / 10
        XCTAssertEqual(try walk(second), getpid())
        XCTAssertEqual(tables.reads, 2)
    }

    // A table read for this walk that doesn't have the job is the answer. Reading another
    // wouldn't help.
    func testFreshReadMissingForegroundGroupDoesNotReadTwice() throws {
        let before = try XCTUnwrap(readProcessTable())
        let job = try job()
        tables.script([before])
        tables.now = 5 * NSEC_PER_SEC
        XCTAssertEqual(try walk(job), -1)
        XCTAssertEqual(tables.reads, 1)
    }

    // A group that exited is still in a table read before it did. The walk must not find it there.
    func testWalkDoesNotReuseSnapshotOfExitedForegroundGroup() throws {
        let job = try spawnJob()
        var reaped = false
        defer {
            if !reaped {
                reap([job])
            }
        }
        tables.now = 5 * NSEC_PER_SEC
        XCTAssertEqual(try walk(job), getpid())
        XCTAssertEqual(tables.reads, 1)

        reap([job])
        reaped = true
        tables.now += 1
        XCTAssertEqual(try walk(job), -1)
        XCTAssertEqual(tables.reads, 2)
    }

    // The synchronous lookup's walk runs on another queue, so it reads its own table.
    func testSynchronousLookupReadsItsOwnTable() throws {
        let job = try job()
        tables.now = 5 * NSEC_PER_SEC
        _ = iTermLSOF.workingDirectoryOfForegroundShell(withRootPid: getpid(), foregroundProcessGroup: job)
        XCTAssertEqual(try XCTUnwrap(recorder).waitForWalk(), getpid())
        XCTAssertEqual(tables.reads, 0)
    }

    // A walk that tries to replace the reader and clock is refused instead of waiting for itself.
    func testWalkQueueRefusesTableHookReplacement() throws {
        let pid = try job()
        let tables = self.tables
        let attempts = OSAllocatedUnfairLock(initialState: [Bool]())
        tables.now = 5 * NSEC_PER_SEC

        XCTAssertTrue(iTermLSOF.setForegroundShellWalkTableReader({ _ in
            tables.read()
        }, clock: {
            let accepted = iTermLSOF.setForegroundShellWalkTableReader(nil, clock: nil)
            attempts.withLock { $0.append(accepted) }
            return tables.now
        }))

        XCTAssertEqual(try walk(pid), getpid())
        tables.now += NSEC_PER_SEC / 2
        XCTAssertEqual(try walk(pid), getpid())
        XCTAssertEqual(attempts.withLock { $0 }, [false, false])
        XCTAssertEqual(tables.reads, 1)
    }

    func testFailedWalkReadClearsCachedTableAndIsNotReused() throws {
        let first = try job()
        tables.now = 5 * NSEC_PER_SEC
        XCTAssertEqual(try walk(first), getpid())
        XCTAssertEqual(tables.reads, 1)

        // The saved table doesn't have a new job, and reading a new table fails.
        let second = try job()
        tables.script([nil])
        tables.now += NSEC_PER_SEC / 10
        XCTAssertEqual(try walk(second), -1)
        XCTAssertEqual(tables.reads, 2)

        // The failure dropped the saved table, so it isn't reused though it's young.
        tables.now += NSEC_PER_SEC / 10
        XCTAssertEqual(try walk(first), getpid())
        XCTAssertEqual(tables.reads, 3)

        // A read after the saved table expired fails too, and the next walk reads again.
        tables.script([nil])
        tables.now += 2 * NSEC_PER_SEC
        XCTAssertEqual(try walk(first), -1)
        XCTAssertEqual(tables.reads, 4)
        tables.now += NSEC_PER_SEC / 10
        XCTAssertEqual(try walk(first), getpid())
        XCTAssertEqual(tables.reads, 5)
    }

    func testCountedReadsAcross16ConcurrentAsyncWalks() throws {
        let callers = 16
        let jobs = try (0..<callers).map { _ in try job() }
        tables.now = 5 * NSEC_PER_SEC
        let ready = DispatchGroup()
        let go = DispatchSemaphore(value: 0)
        let done = DispatchGroup()
        let completions = DispatchQueue(label: "com.iterm2.tests.walk-completions")
        for job in jobs {
            ready.enter()
            done.enter()
            Thread.detachNewThread {
                ready.leave()
                go.wait()
                iTermLSOF.asyncWorkingDirectoryOfForegroundShell(withRootPid: getpid(),
                                                                 foregroundProcessGroup: job,
                                                                 queue: completions) { _ in
                    done.leave()
                }
            }
        }
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success)
        for _ in jobs {
            go.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success, "Not every walk finished")
        XCTAssertEqual(try XCTUnwrap(recorder).results, Array(repeating: getpid(), count: callers))
        XCTAssertEqual(tables.reads, 1)
    }
}

// The walk queue's table reader and clock. A read returns the next scripted table (nil for a
// failure) or, with none left, a new read of the real table.
private final class ScriptedTables {
    private struct State {
        var now: UInt64 = 0
        var reads = 0
        var scripted = [Data?]()
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    var now: UInt64 {
        get { state.withLock { $0.now } }
        set { state.withLock { $0.now = newValue } }
    }

    var reads: Int {
        state.withLock { $0.reads }
    }

    func script(_ tables: [Data?]) {
        state.withLock { $0.scripted = tables }
    }

    func read() -> Data? {
        let next = state.withLock { (state: inout State) -> Data?? in
            state.reads += 1
            if state.scripted.isEmpty {
                return .none
            }
            return .some(state.scripted.removeFirst())
        }
        switch next {
        case .some(let table):
            return table
        case .none:
            return readProcessTable()
        }
    }
}

// Records what walks for this process's jobs find, while they run as usual.
private final class WalkRecorder {
    private let method: Method
    private let original: IMP
    private let finished = DispatchSemaphore(value: 0)
    private let recorded = OSAllocatedUnfairLock(initialState: [pid_t]())

    init() throws {
        method = try XCTUnwrap(class_getClassMethod(iTermLSOF.self, walkSelector))
        original = method_getImplementation(method)
        let originalWalk = unsafeBitCast(original, to: ForegroundShellWalk.self)
        let root = getpid()
        let finished = self.finished
        let recorded = self.recorded
        let walk: @convention(block) (AnyObject, pid_t, pid_t) -> pid_t = { _, rootPid, pgrp in
            let pid = originalWalk(iTermLSOF.self, walkSelector, rootPid, pgrp)
            if rootPid == root {
                recorded.withLock { $0.append(pid) }
                finished.signal()
            }
            return pid
        }
        method_setImplementation(method, imp_implementationWithBlock(walk))
    }

    func restore() {
        method_setImplementation(method, original)
    }

    var results: [pid_t] {
        recorded.withLock { $0 }
    }

    // Starts a walk for job and returns what it found.
    func walk(_ job: pid_t) throws -> pid_t {
        iTermLSOF.asyncWorkingDirectoryOfForegroundShell(withRootPid: getpid(),
                                                         foregroundProcessGroup: job,
                                                         queue: DispatchQueue.global()) { _ in }
        return try waitForWalk()
    }

    // Waits for the next walk for this process's jobs to finish and returns what it found.
    func waitForWalk() throws -> pid_t {
        XCTAssertEqual(finished.wait(timeout: .now() + 10), .success, "The walk didn't finish")
        return try XCTUnwrap(recorded.withLock { $0.last })
    }
}
