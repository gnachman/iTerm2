//
//  AndroidMediaGoldenTests.swift
//  iTerm2 ModernTests
//
//  Keeps Companion/Android/media/src/test/resources/golden/media-vectors.json in
//  step with the shared Swift media code (CompanionMediaFrame,
//  CompanionHEVCFraming, CompanionFrameChannel, CompanionTouchMapper,
//  CompanionHistoryWindow). The vectors are built by
//  Companion/Android/tools/media-goldens/MediaVectors.swift, which this target
//  compiles too, so a change to the Swift side that alters any vector fails here
//  instead of leaving the Kotlin tests checking against stale data.
//
//  JSON is compared after parsing, so formatting differences do not matter.
//
//  To regenerate after an intentional change, pass the variable through
//  xcodebuild's TEST_RUNNER_ prefix:
//      TEST_RUNNER_REGENERATE_ANDROID_GOLDENS=1 tools/run_tests.expect ModernTests/AndroidMediaGoldenTests
//  or run Companion/Android/tools/generate_media_goldens.sh, which writes the same
//  file (and also refreshes encoded-samples.json). Then run the Kotlin tests:
//  (cd Companion/Android && ./gradlew :media:test)
//

import Foundation
import XCTest
@testable import iTerm2SharedARC

final class AndroidMediaGoldenTests: XCTestCase {
    private static var goldenURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // ModernTests
            .deletingLastPathComponent()  // repository root
            .appendingPathComponent("Companion/Android/media/src/test/resources/golden/media-vectors.json")
    }

    func testGoldenMediaVectorsMatchSwift() throws {
        let data = try MediaGoldenVectors.fileContents()
        if ProcessInfo.processInfo.environment["REGENERATE_ANDROID_GOLDENS"] != nil {
            try FileManager.default.createDirectory(at: Self.goldenURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: Self.goldenURL)
            return
        }
        let existing = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.goldenURL))
                                     as? NSDictionary)
        let current = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(existing, current,
                       "Android media goldens are stale. Regenerate with " +
                       "TEST_RUNNER_REGENERATE_ANDROID_GOLDENS=1 tools/run_tests.expect " +
                       "ModernTests/AndroidMediaGoldenTests")
    }
}
