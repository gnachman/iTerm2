//
//  AIModelSettingsTests.swift
//  ModernTests
//
//  The shared default and manual AI model settings.
//

import XCTest
@testable import iTerm2SharedARC

final class AIModelSettingsTests: XCTestCase {
    /// When the default manual model is deleted, the next one that can be a default takes its
    /// place: an auto-discover entry can't, so it's passed over, and with none left the vendor's
    /// recommended model is used (nil here).
    func testReplacementForADeletedDefaultSkipsAutoDiscoverEntries() {
        let plain: NSDictionary = [kAIManualModelNameKey: "plain"]
        let other: NSDictionary = [kAIManualModelNameKey: "other"]
        let discover: NSDictionary = [kAIManualModelNameKey: "discover", kAIManualModelDynamicModelsKey: true]
        // After deleting row 1 of [plain, deleted, discover, other]: next is discover, then other.
        XCTAssertEqual(ManualAIModelsCoordinator.replacementDefault(at: 1, in: [plain, discover, other]), other)
        // Nothing usable after it: the one before.
        XCTAssertEqual(ManualAIModelsCoordinator.replacementDefault(at: 1, in: [plain, discover]), plain)
        XCTAssertNil(ManualAIModelsCoordinator.replacementDefault(at: 0, in: [discover]))
        XCTAssertNil(ManualAIModelsCoordinator.replacementDefault(at: 0, in: []))
    }

    /// Menu identifiers name a built-in vendor or a manual model, and read back as one.
    func testIdentifiersRoundTrip() {
        let provider = AIModelSettings.identifier(forProvider: .anthropic)
        XCTAssertEqual(AIModelSettings.provider(fromIdentifier: provider)?.uintValue, iTermAIVendor.anthropic.rawValue)
        XCTAssertNil(AIModelSettings.manualModelName(fromIdentifier: provider))
        let manual = AIModelSettings.identifier(forManualModelName: "llama3:8b")
        XCTAssertEqual(AIModelSettings.manualModelName(fromIdentifier: manual), "llama3:8b")
        XCTAssertNil(AIModelSettings.provider(fromIdentifier: manual))
        XCTAssertNil(AIModelSettings.provider(fromIdentifier: nil))
    }

    /// Values in a configuration may be numbers or strings (it syncs and can be edited by hand).
    func testConfigurationValues() {
        let configuration: [AnyHashable: Any] = ["a": NSNumber(value: 7), "b": "12", "c": NSNumber(value: true), "d": "YES"]
        XCTAssertEqual(AIModelSettings.integer(in: configuration, forKey: "a", fallback: 0), 7)
        XCTAssertEqual(AIModelSettings.integer(in: configuration, forKey: "b", fallback: 0), 12)
        XCTAssertEqual(AIModelSettings.integer(in: configuration, forKey: "missing", fallback: 3), 3)
        XCTAssertTrue(AIModelSettings.bool(in: configuration, forKey: "c"))
        XCTAssertTrue(AIModelSettings.bool(in: configuration, forKey: "d"))
        XCTAssertFalse(AIModelSettings.bool(in: configuration, forKey: "missing"))
    }

    /// The menu lists the built-in vendors first.
    func testMenuStartsWithTheVendors() {
        let items = AIModelSettings.shared.defaultModelMenuItems
        XCTAssertEqual(Array(items.prefix(AIModelSettings.providerVendors.count)).map(\.identifier),
                       AIModelSettings.providerVendors.map { AIModelSettings.identifier(forProvider: iTermAIVendor(rawValue: $0.uintValue)!) })
        XCTAssertFalse(items.prefix(AIModelSettings.providerVendors.count).contains { $0.startsGroup })
    }
}
