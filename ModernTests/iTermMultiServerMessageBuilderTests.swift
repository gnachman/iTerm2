//
//  iTermMultiServerMessageBuilderTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

/// Tests for iTermMultiServerMessageBuilder, which accumulates the bytes of one message read from an
/// iTermServer daemon socket in pieces, remembers a file descriptor that arrived with them, and makes an
/// iTermMultiServerMessage from both. A builder that is deallocated without having made its message closes
/// the descriptor, because nobody else will.
final class iTermMultiServerMessageBuilderTests: XCTestCase {
    // MARK: - Helpers

    /// Appends `bytes` to `builder`, passing exactly `length` bytes (all of them when `length` is nil).
    private func append(_ bytes: [UInt8], length: Int? = nil, to builder: iTermMultiServerMessageBuilder) {
        var copy = bytes
        // SWIFT-MIGRATION-SHIM: appendBytes:length: takes a pointer because its Objective-C caller passes one.
        copy.withUnsafeMutableBytes { buffer in
            // SWIFT-MIGRATION-SHIM: appendBytes:length: takes a pointer because its Objective-C caller passes one.
            guard let base = buffer.baseAddress else {
                XCTFail("Append needs at least one byte of storage")
                return
            }
            builder.appendBytes(base, length: length ?? buffer.count)
        }
    }

    /// The device and inode of an open descriptor, which say which file it refers to even if its number is
    /// later reused for another file.
    private struct FileIdentity: Equatable {
        var device: dev_t
        var inode: ino_t
    }

    private func identity(of fd: Int32) -> FileIdentity? {
        var info = stat()
        // SWIFT-MIGRATION-UNSAFE(system): fstat(2) fills a stat struct through a pointer.
        guard fstat(fd, &info) == 0 else {
            return nil
        }
        return FileIdentity(device: info.st_dev, inode: info.st_ino)
    }

    /// An open descriptor made by a test, with the identity of the file it refers to.
    private struct TestDescriptor {
        var fd: Int32
        var identity: FileIdentity
    }

    /// Makes a pipe and returns its read end, closing the write end. The caller owns the read end and gives it
    /// back with `closeIfStillOpen(_:)`.
    private func makeDescriptor() throws -> TestDescriptor {
        var ends: [Int32] = [-1, -1]
        // SWIFT-MIGRATION-UNSAFE(system): pipe(2) writes the two descriptors into a C array.
        guard pipe(&ends) == 0 else {
            throw XCTSkip("pipe() failed with errno \(errno)")
        }
        close(ends[1])
        let fileIdentity = try XCTUnwrap(identity(of: ends[0]))
        return TestDescriptor(fd: ends[0], identity: fileIdentity)
    }

    /// True when the descriptor still refers to the file it was made for. A descriptor that was closed either
    /// fails fstat or, if another thread reused its number in the meantime, refers to another file.
    private func isStillOpen(_ descriptor: TestDescriptor) -> Bool {
        return identity(of: descriptor.fd) == descriptor.identity
    }

    /// Closes the descriptor unless something already closed it, so that a number reused by another part of
    /// the test host is never closed by mistake.
    private func closeIfStillOpen(_ descriptor: TestDescriptor) {
        if isStillOpen(descriptor) {
            close(descriptor.fd)
        }
    }

    // MARK: - Length and data

    func testNewBuilderHasZeroLength() {
        let builder = iTermMultiServerMessageBuilder()
        XCTAssertEqual(builder.length, 0)
    }

    func testLengthIsTheTotalOfAllAppends() {
        let builder = iTermMultiServerMessageBuilder()
        append([1, 2, 3], to: builder)
        XCTAssertEqual(builder.length, 3)
        append([4, 5], to: builder)
        XCTAssertEqual(builder.length, 5)
    }

    func testAppendingZeroBytesChangesNothing() {
        let builder = iTermMultiServerMessageBuilder()
        append([9], length: 0, to: builder)
        XCTAssertEqual(builder.length, 0)
        XCTAssertEqual(builder.message.data as Data, Data())
    }

    func testAppendUsesOnlyTheGivenLength() {
        let builder = iTermMultiServerMessageBuilder()
        append([1, 2, 3, 4], length: 2, to: builder)
        XCTAssertEqual(builder.length, 2)
        XCTAssertEqual(builder.message.data as Data, Data([1, 2]))
    }

    func testMessageDataIsTheAppendedBytesInOrder() {
        let builder = iTermMultiServerMessageBuilder()
        append([1, 2, 3], to: builder)
        append([4, 5], to: builder)
        XCTAssertEqual(builder.message.data as Data, Data([1, 2, 3, 4, 5]))
    }

    func testMessageOfAnEmptyBuilderHasNoBytes() {
        let builder = iTermMultiServerMessageBuilder()
        XCTAssertEqual(builder.message.data.length, 0)
    }

    // MARK: - The message is made once

    func testMessageIsMadeOnceAndReturnedAgain() {
        let builder = iTermMultiServerMessageBuilder()
        append([1], to: builder)
        let first = builder.message
        let second = builder.message
        XCTAssertTrue(first === second)
    }

    func testBytesAppendedAfterTheMessageCountInLengthButNotInTheMessage() {
        let builder = iTermMultiServerMessageBuilder()
        append([1, 2], to: builder)
        let message = builder.message
        append([3], to: builder)
        XCTAssertEqual(builder.length, 3)
        XCTAssertTrue(builder.message === message)
        XCTAssertEqual(builder.message.data as Data, Data([1, 2]))
    }

    // MARK: - File descriptor

    func testMessageHasNoFileDescriptorWhenNoneWasSet() {
        let builder = iTermMultiServerMessageBuilder()
        append([1], to: builder)
        XCTAssertNil(builder.message.fileDescriptor)
    }

    func testMessageCarriesTheFileDescriptor() throws {
        let descriptor = try makeDescriptor()
        defer { closeIfStillOpen(descriptor) }
        let builder = iTermMultiServerMessageBuilder()
        builder.setFileDescriptor(descriptor.fd)
        XCTAssertEqual(builder.message.fileDescriptor?.int32Value, descriptor.fd)
    }

    func testANegativeFileDescriptorIsCarriedAsANumber() {
        // A descriptor of -1 that was set is not the same as none at all: the message gets the number.
        let builder = iTermMultiServerMessageBuilder()
        builder.setFileDescriptor(-1)
        XCTAssertEqual(builder.message.fileDescriptor, NSNumber(value: -1))
    }

    func testTheLastFileDescriptorSetIsTheOneCarried() throws {
        let first = try makeDescriptor()
        defer { closeIfStillOpen(first) }
        let second = try makeDescriptor()
        defer { closeIfStillOpen(second) }
        let builder = iTermMultiServerMessageBuilder()
        builder.setFileDescriptor(first.fd)
        builder.setFileDescriptor(second.fd)
        XCTAssertEqual(builder.message.fileDescriptor?.int32Value, second.fd)
    }

    // MARK: - Lifetime of the file descriptor

    func testDeallocClosesADescriptorWhoseMessageWasNeverMade() throws {
        let descriptor = try makeDescriptor()
        defer { closeIfStillOpen(descriptor) }
        autoreleasepool {
            let builder = iTermMultiServerMessageBuilder()
            append([1, 2], to: builder)
            builder.setFileDescriptor(descriptor.fd)
        }
        XCTAssertFalse(isStillOpen(descriptor))
    }

    func testDeallocClosesOnlyTheLastDescriptorSet() throws {
        let first = try makeDescriptor()
        defer { closeIfStillOpen(first) }
        let second = try makeDescriptor()
        defer { closeIfStillOpen(second) }
        autoreleasepool {
            let builder = iTermMultiServerMessageBuilder()
            builder.setFileDescriptor(first.fd)
            builder.setFileDescriptor(second.fd)
        }
        XCTAssertTrue(isStillOpen(first))
        XCTAssertFalse(isStillOpen(second))
    }

    func testDeallocLeavesTheDescriptorOpenOnceTheMessageWasMade() throws {
        let descriptor = try makeDescriptor()
        defer { closeIfStillOpen(descriptor) }
        var message: iTermMultiServerMessage?
        autoreleasepool {
            let builder = iTermMultiServerMessageBuilder()
            append([1], to: builder)
            builder.setFileDescriptor(descriptor.fd)
            message = builder.message
        }
        // The builder is gone and the message, which now owns the descriptor, is still alive.
        XCTAssertTrue(isStillOpen(descriptor))
        // Reading the descriptor from the message takes ownership of it, so the message does not close it
        // when it goes away and the deferred cleanup above does.
        XCTAssertEqual(message?.fileDescriptor?.int32Value, descriptor.fd)
        message = nil
        XCTAssertTrue(isStillOpen(descriptor))
    }
}
