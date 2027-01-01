//
//  iTermAdjustFontSizeHelperTests.swift
//  ModernTests
//
//  View > Make Text Bigger, Make Text Smaller and Make Text Normal Size go
//  through iTermAdjustFontSizeHelper. It finds the sessions to change from
//  the current terminal (all of its broadcasting sessions when the advanced
//  setting asks for that), changes their font size, and, when View > Size
//  Changes Update Profile is on, also saves the grown font to each shared
//  profile those sessions use, posts a reload of all profiles, and writes
//  the whole profile list to the user defaults under “New Bookmarks”.
//
//  These tests replace the current terminal with a stand-in that answers
//  the messages the helper sends to a PseudoTerminal, and record each
//  session's font size change instead of making it, so no window is made.
//  Profiles are added to the shared model and removed afterwards, and every
//  user defaults key the helper writes is put back as it was.
//

import XCTest
@testable import iTerm2SharedARC

// What a test run recorded, shared with the exchanged methods below.
private enum AdjustFontSizeRecording {
    static var terminal: AdjustFontSizeTestTerminal?
    static var changes = [(session: ObjectIdentifier, direction: Int32)]()
}

// Stands in for the current terminal.
private final class AdjustFontSizeTestTerminal: NSObject {
    var current: PTYSession?
    var broadcast = [PTYSession]()
    var resizes = [(session: ObjectIdentifier?, width: Int32, height: Int32)]()

    @objc(currentSession)
    func adjustFontSizeTestCurrentSession() -> PTYSession? {
        return current
    }

    @objc(broadcastSessions)
    func adjustFontSizeTestBroadcastSessions() -> NSArray {
        return broadcast as NSArray
    }

    @objc(sessionInitiatedResize:width:height:)
    func adjustFontSizeTestResize(_ session: PTYSession?, width: Int32, height: Int32) -> Bool {
        resizes.append((session: session.map { ObjectIdentifier($0) }, width: width, height: height))
        return true
    }
}

extension iTermController {
    // Exchanged with -currentTerminal while a test runs.
    @objc func adjustFontSizeTest_currentTerminal() -> AnyObject? {
        return AdjustFontSizeRecording.terminal
    }
}

extension PTYSession {
    // Exchanged with -changeFontSizeDirection: while a test runs, so that
    // the change is recorded and not made.
    @objc func adjustFontSizeTest_changeFontSizeDirection(_ direction: Int32) {
        AdjustFontSizeRecording.changes.append((session: ObjectIdentifier(self), direction: direction))
    }
}

final class iTermAdjustFontSizeHelperTests: XCTestCase {
    private let affectsProfileKey = "Size Changes Affect Profile"
    private let profileListKey = "New Bookmarks"
    private var savedAffectsProfile: Any?
    private var savedProfileList: Any?
    private var addedGuids = [String]()

    override func setUp() {
        super.setUp()
        let defaults = iTermUserDefaults.userDefaults()
        savedAffectsProfile = defaults.object(forKey: affectsProfileKey)
        savedProfileList = defaults.object(forKey: profileListKey)
        AdjustFontSizeRecording.terminal = AdjustFontSizeTestTerminal()
        AdjustFontSizeRecording.changes = []
        pinAdvancedSetting("FontChangeAffectsBroadcastingSessions", to: false)
    }

    override func tearDown() {
        for guid in addedGuids {
            ProfileModel.sharedInstance().removeProfile(withGuid: guid)
        }
        addedGuids = []
        let defaults = iTermUserDefaults.userDefaults()
        for (key, value) in [(affectsProfileKey, savedAffectsProfile), (profileListKey, savedProfileList)] {
            if let value {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        AdjustFontSizeRecording.terminal = nil
        AdjustFontSizeRecording.changes = []
        super.tearDown()
    }

    // MARK: - Helpers

    private var terminal: AdjustFontSizeTestTerminal {
        return AdjustFontSizeRecording.terminal!
    }

    private func setAffectsProfile(_ value: Bool) {
        iTermPreferences.setBool(value, forKey: kPreferenceKeySizeChangesAffectProfile)
    }

    // Adds a profile based on the default one to the shared model, with the
    // given font and extra values, and returns its GUID. tearDown removes it.
    private func addProfile(font: String = "Monaco 12", extra: [String: Any] = [:]) throws -> String {
        let model: ProfileModel = try XCTUnwrap(ProfileModel.sharedInstance())
        var profile: [AnyHashable: Any] = model.defaultBookmark() ?? [:]
        let guid: String = try XCTUnwrap(ProfileModel.freshGuid())
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "iTermAdjustFontSizeHelperTests \(guid)"
        profile[KEY_NORMAL_FONT] = font
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        for (key, value) in extra {
            profile[key] = value
        }
        model.addBookmark(profile)
        addedGuids.append(guid)
        return guid
    }

    private func modelProfile(_ guid: String) -> [AnyHashable: Any]? {
        return ProfileModel.sharedInstance().bookmark(withGuid: guid)
    }

    private func makeSession(profile: [AnyHashable: Any]) throws -> PTYSession {
        let session: PTYSession = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = profile
        return session
    }

    private func makeSession(guid: String) throws -> PTYSession {
        return try makeSession(profile: try XCTUnwrap(modelProfile(guid)))
    }

    // A session whose profile is not in the shared model, with the given
    // columns and rows.
    private func makeUnsharedSession(columns: Int?, rows: Int?) throws -> PTYSession {
        var profile: [AnyHashable: Any] = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        profile[KEY_GUID] = try XCTUnwrap(ProfileModel.freshGuid())
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        profile.removeValue(forKey: KEY_COLUMNS)
        profile.removeValue(forKey: KEY_ROWS)
        if let columns {
            profile[KEY_COLUMNS] = columns
        }
        if let rows {
            profile[KEY_ROWS] = rows
        }
        return try makeSession(profile: profile)
    }

    // The font size changes recorded, as pairs of the session's index in
    // `sessions` and the direction, in the order they were made.
    private func recordedChanges(_ sessions: [PTYSession]) -> [[Int32]] {
        return AdjustFontSizeRecording.changes.map { change in
            let index = sessions.firstIndex { ObjectIdentifier($0) == change.session } ?? -1
            return [Int32(index), change.direction]
        }
    }

    // Runs `body` with the stand-in terminal current and font size changes
    // recorded, and returns how many times all profiles were reloaded.
    @discardableResult
    private func run(_ body: () -> Void) throws -> Int {
        var reloads = 0
        let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name(kReloadAllProfiles),
                                                              object: nil,
                                                              queue: nil) { _ in
            reloads += 1
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        try withExchangedMethod(iTermController.self,
                                #selector(getter: iTermController.currentTerminal),
                                #selector(iTermController.adjustFontSizeTest_currentTerminal)) {
            do {
                try withExchangedMethod(PTYSession.self,
                                        #selector(PTYSession.changeFontSizeDirection(_:)),
                                        #selector(PTYSession.adjustFontSizeTest_changeFontSizeDirection(_:)),
                                        body)
            } catch {
                XCTFail("\(error)")
            }
        }
        return reloads
    }

    // The profile with `guid` in the list saved under “New Bookmarks”.
    private func savedProfile(_ guid: String) -> [String: Any]? {
        let list = iTermUserDefaults.userDefaults().object(forKey: profileListKey) as? [[String: Any]] ?? []
        return list.first { ($0[KEY_GUID] as? String) == guid }
    }

    // MARK: - toggleSizeChangesAffectProfile

    // The toggle flips the setting each time and saves it as a boolean
    // under “Size Changes Affect Profile”.
    func testToggleFlipsTheSettingAndSavesABoolean() throws {
        setAffectsProfile(false)

        iTermAdjustFontSizeHelper.toggleSizeChangesAffectProfile()
        XCTAssertTrue(iTermPreferences.bool(forKey: kPreferenceKeySizeChangesAffectProfile))
        let saved = try XCTUnwrap(iTermUserDefaults.userDefaults().object(forKey: affectsProfileKey) as? NSNumber)
        XCTAssertEqual(CFGetTypeID(saved), CFBooleanGetTypeID())
        XCTAssertEqual(saved, NSNumber(value: true))

        iTermAdjustFontSizeHelper.toggleSizeChangesAffectProfile()
        XCTAssertFalse(iTermPreferences.bool(forKey: kPreferenceKeySizeChangesAffectProfile))
        XCTAssertEqual(iTermUserDefaults.userDefaults().object(forKey: affectsProfileKey) as? NSNumber,
                       NSNumber(value: false))
    }

    // MARK: - biggerFont and smallerFont with the setting off

    // With the setting off, Make Text Bigger grows the current session by
    // one step, whatever session is passed, and leaves its profile alone.
    func testBiggerFontGrowsOnlyTheCurrentSession() throws {
        setAffectsProfile(false)
        let guid = try addProfile()
        let session = try makeSession(guid: guid)
        let other = try makeSession(guid: guid)
        terminal.current = session

        let reloads = try run {
            iTermAdjustFontSizeHelper.biggerFont(other)
        }

        XCTAssertEqual(recordedChanges([session, other]), [[0, 1]])
        XCTAssertEqual(modelProfile(guid)?[KEY_NORMAL_FONT] as? String, "Monaco 12")
        XCTAssertEqual(reloads, 0)
    }

    // With the setting off, Make Text Smaller shrinks the current session by
    // one step and leaves its profile alone.
    func testSmallerFontShrinksOnlyTheCurrentSession() throws {
        setAffectsProfile(false)
        let guid = try addProfile()
        let session = try makeSession(guid: guid)
        terminal.current = session

        let reloads = try run {
            iTermAdjustFontSizeHelper.smallerFont(session)
        }

        XCTAssertEqual(recordedChanges([session]), [[0, -1]])
        XCTAssertEqual(modelProfile(guid)?[KEY_NORMAL_FONT] as? String, "Monaco 12")
        XCTAssertEqual(reloads, 0)
    }

    // With no current terminal no session changes, but with the setting on
    // all profiles are still reloaded and the profile list is still saved.
    func testNoCurrentTerminalStillReloadsAndSavesProfiles() throws {
        setAffectsProfile(true)
        let session = try makeUnsharedSession(columns: nil, rows: nil)
        AdjustFontSizeRecording.terminal = nil
        iTermUserDefaults.userDefaults().removeObject(forKey: profileListKey)

        let reloads = try run {
            iTermAdjustFontSizeHelper.biggerFont(session)
        }

        XCTAssertTrue(AdjustFontSizeRecording.changes.isEmpty)
        XCTAssertEqual(reloads, 1)
        XCTAssertNotNil(iTermUserDefaults.userDefaults().object(forKey: profileListKey) as? NSArray)
    }

    // MARK: - Broadcasting sessions

    // With the advanced setting on and the current session broadcasting,
    // every broadcasting session grows, in the order the terminal lists them.
    func testBroadcastingSessionsAllGrowWhenTheAdvancedSettingIsOn() throws {
        setAffectsProfile(false)
        pinAdvancedSetting("FontChangeAffectsBroadcastingSessions", to: true)
        let guid = try addProfile()
        let first = try makeSession(guid: guid)
        let current = try makeSession(guid: guid)
        let notBroadcasting = try makeSession(guid: guid)
        terminal.current = current
        terminal.broadcast = [first, current]

        try run {
            iTermAdjustFontSizeHelper.biggerFont(current)
        }

        XCTAssertEqual(recordedChanges([first, current, notBroadcasting]), [[0, 1], [1, 1]])
    }

    // With the advanced setting on but the current session not broadcasting,
    // only the current session grows.
    func testOnlyTheCurrentSessionGrowsWhenItIsNotBroadcasting() throws {
        setAffectsProfile(false)
        pinAdvancedSetting("FontChangeAffectsBroadcastingSessions", to: true)
        let guid = try addProfile()
        let broadcasting = try makeSession(guid: guid)
        let current = try makeSession(guid: guid)
        terminal.current = current
        terminal.broadcast = [broadcasting]

        try run {
            iTermAdjustFontSizeHelper.smallerFont(current)
        }

        XCTAssertEqual(recordedChanges([broadcasting, current]), [[1, -1]])
    }

    // With the advanced setting off, a broadcasting current session grows
    // alone.
    func testBroadcastingIsIgnoredWhenTheAdvancedSettingIsOff() throws {
        setAffectsProfile(false)
        let guid = try addProfile()
        let broadcasting = try makeSession(guid: guid)
        let current = try makeSession(guid: guid)
        terminal.current = current
        terminal.broadcast = [broadcasting, current]

        try run {
            iTermAdjustFontSizeHelper.biggerFont(current)
        }

        XCTAssertEqual(recordedChanges([broadcasting, current]), [[1, 1]])
    }

    // MARK: - biggerFont and smallerFont with the setting on

    // With the setting on, Make Text Bigger grows the session, saves the
    // grown fonts to its shared profile, reloads all profiles once, and
    // writes the profile list to “New Bookmarks”.
    func testBiggerFontWithTheSettingOnSavesTheGrownProfile() throws {
        setAffectsProfile(true)
        let guid = try addProfile()
        let before = try XCTUnwrap(modelProfile(guid))
        let session = try makeSession(guid: guid)
        terminal.current = session
        XCTAssertNil(savedProfile(guid))

        let reloads = try run {
            iTermAdjustFontSizeHelper.biggerFont(session)
        }

        XCTAssertEqual(recordedChanges([session]), [[0, 1]])
        let after = try XCTUnwrap(modelProfile(guid))
        XCTAssertEqual(after[KEY_NORMAL_FONT] as? String, "Monaco 13")
        let expected: [AnyHashable: Any] = iTermAdjustFontSizeHelper.profile(before, withFontSizeGrownBy: 1)
        XCTAssertEqual(after as NSDictionary, expected as NSDictionary)
        XCTAssertEqual(reloads, 1)
        XCTAssertEqual(savedProfile(guid)?[KEY_NORMAL_FONT] as? String, "Monaco 13")
        let savedList = try XCTUnwrap(iTermUserDefaults.userDefaults().object(forKey: profileListKey) as? NSArray)
        let rawData: NSArray = try XCTUnwrap(ProfileModel.sharedInstance().rawData()) as NSArray
        XCTAssertEqual(savedList, rawData)
    }

    // With the setting on, Make Text Smaller saves the shrunk font.
    func testSmallerFontWithTheSettingOnSavesTheShrunkProfile() throws {
        setAffectsProfile(true)
        let guid = try addProfile(font: "Menlo-Regular 14")
        let session = try makeSession(guid: guid)
        terminal.current = session

        let reloads = try run {
            iTermAdjustFontSizeHelper.smallerFont(session)
        }

        XCTAssertEqual(recordedChanges([session]), [[0, -1]])
        XCTAssertEqual(modelProfile(guid)?[KEY_NORMAL_FONT] as? String, "Menlo-Regular 13")
        XCTAssertEqual(savedProfile(guid)?[KEY_NORMAL_FONT] as? String, "Menlo-Regular 13")
        XCTAssertEqual(reloads, 1)
    }

    // A divorced session's profile names the shared profile it came from
    // under “Original Guid”. Both that profile and the one named by its own
    // “Guid”, when the model has it, are grown.
    func testBothTheOriginalAndTheOwnProfileAreGrown() throws {
        setAffectsProfile(true)
        let originalGuid = try addProfile(font: "Monaco 12")
        let ownGuid = try addProfile(font: "Monaco 20")
        var sessionProfile = try XCTUnwrap(modelProfile(ownGuid))
        sessionProfile[KEY_ORIGINAL_GUID] = originalGuid
        let session = try makeSession(profile: sessionProfile)
        terminal.current = session

        try run {
            iTermAdjustFontSizeHelper.biggerFont(session)
        }

        XCTAssertEqual(modelProfile(originalGuid)?[KEY_NORMAL_FONT] as? String, "Monaco 13")
        XCTAssertEqual(modelProfile(ownGuid)?[KEY_NORMAL_FONT] as? String, "Monaco 21")
    }

    // A GUID the model does not have is skipped: no profile is added for it,
    // and the profile list is still saved and reloaded.
    func testAGuidNotInTheModelIsSkipped() throws {
        setAffectsProfile(true)
        let session = try makeUnsharedSession(columns: nil, rows: nil)
        let guid = try XCTUnwrap(session.profile?[KEY_GUID] as? String)
        terminal.current = session
        iTermUserDefaults.userDefaults().removeObject(forKey: profileListKey)

        let reloads = try run {
            iTermAdjustFontSizeHelper.biggerFont(session)
        }

        XCTAssertEqual(recordedChanges([session]), [[0, 1]])
        XCTAssertNil(modelProfile(guid))
        XCTAssertEqual(reloads, 1)
        XCTAssertNotNil(iTermUserDefaults.userDefaults().object(forKey: profileListKey) as? NSArray)
    }

    // Two broadcasting sessions that share a profile grow it once, not twice.
    func testASharedProfileIsGrownOnceForSeveralSessions() throws {
        setAffectsProfile(true)
        pinAdvancedSetting("FontChangeAffectsBroadcastingSessions", to: true)
        let guid = try addProfile()
        let first = try makeSession(guid: guid)
        let second = try makeSession(guid: guid)
        terminal.current = first
        terminal.broadcast = [first, second]

        try run {
            iTermAdjustFontSizeHelper.biggerFont(first)
        }

        XCTAssertEqual(recordedChanges([first, second]), [[0, 1], [1, 1]])
        XCTAssertEqual(modelProfile(guid)?[KEY_NORMAL_FONT] as? String, "Monaco 13")
    }

    // MARK: - returnToDefaultSize

    // Without resetting rows and columns, every session whose size would
    // change goes back to its profile's font size, and no window resizes.
    func testReturnToDefaultSizeResetsEveryBroadcastingSession() throws {
        pinAdvancedSetting("FontChangeAffectsBroadcastingSessions", to: true)
        let first = try makeUnsharedSession(columns: 100, rows: 30)
        let current = try makeUnsharedSession(columns: 100, rows: 30)
        terminal.current = current
        terminal.broadcast = [first, current]

        try run {
            iTermAdjustFontSizeHelper.return(toDefaultSize: first, resetRowsCols: false)
        }

        XCTAssertEqual(recordedChanges([first, current]), [[0, 0], [1, 0]])
        XCTAssertTrue(terminal.resizes.isEmpty)
    }

    // Resetting rows and columns resets only the current session, even when
    // it broadcasts, and resizes it to its original profile's columns and
    // rows, each capped at 1250.
    func testReturnToDefaultSizeWithResetResizesTheCurrentSession() throws {
        pinAdvancedSetting("FontChangeAffectsBroadcastingSessions", to: true)
        let other = try makeUnsharedSession(columns: 100, rows: 30)
        let current = try makeUnsharedSession(columns: 2000, rows: 40)
        terminal.current = current
        terminal.broadcast = [other, current]

        try run {
            iTermAdjustFontSizeHelper.return(toDefaultSize: other, resetRowsCols: true)
        }

        XCTAssertEqual(recordedChanges([other, current]), [[1, 0]])
        XCTAssertEqual(terminal.resizes.count, 1)
        XCTAssertEqual(terminal.resizes.first?.session, ObjectIdentifier(current))
        XCTAssertEqual(terminal.resizes.first?.width, 1250)
        XCTAssertEqual(terminal.resizes.first?.height, 40)
    }

    // A profile with no columns or rows resizes to the defaults, 80 by 25.
    func testReturnToDefaultSizeWithResetUsesTheDefaultColumnsAndRows() throws {
        let current = try makeUnsharedSession(columns: nil, rows: nil)
        terminal.current = current

        try run {
            iTermAdjustFontSizeHelper.return(toDefaultSize: current, resetRowsCols: true)
        }

        XCTAssertEqual(recordedChanges([current]), [[0, 0]])
        XCTAssertEqual(terminal.resizes.count, 1)
        XCTAssertEqual(terminal.resizes.first?.width, 80)
        XCTAssertEqual(terminal.resizes.first?.height, 25)
    }
}
