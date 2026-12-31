//
//  iTermFindPasteboardTests.swift
//  ModernTests
//
//  Characterization tests for iTermFindPasteboard, which holds the search
//  query shared by iTerm2's find fields. When the advanced setting
//  synchronizeQueryWithFindPasteboard is on (its default), the query is read
//  from and written to the system find pasteboard, so that it is shared with
//  other apps; when it is off, the query is a value kept by the object. The
//  object also posts iTermSearchQueryDidChangeNotification, when asked to and
//  whenever a window becomes key, and lets an observer subscribe a block that
//  receives the current query with each post.
//
//  The tests make their own instances, apart from the shared one, so that
//  each starts with no kept value. The system find pasteboard is shared with
//  every app of the user, so every test saves its contents first and puts
//  them back afterwards, and the advanced setting is restored after each test
//  that sets it.
//

import XCTest
@testable import iTerm2SharedARC

// Methods of iTermFindPasteboard sent by selector through AnyObject, the way
// Objective-C sends them, so that the strings stay Foundation strings and a
// block's sender may be nil, as Objective-C passes it. The Swift names are
// unique to this file so that dynamic lookup finds only these declarations.
@objc private protocol FindPasteboardTestSelectors {
    @objc(addObserver:block:)
    func findPasteboardTest_addObserver(_ observer: Any,
                                        block: @escaping (AnyObject?, NSString?, Bool) -> Void)

    @objc(setStringValueUnconditionally:)
    func findPasteboardTest_setStringValueUnconditionally(_ stringValue: NSString?)

    @objc(stringValue)
    func findPasteboardTest_stringValue() -> NSString?
}

final class iTermFindPasteboardTests: XCTestCase {
    // The user defaults key of the advanced setting
    // synchronizeQueryWithFindPasteboard.
    private let synchronizeKey = "SynchronizeQueryWithFindPasteboard"

    // The longest query, in UTF-16 code units, that setStringValueIfAllowed:
    // accepts.
    private let maximumLength = 10 * 1024

    private var findPasteboard: NSPasteboard {
        NSPasteboard(name: .find)
    }

    private struct Delivery {
        var sender: AnyObject?
        var newValue: String
        var internallyGenerated: Bool
    }

    override func setUp() {
        super.setUp()
        let saved = savedFindPasteboardItems()
        addTeardownBlock { [findPasteboard] in
            findPasteboard.clearContents()
            if !saved.isEmpty {
                findPasteboard.writeObjects(saved)
            }
        }
    }

    // Copies of every item on the find pasteboard, with the data of each of
    // its types, which can be written back to restore its contents.
    private func savedFindPasteboardItems() -> [NSPasteboardItem] {
        return (findPasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    private func setSynchronized(_ value: Bool) {
        pinAdvancedSetting(synchronizeKey, to: value)
    }

    // Puts `string` on the find pasteboard as another app would.
    private func writeToFindPasteboard(_ string: String) {
        findPasteboard.clearContents()
        findPasteboard.setString(string, forType: .string)
    }

    private var findPasteboardString: String? {
        findPasteboard.string(forType: .string)
    }

    // Subscribes a block through `pasteboard` on behalf of `owner` and
    // returns a function that reads what the block has received so far.
    private func subscribe(_ pasteboard: iTermFindPasteboard,
                           owner: NSObject) -> () -> [Delivery] {
        var deliveries = [Delivery]()
        let sent: Void? = (pasteboard as AnyObject).findPasteboardTest_addObserver?(owner) { sender, newValue, internallyGenerated in
            // A nil value would fail the test here rather than read as empty.
            deliveries.append(Delivery(sender: sender,
                                       newValue: newValue.map { $0 as String } ?? "<nil>",
                                       internallyGenerated: internallyGenerated))
        }
        XCTAssertNotNil(sent)
        return { deliveries }
    }

    private func string(utf16Length length: Int) -> String {
        return String(repeating: "a", count: length)
    }

    // MARK: - The shared instance

    func testSharedInstanceIsAlwaysTheSameObject() {
        let first: AnyObject = iTermFindPasteboard.sharedInstance()
        let second: AnyObject = iTermFindPasteboard.sharedInstance()
        XCTAssertTrue(first === second)
        XCTAssertEqual(NSStringFromClass(type(of: first)), "iTermFindPasteboard")
    }

    // MARK: - Reading the query

    func testNewInstanceReadsEmptyStringWhenNotSynchronized() {
        setSynchronized(false)
        writeToFindPasteboard("from another app")
        XCTAssertEqual(iTermFindPasteboard().stringValue, "")
    }

    func testReadsFindPasteboardWhenSynchronized() {
        setSynchronized(true)
        let pasteboard = iTermFindPasteboard()
        writeToFindPasteboard("from another app")
        XCTAssertEqual(pasteboard.stringValue, "from another app")
    }

    func testReadsFindPasteboardWhenSettingIsAtItsDefault() {
        pinAdvancedSetting(synchronizeKey, to: nil)
        let pasteboard = iTermFindPasteboard()
        writeToFindPasteboard("default reads the pasteboard")
        XCTAssertEqual(pasteboard.stringValue, "default reads the pasteboard")
    }

    func testReadsEmptyStringWhenFindPasteboardHasNoString() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        setSynchronized(true)
        findPasteboard.clearContents()
        findPasteboard.setData(Data("<b>x</b>".utf8), forType: .html)
        XCTAssertEqual(pasteboard.stringValue, "")
    }

    func testKeptValueIsIgnoredWhenSynchronized() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        setSynchronized(true)
        writeToFindPasteboard("on the pasteboard")
        XCTAssertEqual(pasteboard.stringValue, "on the pasteboard")
    }

    // MARK: - setStringValueUnconditionally:

    func testSetUnconditionallyKeepsValueWithoutTouchingPasteboardWhenNotSynchronized() {
        setSynchronized(false)
        writeToFindPasteboard("untouched")
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        XCTAssertEqual(pasteboard.stringValue, "kept")
        XCTAssertEqual(findPasteboardString, "untouched")
    }

    func testSetUnconditionallyWritesPasteboardWhenSynchronized() {
        setSynchronized(true)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("written")
        XCTAssertEqual(findPasteboardString, "written")
        XCTAssertEqual(pasteboard.stringValue, "written")
        // The value is kept too, and is what is read once the setting is off.
        setSynchronized(false)
        XCTAssertEqual(pasteboard.stringValue, "written")
    }

    func testSetUnconditionallyReplacesOtherTypesOnPasteboard() {
        setSynchronized(true)
        findPasteboard.clearContents()
        findPasteboard.setData(Data("<b>x</b>".utf8), forType: .html)
        iTermFindPasteboard().setStringValueUnconditionally("plain")
        XCTAssertEqual(findPasteboardString, "plain")
        XCTAssertNil(findPasteboard.data(forType: .html))
    }

    func testSetUnconditionallyWithNilWritesEmptyStringWhenSynchronized() {
        setSynchronized(true)
        writeToFindPasteboard("old")
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally(nil)
        XCTAssertEqual(findPasteboardString, "")
        XCTAssertEqual(pasteboard.stringValue, "")
    }

    func testSetUnconditionallyWithNilClearsKeptValue() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        pasteboard.setStringValueUnconditionally(nil)
        XCTAssertEqual(pasteboard.stringValue, "")
    }

    func testSetUnconditionallyAcceptsLongStrings() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        let long = string(utf16Length: maximumLength + 1)
        pasteboard.setStringValueUnconditionally(long)
        XCTAssertEqual(pasteboard.stringValue, long)
    }

    // The UTF-16 code units of a Foundation string, read without bridging it.
    private func codeUnits(_ string: NSString) -> [unichar] {
        return (0..<string.length).map { string.character(at: $0) }
    }

    // A Foundation string longer than fifteen UTF-8 bytes, with a lone high
    // surrogate in the middle, given and read back from Objective-C.
    func testKeptValueKeepsLoneSurrogateInLongString() throws {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        let units = Array("abcdefghij".utf16) + [0xD800] + Array("klmnopqrst".utf16)
        // A Swift String cannot hold a lone surrogate, so %C puts the unit
        // straight into the Foundation string.
        let lone = NSString(format: "abcdefghij%Cklmnopqrst", 0xD800 as unichar)
        let sent: Void? = (pasteboard as AnyObject).findPasteboardTest_setStringValueUnconditionally?(lone)
        XCTAssertNotNil(sent)
        let read = try XCTUnwrap((pasteboard as AnyObject).findPasteboardTest_stringValue?())
        XCTAssertEqual(codeUnits(try XCTUnwrap(read)), units)
    }

    // MARK: - setStringValueIfAllowed:

    func testSetIfAllowedWritesPasteboardAndReturnsYesWhenSynchronized() {
        setSynchronized(true)
        let pasteboard = iTermFindPasteboard()
        XCTAssertTrue(pasteboard.setStringValueIfAllowed("allowed"))
        XCTAssertEqual(findPasteboardString, "allowed")
        setSynchronized(false)
        XCTAssertEqual(pasteboard.stringValue, "allowed")
    }

    func testSetIfAllowedKeepsValueAndReturnsNoWhenNotSynchronized() {
        setSynchronized(false)
        writeToFindPasteboard("untouched")
        let pasteboard = iTermFindPasteboard()
        XCTAssertFalse(pasteboard.setStringValueIfAllowed("kept"))
        XCTAssertEqual(pasteboard.stringValue, "kept")
        XCTAssertEqual(findPasteboardString, "untouched")
    }

    func testSetIfAllowedWithNilWritesEmptyStringWhenSynchronized() {
        setSynchronized(true)
        writeToFindPasteboard("old")
        let pasteboard = iTermFindPasteboard()
        XCTAssertTrue(pasteboard.setStringValueIfAllowed(nil))
        XCTAssertEqual(findPasteboardString, "")
    }

    func testSetIfAllowedWithNilClearsKeptValue() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        XCTAssertFalse(pasteboard.setStringValueIfAllowed(nil))
        XCTAssertEqual(pasteboard.stringValue, "")
    }

    func testSetIfAllowedAcceptsMaximumLength() {
        setSynchronized(true)
        let pasteboard = iTermFindPasteboard()
        let longest = string(utf16Length: maximumLength)
        XCTAssertTrue(pasteboard.setStringValueIfAllowed(longest))
        XCTAssertEqual(findPasteboardString, longest)
    }

    func testSetIfAllowedRefusesOneMoreThanMaximumLength() {
        setSynchronized(true)
        writeToFindPasteboard("untouched")
        let pasteboard = iTermFindPasteboard()
        XCTAssertFalse(pasteboard.setStringValueIfAllowed(string(utf16Length: maximumLength + 1)))
        XCTAssertEqual(findPasteboardString, "untouched")
    }

    func testSetIfAllowedRefusalLeavesKeptValue() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        XCTAssertFalse(pasteboard.setStringValueIfAllowed(string(utf16Length: maximumLength + 1)))
        XCTAssertEqual(pasteboard.stringValue, "kept")
        // A string of exactly the maximum length replaces the kept value.
        let longest = string(utf16Length: maximumLength)
        XCTAssertFalse(pasteboard.setStringValueIfAllowed(longest))
        XCTAssertEqual(pasteboard.stringValue, longest)
    }

    func testSetIfAllowedMeasuresLengthInUTF16CodeUnits() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        // Each of these characters is one grapheme cluster of two UTF-16
        // code units.
        let fits = String(repeating: "\u{1F600}", count: maximumLength / 2)
        let tooLong = String(repeating: "\u{1F600}", count: maximumLength / 2 + 1)
        XCTAssertEqual(fits.utf16.count, maximumLength)
        XCTAssertFalse(pasteboard.setStringValueIfAllowed(fits))
        XCTAssertEqual(pasteboard.stringValue, fits)
        XCTAssertFalse(pasteboard.setStringValueIfAllowed(tooLong))
        XCTAssertEqual(pasteboard.stringValue, fits)
    }

    // MARK: - clearContents

    func testClearContentsClearsKeptValueAndPasteboardWhenNotSynchronized() {
        setSynchronized(false)
        writeToFindPasteboard("on the pasteboard")
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        pasteboard.clearContents()
        XCTAssertEqual(pasteboard.stringValue, "")
        XCTAssertEqual(findPasteboard.types ?? [], [])
    }

    func testClearContentsClearsPasteboardWhenSynchronized() {
        setSynchronized(true)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("written")
        pasteboard.clearContents()
        XCTAssertEqual(findPasteboard.types ?? [], [])
        XCTAssertEqual(pasteboard.stringValue, "")
    }

    // MARK: - Notifications

    func testUpdateObserversDeliversSenderFlagAndCurrentValue() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("first")
        let owner = NSObject()
        let sender = NSObject()
        let deliveries = subscribe(pasteboard, owner: owner)

        pasteboard.updateObservers(sender, internallyGenerated: true)
        pasteboard.setStringValueUnconditionally("second")
        pasteboard.updateObservers(nil, internallyGenerated: false)

        let received = deliveries()
        XCTAssertEqual(received.count, 2)
        guard received.count == 2 else {
            return
        }
        XCTAssertTrue(received[0].sender === sender)
        XCTAssertEqual(received[0].newValue, "first")
        XCTAssertTrue(received[0].internallyGenerated)
        XCTAssertNil(received[1].sender)
        XCTAssertEqual(received[1].newValue, "second")
        XCTAssertFalse(received[1].internallyGenerated)
    }

    func testUpdateObserversPostsSearchQueryDidChangeNotification() {
        let pasteboard = iTermFindPasteboard()
        let owner = NSObject()
        let sender = NSObject()
        var received = [(AnyObject?, Bool)]()
        iTermSearchQueryDidChangeNotification.subscribe(owner) { sender, internallyGenerated in
            received.append((sender, internallyGenerated))
        }
        pasteboard.updateObservers(sender, internallyGenerated: true)
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received.first?.0 === sender)
        XCTAssertEqual(received.first?.1, true)
    }

    func testObserverBlockReceivesPostsMadeElsewhere() {
        setSynchronized(true)
        let pasteboard = iTermFindPasteboard()
        writeToFindPasteboard("pasteboard text")
        let owner = NSObject()
        let deliveries = subscribe(pasteboard, owner: owner)
        iTermSearchQueryDidChangeNotification.notification(sender: nil,
                                                          internallyGenerated: true).post()
        XCTAssertEqual(deliveries().count, 1)
        XCTAssertEqual(deliveries().first?.newValue, "pasteboard text")
        XCTAssertEqual(deliveries().first?.internallyGenerated, true)
    }

    func testObserverBlockIsNotCalledAfterThePasteboardObjectIsFreed() {
        let owner = NSObject()
        var calls = 0
        weak var weakPasteboard: iTermFindPasteboard?
        autoreleasepool {
            let pasteboard = iTermFindPasteboard()
            weakPasteboard = pasteboard
            let sent: Void? = (pasteboard as AnyObject).findPasteboardTest_addObserver?(owner) { _, _, _ in
                calls += 1
            }
            XCTAssertNotNil(sent)
        }
        XCTAssertNil(weakPasteboard)
        iTermSearchQueryDidChangeNotification.notification(sender: nil,
                                                          internallyGenerated: false).post()
        XCTAssertEqual(calls, 0)
    }

    func testWindowBecomingKeyPostsWithNoSenderAndNotInternallyGenerated() {
        setSynchronized(false)
        let pasteboard = iTermFindPasteboard()
        pasteboard.setStringValueUnconditionally("kept")
        let owner = NSObject()
        let deliveries = subscribe(pasteboard, owner: owner)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)

        // Every live instance, including the shared one, posts once, so at
        // least this test's instance has posted.
        let received = deliveries()
        XCTAssertGreaterThanOrEqual(received.count, 1)
        for delivery in received {
            XCTAssertNil(delivery.sender)
            XCTAssertEqual(delivery.newValue, "kept")
            XCTAssertFalse(delivery.internallyGenerated)
        }
    }

    func testWindowDidBecomeKeySelectorPostsOnce() {
        let pasteboard = iTermFindPasteboard()
        let owner = NSObject()
        let deliveries = subscribe(pasteboard, owner: owner)
        let selector = NSSelectorFromString("windowDidBecomeKey:")
        XCTAssertTrue(pasteboard.responds(to: selector))
        let notification = Notification(name: NSWindow.didBecomeKeyNotification)
        pasteboard.perform(selector, with: notification)
        XCTAssertEqual(deliveries().count, 1)
        XCTAssertNil(deliveries().first?.sender)
        XCTAssertEqual(deliveries().first?.internallyGenerated, false)
    }
}
