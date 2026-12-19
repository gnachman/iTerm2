//
//  KittyFeatureTableTests.swift
//  ModernTests
//
//  Keeps KittyGraphicsFeatures, the table a feature query (a=q with e=<action>) reports from, in
//  step with what KittyImageController really does. For every action, key and value the table
//  claims there is a check here that shows the controller honoring it, and a claim without a
//  check fails. For every key and value kitty 0.51.1 would report that the table leaves out,
//  there is a check that shows the controller not supporting it.
//

import XCTest
import AppKit
import zlib
@testable import iTerm2SharedARC

final class KittyFeatureTableTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        var cursor = VT100GridAbsCoord(x: 0, y: 0)
        var cursorMoves = 0
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return cursor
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
        // Index i is red i, green 255 - i, blue 7.
        func kittyImageControllerIndexedColorPalette() -> KittyIndexedColorPalette {
            return KittyIndexedColorPalette(rgb: (0..<256).flatMap { [UInt8($0), UInt8(255 - $0), 7] })
        }
    }

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()
    // This test's directory under the temporary directory. Its name holds the string
    // “tty-graphics-protocol”, which a temporary file's path must contain.
    private var directory = ""
    private var sharedMemoryNames = [String]()
    private var fileCount = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tty-graphics-protocol-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        directory = KittyImageController.resolvedFileTransmissionURL(url.path).path
    }

    override func tearDown() {
        for name in sharedMemoryNames {
            _ = shm_unlink(name)
        }
        if !directory.isEmpty {
            try? FileManager.default.removeItem(atPath: directory)
        }
        super.tearDown()
    }

    private func makeController() -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    // Sends the APC body `control`, followed by `payload` in base64 when it is given.
    private func send(_ controller: KittyImageController, _ control: String, _ payload: Data? = nil) {
        let apc = payload.map { control + ";" + $0.base64EncodedString() } ?? control
        guard let command = KittyImageCommand(apc) else {
            XCTFail("the parser refused \(apc)")
            return
        }
        controller.execute(command: command)
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    // MARK: - Data

    // `count` RGBA pixels of one color.
    private static func rgba(_ r: UInt8, _ g: UInt8, _ b: UInt8, count: Int) -> Data {
        return Data((0..<count).flatMap { _ in [r, g, b, 255] })
    }
    // A 2x2 image, blue, and one red.
    private static let blue = rgba(0, 0, 255, count: 4)
    private static let red = rgba(255, 0, 0, count: 4)
    // A 4x4 image, white.
    private static let white4x4 = rgba(255, 255, 255, count: 16)

    // A 64x64 red square encoded as PNG.
    private static let redPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeUlEQVR4nO3PQQkAMAzAwAqrfxUTMxF7HINABFzm7H7dcEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFj108cEE8uoIF1wAAAABJRU5ErkJggg==")!

    private static func zlibCompressed(_ data: Data) -> Data {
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

    // Writes `data` to a new file in this test's directory and returns its path, as the payload
    // of a file transmission names it. Each call makes a new file, because a temporary file is
    // deleted once it is read.
    private func file(_ data: Data) -> Data {
        fileCount += 1
        let path = (directory as NSString).appendingPathComponent("tty-graphics-protocol-\(fileCount)")
        XCTAssertNoThrow(try data.write(to: URL(fileURLWithPath: path)))
        return Data(path.utf8)
    }

    // Creates a shared memory object holding `data` and returns its name, as the payload of a
    // shared memory transmission names it. The object is unlinked when the test ends if the code
    // under test has not unlinked it.
    private func sharedMemory(_ data: Data) -> Data {
        let name = "/kft\(getpid())-\(sharedMemoryNames.count)"
        sharedMemoryNames.append(name)
        _ = shm_unlink(name)
        let fd = FileManager.default.it_shmOpen(name, oflag: O_CREAT | O_EXCL | O_RDWR, mode: 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else {
            return Data(name.utf8)
        }
        defer {
            close(fd)
        }
        XCTAssertEqual(ftruncate(fd, off_t(data.count)), 0)
        let pointer = mmap(nil, data.count, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0)
        XCTAssertNotEqual(pointer, MAP_FAILED)
        if let pointer, pointer != MAP_FAILED {
            data.withUnsafeBytes { bytes in
                pointer.copyMemory(from: bytes.baseAddress!, byteCount: data.count)
            }
            munmap(pointer, data.count)
        }
        return Data(name.utf8)
    }

    // The red, green, blue and alpha bytes of the top left pixel of the one image drawn, read
    // from the image's own pixel data.
    private func drawnColor(_ controller: KittyImageController) -> [Int]? {
        let draws = controller.draws()
        guard draws.count == 1,
              let image = draws.first?.image.images.firstObject as? NSImage,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgImage.bitsPerPixel == 32,
              let data = cgImage.dataProvider?.data as Data?,
              data.count >= 4 else {
            return nil
        }
        return [Int(data[0]), Int(data[1]), Int(data[2]), Int(data[3])]
    }

    // MARK: - The claims

    // Each action, key and value that the table claims, written as the action, a space and the
    // key, followed by "=" and the value for a flag or the format.
    private static var claims: [String] {
        var result = [String]()
        for action in "tTqpdfac" {
            for rule in KittyGraphicsFeatures.rules(forAction: action) ?? [] {
                switch rule {
                case .flag(let key, let values):
                    result += values.map { "\(action) \(key)=\($0)" }
                case .format(let formats):
                    result += formats.map { "\(action) f=\($0)" }
                case .unsigned(let key, _), .one(let key), .signed(let key):
                    result.append("\(action) \(key)")
                }
            }
        }
        return result
    }

    // The keys and values kitty's supported_keys_for_query reports for each action, in the same
    // notation, with each flag's values as kitty's parser allows them.
    private static var kittyReportable: [String] {
        let transmission = ["t=d", "t=f", "t=t", "t=s", "o=z", "f=8", "f=16", "f=24", "f=32", "f=100",
                            "s", "v", "S", "O", "N"]
        let placement = ["p", "x", "y", "w", "h", "X", "Y", "c", "r", "C", "U", "z", "P", "Q", "H", "V"]
        let deletion = "aAiInNpPqQrRxXyYzZcCfF".map { "d=\($0)" } + ["p", "x", "y", "z"]
        let frame = ["t=d", "t=f", "t=t", "t=s", "o=z", "f=24", "f=32", "f=100", "s", "v", "S", "O", "N",
                     "x", "y", "c", "r", "z", "X", "Y"]
        let control = ["s", "v", "r", "c", "z"]
        let composition = ["r", "c", "x", "y", "w", "h", "X", "Y", "C"]
        let byAction: [(Character, [String])] = [("t", transmission), ("q", transmission),
                                                 ("T", transmission + placement), ("p", placement),
                                                 ("d", deletion), ("f", frame), ("a", control),
                                                 ("c", composition)]
        return byAction.flatMap { action, keys in keys.map { "\(action) \($0)" } }
    }

    // What the table leaves out of kitty's report, each with the check that shows the controller
    // not supporting it.
    private var omissions: [String: () -> Void] {
        var result = [String: () -> Void]()
        for action in "tqT" {
            result["\(action) N"] = { [unowned self] in self.checkUsageHintHasNoEffect(action) }
        }
        result["f N"] = { [unowned self] in self.checkFrameUsageHintHasNoEffect() }
        return result
    }

    // The table claims nothing kitty would not report, and leaves out exactly the keys listed in
    // `omissions`, each of which is checked.
    func testTableLeavesOutOnlyWhatTheControllerDoesNotSupport() {
        let claims = Set(Self.claims)
        let kitty = Set(Self.kittyReportable)
        XCTAssertEqual(claims.subtracting(kitty), [], "claimed but kitty never reports these")
        let omitted = kitty.subtracting(claims)
        let checks = omissions
        XCTAssertEqual(omitted, Set(checks.keys), "left out of the table without a check, or checked but claimed")
        for key in omitted.sorted() {
            XCTContext.runActivity(named: key) { _ in
                checks[key]?()
            }
        }
    }

    // Every claim has a check, and every check passes.
    func testEveryClaimIsHonoredByTheController() {
        let checks = claimChecks
        for claim in Self.claims {
            XCTContext.runActivity(named: claim) { _ in
                guard let check = checks[claim] else {
                    XCTFail("no check shows the controller honoring \(claim)")
                    return
                }
                check()
            }
        }
        XCTAssertEqual(Set(checks.keys).subtracting(Self.claims), [], "checks for keys the table does not claim")
    }

    // MARK: - Checks of claims

    private var claimChecks: [String: () -> Void] {
        var result = [String: () -> Void]()
        for action in "tqT" {
            for (key, transmission) in transmissionChecks {
                result["\(action) \(key)"] = { [unowned self] in self.checkTransmission(action, transmission) }
            }
        }
        for action in "pT" {
            for (key, check) in placementChecks {
                result["\(action) \(key)"] = { [unowned self] in check(self, action) }
            }
        }
        for (key, check) in deletionChecks {
            result["d \(key)"] = { [unowned self] in check(self) }
        }
        // The indexed color formats are not claimed for frames.
        for (key, transmission) in transmissionChecks where key != "f=8" && key != "f=16" {
            result["f \(key)"] = { [unowned self] in self.checkFrameTransmission(transmission) }
        }
        for (key, check) in frameChecks {
            result["f \(key)"] = { [unowned self] in check(self) }
        }
        for (key, check) in controlChecks {
            result["a \(key)"] = { [unowned self] in check(self) }
        }
        for (key, check) in compositionChecks {
            result["c \(key)"] = { [unowned self] in check(self) }
        }
        return result
    }

    // A transmission that loads only because of the key it checks: `keys` and `payload` load an
    // image of `size` pixels whose top left pixel is `color`, and `contrastKeys` with
    // `contrastPayload`, which differ only in that key, are refused. The payloads are closures
    // because a temporary file and a shared memory object are removed once read.
    private struct Transmission {
        var keys: String
        var payload: (KittyFeatureTableTests) -> Data
        var size: NSSize
        var color: [Int]?
        var contrastKeys: String
        var contrastPayload: (KittyFeatureTableTests) -> Data
    }

    private var transmissionChecks: [String: Transmission] {
        let both = Self.blue + Self.red
        let white8x8 = Self.rgba(255, 255, 255, count: 64)
        return [
            "t=d": Transmission(keys: "f=32,s=2,v=2,t=d", payload: { _ in Self.blue },
                                size: NSSize(width: 2, height: 2), color: [0, 0, 255, 255],
                                contrastKeys: "f=32,s=2,v=2,t=f", contrastPayload: { _ in Self.blue }),
            // t=f reads only a whole PNG file.
            "t=f": Transmission(keys: "f=100,t=f", payload: { $0.file(Self.redPNG) },
                                size: NSSize(width: 64, height: 64), color: nil,
                                contrastKeys: "f=100,t=d", contrastPayload: { $0.file(Self.redPNG) }),
            "t=t": Transmission(keys: "f=32,s=8,v=8,t=t", payload: { $0.file(white8x8) },
                                size: NSSize(width: 8, height: 8), color: [255, 255, 255, 255],
                                contrastKeys: "f=32,s=8,v=8,t=d", contrastPayload: { $0.file(white8x8) }),
            "t=s": Transmission(keys: "f=32,s=8,v=8,t=s", payload: { $0.sharedMemory(white8x8) },
                                size: NSSize(width: 8, height: 8), color: [255, 255, 255, 255],
                                contrastKeys: "f=32,s=8,v=8,t=d", contrastPayload: { $0.sharedMemory(white8x8) }),
            "o=z": Transmission(keys: "f=32,s=8,v=8,o=z", payload: { _ in Self.zlibCompressed(white8x8) },
                                size: NSSize(width: 8, height: 8), color: [255, 255, 255, 255],
                                contrastKeys: "f=32,s=8,v=8", contrastPayload: { _ in Self.zlibCompressed(white8x8) }),
            "f=24": Transmission(keys: "f=24,s=2,v=2", payload: { _ in Data((0..<4).flatMap { _ in [255, 0, 0] as [UInt8] }) },
                                 size: NSSize(width: 2, height: 2), color: [255, 0, 0, 255],
                                 contrastKeys: "f=32,s=2,v=2",
                                 contrastPayload: { _ in Data((0..<4).flatMap { _ in [255, 0, 0] as [UInt8] }) }),
            "f=32": Transmission(keys: "f=32,s=1,v=1", payload: { _ in Data([10, 20, 30, 255]) },
                                 size: NSSize(width: 1, height: 1), color: [10, 20, 30, 255],
                                 contrastKeys: "f=100,s=1,v=1", contrastPayload: { _ in Data([10, 20, 30, 255]) }),
            "f=8": Transmission(keys: "f=8,s=2,v=2", payload: { _ in Data([1, 1, 1, 1]) },
                                size: NSSize(width: 2, height: 2), color: [1, 254, 7, 255],
                                contrastKeys: "f=16,s=2,v=2", contrastPayload: { _ in Data([1, 1, 1, 1]) }),
            "f=16": Transmission(keys: "f=16,s=2,v=2", payload: { _ in Data([1, 128, 1, 128, 1, 128, 1, 128]) },
                                 size: NSSize(width: 2, height: 2), color: [1, 254, 7, 128],
                                 contrastKeys: "f=24,s=2,v=2",
                                 contrastPayload: { _ in Data([1, 128, 1, 128, 1, 128, 1, 128]) }),
            "f=100": Transmission(keys: "f=100", payload: { _ in Self.redPNG },
                                  size: NSSize(width: 64, height: 64), color: nil,
                                  contrastKeys: "f=32,s=64,v=64", contrastPayload: { _ in Self.redPNG }),
            "s": Transmission(keys: "f=32,s=2,v=2", payload: { _ in Self.blue },
                              size: NSSize(width: 2, height: 2), color: [0, 0, 255, 255],
                              contrastKeys: "f=32,v=2", contrastPayload: { _ in Self.blue }),
            "v": Transmission(keys: "f=32,s=2,v=2", payload: { _ in Self.blue },
                              size: NSSize(width: 2, height: 2), color: [0, 0, 255, 255],
                              contrastKeys: "f=32,s=2", contrastPayload: { _ in Self.blue }),
            // S and O are shown with a temporary file: t=f refuses them.
            "S": Transmission(keys: "f=32,s=2,v=2,t=t,S=16", payload: { $0.file(both) },
                              size: NSSize(width: 2, height: 2), color: [0, 0, 255, 255],
                              contrastKeys: "f=32,s=2,v=2,t=t,S=15", contrastPayload: { $0.file(both) }),
            "O": Transmission(keys: "f=32,s=2,v=2,t=t,O=16", payload: { $0.file(both) },
                              size: NSSize(width: 2, height: 2), color: [255, 0, 0, 255],
                              contrastKeys: "f=32,s=2,v=2,t=t,O=17", contrastPayload: { $0.file(both) }),
        ]
    }

    // Sends the transmission with `action` and checks that it loads, and that its contrast is
    // refused. A query only replies; a=t is followed by a put, and a=T displays the image, so
    // that the image's size and color can be checked.
    private func checkTransmission(_ action: Character, _ transmission: Transmission) {
        let (controller, delegate) = makeController()
        let display = action == "T" ? ",C=1" : ""
        send(controller, "a=\(action),i=7\(display),\(transmission.keys)", transmission.payload(self))
        XCTAssertEqual(delegate.reports, [reply("i=7;OK")])
        if action == "t" {
            send(controller, "a=p,i=7,q=2")
        }
        if action != "q" {
            XCTAssertEqual(controller.draws().first?.image.size, transmission.size)
            if let color = transmission.color {
                XCTAssertEqual(drawnColor(controller), color)
            }
        }

        let (contrast, contrastDelegate) = makeController()
        send(contrast, "a=\(action),i=8\(display),\(transmission.contrastKeys)", transmission.contrastPayload(self))
        XCTAssertEqual(contrastDelegate.reports.count, 1)
        XCTAssertFalse(contrastDelegate.reports.first?.hasSuffix(";OK\u{1B}\\") ?? true,
                       "\(transmission.contrastKeys) is refused: \(contrastDelegate.reports)")
    }

    // `keys` preceded by a comma, or nothing when there are none.
    private static func more(_ keys: String) -> String {
        return keys.isEmpty ? "" : "," + keys
    }

    // Puts a 4x4 white image with `keys`: a=t then a=p for the action p, or a=T. The cursor is
    // at column 5, row 3, and cells are 10x20 pixels.
    private func place(_ action: Character, _ keys: String) -> (KittyImageController, Delegate) {
        let (controller, delegate) = makeController()
        delegate.cursor = VT100GridAbsCoord(x: 5, y: 3)
        if action == "p" {
            send(controller, "a=t,i=1,f=32,s=4,v=4,q=2", Self.white4x4)
            send(controller, "a=p,i=1,q=2\(Self.more(keys))")
        } else {
            send(controller, "a=T,i=1,f=32,s=4,v=4,q=2\(Self.more(keys))", Self.white4x4)
        }
        return (controller, delegate)
    }

    // Puts image 1 at column 5, row 3 with placement id 1, then makes a placement of a 4x4 image 2
    // with `keys` and the cursor at column 20, row 10. Returns the frame image 2 is drawn in, or
    // nil when it is not drawn.
    private func relativeFrame(_ action: Character, _ keys: String) -> NSRect? {
        let (controller, delegate) = makeController()
        delegate.cursor = VT100GridAbsCoord(x: 5, y: 3)
        send(controller, "a=T,i=1,p=1,f=32,s=4,v=4,q=2,C=1", Self.white4x4)
        delegate.cursor = VT100GridAbsCoord(x: 20, y: 10)
        if action == "p" {
            send(controller, "a=t,i=2,f=32,s=4,v=4,q=2", Self.white4x4)
            send(controller, "a=p,i=2,q=2\(Self.more(keys))")
        } else {
            send(controller, "a=T,i=2,f=32,s=4,v=4,q=2\(Self.more(keys))", Self.white4x4)
        }
        return controller.draws().first { $0.imageID == 2 }?.destinationFrame
    }

    private var placementChecks: [String: (KittyFeatureTableTests, Character) -> Void] {
        return [
            "p": { test, action in
                let (controller, _) = test.place(action, "p=7")
                XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 7))
            },
            "x": { test, action in
                let (controller, _) = test.place(action, "x=1")
                XCTAssertEqual(controller.draws().first?.sourceFrame, NSRect(x: 1, y: 0, width: 3, height: 4))
            },
            "y": { test, action in
                let (controller, _) = test.place(action, "y=1")
                XCTAssertEqual(controller.draws().first?.sourceFrame, NSRect(x: 0, y: 0, width: 4, height: 3))
            },
            "w": { test, action in
                let (controller, _) = test.place(action, "w=2")
                XCTAssertEqual(controller.draws().first?.sourceFrame, NSRect(x: 0, y: 0, width: 2, height: 4))
            },
            "h": { test, action in
                let (controller, _) = test.place(action, "h=2")
                XCTAssertEqual(controller.draws().first?.sourceFrame, NSRect(x: 0, y: 2, width: 4, height: 2))
            },
            "X": { test, action in
                let (controller, _) = test.place(action, "X=3")
                XCTAssertEqual(controller.draws().first?.destinationFrame, NSRect(x: 53, y: 60, width: 4, height: 4))
            },
            "Y": { test, action in
                let (controller, _) = test.place(action, "Y=3")
                XCTAssertEqual(controller.draws().first?.destinationFrame, NSRect(x: 50, y: 63, width: 4, height: 4))
            },
            "c": { test, action in
                let (controller, _) = test.place(action, "c=2")
                XCTAssertEqual(controller.draws().first?.destinationFrame, NSRect(x: 50, y: 60, width: 20, height: 20))
            },
            "r": { test, action in
                let (controller, _) = test.place(action, "r=2")
                XCTAssertEqual(controller.draws().first?.destinationFrame, NSRect(x: 50, y: 60, width: 40, height: 40))
            },
            "C": { test, action in
                let (_, moved) = test.place(action, "")
                XCTAssertEqual(moved.cursorMoves, 1)
                let (_, kept) = test.place(action, "C=1")
                XCTAssertEqual(kept.cursorMoves, 0)
            },
            "U": { test, action in
                let (controller, _) = test.place(action, "U=1")
                XCTAssertEqual(controller.draws().first?.virtual, true)
            },
            "z": { test, action in
                let (controller, _) = test.place(action, "z=-3")
                XCTAssertEqual(controller.draws().first?.zIndex, -3)
            },
            "P": { test, action in
                XCTAssertEqual(test.relativeFrame(action, ""), NSRect(x: 200, y: 200, width: 4, height: 4))
                XCTAssertEqual(test.relativeFrame(action, "P=1,Q=1"), NSRect(x: 50, y: 60, width: 4, height: 4))
            },
            "Q": { test, action in
                XCTAssertEqual(test.relativeFrame(action, "P=1,Q=1"), NSRect(x: 50, y: 60, width: 4, height: 4))
                XCTAssertNil(test.relativeFrame(action, "P=1,Q=2"), "Q names the parent's placement")
            },
            "H": { test, action in
                XCTAssertEqual(test.relativeFrame(action, "P=1,Q=1,H=2"), NSRect(x: 70, y: 60, width: 4, height: 4))
                XCTAssertEqual(test.relativeFrame(action, "P=1,Q=1,H=-2"), NSRect(x: 30, y: 60, width: 4, height: 4))
            },
            "V": { test, action in
                XCTAssertEqual(test.relativeFrame(action, "P=1,Q=1,V=3"), NSRect(x: 50, y: 120, width: 4, height: 4))
                XCTAssertEqual(test.relativeFrame(action, "P=1,Q=1,V=-1"), NSRect(x: 50, y: 40, width: 4, height: 4))
            },
        ]
    }

    // Image 1, with id 1 and placement id 1, is at column 0, row 0. Image 2, with id 2, number 5
    // and placement id 2, is at column 5, row 3 with z=-3; it has a second placement, id 3, at
    // column 20, row 10. Both images are 4x4 pixels, inside one cell. The cursor ends at column 5,
    // row 3.
    private func scene() -> (KittyImageController, Delegate) {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,p=1,f=32,s=4,v=4,q=2,C=1", Self.white4x4)
        delegate.cursor = VT100GridAbsCoord(x: 20, y: 10)
        send(controller, "a=T,i=2,I=0,p=3,f=32,s=4,v=4,q=2,C=1,z=-3", Self.white4x4)
        delegate.cursor = VT100GridAbsCoord(x: 5, y: 3)
        send(controller, "a=p,i=2,p=2,q=2,C=1,z=-3")
        return (controller, delegate)
    }

    // The scene with image 2 transmitted with number 5 instead of id 2. Its placements have no
    // placement ids, as for any image with no id.
    private func numberedScene() -> (KittyImageController, Delegate) {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,p=1,f=32,s=4,v=4,q=2,C=1", Self.white4x4)
        delegate.cursor = VT100GridAbsCoord(x: 5, y: 3)
        send(controller, "a=T,I=5,f=32,s=4,v=4,q=2,C=1,z=-3", Self.white4x4)
        return (controller, delegate)
    }

    // The placements left, as image id and placement id.
    private func remaining(_ controller: KittyImageController) -> Set<String> {
        var result = Set<String>()
        for (image, placement) in [(1, 1), (2, 2), (2, 3)]
        where controller.hasPlacement(imageID: UInt32(image), placementID: UInt32(placement)) {
            result.insert("\(image)/\(placement)")
        }
        return result
    }

    // Whether image `id` is still stored, from the reply to a put of it.
    private func imageExists(_ controller: KittyImageController, _ delegate: Delegate, _ id: Int) -> Bool {
        delegate.reports = []
        send(controller, "a=p,i=\(id),p=99")
        return delegate.reports == [reply("i=\(id),p=99;OK")]
    }

    // Deletes with `command` in the scene and checks the placements left and, for a lowercase
    // letter, that image 2 is kept, or, for an uppercase one, that it is freed.
    private func checkDeletion(_ command: String, leaves expected: Set<String>) {
        let (controller, delegate) = scene()
        send(controller, command)
        XCTAssertEqual(remaining(controller), expected, command)
        let letter = command.components(separatedBy: "d=").last?.first
        let uppercase = letter?.isUppercase ?? false
        XCTAssertEqual(imageExists(controller, delegate, 2), !uppercase || expected.contains { $0.hasPrefix("2/") }, command)
    }

    private var deletionChecks: [String: (KittyFeatureTableTests) -> Void] {
        var result = [String: (KittyFeatureTableTests) -> Void]()
        let byLetter: [Character: (String, Set<String>)] = [
            "a": ("", []),
            "i": (",i=2", ["1/1"]),
            "p": (",x=6,y=4", ["1/1", "2/3"]),
            "q": (",x=6,y=4,z=-3", ["1/1", "2/3"]),
            "r": (",x=2,y=2", ["1/1"]),
            "x": (",x=6", ["1/1", "2/3"]),
            "y": (",y=4", ["1/1", "2/3"]),
            "z": (",z=-3", ["1/1"]),
            "c": ("", ["1/1", "2/3"]),
        ]
        for (letter, (keys, leaves)) in byLetter {
            for variant in [letter, Character(letter.uppercased())] {
                result["d=\(variant)"] = { test in test.checkDeletion("a=d,d=\(variant)\(keys)", leaves: leaves) }
            }
        }
        for variant in ["n", "N"] {
            result["d=\(variant)"] = { test in
                let (controller, delegate) = test.numberedScene()
                XCTAssertEqual(controller.draws().count, 2)
                test.send(controller, "a=d,d=\(variant),I=5")
                XCTAssertEqual(controller.draws().map(\.imageID), [1])
                delegate.reports = []
                test.send(controller, "a=p,I=5")
                XCTAssertEqual(delegate.reports.first?.hasSuffix(";OK\u{1B}\\"), variant == "n", "d=\(variant) frees the image only when uppercase")
            }
        }
        result["d=f"] = { test in
            // d=f deletes a frame and keeps the image, even one with only its root frame.
            let (controller, delegate) = test.animatedImage()
            test.send(controller, "a=d,d=f,i=1")
            XCTAssertEqual(controller.frameCount(imageID: 1), 1)
            test.send(controller, "a=d,d=f,i=1")
            XCTAssertTrue(test.imageExists(controller, delegate, 1))
        }
        result["d=F"] = { test in
            // d=F deletes a frame, and frees an image that has only its root frame.
            let (controller, delegate) = test.animatedImage()
            test.send(controller, "a=d,d=F,i=1")
            XCTAssertEqual(controller.frameCount(imageID: 1), 1)
            XCTAssertTrue(test.imageExists(controller, delegate, 1))
            test.send(controller, "a=d,d=F,i=1")
            XCTAssertFalse(test.imageExists(controller, delegate, 1))
        }
        result["p"] = { test in
            test.checkDeletion("a=d,d=i,i=2,p=3", leaves: ["1/1", "2/2"])
        }
        result["x"] = { test in
            test.checkDeletion("a=d,d=p,x=6,y=4", leaves: ["1/1", "2/3"])
            test.checkDeletion("a=d,d=p,x=7,y=4", leaves: ["1/1", "2/2", "2/3"])
        }
        result["y"] = { test in
            test.checkDeletion("a=d,d=p,x=6,y=4", leaves: ["1/1", "2/3"])
            test.checkDeletion("a=d,d=p,x=6,y=5", leaves: ["1/1", "2/2", "2/3"])
        }
        result["z"] = { test in
            test.checkDeletion("a=d,d=z,z=-3", leaves: ["1/1"])
            test.checkDeletion("a=d,d=z,z=-4", leaves: ["1/1", "2/2", "2/3"])
        }
        return result
    }

    // MARK: - Checks of omissions

    // N=1 loads, displays and keeps an image exactly as no N does.
    private func checkUsageHintHasNoEffect(_ action: Character) {
        for hint in ["", ",N=1"] {
            let (controller, delegate) = makeController()
            let display = action == "T" ? ",C=1" : ""
            send(controller, "a=\(action),i=7,f=32,s=2,v=2\(display)\(hint)", Self.blue)
            XCTAssertEqual(delegate.reports, [reply("i=7;OK")], hint)
            XCTAssertEqual(controller.storedImageCount, action == "q" ? 0 : 1, hint)
            XCTAssertEqual(controller.draws().count, action == "T" ? 1 : 0, hint)
        }
    }

    // N=1 on a frame loads it exactly as no N does.
    private func checkFrameUsageHintHasNoEffect() {
        for hint in ["", ",N=1"] {
            let (controller, delegate) = animationRoot()
            send(controller, "a=f,i=1,f=32,s=2,v=2\(hint)", Self.blue)
            XCTAssertEqual(delegate.reports, [reply("i=1,r=2;OK")], hint)
            XCTAssertEqual(controller.frameCount(imageID: 1), 2, hint)
        }
    }

    // MARK: - Checks of animation

    // The red, green, blue and alpha bytes of the pixel at `x`, `y` (from the top left) of the
    // one image drawn.
    private func drawnColor(_ controller: KittyImageController, x: Int, y: Int) -> [Int]? {
        let draws = controller.draws()
        guard draws.count == 1,
              let image = draws.first?.image.images.firstObject as? NSImage,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgImage.bitsPerPixel == 32,
              let data = cgImage.dataProvider?.data as Data? else {
            return nil
        }
        let offset = y * cgImage.bytesPerRow + x * 4
        guard data.count >= offset + 4 else {
            return nil
        }
        return (0..<4).map { Int(data[offset + $0]) }
    }

    // Image 1, a 4x4 white square, placed at the top left, with no frames but its root.
    private func animationRoot() -> (KittyImageController, Delegate) {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white4x4)
        return (controller, delegate)
    }

    // Image 1 with a second frame, a 4x4 blue square.
    private func animatedImage() -> (KittyImageController, Delegate) {
        let (controller, delegate) = animationRoot()
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.rgba(0, 0, 255, count: 16))
        XCTAssertEqual(controller.frameCount(imageID: 1), 2)
        delegate.reports = []
        return (controller, delegate)
    }

    // Loads a frame with `keys` and payload into image 1 and makes it the current frame.
    private func frame(_ keys: String, _ payload: Data, root: Data = KittyFeatureTableTests.white4x4) -> KittyImageController {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", root)
        send(controller, "a=f,i=1,\(keys)", payload)
        XCTAssertEqual(delegate.reports.last?.hasSuffix(";OK\u{1B}\\"), true, "\(keys): \(delegate.reports)")
        send(controller, "a=a,i=1,c=\(controller.frameCount(imageID: 1))")
        return controller
    }

    // Sends the transmission as a frame of a 64x64 image and checks that it loads, with its pixels
    // at the frame's top left, and that its contrast is refused.
    private func checkFrameTransmission(_ transmission: Transmission) {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=7,f=32,s=64,v=64,q=2,C=1", Self.rgba(255, 255, 255, count: 64 * 64))
        send(controller, "a=f,i=7,\(transmission.keys)", transmission.payload(self))
        XCTAssertEqual(delegate.reports, [reply("i=7,r=2;OK")], transmission.keys)
        send(controller, "a=a,i=7,c=2")
        XCTAssertEqual(controller.currentFrameNumber(imageID: 7), 2)
        if let color = transmission.color {
            XCTAssertEqual(drawnColor(controller, x: 0, y: 0), color, transmission.keys)
        }

        delegate.reports = []
        send(controller, "a=f,i=7,\(transmission.contrastKeys)", transmission.contrastPayload(self))
        XCTAssertEqual(delegate.reports.count, 1)
        XCTAssertFalse(delegate.reports.first?.hasSuffix(";OK\u{1B}\\") ?? true,
                       "\(transmission.contrastKeys) is refused: \(delegate.reports)")
        XCTAssertEqual(controller.frameCount(imageID: 7), 2)
    }

    // Runs image 1's animation, placed at the top left, with a clock that the returned closure
    // moves to the time it is given, in milliseconds, returning the frame then shown.
    private func run(_ controller: KittyImageController) -> (Int) -> Int {
        var now: TimeInterval = 0
        controller.clock = { now }
        return { milliseconds in
            now = TimeInterval(milliseconds) / 1000
            var delay = Double.infinity
            _ = controller.advanceAnimations(from: 0, to: 100, drawsVirtualPlacements: true, secondsUntilNextFrame: &delay)
            return controller.currentFrameNumber(imageID: 1)
        }
    }

    private static let translucentBlue = Data([0, 0, 255, 128])

    private var frameChecks: [String: (KittyFeatureTableTests) -> Void] {
        let blue2x2 = Self.blue
        return [
            "x": { test in
                let controller = test.frame("f=32,s=2,v=2,x=2", blue2x2)
                XCTAssertEqual(test.drawnColor(controller, x: 2, y: 0), [0, 0, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 0), [0, 0, 0, 0])
            },
            "y": { test in
                let controller = test.frame("f=32,s=2,v=2,y=2", blue2x2)
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 2), [0, 0, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 0), [0, 0, 0, 0])
            },
            "c": { test in
                // Composed over the root frame, so the rest of the frame is white.
                let controller = test.frame("f=32,s=2,v=2,c=1", blue2x2)
                XCTAssertEqual(test.drawnColor(controller, x: 3, y: 3), [255, 255, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 0), [0, 0, 255, 255])
            },
            "r": { test in
                // r=1 edits the root frame instead of adding a frame.
                let controller = test.frame("f=32,s=2,v=2,r=1", blue2x2)
                XCTAssertEqual(controller.frameCount(imageID: 1), 1)
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 0), [0, 0, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 3, y: 3), [255, 255, 255, 255])
            },
            "z": { test in
                // Frame 2 shows for its gap: 200 ms with z=200, 40 ms without.
                for (keys, frameAt100) in [("z=200", 2), ("", 1)] {
                    let (controller, _) = test.animationRoot()
                    test.send(controller, "a=f,i=1,f=32,s=2,v=2,q=2\(Self.more(keys))", blue2x2)
                    let advance = test.run(controller)
                    test.send(controller, "a=a,i=1,r=1,z=50,s=3")
                    XCTAssertEqual(advance(50), 2, keys)
                    XCTAssertEqual(advance(100), frameAt100, keys)
                }
            },
            "X": { test in
                // X=1 replaces the background color under the frame instead of blending over it.
                let replaced = test.frame("f=32,s=1,v=1,X=1,Y=4278190335", Self.translucentBlue)
                XCTAssertEqual(test.drawnColor(replaced, x: 0, y: 0), [0, 0, 255, 128])
                let blended = test.frame("f=32,s=1,v=1,Y=4278190335", Self.translucentBlue)
                XCTAssertEqual(test.drawnColor(blended, x: 0, y: 0), [126, 0, 128, 255])
            },
            "Y": { test in
                // The background color, 0xff0000ff, fills what the frame does not cover.
                let controller = test.frame("f=32,s=2,v=2,Y=4278190335", blue2x2)
                XCTAssertEqual(test.drawnColor(controller, x: 3, y: 3), [255, 0, 0, 255])
            },
        ]
    }

    private var controlChecks: [String: (KittyFeatureTableTests) -> Void] {
        return [
            "s": { test in
                // s=3 runs the animation and s=1 stops it.
                for (state, frame) in [(3, 2), (1, 1)] {
                    let (controller, _) = test.animatedImage()
                    let advance = test.run(controller)
                    test.send(controller, "a=a,i=1,r=1,z=10,s=\(state)")
                    XCTAssertEqual(advance(15), frame, "s=\(state)")
                }
            },
            "v": { test in
                // v=2 plays the frames once and stops on the last; without v they loop.
                for (loops, frame) in [(",v=2", 2), ("", 1)] {
                    let (controller, _) = test.animatedImage()
                    let advance = test.run(controller)
                    test.send(controller, "a=a,i=1,r=1,z=10,s=3\(loops)")
                    XCTAssertEqual(advance(15), 2, loops)
                    XCTAssertEqual(advance(100), frame, loops)
                }
            },
            "r": { test in
                test.checkGapControl()
            },
            "z": { test in
                test.checkGapControl()
            },
            "c": { test in
                let (controller, _) = test.animatedImage()
                test.send(controller, "a=a,i=1,c=2")
                XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 2)
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 0), [0, 0, 255, 255])
            },
        ]
    }

    // r and z set the gap of the frame r names: frame 2 is shown for 500 ms instead of 40.
    private func checkGapControl() {
        for (keys, frameAt100) in [(",r=2,z=500", 2), ("", 1)] {
            let (controller, _) = animatedImage()
            let advance = run(controller)
            send(controller, "a=a,i=1,r=1,z=10,s=3\(keys)")
            XCTAssertEqual(advance(15), 2, keys)
            XCTAssertEqual(advance(100), frameAt100, keys)
        }
    }

    // Composes with `keys` from frame 2 onto the root frame of image 1 and returns the controller.
    // The root is white and frame 2 is `frame2`, a 4x4 image.
    private func composition(_ keys: String, frame2: Data) -> (KittyImageController, Delegate) {
        let (controller, delegate) = animationRoot()
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", frame2)
        delegate.reports = []
        send(controller, "a=c,i=1,\(keys)")
        return (controller, delegate)
    }

    private var compositionChecks: [String: (KittyFeatureTableTests) -> Void] {
        let blue = Self.rgba(0, 0, 255, count: 16)
        // Blue but for a red pixel at the top right.
        var blueWithRed = blue
        blueWithRed.replaceSubrange(12..<16, with: [255, 0, 0, 255])
        let translucent = Data((0..<16).flatMap { _ in [0, 0, 255, 128] as [UInt8] })
        func sourceAndDestination(_ test: KittyFeatureTableTests) {
            let (controller, delegate) = test.composition("r=2,c=1", frame2: blue)
            XCTAssertEqual(delegate.reports, [test.reply("i=1;OK")])
            XCTAssertEqual(test.drawnColor(controller, x: 3, y: 3), [0, 0, 255, 255])
            let (_, refused) = test.composition("r=3,c=1", frame2: blue)
            XCTAssertEqual(refused.reports, [test.reply("i=1;ENOENT:No source frame number 3 exists in image id: 1 ")])
        }
        return [
            "r": sourceAndDestination,
            "c": sourceAndDestination,
            "x": { test in
                let (controller, _) = test.composition("r=2,c=1,x=2,w=2,h=2", frame2: blue)
                XCTAssertEqual(test.drawnColor(controller, x: 2, y: 0), [0, 0, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 1, y: 0), [255, 255, 255, 255])
            },
            "y": { test in
                let (controller, _) = test.composition("r=2,c=1,y=2,w=2,h=2", frame2: blue)
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 2), [0, 0, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 1), [255, 255, 255, 255])
            },
            "w": { test in
                let (controller, _) = test.composition("r=2,c=1,w=1", frame2: blue)
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 3), [0, 0, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 1, y: 0), [255, 255, 255, 255])
            },
            "h": { test in
                let (controller, _) = test.composition("r=2,c=1,h=1", frame2: blue)
                XCTAssertEqual(test.drawnColor(controller, x: 3, y: 0), [0, 0, 255, 255])
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 1), [255, 255, 255, 255])
            },
            "X": { test in
                let (controller, _) = test.composition("r=2,c=1,X=3,w=1,h=1", frame2: blueWithRed)
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 0), [255, 0, 0, 255])
            },
            "Y": { test in
                var blueWithRedBelow = blue
                blueWithRedBelow.replaceSubrange(48..<52, with: [255, 0, 0, 255])
                let (controller, _) = test.composition("r=2,c=1,Y=3,w=1,h=1", frame2: blueWithRedBelow)
                XCTAssertEqual(test.drawnColor(controller, x: 0, y: 0), [255, 0, 0, 255])
            },
            "C": { test in
                let (replaced, _) = test.composition("r=2,c=1,C=1", frame2: translucent)
                XCTAssertEqual(test.drawnColor(replaced, x: 0, y: 0), [0, 0, 255, 128])
                let (blended, _) = test.composition("r=2,c=1", frame2: translucent)
                XCTAssertEqual(test.drawnColor(blended, x: 0, y: 0), [126, 126, 255, 255])
            },
        ]
    }
}
