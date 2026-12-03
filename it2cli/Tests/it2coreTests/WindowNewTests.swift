import XCTest
import ProtobufRuntime
@testable import it2core

final class WindowNewTests: XCTestCase {
    private func runWindowNew(_ arguments: [String]) throws -> ITMCreateTabRequest {
        let channel = FakeChannel()
        let createTabResponse = ITMCreateTabResponse()
        createTabResponse.status = .ok
        createTabResponse.windowId = "win-1"
        let reply = ITMServerOriginatedMessage()
        reply.id_p = 1
        reply.createTabResponse = createTabResponse
        channel.responses = [reply]

        let capture = OutputCapture()
        let command = try Window.New.parse(arguments)
        try command.run(capture.context(channel: channel))

        XCTAssertEqual(capture.out, ["Created new window: win-1"])
        XCTAssertEqual(channel.sent.count, 1)
        let request = try XCTUnwrap(channel.sent.first?.createTabRequest)
        XCTAssertFalse(request.hasWindowId)
        return request
    }

    func testCommandUsesProfileOverrides() throws {
        let command = #"/bin/echo "a b" \path"#
        for profile in [nil, "Custom"] as [String?] {
            let arguments = (profile.map { ["--profile", $0] } ?? []) + ["--command", command]
            let request = try runWindowNew(arguments)
            XCTAssertEqual(request.hasProfileName, profile != nil)
            if let profile = profile {
                XCTAssertEqual(request.profileName, profile)
            }
            let properties = try XCTUnwrap(request.customProfilePropertiesArray as? [ITMProfileProperty])
            XCTAssertEqual(properties.count, 2)
            let customCommand = try XCTUnwrap(properties.first { $0.key == "Custom Command" }?.jsonValue)
            let launchCommand = try XCTUnwrap(properties.first { $0.key == "Command" }?.jsonValue)
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: Data(customCommand.utf8)), "Yes")
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: Data(launchCommand.utf8)), command)
        }
    }

    func testWithoutCommandPreservesProfileDefaults() throws {
        for profile in [nil, "Custom"] as [String?] {
            let request = try runWindowNew(profile.map { ["--profile", $0] } ?? [])
            XCTAssertEqual(request.hasProfileName, profile != nil)
            if let profile = profile {
                XCTAssertEqual(request.profileName, profile)
            }
            XCTAssertEqual(request.customProfilePropertiesArray.count, 0)
        }
    }
}
