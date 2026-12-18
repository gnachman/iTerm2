//
//  KittyGraphicsParsingTests.swift
//  ModernTests
//
//  How kitty 0.51.1 reads the control data of a graphics command, how it answers a transmission
//  that cannot be loaded, and how it routes the chunks of a chunked upload. kitty's parser
//  (parse-graphics-command.h) accepts only one-character keys from a fixed set, each followed by
//  "=" and a value: a flag key takes one allowed character, an unsigned key takes one to ten
//  digits worth at most 4294967295, and a signed key (z, H, V) takes the same after an optional
//  "-", kept as a 32-bit value that wraps. Values are separated by "," and the payload follows
//  the first ";". Anything else makes kitty drop the whole command without a reply. The replies
//  to transmissions that fail are kitty's codes and texts from graphics.c and its PNG reader.
//  While a direct upload is in progress, every direct transmission is one of its chunks: only
//  its m key, its payload and a nonzero q are used.
//

import XCTest
import AppKit
import zlib
@testable import iTerm2SharedARC

final class KittyGraphicsParsingTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        var cursorMoves = 0
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return VT100GridAbsCoord(x: 0, y: 0)
        }
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {
            cursorMoves += 1
        }
        func kittyImageControllerCellSize() -> NSSize {
            return NSSize(width: 10, height: 20)
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return 0
        }
    }

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()

    private func makeController() -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    // Sends a command as the terminal does: a command the parser refuses never reaches the
    // controller.
    private func send(_ controller: KittyImageController, _ apc: String) {
        if let command = KittyImageCommand(apc) {
            controller.execute(command: command)
        }
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    // A 64x64 red square encoded as PNG.
    private static let redPNGBase64 = "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeUlEQVR4nO3PQQkAMAzAwAqrfxUTMxF7HINABFzm7H7dcEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFj108cEE8uoIF1wAAAABJRU5ErkJggg=="
    private static let redPNG = Data(base64Encoded: redPNGBase64)!

    // The red PNG cut in two, each half base64 encoded on its own. The cut falls inside the
    // image data chunk.
    private var redPNGHalves: (String, String) {
        let middle = Self.redPNG.count / 2
        return (Self.redPNG.prefix(middle).base64EncodedString(),
                Self.redPNG.suffix(from: middle).base64EncodedString())
    }

    private static let truncatedText = "EBADPNG:PNG data is truncated: not enough bytes to satisfy read request"

    // Asks whether image `id` exists by putting it, and returns the reply.
    private func probe(_ controller: KittyImageController, _ delegate: Delegate, id: UInt32) -> String? {
        delegate.reports = []
        send(controller, "a=p,i=\(id),C=1")
        let result = delegate.reports.last
        delegate.reports = []
        return result
    }

    private func notFound(_ id: UInt32) -> String {
        return reply("i=\(id);ENOENT:Put command refers to non-existent image with id: \(id) and number: 0")
    }

    private func notLoaded(_ id: UInt32) -> String {
        return reply("i=\(id);ENOENT:Put command refers to image with id: \(id) that could not load its data")
    }

    private func zlibCompressed(_ data: Data) -> Data {
        var destinationLength = compressBound(uLong(data.count))
        var destination = Data(count: Int(destinationLength))
        let status = destination.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) -> Int32 in
            data.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Int32 in
                compress2(out.bindMemory(to: Bytef.self).baseAddress,
                          &destinationLength,
                          input.bindMemory(to: Bytef.self).baseAddress,
                          uLong(data.count),
                          Z_BEST_COMPRESSION)
            }
        }
        XCTAssertEqual(status, Z_OK)
        destination.count = Int(destinationLength)
        return destination
    }

    // MARK: - Malformed control data drops the whole command

    // kitty gives each of these no reply, stores nothing and moves nothing.
    func testMalformedControlDataIsDroppedSilently() {
        let png = Self.redPNGBase64
        let cases: [(String, UInt32)] = [
            ("a=T,i=3702,f=100,s=1x", 3702),
            ("a=T,i=3703,f=100,zz=1", 3703),
            ("a=T,i=3704,f=100,b=1", 3704),
            ("a=T,i=+3705,f=100", 3705),
            ("a=T,i=3707,f=100,", 3707),
            ("a=T,i=3708,f=100,q=abc", 3708),
            ("a=,i=3709,f=100", 3709),
            ("a=T,i=3710,f=100,C", 3710),
            ("a=T, i=3716,f=100", 3716),
            ("a=Z,i=3717,f=100", 3717),
            ("a=T,i=3718,f=100,t=x", 3718),
            ("a=T,i=3719,f=100,o=x", 3719),
            ("a=T,i=3720,f=100,c=1.5", 3720),
            ("a=T,i=3721,f=100,e=1", 3721),
            ("a=T,i=00000000001,f=100", 1),
        ]
        for (control, id) in cases {
            let (controller, delegate) = makeController()
            send(controller, control + ";" + png)
            XCTAssertEqual(delegate.reports, [], control)
            XCTAssertEqual(delegate.cursorMoves, 0, control)
            XCTAssertEqual(controller.draws().count, 0, control)
            XCTAssertEqual(probe(controller, delegate, id: id), notFound(id), control)
        }
    }

    // A value too large for its key's 32 bits drops the command, whatever the key. iTerm2 used
    // to read such a value as 0 and carry out the command.
    func testOutOfRangeValueDropsTheCommandForEveryNumericKey() {
        let png = Self.redPNGBase64
        for key in ["f", "m", "I", "p", "q", "w", "h", "x", "y", "v", "s", "S", "O", "c", "r",
                    "X", "Y", "C", "U", "P", "Q", "N", "z", "H", "V"] {
            let (controller, delegate) = makeController()
            let control = "a=T,i=7,f=100,\(key)=4294967296"
            send(controller, control + ";" + png)
            XCTAssertEqual(delegate.reports, [], control)
            XCTAssertEqual(controller.draws().count, 0, control)
            XCTAssertEqual(probe(controller, delegate, id: 7), notFound(7), control)
        }
    }

    // kitty drops these and so does not show an image without an id.
    func testBadImageIdsDoNotDisplayAnImageWithoutAnId() {
        for control in ["a=T,i=-1,f=100", "a=T,i=4294967296,f=100", "a=T, i=3716,f=100"] {
            let (controller, delegate) = makeController()
            send(controller, control + ";" + Self.redPNGBase64)
            XCTAssertEqual(controller.draws().count, 0, control)
            XCTAssertEqual(delegate.cursorMoves, 0, control)
        }
    }

    // A delete whose d key is unknown or empty is dropped: it deletes nothing.
    func testDeleteWithAnUnknownOrEmptyLetterDeletesNothing() {
        for control in ["a=d,d=k,i=1", "a=d,d=", "a=d,d=,i=1", "a=d,d=;"] {
            let (controller, delegate) = makeController()
            send(controller, "a=T,f=100,i=1,q=2;" + Self.redPNGBase64)
            send(controller, control)
            XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 0), control)
            XCTAssertEqual(probe(controller, delegate, id: 1), reply("i=1;OK"), control)
        }
    }

    // Guards: kitty accepts these, as iTerm2 did before.
    func testAcceptedEdgeValues() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=4294967295,f=100;" + Self.redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=4294967295;OK")])
        delegate.reports = []
        send(controller, "a=T,i=3714,i=3715,f=100;" + Self.redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=3715;OK")], "the last of two equal keys wins")
        XCTAssertEqual(probe(controller, delegate, id: 3714), notFound(3714))
        send(controller, "a=t,f=100,i=3730,q=2;" + Self.redPNGBase64)
        XCTAssertEqual(probe(controller, delegate, id: 3730), reply("i=3730;OK"))
        // A command ending in a comma with no payload ends in kitty's key state, which it accepts.
        send(controller, "a=p,i=3730,")
        XCTAssertEqual(delegate.reports, [reply("i=3730;OK")])
    }

    // MARK: - Signed keys

    private func displayKeys(_ control: String) -> KittyImageCommand.ImageDisplay? {
        guard let command = KittyImageCommand(control) else {
            return nil
        }
        if case .imageDisplay(let display) = command.category {
            return display
        }
        return nil
    }

    // kitty reads z, H and V as at most 4294967295 after an optional minus, keeps the low 32 bits
    // as a signed number and negates with wrap-around.
    func testSignedKeysWrapAsKittyDoes() {
        let expectations: [(String, Int32)] = [
            ("4294967295", -1),
            ("-2147483649", 2147483647),
            ("-4294967295", 1),
            ("-0", 0),
            ("2147483648", Int32.min),
            ("-2147483648", Int32.min),
            ("-5", -5),
        ]
        for (text, value) in expectations {
            XCTAssertEqual(displayKeys("a=p,i=1,z=\(text)")?.z, value, "z=\(text)")
            XCTAssertEqual(displayKeys("a=p,i=1,P=2,H=\(text)")?.H, value, "H=\(text)")
            XCTAssertEqual(displayKeys("a=p,i=1,P=2,V=\(text)")?.V, value, "V=\(text)")
        }
        XCTAssertNil(KittyImageCommand("a=p,i=1,z=-4294967296"))
        XCTAssertNil(KittyImageCommand("a=p,i=1,z=--1"))
        XCTAssertNil(KittyImageCommand("a=p,i=1,z=-"))
    }

    // z=4294967295 is -1 in kitty, which draws the image under the text.
    func testZIndexOutOfInt32RangeIsDrawnWithTheWrappedValue() {
        let (controller, _) = makeController()
        send(controller, "a=T,f=100,i=1,z=4294967295,q=2;" + Self.redPNGBase64)
        XCTAssertEqual(controller.draws().map(\.zIndex), [-1])
    }

    // MARK: - Exhaustive comparison with kitty's state machine

    private enum KeyKind {
        case flag(Set<UInt8>)
        case unsigned
        case signed
    }

    private static func ascii(_ string: String) -> Set<UInt8> {
        return Set(string.utf8)
    }

    // kitty's keys as gen/apc_parsers.py lists them.
    private static let keyKinds: [UInt8: KeyKind] = {
        var kinds = [UInt8: KeyKind]()
        kinds[UInt8(ascii: "a")] = .flag(ascii("Tacdfpqt"))
        kinds[UInt8(ascii: "d")] = .flag(ascii("ACFINPQRXYZacfinpqrxyz"))
        kinds[UInt8(ascii: "t")] = .flag(ascii("dfst"))
        kinds[UInt8(ascii: "o")] = .flag(ascii("z"))
        kinds[UInt8(ascii: "e")] = .flag(ascii("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"))
        for key in "fmiIpqwhxyvsSOcrXYCUPQN".utf8 {
            kinds[key] = .unsigned
        }
        for key in "zHV".utf8 {
            kinds[key] = .signed
        }
        return kinds
    }()

    // Whether kitty's parser accepts `bytes` (the APC after "G"), and if so the last value of
    // each key. Written from the state machine in kitty's parse-graphics-command.h.
    private static func kittyAccepts(_ bytes: [UInt8]) -> [UInt8: UInt64]? {
        if bytes.isEmpty {
            // kitty's dispatch_apc ignores an APC of fewer than two bytes, "G" included.
            return nil
        }
        var values = [UInt8: UInt64]()
        var pos = 0
        if bytes[0] == UInt8(ascii: ";") {
            return values
        }
        while true {
            // A key.
            guard pos < bytes.count else {
                return values
            }
            let key = bytes[pos]
            pos += 1
            guard let kind = keyKinds[key] else {
                return nil
            }
            guard pos < bytes.count, bytes[pos] == UInt8(ascii: "=") else {
                return nil
            }
            pos += 1
            guard pos < bytes.count else {
                return nil
            }
            switch kind {
            case .flag(let allowed):
                guard allowed.contains(bytes[pos]) else {
                    return nil
                }
                values[key] = UInt64(bytes[pos])
                pos += 1
            case .unsigned, .signed:
                if case .signed = kind, bytes[pos] == UInt8(ascii: "-") {
                    pos += 1
                }
                var digits = 0
                var value: UInt64 = 0
                while pos < bytes.count && digits < 10 && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
                    value = value * 10 + UInt64(bytes[pos] - 0x30)
                    pos += 1
                    digits += 1
                }
                guard digits > 0, value <= UInt64(UInt32.max) else {
                    return nil
                }
                values[key] = value
            }
            guard pos < bytes.count else {
                return values
            }
            let separator = bytes[pos]
            pos += 1
            if separator == UInt8(ascii: ";") {
                return values
            }
            guard separator == UInt8(ascii: ",") else {
                return nil
            }
        }
    }

    private func checkAgreement(_ input: String, file: StaticString = #filePath, line: UInt = #line) {
        let bytes = Array(input.utf8)
        // iTerm2 accepts every command kitty's grammar accepts, including the indexed formats
        // and animation commands with any X=, C= or s=, so that each gets kitty's reply.
        let expected = Self.kittyAccepts(bytes) != nil
        let actual = KittyImageCommand(input) != nil
        if expected != actual {
            XCTFail("accept/reject differs for \(bytes): expected \(expected)", file: file, line: line)
        }
    }

    // Every byte value inserted at and replaced into every position of short commands, plus long
    // digit strings and inputs made only of separators. None may crash, and each is accepted
    // exactly when kitty's state machine accepts it.
    func testParserAgreesWithKittysStateMachineOnEnumeratedInputs() {
        let seeds = ["a=T,i=1,f=100;AAAA", "a=d,d=a,z=-5", "a=p,i=3,p=4,H=-2,V=7", "i=1", ";", ",",
                     "a=f,i=1,X=1", "a=a,i=1,s=3", "a=c,i=1,C=1", "a=q,i=1,e=T,f=24", "f=8",
                     "z=-"]
        for seed in seeds {
            let bytes = Array(seed.utf8)
            for position in 0...bytes.count {
                for value in 0...255 {
                    var inserted = bytes
                    inserted.insert(UInt8(value), at: position)
                    checkAgreement(String(decoding: inserted, as: UTF8.self))
                    if position < bytes.count {
                        var replaced = bytes
                        replaced[position] = UInt8(value)
                        checkAgreement(String(decoding: replaced, as: UTF8.self))
                    }
                }
            }
        }
        for count in 0...30 {
            for digit in ["0", "9", "4"] {
                let digits = String(repeating: digit, count: count)
                for key in ["i", "z", "z=-", "s"] {
                    let control = key.hasSuffix("-") ? key + digits : key + "=" + digits
                    checkAgreement(control)
                    checkAgreement(control + ";AAAA")
                    checkAgreement(control + ",a=p")
                }
            }
        }
        for boundary in ["4294967295", "4294967296", "9999999999", "0000000000", "00000000000"] {
            checkAgreement("i=" + boundary)
            checkAgreement("z=-" + boundary)
        }
        for separators in ["", ",", ";", "=", ",,", ";;", ",;", ";,", "==", "=;", ",=", "a", "a=", "a=;"] {
            checkAgreement(separators)
            checkAgreement(String(repeating: separators, count: 100))
        }
    }

    // MARK: - Numeric flags

    func testNumericFlagsAreNumbers() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=3803,f=100,C=2;" + Self.redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=3803;OK")])
        XCTAssertEqual(delegate.cursorMoves, 1, "any C other than 1 moves the cursor")

        delegate.reports = []
        delegate.cursorMoves = 0
        send(controller, "a=T,i=3805,f=100,U=2,c=3,r=2;" + Self.redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=3805;OK")])
        XCTAssertEqual(delegate.cursorMoves, 0, "any nonzero U is a virtual placement")
        XCTAssertTrue(controller.hasPlacement(imageID: 3805, placementID: 0))
        XCTAssertEqual(controller.draws().first { $0.imageID == 3805 }?.virtual, true)

        delegate.reports = []
        send(controller, "a=T,i=3808,f=0,s=1,v=1;" + Data([1, 2, 3, 4]).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=3808;OK")], "f=0 is RGBA")

        delegate.reports = []
        let (first, second) = redPNGHalves
        send(controller, "a=T,i=3809,f=100,m=2;" + first)
        XCTAssertEqual(delegate.reports, [], "any nonzero m means more data follows")
        send(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=3809;OK")])
    }

    func testUnknownFormatIsAnsweredForTransmitAndQuery() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=3806,f=99;" + Self.redPNGBase64)
        send(controller, "a=q,i=3807,f=99,s=1,v=1;AAAA")
        XCTAssertEqual(delegate.reports, [reply("i=3806;EINVAL:Unknown image format: 99"),
                                          reply("i=3807;EINVAL:Unknown image format: 99")])
        XCTAssertEqual(delegate.cursorMoves, 0)
    }

    // MARK: - Error replies

    private struct ErrorCase {
        var control: String
        var payload: Data
        var expected: String?  // nil for OK
    }

    private static let gif = Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00,
                                   0x00, 0xff, 0x00, 0x00, 0xff, 0xff, 0xff, 0x2c, 0x00, 0x00, 0x00, 0x00,
                                   0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x02, 0x44, 0x01, 0x00, 0x3b])

    private var errorCases: [ErrorCase] {
        let zero4 = Data(count: 4)
        return [
            ErrorCase(control: "a=t,f=32,s=0,v=0", payload: zero4, expected: "EINVAL:Zero width/height not allowed"),
            ErrorCase(control: "a=t,f=32", payload: zero4, expected: "EINVAL:Zero width/height not allowed"),
            ErrorCase(control: "a=t,f=32,s=2,v=2", payload: Data(count: 12), expected: "ENODATA:Insufficient image data: 12 < 16"),
            ErrorCase(control: "a=t,f=32,s=2,v=2", payload: Data(count: 20), expected: nil),
            ErrorCase(control: "a=t,f=32,s=2,v=2,o=z", payload: Data("this is not zlib".utf8),
                      expected: "EINVAL:Failed to inflate image data with error: Z_DATA_ERROR"),
            ErrorCase(control: "a=t,f=32,s=2,v=2,o=z", payload: zlibCompressed(Data(count: 12)),
                      expected: "EINVAL:Image data size post inflation does not match expected size"),
            ErrorCase(control: "a=t,f=32,s=2,v=2,o=z", payload: zlibCompressed(Data(count: 20)),
                      expected: "EINVAL:Failed to inflate image data with error: Z_BUF_ERROR"),
            ErrorCase(control: "a=t,f=32,s=2,v=2,o=z", payload: zlibCompressed(Data(count: 16)), expected: nil),
            ErrorCase(control: "a=t,f=100", payload: Data("0123456789abcdef".utf8), expected: "EBADPNG:Not a PNG file"),
            ErrorCase(control: "a=t,f=100", payload: Self.redPNG.prefix(40), expected: Self.truncatedText),
            ErrorCase(control: "a=t,f=100", payload: Data(), expected: Self.truncatedText),
            ErrorCase(control: "a=t,f=24,s=10001,v=1", payload: Data(count: 30003),
                      expected: "EINVAL:Image too large, width or height greater than 10000"),
            ErrorCase(control: "a=t,f=24,s=10000,v=1", payload: Data(count: 30000), expected: nil),
            ErrorCase(control: "a=t,f=100", payload: Self.gif, expected: "EBADPNG:Not a PNG file"),
            ErrorCase(control: "a=t,f=100", payload: Data([0xff, 0xd8, 0xff, 0xe0]) + Data(count: 20),
                      expected: "EBADPNG:Not a PNG file"),
            ErrorCase(control: "a=T,f=100", payload: Data("\u{1b}Pq#0;2;100;0;0#0~~~~~~-~~~~~~\u{1b}\\".utf8),
                      expected: "EBADPNG:Not a PNG file"),
            ErrorCase(control: "a=q,f=32,s=0,v=0", payload: zero4, expected: "EINVAL:Zero width/height not allowed"),
            ErrorCase(control: "a=q,f=100", payload: Data("0123456789abcdef".utf8), expected: "EBADPNG:Not a PNG file"),
            ErrorCase(control: "a=q,f=24,s=10001,v=1", payload: Data(count: 30003),
                      expected: "EINVAL:Image too large, width or height greater than 10000"),
        ]
    }

    // Each reply byte for byte as kitty sends it, with q=0.
    func testErrorRepliesMatchKitty() {
        for (index, testCase) in errorCases.enumerated() {
            let (controller, delegate) = makeController()
            let id = 3901 + index
            send(controller, "\(testCase.control),i=\(id);" + testCase.payload.base64EncodedString())
            XCTAssertEqual(delegate.reports, [reply("i=\(id);" + (testCase.expected ?? "OK"))], testCase.control)
        }
        // A payload that is not base64 decodes to nothing, which is a truncated PNG.
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=100,i=3922;!!!!")
        XCTAssertEqual(delegate.reports, [reply("i=3922;" + Self.truncatedText)])
    }

    // q=1 asks for errors only and q=2 for no reply at all.
    func testErrorRepliesHonorTheQuietFlag() {
        for (index, testCase) in errorCases.enumerated() {
            let id = 3901 + index
            let payload = testCase.payload.base64EncodedString()
            let (controller, delegate) = makeController()
            send(controller, "\(testCase.control),i=\(id),q=1;" + payload)
            let expected = testCase.expected.map { [reply("i=\(id);" + $0)] } ?? []
            XCTAssertEqual(delegate.reports, expected, testCase.control)
            let (quietController, quietDelegate) = makeController()
            send(quietController, "\(testCase.control),i=\(id),q=2;" + payload)
            XCTAssertEqual(quietDelegate.reports, [], testCase.control)
        }
    }

    // Compressed raw pixels are inflated into a buffer of exactly the size the image needs. That
    // buffer is never larger than the limit on one transmission's data, so the largest RGBA image
    // (10000x10000, 400 MB) is refused before anything is inflated, while the largest RGB image
    // (300 MB) is inflated and found to hold too little data.
    func testCompressedRawImageAtTheLargestSize() {
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=32,s=10000,v=10000,o=z,i=1;" + zlibCompressed(Data(count: 16)).base64EncodedString())
        send(controller, "a=t,f=24,s=10000,v=10000,o=z,i=2;" + zlibCompressed(Data(count: 12)).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;ENOSPC:Image data exceeds the storage quota"),
                                          reply("i=2;EINVAL:Image data size post inflation does not match expected size")])
        let delegate2 = Delegate()
        delegates.append(delegate2)
        let small = KittyImageController(imageCacheBudget: 1000)
        small.delegate = delegate2
        send(small, "a=t,f=24,s=100,v=100,o=z,i=3;" + zlibCompressed(Data(count: 30000)).base64EncodedString())
        XCTAssertEqual(delegate2.reports, [reply("i=3;ENOSPC:Image data exceeds the storage quota")])
    }

    // kitty checks the size before it deletes the image a transmission replaces, so a
    // retransmission that is too large leaves the old image in place.
    func testTooLargeRetransmissionKeepsTheExistingImage() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,f=100,i=5,q=2;" + Self.redPNGBase64)
        send(controller, "a=t,f=24,i=5,s=10001,v=1;" + Data(count: 30003).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=5;EINVAL:Image too large, width or height greater than 10000")])
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(probe(controller, delegate, id: 5), reply("i=5;OK"))
    }

    // These errors come before any data is read, so kitty sends them even for a first chunk
    // (m=1) and loads nothing. The next chunk then begins a new transmission of its own, which
    // has no id and no size: kitty refuses it without a reply.
    func testErrorsBeforeTheDataAreSentForAFirstChunkAndTheNextChunkStartsAgain() {
        let cases = [
            ("a=t,f=99,i=40,m=1", "EINVAL:Unknown image format: 99"),
            ("a=t,f=32,i=40,m=1", "EINVAL:Zero width/height not allowed"),
            ("a=t,f=24,i=40,s=10001,v=1,m=1", "EINVAL:Image too large, width or height greater than 10000"),
        ]
        for (control, text) in cases {
            let (controller, delegate) = makeController()
            send(controller, control + ";AAAA")
            XCTAssertEqual(delegate.reports, [reply("i=40;" + text)], control)
            send(controller, "m=0;AAAA")
            XCTAssertEqual(delegate.reports, [reply("i=40;" + text)], control)
            XCTAssertEqual(probe(controller, delegate, id: 40), notFound(40), control)
        }
    }

    // kitty sends errors found before the image is created with the command's own keys, so a
    // transmission naming only a number gets a reply naming only the number. The image it created
    // under a new id is left without data.
    func testErrorBeforeTheDataNamesTheCommandsOwnNumber() {
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=32,I=7;AAAA")
        XCTAssertEqual(delegate.reports, [reply(",I=7;EINVAL:Zero width/height not allowed")])
        delegate.reports = []
        send(controller, "a=p,I=7")
        XCTAssertEqual(delegate.reports, [reply("i=1,I=7;ENOENT:Put command refers to image with id: 0 that could not load its data")])
    }

    // MARK: - PNG files kitty and ImageIO both load

    private func pngChunk(_ type: String, _ data: Data) -> Data {
        var chunk = Data()
        var length = UInt32(data.count).bigEndian
        chunk.append(Data(bytes: &length, count: 4))
        let typeAndData = Data(type.utf8) + data
        chunk.append(typeAndData)
        let crc = typeAndData.withUnsafeBytes { raw in
            UInt32(crc32(0, raw.bindMemory(to: Bytef.self).baseAddress, uInt(typeAndData.count)))
        }
        var crcBig = crc.bigEndian
        chunk.append(Data(bytes: &crcBig, count: 4))
        return chunk
    }

    // A 1x1 PNG. `pixel` is the one scan line's bytes after its filter byte. An interlaced 1x1
    // image has only its first pass, whose data is the same.
    private func onePixelPNG(bitDepth: UInt8,
                             colorType: UInt8,
                             interlaced: Bool = false,
                             pixel: [UInt8],
                             beforeData: Data = Data(),
                             afterData: Data = Data(),
                             withEnd: Bool = true) -> Data {
        var header = Data([0, 0, 0, 1, 0, 0, 0, 1])
        header.append(contentsOf: [bitDepth, colorType, 0, 0, interlaced ? 1 : 0])
        var png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        png.append(pngChunk("IHDR", header))
        png.append(beforeData)
        png.append(pngChunk("IDAT", zlibCompressed(Data([0] + pixel))))
        png.append(afterData)
        if withEnd {
            png.append(pngChunk("IEND", Data()))
        }
        return png
    }

    // Guard: the checks added before ImageIO decodes a PNG reject none of these.
    func testValidPNGVariantsAreAccepted() {
        let text = pngChunk("tEXt", Data("Comment\0hello".utf8))
        let animationControl = pngChunk("acTL", Data([0, 0, 0, 1, 0, 0, 0, 0]))
        // Sequence 0, a 1x1 frame at the origin, no delay, no disposal, no blending.
        let frameControl = pngChunk("fcTL", Data([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1]) + Data(count: 14))
        let variants: [(String, Data)] = [
            ("8-bit RGBA", onePixelPNG(bitDepth: 8, colorType: 6, pixel: [255, 0, 0, 255])),
            ("16-bit RGBA", onePixelPNG(bitDepth: 16, colorType: 6, pixel: [255, 255, 0, 0, 0, 0, 255, 255])),
            ("interlaced", onePixelPNG(bitDepth: 8, colorType: 2, interlaced: true, pixel: [0, 255, 0])),
            ("palette", onePixelPNG(bitDepth: 8, colorType: 3, pixel: [0],
                                    beforeData: pngChunk("PLTE", Data([0, 0, 255])))),
            ("gray", onePixelPNG(bitDepth: 8, colorType: 0, pixel: [128])),
            ("ancillary chunks", onePixelPNG(bitDepth: 8, colorType: 6, pixel: [1, 2, 3, 4],
                                             beforeData: text, afterData: text)),
            ("APNG", onePixelPNG(bitDepth: 8, colorType: 6, pixel: [1, 2, 3, 4],
                                 beforeData: animationControl + frameControl)),
            ("trailing bytes", onePixelPNG(bitDepth: 8, colorType: 6, pixel: [1, 2, 3, 4]) + Data("junk".utf8)),
        ]
        for (name, png) in variants {
            let (controller, delegate) = makeController()
            send(controller, "a=t,f=100,i=1;" + png.base64EncodedString())
            XCTAssertEqual(delegate.reports, [reply("i=1;OK")], name)
        }
    }

    // A chunk header that says the chunk has 100 bytes of data, followed by only 10 of them.
    private func cutShortChunk(_ type: String) -> Data {
        return Data([0, 0, 0, 100]) + Data(type.utf8) + Data(count: 10)
    }

    // libpng, kitty's PNG reader, stops reading the image data at the chunk in which the
    // compressed stream ends, so a PNG cut short in a later image data chunk loads in kitty. The
    // image is stored and can be put.
    func testPNGCutShortInAnImageDataChunkAfterTheStreamEndsLoads() {
        let png = onePixelPNG(bitDepth: 8, colorType: 6, pixel: [255, 0, 0, 255],
                              afterData: cutShortChunk("IDAT"), withEnd: false)
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=100,i=1;" + png.base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;OK")])
        send(controller, "a=p,i=1,q=2")
        XCTAssertEqual(controller.draws().count, 1)
    }

    // A guard: when the compressed stream goes on into the image data chunk that is cut short,
    // libpng needs that chunk, so the PNG is refused as truncated, as before.
    func testPNGCutShortInTheImageDataChunkWhereTheStreamEndsIsTruncated() {
        let compressed = zlibCompressed(Data([0, 255, 0, 0, 255]))
        let half = compressed.count / 2
        var png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        png.append(pngChunk("IHDR", Data([0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0])))
        png.append(pngChunk("IDAT", compressed.prefix(half)))
        png.append(pngChunk("IDAT", compressed.dropFirst(half)).dropLast(2))
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=100,i=1;" + png.base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;" + Self.truncatedText)])
    }

    // After the image is complete libpng goes on inflating until the compressed stream ends,
    // as long as each step gives more bytes, reading further image data chunks as it needs
    // them. Here the stream gives about 2000 bytes more than the 1x1 image needs inside the
    // first chunk and ends in a second chunk that is cut short, so libpng reads into it and the
    // PNG is refused as truncated.
    func testPNGWhoseStreamGoesOnIntoACutShortChunkAfterTheImageIsTruncated() {
        let compressed = zlibCompressed(Data([0, 255, 0, 0, 255]) + Data(count: 2000))
        var png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        png.append(pngChunk("IHDR", Data([0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0])))
        png.append(pngChunk("IDAT", compressed.dropLast(4)))
        png.append(pngChunk("IDAT", compressed.suffix(4)).dropLast(2))
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=100,i=1;" + png.base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;" + Self.truncatedText)])
    }

    // A compressed stream that ends before the image is complete makes libpng fail with "Not
    // enough image data", which kitty sends as its reply, even when a cut short image data chunk
    // follows.
    func testPNGWhoseStreamEndsBeforeTheImageIsCompleteIsRefused() {
        var png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        png.append(pngChunk("IHDR", Data([0, 0, 0, 2, 0, 0, 0, 2, 8, 6, 0, 0, 0])))
        png.append(pngChunk("IDAT", zlibCompressed(Data([0, 255, 0, 0, 255]))))
        png.append(cutShortChunk("IDAT"))
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=100,i=1;" + png.base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;EBADPNG:Not enough image data")])
    }

    // MARK: - Chunked uploads

    // kitty: while a direct upload is in progress, a final chunk naming another id completes the
    // first image and leaves the other id alone.
    func testFinalChunkNamingAnotherIdCompletesTheFirstImage() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGHalves
        send(controller, "a=t,i=2701,f=100,m=1;" + first)
        send(controller, "i=2702,m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=2701;OK")])
        XCTAssertEqual(probe(controller, delegate, id: 2701), reply("i=2701;OK"))
        XCTAssertEqual(probe(controller, delegate, id: 2702), notFound(2702))
    }

    // The action comes from the first chunk: a final a=T does not display an upload begun with a=t.
    func testFinalTransmitAndDisplayChunkDoesNotDisplayAnUploadBegunWithTransmit() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGHalves
        send(controller, "a=t,i=2703,f=100,m=1;" + first)
        send(controller, "a=T,m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=2703;OK")])
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertEqual(delegate.cursorMoves, 0)
    }

    // Guard: an upload begun with a=T is displayed whatever the last chunk's action.
    func testUploadBegunWithTransmitAndDisplayIsDisplayed() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGHalves
        send(controller, "a=T,i=2704,f=100,m=1;" + first)
        send(controller, "a=t,m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=2704;OK")])
        XCTAssertEqual(controller.draws().count, 1)
        XCTAssertEqual(delegate.cursorMoves, 1)
    }

    private func temporaryPNGFile() -> String {
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("kitty-parsing-\(UUID().uuidString).png")
        try! Self.redPNG.write(to: URL(fileURLWithPath: path))
        addTeardownBlock {
            try? FileManager.default.removeItem(atPath: path)
        }
        return path
    }

    // Guard: a file transmission is not a chunk. kitty abandons the upload, loads the file, and
    // treats the upload's last chunk as a new transmission with no id, which gets no reply.
    func testFileTransmissionDuringAnUploadAbandonsIt() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGHalves
        let path = Data(temporaryPNGFile().utf8).base64EncodedString()
        send(controller, "a=t,i=2705,f=100,m=1;" + first)
        send(controller, "a=t,i=2706,f=100,t=f;" + path)
        send(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=2706;OK")])
        XCTAssertEqual(probe(controller, delegate, id: 2705), notFound(2705))
        XCTAssertEqual(probe(controller, delegate, id: 2706), reply("i=2706;OK"))
    }

    // The same with the upload's own id: the file is loaded, not appended to the upload.
    func testFileTransmissionUnderTheUploadsIdAbandonsIt() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGHalves
        let path = Data(temporaryPNGFile().utf8).base64EncodedString()
        send(controller, "a=t,i=2710,f=100,m=1;" + first)
        send(controller, "a=t,i=2710,f=100,t=f;" + path)
        send(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=2710;OK")])
        XCTAssertEqual(probe(controller, delegate, id: 2710), reply("i=2710;OK"))
    }

    // kitty: a query in the middle of an upload is the upload's last chunk. Its reply names the
    // query's id and describes the upload's data with the query's payload appended; the upload is
    // lost.
    func testQueryDuringAnUploadIsItsLastChunk() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGHalves
        send(controller, "a=t,i=2707,f=100,m=1;" + first)
        send(controller, "a=q,i=2799,f=24,s=1,v=1;AAAA")
        XCTAssertEqual(delegate.reports, [reply("i=2799;" + Self.truncatedText)])
        delegate.reports = []
        send(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [])
        XCTAssertEqual(probe(controller, delegate, id: 2707), notFound(2707))
    }

    // MARK: - Images left without data

    // kitty creates the image when a transmission under a new id starts, so one that fails is
    // still there, without data, until the next transmission starts.
    func testFailedTransmissionUnderANewIdLeavesAnImageWithoutData() {
        let (controller, delegate) = makeController()
        send(controller, "a=t,f=100,i=3721,q=2;" + Data("0123456789abcdef".utf8).base64EncodedString())
        XCTAssertEqual(probe(controller, delegate, id: 3721), notLoaded(3721))
        send(controller, "a=t,f=100,i=3722,q=2;" + Self.redPNGBase64)
        XCTAssertEqual(probe(controller, delegate, id: 3721), notFound(3721))
    }

    func testUploadInProgressHasNoDataYet() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGHalves
        send(controller, "a=t,i=2401,f=100,m=1;" + first)
        XCTAssertEqual(probe(controller, delegate, id: 2401), notLoaded(2401))
        send(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=2401;OK")])
    }

    func testAbandonedUploadHasNoDataUntilTheNextTransmissionStarts() {
        let (controller, delegate) = makeController()
        let (first, _) = redPNGHalves
        send(controller, "a=t,i=2402,f=100,m=1;" + first)
        send(controller, "a=d,d=i,i=55")
        XCTAssertEqual(probe(controller, delegate, id: 2402), notLoaded(2402))
        send(controller, "a=t,f=100,i=2403,q=2;" + Self.redPNGBase64)
        XCTAssertEqual(probe(controller, delegate, id: 2402), notFound(2402))
    }

    // MARK: - Cell counts

    // A negative length needs no cells.
    func testNegativeLengthNeedsNoCells() {
        XCTAssertEqual(iTermKittyImageDraw.cells(-15, 10), 0)
    }

    // A negative length too large for a 64-bit integer must not trap when converted.
    func testHugeNegativeLengthNeedsNoCells() {
        XCTAssertEqual(iTermKittyImageDraw.cells(-1e300, 10), 0)
    }

    // MARK: - An escape sequence over the parser's limit

    private var session = FakeSession()

    private final class ReportingSession: FakeSession {
        var reports = [String]()
        override func screenSendReport(_ data: Data) {
            reports.append(String(decoding: data, as: UTF8.self))
        }
    }

    private func makeScreen(_ session: FakeSession) -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyGraphicsParsingTests"
        config.cellSize = NSSize(width: 7, height: 14)
        config.backingScaleFactor = 1
        config.maxScrollbackLines = 100
        config.unicodeVersion = 9
        config.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setConfig(config)
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(40, height: 10, mutableState: mutableState)
        })
        return screen
    }

    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
        screen.performBlock(joinedThreads: { _, _, _ in })
        screen.waitForQueuedTokensForTesting()
    }

    // iTerm2 reads at most 1 MiB of an APC. A longer one is not carried out and gets no reply;
    // the bytes after the limit are printed as text, as in kitty.
    func testAPCOverTheLimitIsNotExecuted() {
        let session = ReportingSession()
        self.session = session
        let screen = makeScreen(session)
        feed(screen, "\u{1b}_Ga=T,i=5001,f=100;" + String(repeating: "A", count: 1_200_000) + "\u{1b}\\")
        XCTAssertEqual(session.reports, [])
        var cursorY: Int32 = 0
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 0)
            cursorY = mutableState.cursorY
        })
        XCTAssertGreaterThan(cursorY, 1, "the rest of the payload is printed")
    }

    // The byte that takes an APC past the limit is not lost: it is printed with the bytes after
    // it, as kitty prints everything after its limit.
    func testByteCrossingTheLimitIsPrinted() {
        let session = ReportingSession()
        self.session = session
        let screen = makeScreen(session)
        let head = "Ga=t,i=8,f=24,s=1,v=1;"
        let apc = head + String(repeating: "A", count: 1_048_576 - head.utf8.count)
        feed(screen, "\u{1b}_" + apc + "XYZ\u{1b}\\")
        XCTAssertEqual(session.reports, [])
        let firstLine = screen.compactLineDump().components(separatedBy: "\n").first ?? ""
        XCTAssertTrue(firstLine.hasPrefix("XYZ."), firstLine)
    }

    // ESC ] is data inside an APC, but when an APC already holds 1 MiB the ESC is the byte that
    // takes it past the limit, so the ESC and the ] are both given back. They then begin an OSC,
    // which sets the title, and only the text after it is printed.
    func testOSCIntroducerCrossingTheLimitIsParsedAgain() {
        let session = ReportingSession()
        self.session = session
        let screen = makeScreen(session)
        let head = "Ga=t,i=8,f=24,s=1,v=1;"
        let apc = head + String(repeating: "A", count: 1_048_576 - head.utf8.count)
        feed(screen, "\u{1b}_" + apc + "\u{1b}]0;T\u{07}XYZ")
        XCTAssertEqual(session.reports, [])
        let firstLine = screen.compactLineDump().components(separatedBy: "\n").first ?? ""
        XCTAssertTrue(firstLine.hasPrefix("XYZ."), firstLine)
    }

    // ESC ] is kept or given back as a pair. With one byte of room left in the APC, the ESC would
    // fit but the ] would not, so both are given back and begin an OSC, which sets the title, and
    // only the text after it is printed.
    func testOSCIntroducerStraddlingTheLimitIsParsedAgain() {
        let session = ReportingSession()
        self.session = session
        let screen = makeScreen(session)
        let head = "Ga=t,i=8,f=24,s=1,v=1;"
        let apc = head + String(repeating: "A", count: 1_048_575 - head.utf8.count)
        feed(screen, "\u{1b}_" + apc + "\u{1b}]0;T\u{07}XYZ")
        XCTAssertEqual(session.reports, [])
        let firstLine = screen.compactLineDump().components(separatedBy: "\n").first ?? ""
        XCTAssertTrue(firstLine.hasPrefix("XYZ."), firstLine)
    }

    // Guard: an APC that reaches exactly 1 MiB with an ESC ] as its last two bytes is carried out.
    func testAPCEndingInOSCIntroducerAtExactlyTheLimitIsExecuted() {
        let session = ReportingSession()
        self.session = session
        let screen = makeScreen(session)
        let head = "Ga=t,i=7,f=24,s=1,v=1;AAAA"
        let apc = head + String(repeating: "=", count: 1_048_574 - head.utf8.count)
        feed(screen, "\u{1b}_" + apc + "\u{1b}]\u{1b}\\")
        XCTAssertEqual(session.reports, [reply("i=7;OK")])
    }

    // Guard: an APC of exactly 1 MiB is carried out.
    func testAPCOfExactlyTheLimitIsExecuted() {
        let session = ReportingSession()
        self.session = session
        let screen = makeScreen(session)
        let head = "Ga=t,i=7,f=24,s=1,v=1;AAAA"
        let apc = head + String(repeating: "=", count: 1_048_576 - head.utf8.count)
        feed(screen, "\u{1b}_" + apc + "\u{1b}\\")
        XCTAssertEqual(session.reports, [reply("i=7;OK")])
    }
}
