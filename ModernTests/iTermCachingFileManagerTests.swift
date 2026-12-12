//
//  iTermCachingFileManagerTests.swift
//  ModernTests
//
//  Characterization tests for iTermCachingFileManager, the NSFileManager
//  subclass that semantic history uses to check whether paths exist. It
//  remembers each answer of -fileExistsAtPath: until ten seconds of time
//  since boot have passed, in an NSCache of up to 1000 entries. Its callers
//  today are all on the main thread, but nothing in the class ties it to
//  one thread. The tests use fresh instances, except where the shared
//  instance itself is the subject, so they do not disturb what the app has
//  cached.
//  The clock (+[NSDate it_timeSinceBoot]) is replaced on the main thread,
//  where the tests run, so the expiry is tested without waiting.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

@objc private protocol iTermCachingFileManagerTestSelectors {
    @objc(cachingFileManager)
    func cachingFileManagerTest_cachingFileManager() -> AnyObject

    @objc(fileExistsAtPath:)
    func cachingFileManagerTest_fileExists(atPath path: String?) -> Bool

    @objc(fileExistsAtPathLocally:additionalNetworkPaths:allowNetworkMounts:)
    func cachingFileManagerTest_fileExistsAtPathLocally(_ path: String,
                                                        additionalNetworkPaths: [String],
                                                        allowNetworkMounts: Bool) -> Bool
}

final class iTermCachingFileManagerTests: XCTestCase {
    private let unitClassName = "iTermCachingFileManager"
    private var directory: URL?
    private var clock: FakeBootClock?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("iTermCachingFileManagerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url
        clock = try FakeBootClock()
    }

    override func tearDownWithError() throws {
        clock?.restore()
        clock = nil
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        try super.tearDownWithError()
    }

    private func unitClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    private func makeManager() throws -> FileManager {
        let cls = try XCTUnwrap(unitClass() as? FileManager.Type)
        return cls.init()
    }

    private func path(_ name: String) throws -> String {
        return try XCTUnwrap(directory).appendingPathComponent(name).path
    }

    private func createFile(_ path: String) {
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data("x".utf8)))
    }

    /// Sets the time since boot that the main thread sees.
    private func setNow(_ now: TimeInterval) throws {
        try XCTUnwrap(clock).now = now
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try unitClass()
        XCTAssertTrue(class_getSuperclass(cls) === FileManager.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try unitClass()
        let shared = try XCTUnwrap(class_getClassMethod(cls, NSSelectorFromString("cachingFileManager")))
        XCTAssertEqual(method_getTypeEncoding(shared).map { String(cString: $0) }, "@16@0:8")
        // The class implements -fileExistsAtPath: itself, and inherits the
        // variant that also reports whether the path is a directory. A class
        // implements a selector itself exactly when the runtime finds a
        // different method for it in the class than in its superclass.
        let superclass: AnyClass = try XCTUnwrap(class_getSuperclass(cls))
        for (name, isOwn) in [("fileExistsAtPath:", true), ("fileExistsAtPath:isDirectory:", false)] {
            let selector = NSSelectorFromString(name)
            XCTAssertEqual(class_getInstanceMethod(cls, selector) != class_getInstanceMethod(superclass, selector),
                           isOwn,
                           name)
        }
        let exists = try XCTUnwrap(class_getInstanceMethod(cls, NSSelectorFromString("fileExistsAtPath:")))
#if arch(arm64)
        XCTAssertEqual(method_getTypeEncoding(exists).map { String(cString: $0) }, "B24@0:8@16")
#else
        XCTAssertEqual(method_getTypeEncoding(exists).map { String(cString: $0) }, "c24@0:8@16")
#endif
    }

    // MARK: - The shared instance

    func testSharedInstanceIsOneObject() throws {
        let cls: AnyClass = try unitClass()
        let first = try XCTUnwrap((cls as AnyObject).cachingFileManagerTest_cachingFileManager?())
        let second = try XCTUnwrap((cls as AnyObject).cachingFileManagerTest_cachingFileManager?())
        XCTAssertTrue(first === second)
        XCTAssertTrue(type(of: first) === cls)
        XCTAssertFalse(first === FileManager.default)
    }

    // The shared instance is made once for the whole class hierarchy: a
    // subclass asked after the class itself gets the same object. The
    // subclass is made at run time, because the class cannot be named here.
    // Which receiver asks first decides the shared instance's class for the
    // rest of the process, so no test asks through a subclass first.
    func testSubclassGetsTheExistingSharedInstance() throws {
        let cls: AnyClass = try unitClass()
        let shared = try XCTUnwrap((cls as AnyObject).cachingFileManagerTest_cachingFileManager?())
        let subclassName = "iTermCachingFileManagerTestsSubclass"
        let subclass: AnyClass
        if let existing = NSClassFromString(subclassName) {
            subclass = existing
        } else {
            subclass = try XCTUnwrap(objc_allocateClassPair(cls, subclassName, 0))
            objc_registerClassPair(subclass)
        }
        let fromSubclass = try XCTUnwrap((subclass as AnyObject).cachingFileManagerTest_cachingFileManager?())
        XCTAssertTrue(fromSubclass === shared)
    }

    func testSharedInstanceAnswersForAnExistingFile() throws {
        let cls: AnyClass = try unitClass()
        let shared = try XCTUnwrap((cls as AnyObject).cachingFileManagerTest_cachingFileManager?() as? FileManager)
        let file = try path("shared")
        createFile(file)
        XCTAssertTrue(shared.fileExists(atPath: file))
    }

    // MARK: - fileExistsAtPath:

    func testExistingAndMissingPaths() throws {
        let manager = try makeManager()
        let file = try path("present")
        createFile(file)
        XCTAssertTrue(manager.fileExists(atPath: file))
        XCTAssertFalse(manager.fileExists(atPath: try path("absent")))
        XCTAssertTrue(manager.fileExists(atPath: try XCTUnwrap(directory).path))
    }

    // An answer that a file exists is still given at the last instant before
    // ten seconds have passed, after the file is gone.
    func testExistenceIsRememberedUntilTenSeconds() throws {
        let manager = try makeManager()
        let file = try path("removed")
        createFile(file)
        try setNow(1000)
        XCTAssertTrue(manager.fileExists(atPath: file))
        try FileManager.default.removeItem(atPath: file)
        try setNow(1010.0.nextDown)
        XCTAssertTrue(manager.fileExists(atPath: file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file))
    }

    // An answer that a file does not exist is remembered too.
    func testAbsenceIsRememberedUntilTenSeconds() throws {
        let manager = try makeManager()
        let file = try path("created-later")
        try setNow(1000)
        XCTAssertFalse(manager.fileExists(atPath: file))
        createFile(file)
        try setNow(1010.0.nextDown)
        XCTAssertFalse(manager.fileExists(atPath: file))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file))
    }

    // An answer expires when exactly ten seconds have passed: an entry is
    // valid only while the time is strictly less than its expiration.
    func testAnswerExpiresAtTenSeconds() throws {
        let manager = try makeManager()
        let file = try path("expires")
        try setNow(1000)
        XCTAssertFalse(manager.fileExists(atPath: file))
        createFile(file)
        try setNow(1010)
        XCTAssertTrue(manager.fileExists(atPath: file))
    }

    // Using a remembered answer does not extend its life: it expires ten
    // seconds after it was first found, however often it was used since.
    func testUsingAnAnswerDoesNotExtendIt() throws {
        let manager = try makeManager()
        let file = try path("not-extended")
        try setNow(1000)
        XCTAssertFalse(manager.fileExists(atPath: file))
        createFile(file)
        try setNow(1005)
        XCTAssertFalse(manager.fileExists(atPath: file))
        try setNow(1010)
        XCTAssertTrue(manager.fileExists(atPath: file))
    }

    // After an answer expires, the new answer is remembered for ten seconds
    // from the time it was found.
    func testNewAnswerIsRememberedAfterExpiry() throws {
        let manager = try makeManager()
        let file = try path("refreshed")
        try setNow(1000)
        XCTAssertFalse(manager.fileExists(atPath: file))
        createFile(file)
        try setNow(1012)
        XCTAssertTrue(manager.fileExists(atPath: file))
        try FileManager.default.removeItem(atPath: file)
        try setNow(1022.0.nextDown)
        XCTAssertTrue(manager.fileExists(atPath: file))
        try setNow(1022)
        XCTAssertFalse(manager.fileExists(atPath: file))
    }

    // The cache is an NSCache whose countLimit is 1000. Apple documents that
    // limit as not strict, but NSCache evicts an entry as soon as one over the
    // limit is added, so after 1001 different paths are asked about, at least
    // one answer has been dropped and is asked again. The clock does not
    // move, so no answer expires.
    func testCacheKeepsAtMostAThousandAnswers() throws {
        let manager = try makeManager()
        let paths = try (0...1000).map { try path("limit-\($0)") }
        for path in paths {
            XCTAssertFalse(manager.fileExists(atPath: path))
        }
        paths.forEach(createFile)
        let reasked = paths.filter { manager.fileExists(atPath: $0) }.count
        XCTAssertGreaterThan(reasked, 0)
    }

    // Each instance has its own cache.
    func testInstancesDoNotShareTheirCache() throws {
        let first = try makeManager()
        let file = try path("per-instance")
        XCTAssertFalse(first.fileExists(atPath: file))
        createFile(file)
        let second = try makeManager()
        XCTAssertTrue(second.fileExists(atPath: file))
        XCTAssertFalse(first.fileExists(atPath: file))
    }

    // The cache is keyed by the path string: another spelling of the same
    // file is asked again.
    func testCacheIsKeyedByThePathString() throws {
        let manager = try makeManager()
        let file = try path("spelling")
        XCTAssertFalse(manager.fileExists(atPath: file))
        createFile(file)
        let other = try XCTUnwrap(directory).path + "/./spelling"
        XCTAssertTrue(manager.fileExists(atPath: other))
    }

    // Only -fileExistsAtPath: is cached; the variant that also reports
    // whether the path is a directory asks the file system every time.
    func testIsDirectoryVariantIsNotCached() throws {
        let manager = try makeManager()
        let file = try path("not-cached")
        createFile(file)
        XCTAssertTrue(manager.fileExists(atPath: file))
        try FileManager.default.removeItem(atPath: file)
        var isDirectory: ObjCBool = false
        XCTAssertFalse(manager.fileExists(atPath: file, isDirectory: &isDirectory))
    }

    // A method of an NSFileManager category that sends -fileExistsAtPath:
    // to its receiver gets the remembered answer.
    func testCategorySendsReachTheCache() throws {
        let manager = try makeManager()
        let file = try path("category")
        XCTAssertFalse(manager.fileExists(atPath: file))
        createFile(file)
        let answer = try XCTUnwrap((manager as AnyObject).cachingFileManagerTest_fileExistsAtPathLocally?(
            file, additionalNetworkPaths: [], allowNetworkMounts: true))
        XCTAssertFalse(answer)
    }

    // A nil path, which an Objective-C caller can pass, is reported as not
    // existing and does not stop a later real answer from being found.
    func testNilPathDoesNotExist() throws {
        let manager = try makeManager()
        XCTAssertEqual((manager as AnyObject).cachingFileManagerTest_fileExists?(atPath: nil), false)
        XCTAssertEqual((manager as AnyObject).cachingFileManagerTest_fileExists?(atPath: nil), false)
        let file = try path("after-nil")
        createFile(file)
        XCTAssertTrue(manager.fileExists(atPath: file))
    }

    // Several threads may ask at once. No caller does so today, but the
    // class is safe from any thread, and every answer is right.
    func testConcurrentQueriesGiveTheRightAnswers() throws {
        let manager = try makeManager()
        let present = try path("concurrent-present")
        let absent = try path("concurrent-absent")
        createFile(present)
        let results = MutableAtomicObject([Bool](repeating: false, count: 200))
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            let answer = i.isMultiple(of: 2) ? manager.fileExists(atPath: present) : !manager.fileExists(atPath: absent)
            results.mutableAccess { $0[i] = answer }
        }
        XCTAssertTrue(results.access { $0.allSatisfy { $0 } })
    }
}

/// Replaces +[NSDate it_timeSinceBoot] until restore() is called. The main
/// thread sees `now`; other threads keep the real clock, so code elsewhere in
/// the test host is not affected.
private final class FakeBootClock {
    private let lock = NSLock()
    private var storedNow: TimeInterval = 1000
    private var restorer: (() -> Void)?

    var now: TimeInterval {
        get { lock.withLock { storedNow } }
        set { lock.withLock { storedNow = newValue } }
    }

    init() throws {
        let method = try XCTUnwrap(class_getClassMethod(NSDate.self, NSSelectorFromString("it_timeSinceBoot")))
        // The block holds this object weakly. The test's tearDown calls
        // restore(), which puts the original implementation back, before it
        // releases this object. Other threads get the real time since boot,
        // computed the way +it_timeSinceBoot computes it.
        let replacement: @convention(block) (AnyObject) -> TimeInterval = { [weak self] _ in
            guard let self, Thread.isMainThread else {
                return NSDate.it_timeInterval(forAbsoluteTime: mach_absolute_time())
            }
            return self.now
        }
        let previous = method_setImplementation(method, imp_implementationWithBlock(replacement))
        restorer = {
            method_setImplementation(method, previous)
        }
    }

    func restore() {
        restorer?()
        restorer = nil
    }
}
