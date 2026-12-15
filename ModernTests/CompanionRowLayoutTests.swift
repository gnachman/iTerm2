//
//  CompanionRowLayoutTests.swift
//  ModernTests
//
//  With the naturalWidthComplexScripts setting on, the mac draws a word in a script like
//  Devanagari as the font lays it out, so its columns are not one cell each. iTerm2 Buddy shows
//  those pixels, so the mac tells it where the columns are: the live frame source reports the
//  layouts of the lines it rendered, and the streamer passes them on only when they change.
//

import XCTest
import CompanionProtocol
@testable import iTerm2SharedARC

final class CompanionRowLayoutTests: XCTestCase {
    private let settingKey = "NaturalWidthComplexScripts"

    private func defaultProfileGUID() throws -> String {
        guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
              let guid = profile[KEY_GUID] as? String else {
            throw XCTSkip("No default profile")
        }
        return guid
    }

    // Runs `body` with the natural-width setting set as given, restoring it afterward.
    private func withNaturalWidth<T>(_ naturalWidth: Bool, _ body: () throws -> T) rethrows -> T {
        let defaults = iTermUserDefaults.userDefaults()
        let previous = defaults.object(forKey: settingKey)
        defaults.set(naturalWidth, forKey: settingKey)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            defaults.set(previous, forKey: settingKey)
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        return try body()
    }

    // Renders a two-row session whose second row holds a Devanagari word and returns the frame
    // source's row layouts and live top.
    private func renderedLayouts(naturalWidth: Bool) throws -> ([CompanionRowLayout], Int64, Int) {
        let guid = try defaultProfileGUID()
        return try withNaturalWidth(naturalWidth) {
            let (session, _) = try TerminalRenderer.makeSession(rows: 2,
                                                                 columns: 20,
                                                                 profileGUID: guid,
                                                                 data: "abc\r\nab पूरब cd".data(using: .utf8)!)
            let source = CompanionTerminalFrameSource(session: session)
            XCTAssertNotNil(source.renderCurrentScreen(), "probe: the screen rendered")
            return (source.rowLayouts, source.liveTop, source.columns)
        }
    }

    func testFrameSourceReportsTheLayoutOfANaturalWidthRow() throws {
        let (layouts, liveTop, columns) = try renderedLayouts(naturalWidth: true)
        XCTAssertEqual(layouts.map(\.absLine), [liveTop + 1], "only the Devanagari row has a layout")
        guard let edges = layouts.first?.edges else {
            return
        }
        XCTAssertEqual(edges.count, columns + 1)
        XCTAssertEqual(edges.first, 0)
        XCTAssertEqual(edges.last, Double(columns))
        XCTAssertEqual(edges[3], 3, "the word starts at its own cell")
        XCTAssertNotEqual(edges[5], 5, "but its columns are not one cell each")
        let columnsOfRow = CompanionRowColumns(edges: edges)
        XCTAssertEqual(columnsOfRow.x(ofColumn: 8), 8, "the next word starts at its own cell too")
    }

    func testFrameSourceReportsNoLayoutsWithTheSettingOff() throws {
        let (layouts, _, _) = try renderedLayouts(naturalWidth: false)
        XCTAssertEqual(layouts, [])
    }

    // A history tile for a phone before row layouts carries none, and they are not worked out.
    // From that revision on it carries what was worked out, even when that is no layouts.
    func testHistoryTileRowLayoutsDependOnThePhone() {
        var computed = 0
        let layout = CompanionRowLayout(absLine: 3, edges: [0, 0.5, 2])
        XCTAssertNil(CompanionHostBridge.historyTileRowLayouts(
            peerRevision: CompanionProtocolVersion.rowLayoutRevision - 1) {
                computed += 1
                return [layout]
            })
        XCTAssertEqual(computed, 0)
        XCTAssertEqual(CompanionHostBridge.historyTileRowLayouts(
            peerRevision: CompanionProtocolVersion.rowLayoutRevision) { [layout] }, [layout])
        XCTAssertEqual(CompanionHostBridge.historyTileRowLayouts(
            peerRevision: CompanionProtocolVersion.rowLayoutRevision) { [] }, [])
    }
}
