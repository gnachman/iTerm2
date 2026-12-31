//
//  CloneStateSessionTests.swift
//  ModernTests
//
//  A shell's CloneState report, from the bytes it prints to the state the session keeps.
//

import XCTest
@testable import iTerm2SharedARC

final class CloneStateSessionTests: XCTestCase {
    private var session: PTYSession!
    private var savedTracking = false
    private let key = String(repeating: "a", count: 32)

    override func setUp() {
        super.setUp()
        savedTracking = iTermPreferences.bool(forKey: kPreferenceKeyTrackShellStateForCloning)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyTrackShellStateForCloning)
        session = PTYSession(synthetic: false)
        let screen = session.screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            screen.destructivelySetScreenWidth(80, height: 24, mutableState: mutableState)
        })
    }

    override func tearDown() {
        iTermPreferences.setBool(savedTracking, forKey: kPreferenceKeyTrackShellStateForCloning)
        session = nil
        super.tearDown()
    }

    /// Parses `string` and executes the tokens, as the session does with its shell's output, and
    /// runs the side effects.
    private func feed(_ string: String) {
        let bytes = Array(string.utf8)
        let screen = session.screen
        screen.performBlock(joinedThreads: { terminal, _, _ in
            guard let terminal else {
                return
            }
            let parser = VT100Parser()
            parser.encoding = String.Encoding.utf8.rawValue
            bytes.withUnsafeBufferPointer { buf in
                parser.putStreamData(buf.baseAddress, length: Int32(buf.count))
            }
            var vector = CVector()
            CVectorCreate(&vector, 100)
            _ = parser.addParsedTokens(to: &vector)
            for i in 0..<CVectorCount(&vector) {
                terminal.execute(CVectorGetObject(&vector, i) as! VT100Token)
            }
            CVectorDestroy(&vector)
        })
        screen.waitForQueuedTokensForTesting()
    }

    private func report(_ token: String, _ state: String) -> String {
        return "\u{1b}]1337;CloneState=\(token):\(key):\(state)\u{07}"
    }

    private var hook: String { session.screen.sshHookForTesting("boolargs -") }

    private func frame(channel: Int, _ body: String) -> String {
        func osc134(_ payload: String) -> String {
            return "\u{1b}]134;:\(payload)\u{1b}\\"
        }
        return osc134("%output a 100 \(channel) 0") + body + osc134("%end a")
    }

    func testLocalShellRegistersAndUpdates() throws {
        let token = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed(report(token, "AAA"))
        XCTAssertEqual(session.reportedCloneState(connectionDepth: nil), "AAA")
        feed(report("", "BBB"))
        XCTAssertEqual(session.reportedCloneState(connectionDepth: nil), "BBB")
    }

    func testForgedReportIsDiscarded() throws {
        _ = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed(report(String(repeating: "f", count: 32), "EVIL"))
        XCTAssertNil(session.reportedCloneState(connectionDepth: nil))
    }

    /// A command run at a prompt means the shell started, so its token can't register any more.
    func testTokenExpiresAtTheFirstCommand() throws {
        let token = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}ls\r\n\u{1b}]133;C\u{07}")
        feed(report(token, "LATE"))
        XCTAssertNil(session.reportedCloneState(connectionDepth: nil))
    }

    /// A prompt drawn before the shell started (powerlevel10k's instant prompt, or the last one of
    /// a restarted session) is aborted by the shell's first D mark, which comes before its first
    /// report. No command ran, so the token is still good.
    func testAbortedPromptDoesNotExpireTheToken() throws {
        let token = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}")
        feed("\u{1b}]133;D;0\u{07}")
        feed(report(token, "ZSH"))
        XCTAssertEqual(session.reportedCloneState(connectionDepth: nil), "ZSH")
    }

    /// fish 4 marks its prompt before running the prompt function that reports.
    func testReportAfterThePromptMarkRegisters() throws {
        let token = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed("\u{1b}]133;A\u{07}")
        feed(report(token, "FISH"))
        feed("$ \u{1b}]133;B\u{07}")
        XCTAssertEqual(session.reportedCloneState(connectionDepth: nil), "FISH")
    }

    func testNoTokenWithoutConsent() {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyTrackShellStateForCloning)
        XCTAssertNil(session.cloneTokenForNewLocalShell())
    }

    /// Turning tracking off forgets what was reported at once, and later reports are discarded.
    func testTurningOffForgets() throws {
        let token = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed(report(token, "AAA"))
        iTermPreferences.setBool(false, forKey: kPreferenceKeyTrackShellStateForCloning)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyTrackShellStateForCloning)
        XCTAssertNil(session.reportedCloneState(connectionDepth: nil))
        iTermPreferences.setBool(false, forKey: kPreferenceKeyTrackShellStateForCloning)
        feed(report("", "BBB"))
        iTermPreferences.setBool(true, forKey: kPreferenceKeyTrackShellStateForCloning)
        XCTAssertNil(session.reportedCloneState(connectionDepth: nil))
        feed(report("", "CCC"))
        XCTAssertNil(session.reportedCloneState(connectionDepth: nil))
    }

    /// Only a shell that may report gets a token: not tmux, a script, or a shell running a command.
    func testWhichLaunchesGetAToken() {
        let launcher = "/Applications/iTerm.app/Contents/MacOS/ShellLauncher"
        for (argv, expected) in [
            (["/usr/bin/login", "-fpl", "me", launcher, "--launch_shell"], true),
            (["/usr/bin/login", "-fqpl", "me", launcher, "--launch_shell", "SHELL=/bin/zsh"], true),
            (["/usr/bin/login", "-fqpl", "me", launcher, "--launch_shell", "SHELL=/opt/homebrew/bin/tmux"], false),
            (["/opt/homebrew/bin/fish", "--command=tmux"], false),
            (["/opt/homebrew/bin/nu", "--commands", "tmux"], false),
            (["/usr/bin/login", "-fpl", "me", launcher, "--launch_shell", "-", "-i", "-c", "tmux"], false),
            (["/bin/zsh"], true),
            (["/opt/homebrew/bin/fish", "-l", "--private"], true),
            (["-bash", "-i"], true),
            (["/bin/zsh", "-lc", "make"], false),
            (["/bin/bash", "-c", "make"], false),
            (["/bin/zsh", "script.zsh"], false),
            (["/opt/homebrew/bin/tmux"], false),
            (["/usr/bin/tmux", "-CC"], false),
            (["/usr/bin/vim"], false),
            ([], false),
        ] as [([String], Bool)] {
            XCTAssertEqual(ShellIntegrationInjector.launchesInteractiveShell(argv: argv), expected, "\(argv)")
        }
    }

    /// Clone Session from the menu uses the local shell's state when there's no connection.
    func testMenuUsesTheLocalShellsState() throws {
        XCTAssertNil(session.cloneSourceForMenu())
        let token = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed(report(token, "LOCAL"))
        let source = try XCTUnwrap(session.cloneSourceForMenu())
        XCTAssertEqual(source.state, "LOCAL")
        XCTAssertFalse(source.remote)
    }

    /// Over SSH Integration only the connection's login shell reports, with its own token.
    func testSSHIntegrationLoginShellReports() throws {
        let local = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        let remote = try XCTUnwrap(session.cloneTokenForConnection(depth: 0))
        // Another process the framer runs can't report, nor can the remote use the local token.
        feed(hook + frame(channel: 1, report(remote, "OTHER")) + frame(channel: -1, report(local, "LOCALTOKEN")))
        XCTAssertNil(session.reportedCloneState(connectionDepth: 0))
        XCTAssertNil(session.reportedCloneState(connectionDepth: nil))
        feed(hook + frame(channel: -1, report(remote, "REMOTE")))
        XCTAssertEqual(session.reportedCloneState(connectionDepth: 0), "REMOTE")
        XCTAssertNil(session.reportedCloneState(connectionDepth: nil))
        session.cloneStateConnectionDidEnd(depth: 0)
        XCTAssertNil(session.reportedCloneState(connectionDepth: 0))
    }

    /// Over SSH Integration the menu clones the connection's login shell, never the local
    /// shell's state, which describes another host.
    func testMenuUsesTheConnectionsState() throws {
        let local = try XCTUnwrap(session.cloneTokenForNewLocalShell())
        feed(report(local, "LOCAL"))
        let remote = try XCTUnwrap(session.cloneTokenForConnection(depth: 0))
        XCTAssertNil(session.cloneSource(innermostConnectionDepth: 0), "It doesn't fall back to the local state")
        feed(hook + frame(channel: -1, report(remote, "REMOTE")))
        let source = try XCTUnwrap(session.cloneSource(innermostConnectionDepth: 0))
        XCTAssertEqual(source.state, "REMOTE")
        XCTAssertTrue(source.remote)
    }

    /// A connection without a framer can't open another, so the menu says so before trying.
    @MainActor
    func testMenuExplainsAConnectionThatCantOpenAnother() throws {
        let remote = try XCTUnwrap(session.cloneTokenForConnection(depth: 0))
        feed(hook + frame(channel: -1, report(remote, "REMOTE")))
        XCTAssertNil(CloneSessionBuiltInFunction.remoteHost(of: session))
        let recorder = WarningRecorder()
        iTermWarning.setWarningHandler(recorder)
        defer {
            iTermWarning.setWarningHandler(nil)
        }
        var duplicated = false
        // As the menu reads it when the session's innermost connection is at depth 0.
        CloneSessionMenu.clone(session,
                               source: { self.session.cloneSource(innermostConnectionDepth: 0) },
                               placement: .tab,
                               window: nil) {
            duplicated = true
        }
        XCTAssertEqual(recorder.warnings.count, 1)
        XCTAssertTrue(recorder.warnings.first?.contains("another SSH Integration connection") ?? false)
        XCTAssertFalse(duplicated, "Cancel was chosen")
    }
}

/// Records warnings and answers each with its second button.
private final class WarningRecorder: NSObject, iTermWarningHandler {
    var warnings = [String]()

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warnings.append(alert.informativeText)
        return .alertSecondButtonReturn
    }
}

/// Reading the directory out of the state a shell reports.
final class CloneStateWordsTests: XCTestCase {
    /// The directory is the first word of the state, quoted as the shells quote it.
    func testDirectoryOfAState() {
        let value = CloneSessionBuiltInFunction.environmentValue(for: #"'/tmp/it'\''s dir' 'A=1 2' B"#)
        XCTAssertEqual(CloneStateWords.directory(inEnvironmentValue: value), "/tmp/it's dir")
        XCTAssertEqual(CloneStateWords.firstWord("'/home/me'"), "/home/me")
        XCTAssertEqual(CloneStateWords.firstWord(#"a\ b c"#), "a b")
        XCTAssertNil(CloneStateWords.firstWord("'unterminated"))
        XCTAssertNil(CloneStateWords.firstWord(""))
        XCTAssertNil(CloneStateWords.directory(inEnvironmentValue: "!!!"))
    }
}
