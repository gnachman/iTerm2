//
//  PTYSessionSnoozeArrangementTests.swift
//  ModernTests
//
//  A session saves its snooze next to its status, so window restoration can
//  bring it back.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionSnoozeArrangementTests: XCTestCase {
    private let controller = SessionStatusController.instance
    private var session: PTYSession!

    override func setUp() {
        super.setUp()
        session = PTYSession(synthetic: false)!
        let update = VT100TabStatusUpdate()
        update.statusPresence = .set
        update.status = "Waiting"
        _ = session.tabStatus!.apply(update)
        XCTAssertNotNil(controller.statuses[session.guid], "precondition")
    }

    override func tearDown() {
        session.tabStatus?.clear()
        session = nil
        super.tearDown()
    }

    private func encode() -> [AnyHashable: Any] {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        session.encodeArrangement(withContents: true, encoder: encoder)
        return encoder.mutableDictionary as? [AnyHashable: Any] ?? [:]
    }

    func testSnoozeIsSavedWithStatus() {
        let deadline = Date().addingTimeInterval(60 * 60)
        controller.snooze(sessionIDs: [session.guid], until: deadline)
        let dict = encode()
        XCTAssertNotNil(dict["Tab Status"])
        let snooze = dict["Snooze"] as? NSDictionary
        XCTAssertEqual(snooze, controller.snoozeArrangement(sessionID: session.guid))
        XCTAssertEqual((snooze?["Deadline"] as? NSNumber)?.doubleValue,
                       deadline.timeIntervalSince1970)
    }

    func testAwakeSessionSavesNoSnooze() {
        XCTAssertNil(encode()["Snooze"])
    }
}
