//
//  ConductorCanTransferFilesTests.swift
//  iTerm2 ModernTests
//
//  Right-clicking text in an it2ssh session asked the conductor whether it could transfer
//  a file, passing the session's scp path for that line. That path is nil when the line's
//  remote host is unknown or is localhost, and the nil reached Swift as a non-optional
//  SCPPath, which crashed. The conductor must answer NO for a nil path.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class ConductorCanTransferFilesTests: XCTestCase {
    private func makeFramingConductor() -> Conductor {
        let conductor = Conductor("user@example.com", boolArgs: "", dcsID: "dcs", clientUniqueID: "cid",
                                  varsToSend: [:], clientVars: [:], initialDirectory: nil,
                                  shouldInjectShellIntegration: false, parent: nil)
        conductor.framedPID = 100
        XCTAssertTrue(conductor.framing)
        return conductor
    }

    // Calls canTransferFilesTo: as Objective-C callers do, where nothing stops a nil path.
    private func objcCanTransferFiles(_ conductor: Conductor, to path: SCPPath?) -> Bool {
        let selector = NSSelectorFromString("canTransferFilesTo:")
        typealias Function = @convention(c) (AnyObject, Selector, SCPPath?) -> Bool
        let function = unsafeBitCast(conductor.method(for: selector), to: Function.self)
        return function(conductor, selector, path)
    }

    func testNilPathFromObjectiveCIsNotTransferable() {
        let conductor = makeFramingConductor()
        XCTAssertFalse(objcCanTransferFiles(conductor, to: nil))
    }

    func testNilPathIsNotTransferable() {
        let conductor = makeFramingConductor()
        XCTAssertFalse(conductor.canTransferFilesTo(nil))
    }

    func testMatchingPathIsTransferable() {
        let conductor = makeFramingConductor()
        let path = SCPPath()
        path.hostname = "example.com"
        path.username = "user"
        path.path = "/tmp/file"
        XCTAssertTrue(objcCanTransferFiles(conductor, to: path))
    }
}
