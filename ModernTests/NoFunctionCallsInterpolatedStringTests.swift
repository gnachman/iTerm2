//
//  NoFunctionCallsInterpolatedStringTests.swift
//  iTerm2 ModernTests
//
//  An interpolated string that starts with \! may not call functions. Badge formats set by control
//  sequence rely on this. Checking for function calls when the badge is set is not enough because a
//  call with an undefined variable for an argument parses as an error until the variable is defined,
//  and a control sequence can define it afterwards.
//

import XCTest
@testable import iTerm2SharedARC

final class NoFunctionCallsInterpolatedStringTests: XCTestCase, iTermObject {
    private var savedBIFs: Any?
    private var scope: iTermVariableScope!
    private var calls = [String]()

    // Each uses user.A as an argument and hides the call in a different place.
    private let formatsWithCalls = [
        #"\(probe(format: user.A, backing_var: &user.out))"#,
        #"\(1 + probe(format: user.A, backing_var: &user.out))"#,
        #"\(1 == 1 ? probe(format: user.A, backing_var: &user.out) : "n")"#,
        #"\("nested \(probe(format: user.A, backing_var: &user.out))")"#,
        #"\("\("\(probe(format: user.A, backing_var: &user.out))")")"#,
        #"\([probe(format: user.A, backing_var: &user.out)])"#,
        #"\(user.array[probe(format: user.A, backing_var: &user.out)])"#,
        #"\("\!\(probe(format: user.A, backing_var: &user.out))")"#,
        #"\!\(probe(format: user.A, backing_var: &user.out))"#,
        #"\(user.A) then \(probe(format: user.A, backing_var: &user.out))"#,
    ]

    override func setUp() {
        super.setUp()
        savedBIFs = iTermBuiltInFunctions.sharedInstance().savedState()
        calls = []
        let probe = iTermBuiltInFunction(
            name: "probe",
            arguments: ["format": NSString.self,
                        "backing_var": iTermVariableReference<AnyObject>.self],
            optionalArguments: [],
            defaultValues: [:],
            context: [],
            sideEffectsPlaceholder: nil
        ) { [weak self] parameters, completion in
            self?.calls.append(parameters["format"] as? String ?? "")
            completion(NSNumber(value: 0), nil)
        }
        iTermBuiltInFunctions.sharedInstance().register(probe, namespace: nil)

        scope = iTermVariableScope()
        scope.add(iTermVariables(context: [], owner: self), toScopeNamed: nil)
        let user = iTermVariables(context: [], owner: self)
        user.isUserWritable = true
        scope.setValue(user, forVariableNamed: "user")
        scope.setValue(["first"] as NSArray, forVariableNamed: "user.array")
    }

    override func tearDown() {
        if let savedBIFs {
            iTermBuiltInFunctions.sharedInstance().restoreState(savedBIFs)
        }
        super.tearDown()
    }

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    private func evaluate(_ string: String) -> (value: String?, error: Error?) {
        let evaluator = iTermExpressionEvaluator(interpolatedString: string, scope: scope)
        evaluator.evaluate(withTimeout: 0, sideEffectsAllowed: false) { _ in }
        return (evaluator.value as? String, evaluator.error)
    }

    private func disablingCalls(_ string: String) -> String {
        return iTermExpressionParser.interpolatedString(byDisablingFunctionCalls: string)
    }

    // Without this the other tests could pass because of a mistake in a format. The exceptions are
    // formats with the marker and the one with a call in an array index, which is always an error.
    func testFormatsCallFunctionWhenNotDisabled() {
        scope.setValue("x" as NSString, forVariableNamed: "user.A")
        for format in formatsWithCalls where !format.contains(#"\!"#) && !format.contains("user.array") {
            calls = []
            _ = evaluate(format)
            XCTAssertEqual(calls, ["x"], format)
        }
    }

    func testDisabledFormatsNeverCallFunction() {
        for format in formatsWithCalls {
            scope.setValue(nil, forVariableNamed: "user.A")
            _ = evaluate(disablingCalls(format))
            scope.setValue("x" as NSString, forVariableNamed: "user.A")
            XCTAssertNotNil(evaluate(disablingCalls(format)).error, format)
            XCTAssertEqual(calls, [], format)
        }
    }

    // The marker affects only the string it is in. Parsers are separate objects, but make sure
    // nothing leaks.
    func testMarkerDoesNotAffectOtherStrings() {
        scope.setValue("x" as NSString, forVariableNamed: "user.A")
        _ = evaluate(disablingCalls(formatsWithCalls[0]))
        XCTAssertEqual(calls, [])
        _ = evaluate(formatsWithCalls[0])
        XCTAssertEqual(calls, ["x"])
    }

    func testDisablingCallsPreservesValue() {
        scope.setValue("main" as NSString, forVariableNamed: "user.branch")
        for format in ["plain",
                       "",
                       #"tab\there"#,
                       #"on \(user.branch)"#,
                       #"undefined: \(user.nope)."#,
                       #"\(user.nope? == null ? "a" : "b")"#,
                       #"\(user.array[0])"#] {
            let result = evaluate(disablingCalls(format))
            XCTAssertNil(result.error, format)
            XCTAssertEqual(result.value, evaluate(format).value, format)
        }
        XCTAssertEqual(evaluate(disablingCalls(#"on \(user.branch)"#)).value, "on main")
    }

    func testStringWithoutExpressionsIsUnchanged() {
        XCTAssertEqual(disablingCalls("plain"), "plain")
    }

    func testValueUpdatesWhenVariableChanges() {
        let updated = expectation(description: "updated")
        let swiftyString = iTermSwiftyString(string: disablingCalls(#"on \(user.branch)"#),
                                             scope: scope,
                                             sideEffectsAllowed: false) { value, _ in
            let string = value as? String ?? ""
            if string == "on main" {
                updated.fulfill()
            }
            return string
        }
        XCTAssertEqual(swiftyString.evaluatedString, "on ")
        scope.setValue("main" as NSString, forVariableNamed: "user.branch")
        wait(for: [updated], timeout: 60)
        swiftyString.invalidate()
    }

    // The end-to-end attack: set a badge format that fails to parse, then define the variable.
    func testBadgeSetByControlSequenceCannotCallFunction() throws {
        for format in formatsWithCalls {
            let session = try XCTUnwrap(PTYSession(synthetic: false))
            session.profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
            let delegate = session as VT100ScreenDelegate
            delegate.screenSetBadgeFormat(Data(format.utf8).base64EncodedString())
            delegate.screenSetUserVar("A=" + Data("x".utf8).base64EncodedString())
            let stored = session.profile?[KEY_BADGE_FORMAT] as? String ?? ""
            if !stored.isEmpty {
                XCTAssertEqual(stored, disablingCalls(format))
                XCTAssertTrue(stored.hasPrefix(#"\!"#))
                let evaluator = iTermExpressionEvaluator(interpolatedString: stored,
                                                         scope: session.genericScope)
                evaluator.evaluate(withTimeout: 0, sideEffectsAllowed: false) { _ in }
            }
            XCTAssertEqual(calls, [], format)
        }
    }

    func testReportedBypassIsStoredWithCallsDisabled() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        (session as VT100ScreenDelegate).screenSetBadgeFormat(
            Data(formatsWithCalls[0].utf8).base64EncodedString())
        XCTAssertEqual(session.profile?[KEY_BADGE_FORMAT] as? String, #"\!"# + formatsWithCalls[0])
    }

    // MARK: - Other ways for untrusted text to become an interpolated string

    private let call = #"\(probe(format: "x", backing_var: &user.out))"#

    private func makeSession() throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        return session
    }

    private func evaluate(_ string: String, in session: PTYSession) -> String? {
        let evaluator = iTermExpressionEvaluator(interpolatedString: string,
                                                 scope: session.genericScope)
        evaluator.evaluate(withTimeout: 0, sideEffectsAllowed: false) { _ in }
        return evaluator.value as? String
    }

    func testTitleSetByTriggerCannotCallFunction() throws {
        let session = try makeSession()
        (session as VT100ScreenDelegate).triggerSideEffectSetTitle(call)
        let format = session.genericScope.value(forVariableName: "autoNameFormat") as? String
        XCTAssertEqual(format, #"\!"# + call)
        XCTAssertEqual(calls, [])
    }

    func testTitleSetByTriggerCanUseVariables() throws {
        let session = try makeSession()
        session.genericScope.setValue("main" as NSString, forVariableNamed: "user.branch")
        (session as VT100ScreenDelegate).triggerSideEffectSetTitle(#"on \(user.branch)"#)
        // The name is updated asynchronously.
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            session.genericScope.value(forVariableName: "autoName") as? String == "on main"
        }, object: nil)
        wait(for: [updated], timeout: 60)
    }

    func testBackgroundImageSetByControlSequenceIsLiteral() throws {
        let session = try makeSession()
        session.perform(NSSelectorFromString("naggingControllerSetBackgroundImageToFileWithName:"),
                        with: "/tmp/" + call)
        let stored = try XCTUnwrap(session.profile?[KEY_BACKGROUND_IMAGE_LOCATION] as? String)
        XCTAssertEqual(evaluate(stored, in: session), "/tmp/" + call)
        XCTAssertEqual(calls, [])
    }

    func testProfilePropertiesSetByControlSequenceCannotCallFunction() throws {
        let session = try makeSession()
        let properties: [String: Any] = [KEY_BADGE_FORMAT: call,
                                         KEY_SUBTITLE: call,
                                         KEY_NAME: "plain",
                                         KEY_BLUR: true]
        session.perform(NSSelectorFromString("naggingControllerSetProfileProperties:"),
                        with: properties)
        XCTAssertEqual(session.profile?[KEY_BADGE_FORMAT] as? String, #"\!"# + call)
        XCTAssertEqual(session.profile?[KEY_SUBTITLE] as? String, #"\!"# + call)
        XCTAssertEqual(session.profile?[KEY_NAME] as? String, "plain")
        XCTAssertEqual(session.profile?[KEY_BLUR] as? Bool, true)
        XCTAssertEqual(calls, [])
    }

    func testEscapingForInterpolatedStringRoundTrips() {
        for string in [call, #"a\b"#, #"a\\(b)"#, #"A\n"#, #"say "hi""#, #"\!x"#, "", #"\"#] {
            let escaped = (string as NSString).escapingForInterpolated()
            XCTAssertEqual(evaluate(escaped).value, string)
        }
        XCTAssertEqual(calls, [])
    }

    func testSubstitutedValuesAreLiteral() {
        let values = ["$$PATH$$": #"/"a"\"# + call]
        for format in ["in $$PATH$$", #"in \("$$PATH$$")"#] {
            let string = (format as NSString).interpolatedString(byPerformingSubstitutions: values)
            XCTAssertEqual(evaluate(string).value, "in " + values["$$PATH$$"]!)
        }
        XCTAssertEqual(calls, [])
    }

    // A backslash before a variable must not combine with the value, as in DOMAIN\$$USER$$.
    func testBackslashBeforeSubstitutedValueIsLiteral() {
        scope.setValue("x" as NSString, forVariableNamed: "user.A")
        for value in ["(probe(format: user.A, backing_var: &user.out))", "nick", #"\x"#, #""q"#, ""] {
            let values = ["$$USER$$": value, "$$EMPTY$$": "", "$$A.B$$": value]
            for (format, expected) in [(#"D\$$USER$$"#, #"D\"# + value),
                                       (#"D\\$$USER$$"#, #"D\"# + value),
                                       (#"D\\\$$USER$$"#, #"D\\"# + value),
                                       (#"D\$$EMPTY$$$$USER$$"#, #"D\"# + value),
                                       (#"D\$$A.B$$"#, #"D\"# + value),
                                       (#"\("D\$$USER$$")"#, #"D\"# + value)] {
                let string = (format as NSString).interpolatedString(byPerformingSubstitutions: values) as String
                let result = evaluate(string)
                XCTAssertNil(result.error, string)
                XCTAssertEqual(result.value, expected, string)
            }
        }
        XCTAssertEqual(calls, [])
        // There is nothing to protect if no variable is replaced.
        XCTAssertEqual((#"a\$$OTHER$$"# as NSString).interpolatedString(byPerformingSubstitutions: ["$$USER$$": "x"]),
                       #"a\$$OTHER$$"#)
    }

    private func statusBarLayout(_ components: [(String, [String: Any])]) -> [String: Any] {
        ["components": components.map { name, knobs in
            ["class": name, "configuration": ["knobs": knobs]] as [String: Any]
        },
         "advanced configuration": ["algorithm": 1]]
    }

    func testStatusBarLayoutSetByControlSequenceCannotCallFunction() throws {
        let layout = statusBarLayout([
            ("iTermStatusBarSwiftyStringComponent", ["expression": call, "other": 1]),
            ("iTermStatusBarActionComponent", ["action": ["title": "OK", "action": 60, "parameter": "f()"] as [String: Any]]),
            ("iTermStatusBarClockComponent", ["format": "h:mm"]),
            ("iTermStatusBarFunctionCallComponent", ["invocation": "f()"]),
            ("iTermStatusBarRPCProvidedTextComponent", [:]),
            ("iTermStatusBarRPCProvidedAttributedTextComponent", [:]),
            ("NoSuchClass", [:])])
        let safe = UntrustedProfileProperties.safeProperties(from: [KEY_STATUS_BAR_LAYOUT: layout,
                                                                    KEY_SHOW_STATUS_BAR: true])
        let expected = statusBarLayout([
            ("iTermStatusBarSwiftyStringComponent", ["expression": #"\!"# + call, "other": 1]),
            ("iTermStatusBarClockComponent", ["format": "h:mm"])])
        XCTAssertEqual(safe[KEY_STATUS_BAR_LAYOUT] as? NSDictionary, expected as NSDictionary)
        XCTAssertEqual(safe[KEY_SHOW_STATUS_BAR] as? Bool, true)
    }

    func testMalformedStatusBarLayoutIsMadeSafe() {
        let safe = UntrustedProfileProperties.safeProperties(from: [
            KEY_STATUS_BAR_LAYOUT: ["components": ["x", ["class": 1], 2] as [Any]]])
        XCTAssertEqual(safe[KEY_STATUS_BAR_LAYOUT] as? NSDictionary, ["components": [Any]()])
    }

    // An app can name any class. Sending a message to some of them, such as Object, crashes. This has
    // to be safe before the user agrees to the change.
    func testStatusBarLayoutWithUnusableClassIsMadeSafe() throws {
        let names = ["Object", "__NSAtom", "_NSZombie_", "__NSGenericDeallocHandler", "NSProxy", "NSObject"]
        let layout = statusBarLayout(names.map { ($0, [:]) } + [("iTermStatusBarClockComponent", [:])])
        let safe = UntrustedProfileProperties.safeProperties(from: [KEY_STATUS_BAR_LAYOUT: layout])
        XCTAssertEqual(safe[KEY_STATUS_BAR_LAYOUT] as? NSDictionary,
                       statusBarLayout([("iTermStatusBarClockComponent", [:])]) as NSDictionary)
        // A layout can also come from elsewhere, such as an imported profile.
        XCTAssertEqual(iTermStatusBarLayout(dictionary: layout, scope: nil).components.count, 1)
    }

    func testStatusBarComponentWithMalformedConfigurationIsRemoved() {
        let safe = UntrustedProfileProperties.safeProperties(from: [
            KEY_STATUS_BAR_LAYOUT: ["components": [["class": "iTermStatusBarClockComponent",
                                                    "configuration": "x"]]]])
        XCTAssertEqual(safe[KEY_STATUS_BAR_LAYOUT] as? NSDictionary, ["components": [Any]()])
    }

    func testTabContentLinesSetByControlSequenceCannotCallFunction() {
        let safe = UntrustedProfileProperties.safeProperties(from: [
            KEY_TAB_CONTENT_LINES: ["path": ["text": call, "bold": true] as [String: Any]]])
        XCTAssertEqual(safe[KEY_TAB_CONTENT_LINES] as? NSDictionary,
                       ["path": ["text": #"\!"# + call, "bold": true] as [String: Any]])
    }

    func testDirectorySetByControlSequenceIsMarked() {
        let safe = UntrustedProfileProperties.safeProperties(from: [
            KEY_WORKING_DIRECTORY: "#{pane_current_path}#(id)",
            KEY_AWDS_TAB_DIRECTORY: call,
            KEY_AWDS_PANE_DIRECTORY: "/tmp"])
        XCTAssertEqual(safe as NSDictionary, [KEY_WORKING_DIRECTORY: #"\!#{pane_current_path}#(id)"#,
                                              KEY_AWDS_TAB_DIRECTORY: #"\!"# + call,
                                              KEY_AWDS_PANE_DIRECTORY: "/tmp"])
        // Without tmux the directory is as given.
        XCTAssertEqual(evaluate(#"\!#{pane_current_path}#(id)"#).value, "#{pane_current_path}#(id)")
    }

    // MARK: - Combining marks

    // Foundation's searches are not literal by default. They do not find a character that has one
    // of these after it, but the parser does.
    private let combiningMarks = ["\u{301}", "\u{fe0f}", "\u{20e3}", "\u{200d}"]

    func testMarkerFollowedByCombiningMarkDisablesCalls() {
        for mark in combiningMarks {
            let marked = disablingCalls(mark + call)
            XCTAssertEqual(Array(marked.utf16), Array((#"\!"# + mark + call).utf16))
            XCTAssertNotNil(evaluate(marked).error)
            for segment in TabContentSegment.split(marked) {
                _ = evaluate(segment.source)
            }
            // An expression that begins with a combining mark.
            XCTAssertEqual(Array(disablingCalls(#"\("# + mark + "x)").utf16),
                           Array((#"\!\("# + mark + "x)").utf16))
        }
        XCTAssertEqual(calls, [])
    }

    func testEscapingCharactersFollowedByCombiningMarks() {
        for mark in combiningMarks {
            let escaped = (#"\"# + mark as NSString).escapingForInterpolated() as String
            XCTAssertEqual(Array(escaped.utf16), Array((#"\\"# + mark).utf16))
            let quotes = (#"""# + mark + #"\"# + mark as NSString).escapingQuotes() as String
            XCTAssertEqual(Array(quotes.utf16), Array((#"\""# + mark + #"\\"# + mark).utf16))
        }
    }

    // Text that begins with \! but that this did not mark keeps its \!. Doing it again changes nothing.
    func testUnmarkedTextBeginningWithMarkerKeepsIt() {
        scope.setValue("x" as NSString, forVariableNamed: "user.A")
        let variable = #"\(user.A)"#
        for text in [#"\!important"#, #"\!"#, #"\!\!b"#, #"\!\\b"#, #"\!\!"# + variable, #"\!\!\!"# + variable] {
            let marked = disablingCalls(text)
            XCTAssertEqual(disablingCalls(marked), marked, text)
            let result = evaluate(marked)
            XCTAssertNil(result.error, text)
            XCTAssertEqual(result.value, String(evaluate("a" + text).value?.dropFirst() ?? ""), text)
            XCTAssertEqual(text.contains(#"\("#),
                           iTermExpressionParser.functionCallsAreDisabled(inInterpolatedString: marked), text)
        }
        for text in [#"\!\!"# + call, #"\!\!\!"# + call] {
            let marked = disablingCalls(text)
            XCTAssertEqual(disablingCalls(marked), marked, text)
            XCTAssertNotNil(evaluate(marked).error, text)
        }
        // This is what marking gives, so it is unchanged and evaluates without its marker.
        XCTAssertEqual(disablingCalls(#"\!on \(user.A)"#), #"\!on \(user.A)"#)
        XCTAssertEqual(calls, [])
    }

    func testBadgeBeginningWithMarkerFromControlSequenceKeepsIt() throws {
        let session = try makeSession()
        (session as VT100ScreenDelegate).screenSetBadgeFormat(Data(#"\!important"#.utf8).base64EncodedString())
        let stored = try XCTUnwrap(session.profile?[KEY_BADGE_FORMAT] as? String)
        XCTAssertEqual(evaluate(stored, in: session), #"\!important"#)
    }

    func testDirectoryBeginningWithMarkerKeepsIt() {
        for text in [#"\!/tmp"#, #"\!"#, #"\!\!x"#, #"\!\!#x"#] {
            let directory: String = iTermExpressionParser.untrustedDirectory(text)
            XCTAssertEqual(iTermExpressionParser.untrustedDirectory(directory), directory, text)
            XCTAssertTrue(iTermExpressionParser.functionCallsAreDisabled(inInterpolatedString: directory), text)
            XCTAssertEqual(evaluate(directory).value, String(evaluate("a" + text).value?.dropFirst() ?? ""), text)
        }
    }

    func testDisablingCallsTwiceIsTheSameAsOnce() {
        XCTAssertEqual(disablingCalls(disablingCalls(call)), #"\!"# + call)
        let directory: String = iTermExpressionParser.untrustedDirectory("#(id)")
        XCTAssertEqual(iTermExpressionParser.untrustedDirectory(directory), #"\!#(id)"#)
    }

    // MARK: - Substitutions in the profile’s name

    private func sessionNamed(_ name: String, substitutions: [String: String]) throws -> PTYSession {
        let session = try makeSession()
        session.setSessionSpecificProfileValues([KEY_NAME: name])
        performSubstitutions(substitutions, in: session)
        return session
    }

    private func performSubstitutions(_ substitutions: [String: String], in session: PTYSession) {
        let request = iTermSessionAttachOrLaunchRequest(
            session: session,
            canPrompt: false,
            objectType: .tabObject,
            hasServerConnection: false,
            serverConnection: iTermGeneralServerConnection(),
            urlString: nil,
            allowURLSubs: false,
            environment: nil,
            customShell: nil,
            oldCWD: nil,
            forceUseOldCWD: false,
            command: nil,
            isUTF8: nil,
            substitutions: substitutions,
            windowController: nil,
            ready: nil,
            completion: nil)
        _ = request.perform(NSSelectorFromString("didComputeSubstitutions"))
    }

    private func autoNameFormat(_ session: PTYSession) -> String? {
        return session.genericScope.value(forVariableName: "autoNameFormat") as? String
    }

    func testSubstitutedNameIsLiteralInProfileAndEscapedInFormat() throws {
        for value in [#"DOMAIN\bob"#, #"a"b"#, call] {
            let session = try sessionNamed("ssh $$USER$$", substitutions: ["$$USER$$": value])
            XCTAssertEqual(session.profile?[KEY_NAME] as? String, "ssh " + value)
            let format = try XCTUnwrap(autoNameFormat(session))
            XCTAssertEqual(evaluate(format, in: session), "ssh " + value)

            // A session made from this one’s profile, as when restoring or duplicating it.
            let other = try XCTUnwrap(PTYSession(synthetic: false))
            other.profile = try XCTUnwrap(session.profile)
            performSubstitutions([:], in: other)
            XCTAssertEqual(other.profile?[KEY_NAME] as? String, "ssh " + value)
            XCTAssertEqual(autoNameFormat(other), format)
        }
        XCTAssertEqual(calls, [])
    }

    func testExpressionInNameWithSubstitutionStillWorks() throws {
        let session = try sessionNamed(#"\(user.branch) $$USER$$"#,
                                       substitutions: ["$$USER$$": #"a\b"#])
        session.genericScope.setValue("main" as NSString, forVariableNamed: "user.branch")
        XCTAssertEqual(evaluate(try XCTUnwrap(autoNameFormat(session)), in: session), #"main a\b"#)
    }

    func testRenamingAfterSubstitutionUsesNewName() throws {
        let session = try sessionNamed("ssh $$USER$$", substitutions: ["$$USER$$": #"DOMAIN\bob"#])
        session.setSessionSpecificProfileValues([KEY_NAME: "new"])
        XCTAssertEqual(autoNameFormat(session), "new")
    }

    func testNameWithoutSubstitutionsDoesNotChangeProfile() throws {
        let session = try makeSession()
        let before = try XCTUnwrap(session.profile) as NSDictionary
        performSubstitutions([:], in: session)
        XCTAssertEqual(try XCTUnwrap(session.profile) as NSDictionary, before)
        XCTAssertFalse(session.isDivorced)
    }

    func testControlSequenceCannotSetSubstitutedName() {
        let safe = UntrustedProfileProperties.safeProperties(from: [
            SubstitutedProfileName.profileKey: ["Name": "x", "Format": call]])
        XCTAssertEqual(safe as NSDictionary, [:])
    }

    // MARK: - Variable bindings

    // A binding is an expression, not an interpolated string, so the marker can't make it safe.
    func testControlSequenceCannotSetBindings() throws {
        let session = try makeSession()
        session.perform(NSSelectorFromString("naggingControllerSetProfileProperties:"),
                        with: [KEY_BINDINGS: [KEY_BADGE_FORMAT: "user.A",
                                              KEY_SUBTITLE: ["expression": #"probe(format: "x", backing_var: &user.out)"#]],
                               KEY_BLUR: true] as [String: Any])
        XCTAssertEqual(session.profile?[KEY_BINDINGS] as? NSDictionary ?? [:], [:])
        XCTAssertEqual(session.profile?[KEY_BLUR] as? Bool, true)
        XCTAssertEqual(calls, [])
    }

    // Don't ask the user to allow something that will be ignored.
    func testUserIsNotAskedToAllowOnlyIgnoredProperties() throws {
        func announcementCount(_ properties: [String: Any]) throws -> Int {
            let session = try makeSession()
            (session as VT100ScreenDelegate).screenSetProfileProperties(properties)
            return (session.value(forKey: "announcements") as? NSDictionary)?.count ?? 0
        }
        XCTAssertEqual(try announcementCount([KEY_BINDINGS: [KEY_BLUR: "user.A"]]), 0)
        XCTAssertEqual(try announcementCount([KEY_BINDINGS: [KEY_BLUR: "user.A"], KEY_BLUR: true]), 1)
    }

    // MARK: - Titles

    func testTitleSetByControlSequenceCannotCallFunction() throws {
        for mark in [""] + combiningMarks {
            let session = try makeSession()
            let title = #"\("# + mark + call.dropFirst(2)
            (session as VT100ScreenDelegate).screenSetIconName(title)
            let format = try XCTUnwrap(autoNameFormat(session))
            XCTAssertFalse((format as NSString).interpolatedStringContainsNonliteral(), format)
            _ = evaluate(format, in: session)
        }
        XCTAssertEqual(calls, [])
    }
}
