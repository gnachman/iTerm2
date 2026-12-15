//
//  iTermRawKeyMapperTests.swift
//  iTerm2 ModernTests
//
//  Characterization tests for iTermRawKeyMapper, the key mapper used while raw key
//  reporting (DECSET 1337) is on. A key down or key up event is reported as
//  ESC ] 1337 ; d|u ; flags ; hex(characters) ; key code ; hex(characters ignoring
//  modifiers) BEL, and a flags-changed event as ESC ] 1337 ; f ; flags BEL. The flags
//  value is one more than a bit set: 1 left shift, 2 right shift, 4 left option,
//  8 right option, 16 left control, 32 right control, 64 left command, 128 right
//  command, 256 a repeated key.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermRawKeyMapperTests: XCTestCase {
    private var mapper: iTermRawKeyMapper!

    override func setUp() {
        super.setUp()
        mapper = iTermRawKeyMapper()
    }

    override func tearDown() {
        mapper = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func keyEvent(_ type: NSEvent.EventType = .keyDown,
                          characters: String = "a",
                          ignoringModifiers: String = "a",
                          modifiers: NSEvent.ModifierFlags = [],
                          isARepeat: Bool = false,
                          keyCode: UInt16 = 0) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: type,
                                              location: .zero,
                                              modifierFlags: modifiers,
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: characters,
                                              charactersIgnoringModifiers: ignoringModifiers,
                                              isARepeat: isARepeat,
                                              keyCode: keyCode))
    }

    private func flagsChangedEvent(_ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        return try keyEvent(.flagsChanged, characters: "", ignoringModifiers: "", modifiers: modifiers, keyCode: 56)
    }

    private func mouseEvent() throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                location: .zero,
                                                modifierFlags: [],
                                                timestamp: 0,
                                                windowNumber: 0,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: 1,
                                                pressure: 1))
    }

    private func report(_ fields: String) -> String {
        return "\u{1b}]1337;\(fields)\u{07}"
    }

    /// The flags field of a key down report for the letter a with the given modifiers.
    private func flagsField(_ modifiers: NSEvent.ModifierFlags) throws -> String? {
        let string = mapper.keyMapperString(forPreCocoaEvent: try keyEvent(modifiers: modifiers))
        let fields = string?.components(separatedBy: ";")
        return fields.flatMap { $0.count > 2 ? $0[2] : nil }
    }

    // MARK: - Key down and key up reports

    func testKeyDownWithNoModifiers() throws {
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: try keyEvent()),
                       report("d;1;61;0;61"))
    }

    func testKeyUpIsNamedU() throws {
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: try keyEvent(.keyUp)),
                       report("u;1;61;0;61"))
    }

    func testKeyCodeIsDecimal() throws {
        let event = try keyEvent(characters: "1", ignoringModifiers: "1", keyCode: 18)
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;1;31;18;31"))
    }

    func testCharactersAndCharactersIgnoringModifiersAreReportedSeparately() throws {
        let event = try keyEvent(characters: "A", ignoringModifiers: "a", modifiers: [.shift])
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;2;41;0;61"))
    }

    func testNonASCIICharactersAreLowercaseUTF8Hex() throws {
        let event = try keyEvent(characters: "é", ignoringModifiers: "é", keyCode: 14)
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;1;c3a9;14;c3a9"))
    }

    func testHexStopsAtTheFirstNUL() throws {
        let event = try keyEvent(characters: "a\u{0}b", ignoringModifiers: "a")
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;1;61;0;61"))
    }

    func testBytesBelow0x10HaveALeadingZero() throws {
        let event = try keyEvent(characters: "\u{1}", ignoringModifiers: "a", modifiers: [.control])
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;17;01;0;61"))
    }

    func testUnpairedSurrogateGivesEmptyHex() throws {
        // U+D83D is a high surrogate with no low surrogate after it.
        let unpaired = NSString(format: "%C%C", 0xD83D as unichar, 0x61 as unichar) as String
        let event = try keyEvent(characters: unpaired, ignoringModifiers: "a")
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;1;;0;61"))
    }

    func testFunctionKeyOmitsBothHexFields() throws {
        let event = try keyEvent(characters: "\u{F704}",
                                 ignoringModifiers: "\u{F704}",
                                 modifiers: [.function],
                                 keyCode: 122)
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;1;;122;"))
    }

    func testRepeatSetsBit256() throws {
        let event = try keyEvent(isARepeat: true)
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: event),
                       report("d;257;61;0;61"))
    }

    // MARK: - Modifiers

    func testLeftModifiers() throws {
        XCTAssertEqual(try flagsField([.shift]), "2")
        XCTAssertEqual(try flagsField([.option]), "5")
        XCTAssertEqual(try flagsField([.control]), "17")
        XCTAssertEqual(try flagsField([.command]), "65")
        XCTAssertEqual(try flagsField([.shift, .option, .control, .command]), "86")
    }

    func testRightModifiers() throws {
        XCTAssertEqual(try flagsField([.shift, .rightShift]), "3")
        XCTAssertEqual(try flagsField([.option, .rightOption]), "9")
        XCTAssertEqual(try flagsField([.control, .rightControl]), "33")
        XCTAssertEqual(try flagsField([.command, .rightCommand]), "129")
        XCTAssertEqual(try flagsField([.shift, .rightShift, .option, .rightOption,
                                       .control, .rightControl, .command, .rightCommand]),
                       "171")
    }

    func testLeftAndRightHeldTogetherReportOnlyRight() throws {
        XCTAssertEqual(try flagsField([.shift, .leftShift, .rightShift]), "3")
        XCTAssertEqual(try flagsField([.command, .leftCommand, .rightCommand]), "129")
    }

    func testRightDeviceBitWithoutTheModifierIsIgnored() throws {
        XCTAssertEqual(try flagsField([.rightShift, .rightOption, .rightControl, .rightCommand]), "1")
    }

    // MARK: - Flags changed

    func testFlagsChangedReportsOnlyTheFlags() throws {
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: try flagsChangedEvent([])),
                       report("f;1"))
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: try flagsChangedEvent([.shift, .rightShift])),
                       report("f;3"))
        XCTAssertEqual(mapper.keyMapperString(forPreCocoaEvent: try flagsChangedEvent([.control])),
                       report("f;17"))
    }

    // MARK: - Other events

    func testOtherEventTypesGiveNil() throws {
        let event = try mouseEvent()
        XCTAssertNil(mapper.keyMapperString(forPreCocoaEvent: event))
        XCTAssertNil(mapper.keyMapperData(forPostCocoaEvent: event))
        XCTAssertNil(mapper.keyMapperData(forKeyUp: event))
    }

    // MARK: - Data entry points

    func testPostCocoaDataIsTheReportInUTF8() throws {
        let event = try keyEvent(characters: "é", ignoringModifiers: "é", modifiers: [.option], keyCode: 14)
        XCTAssertEqual(mapper.keyMapperData(forPostCocoaEvent: event),
                       Data(report("d;5;c3a9;14;c3a9").utf8))
    }

    func testKeyUpDataIsTheReportInUTF8() throws {
        let event = try keyEvent(.keyUp, modifiers: [.control])
        XCTAssertEqual(mapper.keyMapperData(forKeyUp: event),
                       Data(report("u;17;61;0;61").utf8))
    }

    // MARK: - Fixed answers

    func testDoesNotWantKeyUp() {
        XCTAssertFalse(mapper.keyMapperWantsKeyUp)
    }

    func testNeverBypassesPreCocoa() throws {
        XCTAssertFalse(mapper.keyMapperShouldBypassPreCocoa(for: try keyEvent()))
    }

    func testAlwaysWantsKeyEquivalents() throws {
        XCTAssertTrue(mapper.keyMapperWantsKeyEquivalent(try keyEvent(modifiers: [.command])))
    }

    func testDictionaryValueIsEmpty() {
        XCTAssertEqual(mapper.keyMapperDictionaryValue() as NSDictionary, [:] as NSDictionary)
    }

    func testTransformedTextIsUnchanged() {
        XCTAssertEqual(mapper.transformedText(toInsert: "héllo"), "héllo")
    }

    func testDoesNotHandleBuckyBits() throws {
        XCTAssertFalse(mapper.shouldHandleBuckyBits())
        let event = try keyEvent()
        XCTAssertNil(mapper.handleKeyDown(withBuckyBits: event))
        XCTAssertNil(mapper.handleKeyUp(withBuckyBits: event))
        XCTAssertNil(mapper.handleFlagsChanged(withBuckyBits: try flagsChangedEvent([.shift])))
    }

    func testWouldReportControlReturn() {
        XCTAssertTrue(mapper.wouldReportControlReturn())
    }

    // MARK: - Runtime identity

    // PTYSession offers itself as the delegate only to a key mapper that responds to
    // setDelegate:, and this mapper has no delegate.
    func testHasNoSetDelegate() {
        XCTAssertFalse(mapper.responds(to: NSSelectorFromString("setDelegate:")))
    }

    // The keyboard handler's digest, which PTYSession compares once per refresh, holds
    // NSStringFromClass of the key mapper.
    func testRuntimeClassName() {
        XCTAssertEqual(NSStringFromClass(iTermRawKeyMapper.self), "iTermRawKeyMapper")
    }
}
