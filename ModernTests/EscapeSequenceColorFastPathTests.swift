//
//  EscapeSequenceColorFastPathTests.swift
//  ModernTests
//
//  Color escape sequences (OSC 4, 10, 11, 12 and the matching resets) are handled on the mutation
//  thread without pausing once it has a current snapshot of the session's profile and remembered
//  colors (EscapeSequenceColorState.swift). Issue 13305. These tests run the same escape sequences
//  in two sessions, one that takes that fast path and one that is made to take the old paused path
//  for every escape sequence, and check that both end up with the same profile colors, color map
//  and COLORFGBG. They also check which path each escape sequence took.
//

import XCTest
@testable import iTerm2SharedARC

final class EscapeSequenceColorFastPathTests: XCTestCase {
    private var fastFixture: TerminalWindowTestFixture!
    private var pausedFixture: TerminalWindowTestFixture!
    private var fast: PTYSession!
    private var paused: PTYSession!
    // For each session, whether each profile change it posted came from a side effect that
    // doesn't pause token execution.
    private var unpausedProfileChanges = [ObjectIdentifier: [Bool]]()
    private var observer: NSObjectProtocol?
    // Profiles a test added to the shared model.
    private var sharedGuids = [String]()

    private let colorKeys = [KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, KEY_CURSOR_COLOR,
                             KEY_SELECTION_COLOR, String(format: KEYTEMPLATE_ANSI_X_COLOR, 1)]
    private let colorMapKeys: [Int32] = [kColorMapForeground, kColorMapBackground, kColorMapCursor,
                                         kColorMapSelection, kColorMap8bitBase + 1]

    override func setUp() {
        super.setUp()
        makeSessions(profile: nil)
    }

    // Opens the two sessions, closing any already open.
    private func makeSessions(profile: [AnyHashable: Any]?) {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        fastFixture?.close()
        pausedFixture?.close()
        fastFixture = TerminalWindowTestFixture(profile: profile)
        pausedFixture = TerminalWindowTestFixture(profile: profile)
        fast = fastFixture.terminal.currentSession()
        paused = pausedFixture.terminal.currentSession()
        observer = NotificationCenter.default.addObserver(forName: NSNotification.Name(kSessionProfileDidChange),
                                                          object: nil,
                                                          queue: nil) { [weak self] notification in
            guard let self, let guid = notification.object as? String else {
                return
            }
            for session in [self.fast, self.paused].compactMap({ $0 }) where session.profile?[KEY_GUID] as? String == guid {
                self.unpausedProfileChanges[ObjectIdentifier(session), default: []].append(session.screen.performingUnpausedSideEffect)
            }
        }
        // The first color escape sequence divorces the session and takes the paused path, which
        // gives the mutation thread its first snapshot.
        for session in [fast!, paused!] {
            send("\u{1b}]17;#123456\u{07}\u{1b}]117\u{07}", to: session)
        }
        unpausedProfileChanges = [:]
    }

    // Gives each mutation thread a current snapshot by way of a paused escape sequence, leaving
    // the colors as they were.
    private func refreshSnapshot() {
        for session in [fast!, paused!] {
            session.screen.invalidateEscapeSequenceColorSnapshot()
            send("\u{1b}]17;#123456\u{07}\u{1b}]117\u{07}", to: session)
        }
        unpausedProfileChanges = [:]
    }

    override func tearDown() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        fastFixture.close()
        pausedFixture.close()
        fastFixture = nil
        pausedFixture = nil
        fast = nil
        paused = nil
        for guid in sharedGuids {
            ProfileModel.sharedInstance().removeProfile(withGuid: guid)
        }
        sharedGuids = []
        super.tearDown()
    }

    private func send(_ string: String, to session: PTYSession) {
        var bytes = Array(string.utf8).map { CChar(bitPattern: $0) }
        bytes.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else {
                return
            }
            session.screen.threadedReadTask(base, length: Int32(buffer.count))
        }
        settle(session)
    }

    // Waits for the tokens to execute and for any paused side effect to finish. The paused path
    // runs from the main queue and only then unpauses, which waitForQueuedTokensForTesting()
    // doesn't wait for when no tokens follow.
    private func settle(_ session: PTYSession, file: StaticString = #filePath, line: UInt = #line) {
        let screen: VT100Screen = session.screen
        let executor = screen.mutableState.tokenExecutor
        let deadline = Date(timeIntervalSinceNow: 30)
        repeat {
            screen.waitForQueuedTokensForTesting(file: file, line: line)
            if !executor.isPausedForTesting {
                return
            }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        } while Date() < deadline
        XCTFail("Token execution stayed paused", file: file, line: line)
    }

    // Sends the escape sequences to both sessions: to the fast one all at once, and to the paused
    // one each by itself, after making it take the paused path.
    private func sendToBoth(_ sequences: String...) {
        send(sequences.joined(), to: fast)
        for sequence in sequences {
            paused.screen.invalidateEscapeSequenceColorSnapshot()
            send(sequence, to: paused)
        }
    }

    private struct ColorState: Equatable, CustomStringConvertible {
        var profile: [String: String]
        var colorMap: [String]
        var colorFgBg: String?

        var description: String {
            return "profile=\(profile.sorted { $0.key < $1.key }) colorMap=\(colorMap) COLORFGBG=\(colorFgBg ?? "nil")"
        }
    }

    private func describe(_ color: NSColor?) -> String {
        guard let color = color?.usingColorSpace(.sRGB) else {
            return "nil"
        }
        return String(format: "%.3f,%.3f,%.3f", color.redComponent, color.greenComponent, color.blueComponent)
    }

    private func colorState(_ session: PTYSession) -> ColorState {
        var profile = [String: String]()
        for baseKey in colorKeys {
            for key in iTermProfilePreferences.colorVariantKeys(forBaseKey: baseKey) {
                let value = session.profile?[key] as? [AnyHashable: Any]
                profile[key] = value.map { describe(ITAddressBookMgr.decodeColor($0)) } ?? "absent"
            }
        }
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = "\(session.profile?[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] ?? "absent")"
        let colorMap = colorMapKeys.map { describe(session.screen.colorMap.color(forKey: $0)) }
        return ColorState(profile: profile, colorMap: colorMap, colorFgBg: session.colorFgBgVariable)
    }

    private func assertSameState(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(colorState(fast), colorState(paused), file: file, line: line)
        XCTAssertFalse(pathsTaken(paused).contains(true), "\(pathsTaken(paused))", file: file, line: line)
    }

    private func pathsTaken(_ session: PTYSession) -> [Bool] {
        return unpausedProfileChanges[ObjectIdentifier(session)] ?? []
    }

    func testSetThenReset() {
        sendToBoth("\u{1b}]12;#ff0000\u{07}")
        assertSameState()
        XCTAssertEqual(describe(fast.screen.colorMap.color(forKey: kColorMapCursor)), "1.000,0.000,0.000")
        sendToBoth("\u{1b}]112\u{07}")
        assertSameState()
        XCTAssertEqual(pathsTaken(fast), [true, true], "both escape sequences should take the fast path")
        XCTAssertFalse(pathsTaken(paused).isEmpty)
    }

    func testManySetsThenOneReset() {
        sendToBoth("\u{1b}]10;#ff0000\u{07}", "\u{1b}]10;#00ff00\u{07}", "\u{1b}]11;#0000ff\u{07}", "\u{1b}]10;#ffff00\u{07}")
        assertSameState()
        sendToBoth("\u{1b}]110\u{07}")
        assertSameState()
        sendToBoth("\u{1b}]111\u{07}")
        assertSameState()
        XCTAssertEqual(pathsTaken(fast), Array(repeating: true, count: 6), "\(pathsTaken(fast))")
    }

    func testIndexedColorSetAndReset() {
        sendToBoth("\u{1b}]4;1;#00ffff\u{07}")
        assertSameState()
        sendToBoth("\u{1b}]104;1\u{07}")
        assertSameState()
        XCTAssertEqual(pathsTaken(fast), [true, true])
    }

    private func encodedVariants(_ baseKey: String, _ color: NSColor) -> [String: Any] {
        let encoded = ITAddressBookMgr.encode(color)!
        return Dictionary(uniqueKeysWithValues: iTermProfilePreferences.colorVariantKeys(forBaseKey: baseKey).map { ($0, encoded) })
    }

    // With nothing remembered, a reset takes the original profile's color.
    func testResetWithNothingRemembered() {
        let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        for session in [fast!, paused!] {
            session.setSessionSpecificProfileValues(encodedVariants(KEY_CURSOR_COLOR, green))
        }
        refreshSnapshot()
        let original = describe(iTermProfilePreferences.color(forKey: KEY_CURSOR_COLOR, dark: fast.screen.colorMap.darkMode, profile: fast.originalProfile!))
        XCTAssertNotEqual(original, describe(green))
        sendToBoth("\u{1b}]112\u{07}")
        assertSameState()
        XCTAssertEqual(describe(fast.screen.colorMap.color(forKey: kColorMapCursor)), original)
        XCTAssertEqual(pathsTaken(fast).last, true, "\(pathsTaken(fast))")
    }

    // When the session doesn't use separate light and dark colors but the original profile does,
    // a reset with nothing remembered takes the original profile's color for the appearance in use.
    func testResetWithNothingRememberedFromAnOriginalWithSeparateColors() {
        // The original profile comes from the shared model, so the profile has to be in it.
        var profile = ProfileModel.sharedInstance().defaultBookmark()!
        let guid = UUID().uuidString
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "EscapeSequenceColorFastPathTests"
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = true
        profile[KEY_CURSOR_COLOR] = ITAddressBookMgr.encode(NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        profile[KEY_CURSOR_COLOR + COLORS_LIGHT_MODE_SUFFIX] = ITAddressBookMgr.encode(NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1))
        profile[KEY_CURSOR_COLOR + COLORS_DARK_MODE_SUFFIX] = ITAddressBookMgr.encode(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)
        makeSessions(profile: profile)
        for session in [fast!, paused!] {
            session.setSessionSpecificProfileValues([KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: false])
        }
        refreshSnapshot()
        let dark = fast.screen.colorMap.darkMode
        sendToBoth("\u{1b}]112\u{07}")
        assertSameState()
        XCTAssertEqual(describe(fast.screen.colorMap.color(forKey: kColorMapCursor)),
                       dark ? "0.000,0.000,1.000" : "1.000,1.000,0.000",
                       "the original profile's color for this appearance, not its base color")
        XCTAssertEqual(pathsTaken(fast).last, true, "\(pathsTaken(fast))")
    }

    // Executes the escape sequences on the mutation thread without letting the main queue run the
    // side effects they add.
    private func executeLeavingSideEffectsPending(_ string: String, in session: PTYSession) {
        var bytes = Array(string.utf8).map { CChar(bitPattern: $0) }
        bytes.withUnsafeMutableBufferPointer { buffer in
            session.screen.threadedReadTask(buffer.baseAddress!, length: Int32(buffer.count))
        }
        session.screen.mutableState.tokenExecutor.executeForTesting()
    }

    private func assertCursorColor(_ expected: String, in session: PTYSession,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(describe(session.screen.colorMap.color(forKey: kColorMapCursor)), expected, "color map",
                       file: file, line: line)
        let guid = session.profile![KEY_GUID] as! String
        let model = ProfileModel.sessionsInstance().bookmark(withGuid: guid)!
        let dark = session.screen.colorMap.darkMode
        XCTAssertEqual(describe(iTermProfilePreferences.color(forKey: KEY_CURSOR_COLOR, dark: dark, profile: session.profile!)),
                       expected, "profile", file: file, line: line)
        XCTAssertEqual(describe(iTermProfilePreferences.color(forKey: KEY_CURSOR_COLOR, dark: dark, profile: model)),
                       expected, "sessions model", file: file, line: line)
    }

    // The shared profile changes while a replay is pending. Reloading it joins threads, which runs
    // the replay, and the escape sequence's color must survive the merge of the shared profile's
    // changes.
    func testSharedProfileChangeWhileAReplayIsPending() {
        var profile = ProfileModel.sharedInstance().defaultBookmark()!
        let guid = UUID().uuidString
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "EscapeSequenceColorFastPathTests"
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)
        makeSessions(profile: profile)

        executeLeavingSideEffectsPending("\u{1b}]12;#ff0000\u{07}", in: fast)
        let blink = iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: profile)
        profile[KEY_BLINKING_CURSOR] = !blink
        ProfileModel.sharedInstance().setBookmark(profile, withGuid: guid)
        fast.reloadProfile()
        settle(fast)

        assertCursorColor("1.000,0.000,0.000", in: fast)
        XCTAssertEqual(iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: fast.profile!), !blink)
    }

    // A replay and a paused reset after it are pending when the main thread changes the profile.
    // The reset runs after the replay, so it wins, and the main thread's own change survives both.
    func testPendingReplayAndPausedResetStayInOrder() {
        let before = describe(fast.screen.colorMap.color(forKey: kColorMapCursor))
        executeLeavingSideEffectsPending("\u{1b}]12;#ff0000\u{07}", in: fast)
        fast.screen.invalidateEscapeSequenceColorSnapshot()
        executeLeavingSideEffectsPending("\u{1b}]112\u{07}", in: fast)
        let blink = iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: fast.profile!)
        fast.setSessionSpecificProfileValues([KEY_BLINKING_CURSOR: !blink])
        settle(fast)

        assertCursorColor(before, in: fast)
        let guid = fast.profile![KEY_GUID] as! String
        let model = ProfileModel.sessionsInstance().bookmark(withGuid: guid)!
        XCTAssertEqual(iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: fast.profile!), !blink,
                       "the main thread's own change survives")
        XCTAssertEqual(iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: model), !blink)
    }

    // While a replay is pending, the main thread sets the color back to what its profile still
    // has. That is a change, made after the escape sequence, so it wins.
    func testWritingTheCurrentValueWhileAReplayIsPending() {
        let keys = iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_CURSOR_COLOR)
        var current = [String: Any]()
        for key in keys {
            current[key] = fast.profile![key] ?? NSNull()
        }
        let before = describe(fast.screen.colorMap.color(forKey: kColorMapCursor))
        executeLeavingSideEffectsPending("\u{1b}]12;#ff0000\u{07}", in: fast)
        fast.setSessionSpecificProfileValues(current)
        settle(fast)

        assertCursorColor(before, in: fast)
    }

    // A tab color escape sequence takes the paused path, which gives the mutation thread a new
    // snapshot, so the next color escape sequence doesn't pause.
    func testTabColorReinstallsASnapshot() {
        fast.screen.invalidateEscapeSequenceColorSnapshot()
        send("\u{1b}]6;1;bg;red;brightness;255\u{07}", to: fast)
        unpausedProfileChanges = [:]
        send("\u{1b}]12;#ff0000\u{07}", to: fast)
        XCTAssertEqual(pathsTaken(fast), [true], "\(pathsTaken(fast))")
    }

    // A program that changes colors faster than the main thread applies them doesn't get ahead of
    // it by more than a bounded number of operations: then an escape sequence takes the paused path.
    func testPendingOperationsAreBounded() {
        let count = EscapeSequenceColorState.maxPendingOperations + 10
        let sequences = (0..<count).map { String(format: "\u{1b}]11;#%06x\u{07}", $0 + 1) }
        // Keep the main queue from applying operations while the tokens execute.
        executeLeavingSideEffectsPending(sequences.joined(), in: fast)
        settle(fast)
        let paths = pathsTaken(fast)
        XCTAssertEqual(paths.count, count)
        XCTAssertTrue(paths.contains(false), "some escape sequence should take the paused path")
        paused.screen.invalidateEscapeSequenceColorSnapshot()
        send(sequences.last!, to: paused)
        XCTAssertEqual(describe(fast.screen.colorMap.color(forKey: kColorMapBackground)),
                       describe(paused.screen.colorMap.color(forKey: kColorMapBackground)),
                       "the last color wins")
        XCTAssertFalse(fast.screen.hasPendingEscapeSequenceColorOperations)
    }

    // A closed session has no delegate, so its pending operations don't reach the profile. They
    // still count as done, and they are reported so that revive can reload the colors.
    func testOperationsWithoutADelegateAreReported() {
        executeLeavingSideEffectsPending("\u{1b}]11;#ff0000\u{07}", in: fast)
        XCTAssertTrue(fast.screen.hasPendingEscapeSequenceColorOperations)
        let delegate = fast.screen.delegate
        fast.screen.delegate = nil
        let deadline = Date(timeIntervalSinceNow: 30)
        while fast.screen.hasPendingEscapeSequenceColorOperations && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        fast.screen.delegate = delegate
        XCTAssertFalse(fast.screen.hasPendingEscapeSequenceColorOperations)
        XCTAssertTrue(fast.screen.takeDroppedEscapeSequenceColorOperations())
        XCTAssertFalse(fast.screen.takeDroppedEscapeSequenceColorOperations())

        // The mutation thread's copy of the profile has the dropped change, so the next escape
        // sequence takes the paused path.
        unpausedProfileChanges = [:]
        send("\u{1b}]11;#0000ff\u{07}", to: fast)
        XCTAssertEqual(pathsTaken(fast), [false], "\(pathsTaken(fast))")
    }

    // -[PTYSession terminate] removes the screen's delegate before it disables the terminal. An
    // escape sequence handled in between reaches the color map, but its operation finds no delegate
    // and doesn't reach the profile. Reviving the session (undo close) makes the color map match
    // the profile again.
    func testReviveReloadsColorsThatDidNotReachTheProfile() {
        let session = fastFixture.split(fast, vertically: true)
        // Divorce the session and give the mutation thread a snapshot.
        send("\u{1b}]17;#123456\u{07}\u{1b}]117\u{07}", to: session)
        let backgroundInProfile = {
            self.describe(iTermProfilePreferences.color(forKey: KEY_BACKGROUND_COLOR,
                                                        dark: session.screen.colorMap.darkMode,
                                                        profile: session.profile!))
        }
        let backgroundInColorMap = {
            self.describe(session.screen.colorMap.color(forKey: kColorMapBackground))
        }
        let before = backgroundInProfile()
        let red = "1.000,0.000,0.000"
        XCTAssertNotEqual(before, red)

        // Remove the delegate as terminate does, while the terminal is still enabled, and handle an
        // escape sequence then. Terminate finishes closing the session.
        session.screen.delegate = nil
        executeLeavingSideEffectsPending("\u{1b}]11;#ff0000\u{07}", in: session)
        session.terminate()
        let deadline = Date(timeIntervalSinceNow: 30)
        while session.screen.hasPendingEscapeSequenceColorOperations && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertFalse(session.screen.hasPendingEscapeSequenceColorOperations)
        XCTAssertEqual(backgroundInColorMap(), red, "the operation reached the color map")
        XCTAssertEqual(backgroundInProfile(), before, "the operation was dropped before reaching the profile")

        XCTAssertTrue(session.revive())
        settle(session)
        XCTAssertEqual(backgroundInColorMap(), before)
        XCTAssertEqual(backgroundInProfile(), before)

        // It isn't in any tab any more. Stop it.
        NSObject.cancelPreviousPerformRequests(withTarget: session)
        session.terminate()
        NSObject.cancelPreviousPerformRequests(withTarget: session)
        session.hardStop()
    }

    // A side effect that doesn't pause token execution reloads the colors (as when the appearance
    // changes) while a replay queued after it is pending. The reload loads the color map from a
    // profile without the replay's color, and -[VT100Screen setColorsFromDictionary:harmonize:]
    // puts the pending color back.
    func testColorReloadInASideEffectBeforeAPendingReplay() {
        fast.setSessionSpecificProfileValues([KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true])
        refreshSnapshot()
        let viewDelegate = fast.view!.delegate!
        let mutableState: VT100ScreenMutableState = fast.screen.mutableState
        mutableState.addSideEffect({ _ in
            viewDelegate.sessionViewDidChangeEffectiveAppearance()
        }, name: "appearance change")
        executeLeavingSideEffectsPending("\u{1b}]12;#ff0000\u{07}", in: fast)
        settle(fast)

        assertCursorColor("1.000,0.000,0.000", in: fast)
    }

    // An HTML log gives text the colors it had when it arrived. A join runs pending side effects
    // while the main thread reads the mutation thread's state, so a log side effect that read the
    // color map then would get colors that later output set.
    func testHTMLLogUsesColorsInEffectWhenTextArrived() {
        send("\u{1b}]4;1;#ff0000\u{07}", to: fast)
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent(UUID().uuidString + ".html")
        defer {
            try? FileManager.default.removeItem(atPath: path)
        }
        fast.startLogging(at: path, append: false, style: .HTML)
        var loggingHTML = false
        fast.screen.performBlock(joinedThreads: { _, mutableState, _ in
            loggingHTML = mutableState.config?.loggingHTML ?? false
        })
        XCTAssertTrue(loggingHTML)

        executeLeavingSideEffectsPending("\u{1b}[31mXYZ\u{1b}]4;1;#00ff00\u{07}", in: fast)
        let ansiRed = kColorMap8bitBase + 1
        XCTAssertEqual(describe(fast.screen.mutableState.colorMap.color(forKey: ansiRed)), "0.000,1.000,0.000")
        fast.screen.performBlock(joinedThreads: { _, _, _ in })
        fast.logStop()

        let deadline = Date(timeIntervalSinceNow: 30)
        var html = ""
        while !html.contains("XYZ") && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            html = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        }
        XCTAssertTrue(html.contains("XYZ"), html)
        XCTAssertTrue(html.contains("color:#FF0000FF"), html)
        XCTAssertFalse(html.contains("#00FF00"), html)
    }

    // A snapshot made while operations are pending lacks their changes, so it isn't installed.
    func testNoSnapshotIsInstalledWhileOperationsArePending() {
        let state = EscapeSequenceColorState()
        let profile = ProfileModel.sharedInstance().defaultBookmark()! as NSDictionary
        let makeSnapshot = {
            EscapeSequenceColorSnapshot(generation: state.generation,
                                        divorced: true,
                                        profile: profile,
                                        originalProfile: profile,
                                        baselines: [:],
                                        ansiDefaultColor: { _ in NSColor.black })
        }
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        state.operationWasQueued(baseKey: KEY_CURSOR_COLOR, colorMapKey: kColorMapCursor)
        state.install(makeSnapshot())
        XCTAssertNil(state.operationSetting(color: red, baseKey: KEY_CURSOR_COLOR))

        state.operationDidRun(colorMapKey: kColorMapCursor, applied: true)
        state.install(makeSnapshot())
        XCTAssertNotNil(state.operationSetting(color: red, baseKey: KEY_CURSOR_COLOR))
    }

    // Snapshots cache the fallback colors of each original profile. Whether a snapshot repeats
    // the last original profile or alternates with another, a reset with nothing remembered must
    // get its own session's original color.
    func testFallbackColorsFollowTheOriginalProfile() {
        let base = ProfileModel.sharedInstance().defaultBookmark()!
        let originals = [NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
                         NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)].map { color -> NSDictionary in
            var profile = base
            profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = false
            profile[KEY_CURSOR_COLOR] = ITAddressBookMgr.encode(color)
            return profile as NSDictionary
        }
        for (i, which) in [0, 0, 1, 1, 0, 1].enumerated() {
            let original = originals[which]
            let state = EscapeSequenceColorState()
            state.install(EscapeSequenceColorSnapshot(generation: state.generation,
                                                      divorced: true,
                                                      profile: base as NSDictionary,
                                                      originalProfile: original,
                                                      baselines: [:],
                                                      ansiDefaultColor: { _ in NSColor.black }))
            let operation = state.operationResetting(baseKey: KEY_CURSOR_COLOR, profileKey: KEY_CURSOR_COLOR, dark: false)
            let value = operation?.profileValues[KEY_CURSOR_COLOR] as? [AnyHashable: Any]
            XCTAssertEqual(describe(value.map { ITAddressBookMgr.decodeColor($0) }),
                           describe(ITAddressBookMgr.decodeColor(original[KEY_CURSOR_COLOR] as? [AnyHashable: Any])),
                           "snapshot \(i)")
        }
    }

    // COLORFGBG is recomputed only for operations that change a color it depends on, so tmux's
    // cursor color changes and their resets skip it.
    func testOnlyForegroundBackgroundAndANSIColorsAffectColorFgBg() {
        let profile = ProfileModel.sharedInstance().defaultBookmark()! as NSDictionary
        let state = EscapeSequenceColorState()
        state.install(EscapeSequenceColorSnapshot(generation: state.generation,
                                                  divorced: true,
                                                  profile: profile,
                                                  originalProfile: profile,
                                                  baselines: [:],
                                                  ansiDefaultColor: { _ in NSColor.black }))
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let setCursor = state.operationSetting(color: red, baseKey: KEY_CURSOR_COLOR)
        XCTAssertEqual(setCursor?.affectsColorFgBg, false)
        // The last remembered color's reset also restores the separate colors setting.
        let resetCursor = state.operationResetting(baseKey: KEY_CURSOR_COLOR, profileKey: KEY_CURSOR_COLOR, dark: false)
        XCTAssertNotNil(resetCursor?.profileValues[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE])
        XCTAssertEqual(resetCursor?.affectsColorFgBg, false)
        for baseKey in [KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, String(format: KEYTEMPLATE_ANSI_X_COLOR, 5)] {
            XCTAssertEqual(state.operationSetting(color: red, baseKey: baseKey)?.affectsColorFgBg, true, baseKey)
            XCTAssertEqual(state.operationResetting(baseKey: baseKey, profileKey: baseKey, dark: false)?.affectsColorFgBg,
                           true, baseKey)
        }
    }

    // tmux pane titles are written to the session's profile without a reload, as often as a
    // program changes its title. That doesn't change any color, so it keeps the fast path.
    func testWritingAnotherKeyWithoutAReloadKeepsTheFastPath() {
        sendToBoth("\u{1b}]12;#ff0000\u{07}")
        fast.setSessionSpecificProfileValues([KEY_TMUX_PANE_TITLE: "EscapeSequenceColorFastPathTests"], reload: false)
        sendToBoth("\u{1b}]112\u{07}")
        assertSameState()
        XCTAssertEqual(pathsTaken(fast), [true, true], "\(pathsTaken(fast))")
    }

    // The main thread changes the session's profile while the mutation thread has handled a color
    // escape sequence whose replay hasn't run yet. The profile change joins threads, which runs the
    // replay in the middle of it. The escape sequence's color must survive in the color map, the
    // session's profile and the sessions model.
    func testProfileChangeWhileAReplayIsPending() {
        executeLeavingSideEffectsPending("\u{1b}]12;#ff0000\u{07}", in: fast)
        let blink = iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: fast.profile!)
        fast.setSessionSpecificProfileValues([KEY_BLINKING_CURSOR: !blink])
        settle(fast)

        let red = "1.000,0.000,0.000"
        XCTAssertEqual(describe(fast.screen.colorMap.color(forKey: kColorMapCursor)), red)
        let guid = fast.profile![KEY_GUID] as! String
        let model = ProfileModel.sessionsInstance().bookmark(withGuid: guid)!
        for key in iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_CURSOR_COLOR) {
            XCTAssertEqual(describe(ITAddressBookMgr.decodeColor(fast.profile![key] as? [AnyHashable: Any])), red, key)
            XCTAssertEqual(describe(ITAddressBookMgr.decodeColor(model[key] as? [AnyHashable: Any])), red, key)
        }
        XCTAssertEqual(iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: fast.profile!), !blink)

        // And a reset restores what the cursor was before.
        send("\u{1b}]112\u{07}", to: fast)
        XCTAssertNotEqual(describe(fast.screen.colorMap.color(forKey: kColorMapCursor)), red)
    }

    // A color set by escape sequence and replayed on the main thread after the user changed it in
    // Edit Session remembers the user's color, as the paused path would have.
    func testReplayAfterEditSessionRemembersTheEditedColor() {
        let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        // The parser handled OSC 12 red with a snapshot from before the edit, and its operation
        // reaches the main thread after the edit.
        let keys = iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_CURSOR_COLOR)
        let operation = EscapeSequenceColorOperation(profileValues: encodedVariants(KEY_CURSOR_COLOR, red),
                                                     baselineKeysToAdd: keys + [KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE])
        fast.setSessionSpecificProfileValues(encodedVariants(KEY_CURSOR_COLOR, green))
        fast.screenApplyEscapeSequenceColorOperation(operation)
        send("\u{1b}]112\u{07}", to: fast)
        XCTAssertEqual(describe(fast.screen.colorMap.color(forKey: kColorMapCursor)), describe(green))
    }

    // A color set for the session in Edit Session becomes what a later reset restores. The edit
    // makes the snapshot out of date, so the next escape sequence takes the paused path, and the
    // one after it the fast path again.
    func testEditSessionBetweenSetAndReset() {
        sendToBoth("\u{1b}]12;#ff0000\u{07}")
        let edit = encodedVariants(KEY_CURSOR_COLOR, NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        for session in [fast!, paused!] {
            session.setSessionSpecificProfileValues(edit)
        }
        assertSameState()
        sendToBoth("\u{1b}]12;#0000ff\u{07}")
        assertSameState()
        sendToBoth("\u{1b}]112\u{07}")
        assertSameState()
        XCTAssertEqual(describe(fast.screen.colorMap.color(forKey: kColorMapCursor)), "0.000,1.000,0.000",
                       "the reset restores the color set in Edit Session")
        XCTAssertEqual(pathsTaken(fast).suffix(2), [false, true], "\(pathsTaken(fast))")
    }

    // With separate light and dark colors, a set writes all three variants and a reset removes the
    // variants the profile lacked.
    func testSeparateColors() {
        for session in [fast!, paused!] {
            session.setSessionSpecificProfileValues([KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true])
        }
        // Take the paused path once to get a current snapshot.
        sendToBoth("\u{1b}]17;#123456\u{07}")
        sendToBoth("\u{1b}]12;#ff0000\u{07}")
        assertSameState()
        sendToBoth("\u{1b}]112\u{07}")
        assertSameState()
        sendToBoth("\u{1b}]117\u{07}")
        assertSameState()
        XCTAssertEqual(pathsTaken(fast).suffix(3), [true, true, true], "\(pathsTaken(fast))")
    }

    // A color bound to the palette writes itself, so setting it takes the paused path. That
    // removes the binding, so the reset after it doesn't need to pause.
    func testPaletteBoundColorTakesThePausedPath() {
        sendToBoth("\u{1b}]1337;SetColors=curbg=i:3\u{07}")
        let before = pathsTaken(fast).count
        sendToBoth("\u{1b}]12;#ff0000\u{07}")
        assertSameState()
        XCTAssertGreaterThan(pathsTaken(fast).count, before)
        XCTAssertFalse(pathsTaken(fast)[before...].contains(true), "\(pathsTaken(fast))")
        sendToBoth("\u{1b}]112\u{07}")
        assertSameState()
        XCTAssertEqual(pathsTaken(fast).last, true, "\(pathsTaken(fast))")
    }

    // OSC 1337;SetColors with a concrete color takes the fast path for the colors it handles.
    func testSetColorsWithAConcreteColor() {
        sendToBoth("\u{1b}]1337;SetColors=fg=ff8800\u{07}")
        assertSameState()
        sendToBoth("\u{1b}]110\u{07}")
        assertSameState()
        XCTAssertEqual(pathsTaken(fast), [true, true])
    }
}
