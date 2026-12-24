//
//  KittyGraphicsFileMediaTests.swift
//  ModernTests
//
//  How kitty 0.51.1 reads image data from a file (t=f), a temporary file (t=t) and a POSIX shared
//  memory object (t=s), as its graphics.c does in load_image_data and read_img_file. A file is
//  opened once, without blocking, and read only if the descriptor is a regular file. The S key
//  is the number of bytes to read and O the offset to read from; with no S the rest of the file
//  is read. The data read is then inflated when o=z and decoded, as direct data is. Every failure
//  to open or read gets the single reply “EBADF:Failed to read image file”, so the reply tells a
//  program nothing about files it may not be allowed to read. A temporary file is deleted after
//  it is opened, and a shared memory object is unlinked.
//
//  Unlike kitty, a file (t=f) is read only for a whole, uncompressed PNG (f=100, no o, S or O)
//  that begins with the PNG signature, and no medium but direct data is read in a session known
//  to be remote. Those options would otherwise let a program learn the size of any file or show
//  its bytes as pixels.
//
//  Every file these tests create is inside a directory of their own under the temporary
//  directory, and every shared memory object they create is unlinked when the test ends.
//

import XCTest
import AppKit
import zlib
@testable import iTerm2SharedARC

final class KittyGraphicsFileMediaTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        private let lock = NSLock()
        private var _reports = [String]()
        var reports: [String] {
            lock.lock()
            defer { lock.unlock() }
            return _reports
        }
        func kittyImageControllerReport(message: String) {
            lock.lock()
            _reports.append(message)
            lock.unlock()
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return VT100GridAbsCoord(x: 0, y: 0)
        }
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {}
        func kittyImageControllerCellSize() -> NSSize {
            return NSSize(width: 10, height: 20)
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return 0
        }
        var remote = false
        func kittyImageControllerSessionIsRemote() -> Bool {
            return remote
        }
    }

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()
    // This test's directory under the temporary directory. Its name holds the string
    // “tty-graphics-protocol”, which a temporary file's path must contain.
    private var directory = ""
    // A second directory of this test whose name lacks that string.
    private var plainDirectory = ""
    private var sharedMemoryNames = [String]()

    override func setUpWithError() throws {
        try super.setUpWithError()
        let temporary = FileManager.default.temporaryDirectory
        let magic = temporary.appendingPathComponent("tty-graphics-protocol-\(UUID().uuidString)")
        let plain = temporary.appendingPathComponent("kitty-file-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: magic, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: false)
        directory = KittyImageController.resolvedFileTransmissionURL(magic.path).path
        plainDirectory = KittyImageController.resolvedFileTransmissionURL(plain.path).path
    }

    override func tearDown() {
        for name in sharedMemoryNames {
            _ = shm_unlink(name)
        }
        for path in [directory, plainDirectory] where !path.isEmpty {
            try? FileManager.default.removeItem(atPath: path)
        }
        super.tearDown()
    }

    private func makeController(budget: Int? = nil) -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = budget.map { KittyImageController(imageCacheBudget: $0) } ?? KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    private func send(_ controller: KittyImageController, _ control: String, name: String) {
        let apc = control + ";" + Data(name.utf8).base64EncodedString()
        guard let command = KittyImageCommand(apc) else {
            XCTFail("the parser refused \(apc)")
            return
        }
        controller.execute(command: command)
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    private func readFailure(_ id: UInt32) -> String {
        return reply("i=\(id);EBADF:Failed to read image file")
    }

    @discardableResult
    private func writeFile(_ name: String, _ data: Data, in dir: String? = nil) -> String {
        let path = ((dir ?? directory) as NSString).appendingPathComponent(name)
        XCTAssertNoThrow(try data.write(to: URL(fileURLWithPath: path)))
        return path
    }

    // Creates a shared memory object holding `data` and returns its name. The object is unlinked
    // when the test ends if the code under test has not unlinked it.
    private func makeSharedMemory(_ data: Data) -> String {
        let name = "/kfm\(getpid())-\(sharedMemoryNames.count)"
        sharedMemoryNames.append(name)
        _ = shm_unlink(name)
        let fd = FileManager.default.it_shmOpen(name, oflag: O_CREAT | O_EXCL | O_RDWR, mode: 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else {
            return name
        }
        defer {
            close(fd)
        }
        XCTAssertEqual(ftruncate(fd, off_t(max(data.count, 1))), 0)
        if !data.isEmpty {
            let pointer = mmap(nil, data.count, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0)
            XCTAssertNotEqual(pointer, MAP_FAILED)
            if let pointer, pointer != MAP_FAILED {
                data.withUnsafeBytes { bytes in
                    pointer.copyMemory(from: bytes.baseAddress!, byteCount: data.count)
                }
                munmap(pointer, data.count)
            }
        }
        return name
    }

    private func sharedMemoryExists(_ name: String) -> Bool {
        let fd = FileManager.default.it_shmOpen(name, oflag: O_RDONLY, mode: 0)
        if fd >= 0 {
            close(fd)
            return true
        }
        return false
    }

    // Two by two RGBA pixels of one color.
    private static func pixels(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Data {
        return Data((0..<4).flatMap { _ in [r, g, b, 255] })
    }
    private static let blue = pixels(0, 0, 255)
    private static let red = pixels(255, 0, 0)

    // A 64x64 red square encoded as PNG.
    private static let redPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeUlEQVR4nO3PQQkAMAzAwAqrfxUTMxF7HINABFzm7H7dcEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFj108cEE8uoIF1wAAAABJRU5ErkJggg==")!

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

    // The red, green and blue bytes of the top left pixel of the one image drawn, read from the
    // image's own pixel data, so no color conversion changes them. The images these tests check
    // are made from raw RGBA pixels, which are kept as 32 bits per pixel in RGBA order.
    private func drawnColor(_ controller: KittyImageController,
                            file: StaticString = #filePath,
                            line: UInt = #line) -> [Int]? {
        let draws = controller.draws()
        XCTAssertEqual(draws.count, 1, "one image is drawn", file: file, line: line)
        guard let image = draws.first?.image.images.firstObject as? NSImage,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgImage.bitsPerPixel == 32,
              let data = cgImage.dataProvider?.data as Data?,
              data.count >= 3 else {
            XCTFail("the drawn image has no RGBA pixel data", file: file, line: line)
            return nil
        }
        return [Int(data[0]), Int(data[1]), Int(data[2])]
    }

    private static let redColor = [255, 0, 0]
    private static let blueColor = [0, 0, 255]

    // Runs `body` on another thread and waits for it, generously bounded. When the body has not
    // finished in time, `release` is called to unblock it, the wait continues until it finishes,
    // and the test fails. The thread runs at the waiter's quality of service.
    private func runBounded(_ what: String, release: () -> Void, _ body: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            body()
            done.signal()
        }
        thread.qualityOfService = Thread.current.qualityOfService
        thread.start()
        if done.wait(timeout: .now() + 20) == .timedOut {
            XCTFail("\(what) blocked")
            release()
            _ = done.wait(timeout: .now() + 60)
        }
    }

    // Opens a FIFO for writing and closes it at once, which ends the wait of a reader blocked in
    // opening it.
    private func releaseFIFO(_ path: String) {
        let fd = open(path, O_WRONLY | O_NONBLOCK)
        if fd >= 0 {
            close(fd)
        }
    }

    // MARK: - One reply for every failure to read

    // kitty answers every temporary file it cannot read with the same text: a missing file, a
    // directory, a file shorter than the image needs, a path outside the temporary directories and
    // a path without “tty-graphics-protocol”. A file it does not read is not deleted.
    func testTemporaryFileReadFailuresShareOneReply() throws {
        let missing = (directory as NSString).appendingPathComponent("missing")
        let subdirectory = (directory as NSString).appendingPathComponent("directory")
        try FileManager.default.createDirectory(atPath: subdirectory, withIntermediateDirectories: false)
        let short = writeFile("short", Data("abc".utf8))
        let plain = writeFile("plain.rgba", Self.red, in: plainDirectory)
        let outside = "/nonexistent-kitty-file-media-test/tty-graphics-protocol-image"
        for (index, path) in [missing, subdirectory, short, plain, outside].enumerated() {
            let (controller, delegate) = makeController()
            let id = UInt32(701 + index)
            send(controller, "a=q,i=\(id),t=t,f=32,s=2,v=2", name: path)
            XCTAssertEqual(delegate.reports, [readFailure(id)], path)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: subdirectory), "a directory is not deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: plain), "a file without the magic string is not deleted")
    }

    func testMissingSharedMemoryObjectGetsTheReadFailure() {
        let (controller, delegate) = makeController()
        send(controller, "a=q,i=721,t=s,f=32,s=2,v=2", name: "/kfm-missing-\(getpid())")
        XCTAssertEqual(delegate.reports, [readFailure(721)])
    }

    // Data read from a temporary file or a shared memory object that is not a valid image gets
    // the reply direct data would get.
    func testTemporaryFileAndSharedMemoryAnswerBadDataAsKitty() {
        let text = Data("0123456789abcdef".utf8)
        let notZlib = Data("this is not zlib".utf8)
        do {
            let (controller, delegate) = makeController()
            send(controller, "a=q,i=704,t=t,f=100", name: writeFile("tty-graphics-protocol-text", text))
            send(controller, "a=q,i=705,t=s,f=100", name: makeSharedMemory(text))
            XCTAssertEqual(delegate.reports, [reply("i=704;EBADPNG:Not a PNG file"),
                                              reply("i=705;EBADPNG:Not a PNG file")])
        }
        do {
            let (controller, delegate) = makeController()
            send(controller, "a=q,i=706,t=t,f=32,s=2,v=2,o=z", name: writeFile("tty-graphics-protocol-z", notZlib))
            send(controller, "a=q,i=707,t=s,f=32,s=2,v=2,o=z", name: makeSharedMemory(notZlib))
            let inflateError = "EINVAL:Failed to inflate image data with error: Z_DATA_ERROR"
            XCTAssertEqual(delegate.reports, [reply("i=706;" + inflateError), reply("i=707;" + inflateError)])
        }
    }

    // A file named by t=f may lie anywhere outside the deny list, so a reply telling bad data
    // from a missing file would tell a program that the file exists and can be read. kitty
    // answers bad data with the decoder's error; iTerm2 answers every failure after the path is
    // accepted with the one read failure, including compressed data that does not inflate.
    func testFileTransmissionAnswersBadDataWithTheReadFailure() {
        let (controller, delegate) = makeController()
        send(controller, "a=q,i=714,t=f,f=100", name: writeFile("text", Data("0123456789abcdef".utf8)))
        send(controller, "a=q,i=715,t=f,f=32,s=2,v=2,o=z", name: writeFile("z", Data("this is not zlib".utf8)))
        send(controller, "a=q,i=716,t=f,f=32,s=2,v=2", name: writeFile("short", Data("abc".utf8)))
        XCTAssertEqual(delegate.reports, [readFailure(714), readFailure(715), readFailure(716)])
    }

    // MARK: - S and O

    // The file holds a blue image followed by a red one. O=16,S=16 reads the red one, as kitty
    // does, from a temporary file and a shared memory object.
    func testOffsetAndSizeSelectThePartRead() {
        let both = Self.blue + Self.red
        let names = [("t", writeFile("tty-graphics-protocol-both", both)),
                     ("s", makeSharedMemory(both))]
        for (index, (medium, name)) in names.enumerated() {
            let (controller, delegate) = makeController()
            let id = 2802 + index
            send(controller, "a=T,i=\(id),f=32,s=2,v=2,t=\(medium),O=16,S=16,C=1,c=1,r=1", name: name)
            XCTAssertEqual(delegate.reports, [reply("i=\(id);OK")], medium)
            XCTAssertEqual(drawnColor(controller), Self.redColor, medium)
        }
    }

    // Guard: S alone reads from the start of the file.
    func testSizeAloneReadsFromTheStart() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=2805,f=32,s=2,v=2,t=t,S=16,C=1,c=1,r=1",
             name: writeFile("tty-graphics-protocol-both", Self.blue + Self.red))
        XCTAssertEqual(delegate.reports, [reply("i=2805;OK")])
        XCTAssertEqual(drawnColor(controller), Self.blueColor)
    }

    // A PNG 100 bytes into a file loads with O=100 and S set to its length from a temporary file
    // and a shared memory object.
    func testPNGAtAnOffsetLoads() {
        let file = Data(repeating: UInt8(ascii: "x"), count: 100) + Self.redPNG + Data(repeating: UInt8(ascii: "y"), count: 50)
        let names = [("t", writeFile("tty-graphics-protocol-png", file)),
                     ("s", makeSharedMemory(file))]
        for (index, (medium, name)) in names.enumerated() {
            let (controller, delegate) = makeController()
            let id = 2806 + index * 10
            send(controller, "a=q,i=\(id),f=100,t=\(medium),O=100,S=\(Self.redPNG.count)", name: name)
            XCTAssertEqual(delegate.reports, [reply("i=\(id);OK")], medium)
        }
    }

    // Too little data after the offset, or a size smaller than the image needs, is a read
    // failure, whatever the numbers, including the largest values the keys can hold. On macOS a
    // shared memory object's size is a whole number of pages, so its offsets past the end are
    // counted from the page size.
    func testOffsetAndSizeThatLeaveTooLittleDataAreReadFailures() {
        let both = Self.blue + Self.red
        let common = ["O=4294967295", "S=8", "O=16,S=8", "O=4294967295,S=4294967295"]
        let page = Int(getpagesize())
        let fileCases = ["O=24", "O=32"] + common
        let sharedMemoryCases = ["O=\(page - 8)", "O=\(page)", "O=\(page - 8),S=16"] + common
        let names = [("f", writeFile("both", both)),
                     ("t", ""),
                     ("s", "")]
        for (medium, fixedName) in names {
            let cases = medium == "s" ? sharedMemoryCases : fileCases
            for (index, keys) in cases.enumerated() {
                let name: String
                switch medium {
                case "t":
                    name = writeFile("tty-graphics-protocol-both-\(index)", both)
                case "s":
                    name = makeSharedMemory(both)
                default:
                    name = fixedName
                }
                let (controller, delegate) = makeController()
                send(controller, "a=q,i=9,f=32,s=2,v=2,t=\(medium),\(keys)", name: name)
                XCTAssertEqual(delegate.reports, [readFailure(9)], medium + " " + keys)
            }
        }
    }

    // A size larger than what follows the offset reads to the end.
    func testSizeLargerThanTheRestReadsToTheEnd() {
        let both = Self.blue + Self.red
        let names = [("t", writeFile("tty-graphics-protocol-both", both)),
                     ("s", makeSharedMemory(both))]
        for (medium, name) in names {
            let (controller, delegate) = makeController()
            send(controller, "a=T,i=7,f=32,s=2,v=2,t=\(medium),O=16,S=4294967295,C=1,c=1,r=1", name: name)
            XCTAssertEqual(delegate.reports, [reply("i=7;OK")], medium)
            XCTAssertEqual(drawnColor(controller), Self.redColor, medium)
        }
    }

    // MARK: - o=z

    // Compressed data from a temporary file or a shared memory object is inflated before it is
    // used. A file (t=f) refuses compressed data.
    func testCompressedDataIsInflatedForEveryMediumButAFile() {
        let compressed = zlibCompressed(Self.red)
        let names = [("t", writeFile("tty-graphics-protocol-z", compressed), ""),
                     ("s", makeSharedMemory(compressed), ",S=\(compressed.count)")]
        for (index, (medium, name, size)) in names.enumerated() {
            let (controller, delegate) = makeController()
            let id = 2807 + index
            send(controller, "a=T,i=\(id),f=32,s=2,v=2,t=\(medium),o=z\(size),C=1,c=1,r=1", name: name)
            XCTAssertEqual(delegate.reports, [reply("i=\(id);OK")], medium)
            XCTAssertEqual(drawnColor(controller), Self.redColor, medium)
        }
    }

    // MARK: - Never blocking

    // kitty opens a file without blocking and reads it only if it is a regular file, so a FIFO
    // gets the read failure at once instead of stopping the terminal until something writes to
    // it. A FIFO is not deleted.
    func testTemporaryFileThatIsAFIFOGetsTheReadFailureAtOnce() {
        let path = (directory as NSString).appendingPathComponent("fifo")
        XCTAssertEqual(mkfifo(path, 0o600), 0)
        let (controller, delegate) = makeController()
        runBounded("reading a FIFO", release: { releaseFIFO(path) }) {
            self.send(controller, "a=q,i=801,f=32,s=1,v=1,t=t", name: path)
        }
        XCTAssertEqual(delegate.reports, [readFailure(801)])
        var st = stat()
        XCTAssertEqual(lstat(path, &st), 0, "the FIFO is not deleted")
    }

    // A file replaced by a FIFO after its path was checked must not block either: the type is
    // checked on the descriptor that is read.
    func testFileReplacedByAFIFOAfterTheChecksGetsTheReadFailure() {
        for (index, medium) in ["f", "t"].enumerated() {
            let path = writeFile("tty-graphics-protocol-swapped-\(medium)", Self.redPNG)
            let (controller, delegate) = makeController()
            controller.willOpenFileForTesting = { opened in
                XCTAssertEqual(opened, path)
                XCTAssertEqual(unlink(path), 0)
                XCTAssertEqual(mkfifo(path, 0o600), 0)
            }
            let id = UInt32(802 + index)
            runBounded("reading a FIFO swapped in", release: { releaseFIFO(path) }) {
                self.send(controller, "a=q,i=\(id),f=100,t=\(medium)", name: path)
            }
            XCTAssertEqual(delegate.reports, [readFailure(id)], medium)
        }
    }

    // A directory in the path replaced, after the checks, by a symlink into a denied directory
    // (here one named .ssh) must not let the denied file be read: the path is checked again after
    // the file is opened, and must still name the file that was opened.
    func testDirectorySwappedForASymlinkToADeniedPlaceIsRefused() throws {
        let fm = FileManager.default
        let denied = (directory as NSString).appendingPathComponent("a/.ssh")
        try fm.createDirectory(atPath: denied, withIntermediateDirectories: true)
        writeFile("img.png", Self.redPNG, in: denied)
        let allowed = (directory as NSString).appendingPathComponent("b")
        try fm.createDirectory(atPath: allowed, withIntermediateDirectories: false)
        let path = writeFile("img.png", Self.redPNG, in: allowed)
        let (controller, delegate) = makeController()
        controller.willOpenFileForTesting = { _ in
            XCTAssertEqual(rename(allowed, allowed + "-moved"), 0)
            XCTAssertEqual(symlink("a/.ssh", allowed), 0)
        }
        send(controller, "a=q,i=810,f=100,t=f", name: path)
        XCTAssertEqual(delegate.reports, [readFailure(810)])
    }

    // Guard: the same file read without any swap loads.
    func testFileReadWithoutASwapLoads() {
        let path = writeFile("img.png", Self.redPNG)
        let (controller, delegate) = makeController()
        var calls = 0
        controller.willOpenFileForTesting = { _ in calls += 1 }
        controller.didOpenFileForTesting = { _ in calls += 1 }
        send(controller, "a=q,i=811,f=100,t=f", name: path)
        XCTAssertEqual(delegate.reports, [reply("i=811;OK")])
        XCTAssertEqual(calls, 2)
    }

    // t=f must name an absolute path. A relative one would be resolved against iTerm2's working
    // directory, which a program can't see, and every program seen using t=f sends an absolute
    // path. It is refused before anything on this machine is looked at.
    func testFileTransmissionRefusesARelativePathWithoutOpeningTheFile() {
        let path = writeFile("img.png", Self.redPNG)
        // The same file, named relative to the working directory.
        let depth = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).pathComponents.count - 1
        let relative = String(repeating: "../", count: depth) + String(path.dropFirst())
        XCTAssertTrue(FileManager.default.fileExists(atPath: relative))
        for (index, name) in [relative, "./" + relative, "~/img.png"].enumerated() {
            let (controller, delegate) = makeController()
            var opened = false
            controller.willOpenFileForTesting = { _ in opened = true }
            let id = UInt32(3501 + index)
            send(controller, "a=q,i=\(id),f=100,t=f", name: name)
            XCTAssertEqual(delegate.reports, [readFailure(id)], name)
            XCTAssertFalse(opened, name)
        }
    }

    // A PNG named by t=f is refused when it is larger than the data budget and read when it is
    // exactly the budget. The files are a PNG followed by zeros, which its decoder ignores.
    func testFileTransmissionRefusesAFileLargerThanTheBudget() {
        let budget = 64 * 1024
        for (index, size) in [budget, budget + 1].enumerated() {
            let path = writeFile("padded-\(size).png", Self.redPNG + Data(count: size - Self.redPNG.count))
            let (controller, delegate) = makeController(budget: budget)
            let id = UInt32(3021 + index)
            send(controller, "a=q,i=\(id),f=100,t=f", name: path)
            let expected = size > budget ? readFailure(id) : reply("i=\(id);OK")
            XCTAssertEqual(delegate.reports, [expected], "\(size)")
        }
    }

    // A directory in the path replaced, after the file was opened, by a real directory holding a
    // different allowed file must not pass the check made after opening: the path resolves to an
    // allowed place but no longer names the file that was opened.
    func testDirectoryReplacedAfterOpeningIsRefused() throws {
        let allowed = (directory as NSString).appendingPathComponent("b")
        try FileManager.default.createDirectory(atPath: allowed, withIntermediateDirectories: false)
        let path = writeFile("img.png", Self.redPNG, in: allowed)
        let (controller, delegate) = makeController()
        var calls = 0
        controller.didOpenFileForTesting = { opened in
            calls += 1
            XCTAssertEqual(opened, path)
            XCTAssertEqual(rename(allowed, allowed + "-opened"), 0)
            XCTAssertEqual(mkdir(allowed, 0o700), 0)
            self.writeFile("img.png", Self.redPNG, in: allowed)
        }
        send(controller, "a=q,i=812,f=100,t=f", name: path)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(delegate.reports, [readFailure(812)])
    }

    // A file opened through a directory that was replaced by a symlink into a denied directory
    // (one named .ssh) is refused even when, by the time the path is checked again, the path
    // resolves to an allowed place naming the same file through a hard link: the denied path
    // is the one the opened file has. It holds only when nothing looks up the allowed name
    // between the open and the check.
    func testFileOpenedInADeniedPlaceIsRefusedWhenItsPathLooksAllowedAgain() throws {
        let fm = FileManager.default
        let denied = (directory as NSString).appendingPathComponent("a/.ssh")
        try fm.createDirectory(atPath: denied, withIntermediateDirectories: true)
        let deniedFile = writeFile("img.png", Self.redPNG, in: denied)
        let allowed = (directory as NSString).appendingPathComponent("b")
        try fm.createDirectory(atPath: allowed, withIntermediateDirectories: false)
        let path = writeFile("img.png", Self.redPNG, in: allowed)
        let (controller, delegate) = makeController()
        var calls = 0
        controller.willOpenFileForTesting = { _ in
            calls += 1
            XCTAssertEqual(rename(allowed, allowed + "-moved"), 0)
            XCTAssertEqual(symlink("a/.ssh", allowed), 0)
        }
        controller.didOpenFileForTesting = { _ in
            calls += 1
            XCTAssertEqual(unlink(allowed), 0)
            XCTAssertEqual(mkdir(allowed, 0o700), 0)
            XCTAssertEqual(link(deniedFile, path), 0)
        }
        send(controller, "a=q,i=813,f=100,t=f", name: path)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(delegate.reports, [readFailure(813)])
    }

    // MARK: - m on a medium that is not direct

    // kitty reads a file, a temporary file or a shared memory object at once whatever m says, and
    // answers and displays it as for m=0.
    func testMoreFlagIsIgnoredForFileMedia() {
        let (fileController, fileDelegate) = makeController()
        send(fileController, "a=T,i=2900,f=100,t=f,m=1,C=1,c=1,r=1", name: writeFile("red.png", Self.redPNG))
        XCTAssertEqual(fileDelegate.reports, [reply("i=2900;OK")])
        XCTAssertEqual(fileController.draws().count, 1)
        let names = [("t", writeFile("tty-graphics-protocol-red", Self.red)),
                     ("s", makeSharedMemory(Self.red))]
        for (index, (medium, name)) in names.enumerated() {
            let (controller, delegate) = makeController()
            let id = 2901 + index
            send(controller, "a=T,i=\(id),f=32,s=2,v=2,t=\(medium),m=1,C=1,c=1,r=1", name: name)
            XCTAssertEqual(delegate.reports, [reply("i=\(id);OK")], medium)
            XCTAssertEqual(drawnColor(controller), Self.redColor, medium)
        }
    }

    // MARK: - Memory

    // A temporary file or shared memory object larger than the data budget is read only up to
    // the budget, as kitty reads only what it needs: S chooses a small part of it, and without S
    // the part read is the budget's worth. A file named by t=f that is larger than the budget is
    // refused before anything is read, whatever S and O say.
    func testLargeFileIsReadOnlyUpToWhatIsNeeded() {
        let budget = 64 * 1024
        let large = Self.red + Data(count: budget * 2)
        let names = [("f", writeFile("large", large)),
                     ("t", writeFile("tty-graphics-protocol-large", large)),
                     ("s", makeSharedMemory(large))]
        for (index, (medium, name)) in names.enumerated() {
            let (controller, delegate) = makeController(budget: budget)
            let id = 3001 + index
            send(controller, "a=T,i=\(id),f=32,s=2,v=2,t=\(medium),S=16,C=1,c=1,r=1", name: name)
            let expected = medium == "f" ? readFailure(UInt32(id)) : reply("i=\(id);OK")
            XCTAssertEqual(delegate.reports, [expected], medium)
        }
        let zeros = Data(count: budget * 2)
        let (controller, delegate) = makeController(budget: budget)
        send(controller, "a=q,i=3011,f=100,t=t", name: writeFile("tty-graphics-protocol-zeros", zeros))
        send(controller, "a=q,i=3012,f=100,t=s", name: makeSharedMemory(zeros))
        XCTAssertEqual(delegate.reports, [reply("i=3011;EBADPNG:Not a PNG file"),
                                          reply("i=3012;EBADPNG:Not a PNG file")])
    }

    // Guard: the object is unlinked and the temporary file deleted whether or not the data was
    // usable.
    func testTemporaryFileAndSharedMemoryAreRemovedAfterAFailedRead() {
        let (controller, _) = makeController()
        let path = writeFile("tty-graphics-protocol-bad", Data("abc".utf8))
        let name = makeSharedMemory(Data("abc".utf8))
        send(controller, "a=q,i=1,f=32,s=2,v=2,t=t", name: path)
        send(controller, "a=q,i=2,f=32,s=2,v=2,t=s", name: name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertFalse(sharedMemoryExists(name))
    }

    // kitty decodes the name as it decodes every payload, up to the first character outside
    // base64, so characters after the name's base64 do not stop the read, from any medium.
    func testNameIsDecodedUpToTheFirstCharacterOutsideBase64() {
        let names = [("f", writeFile("lenient.png", Self.redPNG), "f=100"),
                     ("t", writeFile("tty-graphics-protocol-lenient", Self.blue), "f=32,s=2,v=2"),
                     ("s", makeSharedMemory(Self.blue), "f=32,s=2,v=2")]
        for (index, (medium, name, format)) in names.enumerated() {
            let (controller, delegate) = makeController()
            let id = 3100 + index
            var encoded = Data(name.utf8).base64EncodedString()
            while encoded.hasSuffix("=") {
                encoded.removeLast()
            }
            let apc = "a=q,i=\(id),\(format),t=\(medium);" + encoded + "*not base64"
            guard let command = KittyImageCommand(apc) else {
                XCTFail("the parser refused \(apc)")
                continue
            }
            controller.execute(command: command)
            XCTAssertEqual(delegate.reports, [reply("i=\(id);OK")], medium)
        }
    }

    // kitty refuses a name whose decoded bytes are more than 2048, from any medium, before it
    // tries to open it. A name of 2048 bytes is tried, and here names nothing that exists.
    func testNameLongerThan2048BytesIsRefused() {
        for (index, medium) in ["f", "t", "s"].enumerated() {
            let (controller, delegate) = makeController()
            let id = 3200 + index
            send(controller, "a=q,i=\(id),f=32,s=1,v=1,t=\(medium)", name: "/" + String(repeating: "a", count: 2048))
            send(controller, "a=q,i=\(id),f=32,s=1,v=1,t=\(medium)", name: "/" + String(repeating: "a", count: 2047))
            XCTAssertEqual(delegate.reports, [reply("i=\(id);EINVAL:Filename too long"), readFailure(UInt32(id))], medium)
        }
    }

    // MARK: - t=f reads only whole PNG files

    // Raw pixels, indexed colors, compressed data, an offset and a size are refused for t=f
    // before the file is looked at, even when the file holds data they would read correctly.
    // Otherwise a program could learn the exact size of any file by asking for a few raw pixels
    // at growing offsets, or show any file's bytes as pixels.
    func testFileTransmissionRefusesEverythingButAWholePNGWithoutOpeningTheFile() {
        let raw = writeFile("raw", Self.blue + Self.red)
        let png = writeFile("img.png", Self.redPNG)
        let compressedPNG = writeFile("img.png.z", zlibCompressed(Self.redPNG))
        let compressedRaw = writeFile("raw.z", zlibCompressed(Self.red))
        let cases = [("f=32,s=2,v=2", raw),
                     ("f=24,s=1,v=1", raw),
                     ("f=24,s=1,v=1,O=29", raw),
                     ("f=8,s=2,v=2", raw),
                     ("f=32,s=2,v=2,o=z", compressedRaw),
                     ("f=100,o=z", compressedPNG),
                     ("f=100,O=1", png),
                     ("f=100,S=\(Self.redPNG.count)", png),
                     ("f=100,O=0,S=\(Self.redPNG.count)", png)]
        for (index, (keys, path)) in cases.enumerated() {
            let (controller, delegate) = makeController()
            var opened = false
            controller.willOpenFileForTesting = { _ in opened = true }
            let id = UInt32(3301 + index)
            send(controller, "a=q,i=\(id),t=f,\(keys)", name: path)
            XCTAssertEqual(delegate.reports, [readFailure(id)], keys)
            XCTAssertFalse(opened, keys)
        }
    }

    // Guard: an animation frame from a file follows the same rule. A frame of raw pixels from a
    // file is refused; a whole PNG file loads as a frame.
    func testFrameFromAFileMustBeAWholePNG() {
        let (controller, delegate) = makeController()
        let root = Data((0..<(64 * 64)).flatMap { _ in [255, 255, 255, 255] as [UInt8] })
        controller.execute(command: KittyImageCommand("a=T,i=2,f=32,s=64,v=64,q=2,C=1;" + root.base64EncodedString())!)
        send(controller, "a=f,i=2,t=f,f=32,s=2,v=2", name: writeFile("frame", Self.red))
        send(controller, "a=f,i=2,t=f,f=100", name: writeFile("frame.png", Self.redPNG))
        XCTAssertEqual(delegate.reports, [reply("i=2,r=2;EBADF:Failed to read image file"),
                                                   reply("i=2,r=2;OK")])
    }

    // A file that does not begin with the PNG signature gets the read failure, whatever its size,
    // including a file larger than the budget, so its size is not revealed.
    func testFileThatIsNotAPNGGetsTheReadFailureWhateverItsSize() {
        let budget = 64 * 1024
        let small = writeFile("small", Data("hello".utf8))
        let large = writeFile("large", Data(repeating: 0x41, count: budget * 2))
        let empty = writeFile("empty", Data())
        let truncatedSignature = writeFile("truncated", Self.redPNG.prefix(7))
        for (index, path) in [small, large, empty, truncatedSignature].enumerated() {
            let (controller, delegate) = makeController(budget: budget)
            let id = UInt32(3401 + index)
            send(controller, "a=q,i=\(id),f=100,t=f", name: path)
            XCTAssertEqual(delegate.reports, [readFailure(id)], path)
        }
    }

    // MARK: - Remote sessions

    // In a session known to be remote, no medium but direct data is read: the file, temporary
    // file or shared memory object is not opened, and the temporary file and shared memory
    // object are not removed.
    func testRemoteSessionRefusesEveryMediumButDirectData() {
        let png = writeFile("img.png", Self.redPNG)
        let temporary = writeFile("tty-graphics-protocol-red", Self.red)
        let sharedMemory = makeSharedMemory(Self.red)
        let cases = [("t=f,f=100", png),
                     ("t=t,f=32,s=2,v=2", temporary),
                     ("t=s,f=32,s=2,v=2", sharedMemory)]
        for (index, (keys, name)) in cases.enumerated() {
            let (controller, delegate) = makeController()
            delegate.remote = true
            var opened = false
            controller.willOpenFileForTesting = { _ in opened = true }
            let id = UInt32(3501 + index)
            send(controller, "a=q,i=\(id),\(keys)", name: name)
            XCTAssertEqual(delegate.reports, [readFailure(id)], keys)
            XCTAssertFalse(opened, keys)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: temporary))
        XCTAssertTrue(sharedMemoryExists(sharedMemory))

        let (controller, delegate) = makeController()
        delegate.remote = true
        controller.execute(command: KittyImageCommand("a=q,i=3510,f=100;" + Self.redPNG.base64EncodedString())!)
        XCTAssertEqual(delegate.reports, [reply("i=3510;OK")])
    }

    // Guard: the same transmissions load in a session that is not known to be remote.
    func testLocalSessionReadsEveryMedium() {
        let cases = [("t=f,f=100", writeFile("img.png", Self.redPNG)),
                     ("t=t,f=32,s=2,v=2", writeFile("tty-graphics-protocol-red", Self.red)),
                     ("t=s,f=32,s=2,v=2", makeSharedMemory(Self.red))]
        for (index, (keys, name)) in cases.enumerated() {
            let (controller, delegate) = makeController()
            let id = UInt32(3601 + index)
            send(controller, "a=q,i=\(id),\(keys)", name: name)
            XCTAssertEqual(delegate.reports, [reply("i=\(id);OK")], keys)
        }
    }

    // MARK: - The parser

    // Guard: kitty's parser drops a delete command whose d key is not one of its letters, so such
    // a command never reaches the controller.
    func testDeleteWithAnUnknownLetterIsDropped() {
        let known = Set("ACFINPQRXYZacfinpqrxyz")
        for value in UInt8(0x21)...UInt8(0x7e) {
            let character = Character(UnicodeScalar(value))
            if character == ";" || character == "," {
                continue
            }
            let command = KittyImageCommand("a=d,d=\(character)")
            XCTAssertEqual(command != nil, known.contains(character), String(character))
        }
    }
}
