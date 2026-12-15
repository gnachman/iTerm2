//
//  OllamaProbeTests.swift
//  ModernTests
//
//  Choosing the built-in Ollama vendor as the default model checks the local server while a
//  progress warning shows. A check that fails puts the prior default back, even when the Settings
//  window closed under the warning, so its completion never ran.
//

import XCTest
@testable import iTerm2SharedARC

final class OllamaProbeTests: XCTestCase {
    private var savedDefaults = [String: Any]()
    private var savedRefresh: ((String, @escaping (Bool) -> Void) -> Void)!
    private var pendingCheck: ((Bool) -> Void)?

    private static let keys = [kPreferenceKeyUseRecommendedAIModel, kPreferenceKeyAIVendor, kPreferenceKeyAIModel]

    override func setUp() {
        super.setUp()
        let defaults = iTermUserDefaults.userDefaults()
        for key in Self.keys {
            if let value = defaults.object(forKey: key) {
                savedDefaults[key] = value
            }
        }
        savedRefresh = AISettingsActions.refreshOllamaModels
        AISettingsActions.refreshOllamaModels = { [weak self] _, completion in
            self?.pendingCheck = completion
        }
    }

    override func tearDown() {
        AISettingsActions.refreshOllamaModels = savedRefresh
        let defaults = iTermUserDefaults.userDefaults()
        for key in Self.keys {
            if let value = savedDefaults[key] {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    /// Starts a check with OpenAI as the prior default and Ollama chosen, then closes the window
    /// while the progress warning shows.
    private func startCheckAndCloseWindow() throws -> (Bool) -> Void {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyUseRecommendedAIModel)
        iTermPreferences.setUnsignedInteger(iTermAIVendor.openAI.rawValue, forKey: kPreferenceKeyAIVendor)
        iTermPreferences.setObject("prior-model", forKey: kPreferenceKeyAIModel)
        let prior = AIModelSettings.shared.snapshot
        iTermPreferences.setUnsignedInteger(iTermAIVendor.llama.rawValue, forKey: kPreferenceKeyAIVendor)
        iTermPreferences.setObject("ollama-model", forKey: kPreferenceKeyAIModel)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        AISettingsActions.probeOllama(window: window, restoringDefault: prior)
        let check = try XCTUnwrap(pendingCheck, "No check was started")
        window.close()
        return check
    }

    func testFailedCheckRestoresThePriorDefaultAfterTheWindowCloses() throws {
        let check = try startCheckAndCloseWindow()
        check(true)
        XCTAssertEqual(iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor), iTermAIVendor.openAI.rawValue)
        XCTAssertEqual(iTermPreferences.string(forKey: kPreferenceKeyAIModel), "prior-model")
    }

    func testSuccessfulCheckKeepsOllamaAfterTheWindowCloses() throws {
        let check = try startCheckAndCloseWindow()
        check(false)
        XCTAssertEqual(iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor), iTermAIVendor.llama.rawValue)
        XCTAssertEqual(iTermPreferences.string(forKey: kPreferenceKeyAIModel), "ollama-model")
    }
}
