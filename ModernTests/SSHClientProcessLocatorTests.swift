//
//  SSHClientProcessLocatorTests.swift
//  iTerm2
//
//  F-786: after a restart, a session that reattached to its job resets its SSH Integration
//  framers only if an it2ssh or ssh client still runs in the job.
//

import XCTest
@testable import iTerm2SharedARC

private final class FakeProcessInspector: SSHClientProcessInspecting {
    struct Info {
        var parent: pid_t
        var arguments: [String]?
    }
    var processes = [pid_t: Info]()

    func arguments(of pid: pid_t) -> [String]? {
        return processes[pid]?.arguments
    }

    func childPIDs(of pid: pid_t) -> [pid_t] {
        return processes.filter { $0.value.parent == pid }.map { $0.key }.sorted()
    }
}

final class SSHClientProcessLocatorTests: XCTestCase {
    private let it2sshArgs = ["bash", "/Users/me/.iterm2/it2ssh", "example.com"]

    // A restored session's job still runs ssh only if an ssh client or it2ssh is among its
    // descendants.
    func testFindsSSHClientAmongDescendants() {
        let inspector = FakeProcessInspector()
        // login (100) -> zsh (110) -> it2ssh (120) -> ssh (130)
        inspector.processes[110] = .init(parent: 100, arguments: ["-zsh"])
        inspector.processes[120] = .init(parent: 110, arguments: it2sshArgs)
        inspector.processes[130] = .init(parent: 120, arguments: ["/usr/bin/ssh", "-t", "example.com"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertTrue(locator.hasSSHClient(amongDescendantsOf: 100))

        // ssh died while iTerm2 was down: only the shell is left.
        inspector.processes[120] = nil
        inspector.processes[130] = nil
        XCTAssertFalse(locator.hasSSHClient(amongDescendantsOf: 100))

        // Not fooled by something merely named like ssh.
        inspector.processes[140] = .init(parent: 110, arguments: ["/usr/bin/sshd-keygen-wrapper"])
        XCTAssertFalse(locator.hasSSHClient(amongDescendantsOf: 100))
        XCTAssertFalse(locator.hasSSHClient(amongDescendantsOf: 0))
    }

    func testPlainSSHClientStartedByAShell() {
        let inspector = FakeProcessInspector()
        // login (100) -> zsh (110) -> ssh (120) -> sh -c (130) -> ssh, a ProxyCommand (140)
        inspector.processes[100] = .init(parent: 1, arguments: ["login", "-pf", "me"])
        inspector.processes[110] = .init(parent: 100, arguments: ["-zsh"])
        inspector.processes[120] = .init(parent: 110, arguments: ["ssh", "-p", "2222", "host"])
        inspector.processes[130] = .init(parent: 120, arguments: ["/bin/sh", "-c", "ssh -W %h:%p jump"])
        inspector.processes[140] = .init(parent: 130, arguments: ["ssh", "-W", "host:2222", "jump"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100),
                       .init(arguments: ["ssh", "-p", "2222", "host"], startedByShell: true))
    }

    // A profile whose command is ssh: Duplicate Session would run it again.
    func testPlainSSHClientStartedByTheSession() {
        let inspector = FakeProcessInspector()
        inspector.processes[100] = .init(parent: 1, arguments: ["/usr/bin/ssh", "host"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100),
                       .init(arguments: ["/usr/bin/ssh", "host"], startedByShell: false))

        // Under login, still not started by a shell.
        inspector.processes[100] = .init(parent: 1, arguments: ["login", "-pf", "me"])
        inspector.processes[110] = .init(parent: 100, arguments: ["ssh", "host"])
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100),
                       .init(arguments: ["ssh", "host"], startedByShell: false))
    }

    // A profile's command run in the login shell (`-fish -i -c 'ssh host'`): fish and tcsh fork
    // ssh rather than exec it, and Duplicate Session would run it again.
    func testSSHUnderAShellRunningACommandIsNotStartedByAShell() {
        let inspector = FakeProcessInspector()
        inspector.processes[100] = .init(parent: 1, arguments: ["login", "-pf", "me"])
        inspector.processes[110] = .init(parent: 100, arguments: ["-fish", "-i", "-c", "ssh host"])
        inspector.processes[120] = .init(parent: 110, arguments: ["ssh", "host"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.startedByShell, false)
    }

    // A tunnel or other ssh that isn't a login is passed over for the one that is.
    func testNoninteractiveSSHIsSkipped() {
        let inspector = FakeProcessInspector()
        inspector.processes[110] = .init(parent: 100, arguments: ["-zsh"])
        inspector.processes[111] = .init(parent: 110, arguments: ["ssh", "-N", "-L", "8080:x:80", "tunnel"])
        inspector.processes[112] = .init(parent: 110, arguments: ["ssh", "-fN", "other"])
        inspector.processes[113] = .init(parent: 110, arguments: ["ssh", "-W", "h:22", "jump"])
        inspector.processes[114] = .init(parent: 110, arguments: ["ssh", "-p2222", "-L", "1:x:1", "host"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.arguments,
                       ["ssh", "-p2222", "-L", "1:x:1", "host"])
        inspector.processes[114] = nil
        XCTAssertNil(locator.plainSSHClient(amongDescendantsOf: 100))
    }

    private func isLogin(_ arguments: [String]) -> Bool {
        let inspector = FakeProcessInspector()
        inspector.processes[110] = .init(parent: 100, arguments: ["-zsh"])
        inspector.processes[111] = .init(parent: 110, arguments: arguments)
        return SSHClientProcessLocator(inspector: inspector).plainSSHClient(amongDescendantsOf: 100) != nil
    }

    func testWhichSSHIsALogin() {
        XCTAssertTrue(isLogin(["ssh", "host"]))
        XCTAssertTrue(isLogin(["ssh", "-p2222", "-A", "host"]))
        // A value holding an option letter is not that option.
        XCTAssertTrue(isLogin(["ssh", "-oGatewayPorts=yes", "host"]))
        XCTAssertTrue(isLogin(["ssh", "-o", "GatewayPorts=yes", "host"]))
        // ssh reads options after the destination too.
        XCTAssertTrue(isLogin(["ssh", "host", "-A"]))
        XCTAssertTrue(isLogin(["ssh", "-t", "host", "tmux", "attach"]))
        XCTAssertTrue(isLogin(["ssh", "--", "host"]))
        XCTAssertFalse(isLogin(["ssh", "--", "host", "-A"]))

        // -L takes the next word, so 8080:x:80 is not the destination.
        XCTAssertFalse(isLogin(["ssh", "-L", "8080:x:80", "-N", "tunnel"]))
        XCTAssertFalse(isLogin(["ssh", "tunnel", "-N", "-L", "8080:x:80"]))
        XCTAssertFalse(isLogin(["ssh", "host", "-fN"]))
        XCTAssertFalse(isLogin(["ssh", "host", "tail", "-f", "log"]))
        XCTAssertFalse(isLogin(["ssh", "-s", "host", "sftp"]))
        XCTAssertFalse(isLogin(["ssh", "-V"]))
    }

    // xonsh runs as an argument to python.
    func testPlainSSHClientUnderXonsh() {
        let inspector = FakeProcessInspector()
        inspector.processes[100] = .init(parent: 1, arguments: ["/usr/bin/python3", "/usr/local/bin/xonsh"])
        inspector.processes[110] = .init(parent: 100, arguments: ["ssh", "host"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.startedByShell, true)
        // How macOS reports framework Python, as Homebrew's xonsh uses.
        inspector.processes[100] = .init(parent: 1, arguments: ["/opt/homebrew/Cellar/python@3.13/3.13.1/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python",
                                                                 "-W", "ignore", "/opt/homebrew/bin/xonsh", "--login"])
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.startedByShell, true)
        inspector.processes[100] = .init(parent: 1, arguments: ["python3", "-m", "xonsh"])
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.startedByShell, true)
        inspector.processes[100] = .init(parent: 1, arguments: ["python3", "/usr/local/bin/xonsh", "-c", "ssh host"])
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.startedByShell, false)
        inspector.processes[100] = .init(parent: 1, arguments: ["python3", "--", "/usr/local/bin/xonsh"])
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.startedByShell, true)
        inspector.processes[100] = .init(parent: 1, arguments: ["python3", "server.py"])
        XCTAssertEqual(locator.plainSSHClient(amongDescendantsOf: 100)?.startedByShell, false)
    }

    // SSH Integration's ssh runs under it2ssh, and isn't a plain connection.
    func testNoPlainSSHClientUnderIt2ssh() {
        let inspector = FakeProcessInspector()
        inspector.processes[110] = .init(parent: 100, arguments: ["-zsh"])
        inspector.processes[120] = .init(parent: 110, arguments: it2sshArgs)
        inspector.processes[130] = .init(parent: 120, arguments: ["/usr/bin/ssh", "-t", "example.com"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertNil(locator.plainSSHClient(amongDescendantsOf: 100))
        inspector.processes[120] = nil
        inspector.processes[130] = nil
        XCTAssertNil(locator.plainSSHClient(amongDescendantsOf: 100))
        XCTAssertNil(locator.plainSSHClient(amongDescendantsOf: 0))
    }

    // F-vm2-02, F-vm2-08: ending a connection that can't be used signals its it2ssh and the ssh
    // under it, ssh first, but never the shell they run in, an ssh that it2ssh didn't run, or
    // anything that merely names it2ssh.
    func testIt2sshConnectionPIDsAmongDescendants() {
        let inspector = FakeProcessInspector()
        // login (100) -> zsh (110) -> it2ssh (120) -> ssh (130)
        inspector.processes[110] = .init(parent: 100, arguments: ["-zsh"])
        inspector.processes[120] = .init(parent: 110, arguments: it2sshArgs)
        inspector.processes[130] = .init(parent: 120, arguments: ["/usr/bin/ssh", "-t", "example.com"])
        // Unrelated: a git push's ssh, an editor on the script, and something named like ssh.
        inspector.processes[140] = .init(parent: 110, arguments: ["git", "push"])
        inspector.processes[150] = .init(parent: 140, arguments: ["/usr/bin/ssh", "git@example.com"])
        inspector.processes[160] = .init(parent: 110, arguments: ["vim", "/Users/me/.iterm2/it2ssh"])
        inspector.processes[170] = .init(parent: 110, arguments: ["/usr/bin/sshd-keygen-wrapper"])
        let locator = SSHClientProcessLocator(inspector: inspector)
        XCTAssertEqual(locator.it2sshConnectionPIDs(amongDescendantsOf: 100), [130, 120])
        XCTAssertEqual(locator.it2sshConnectionPIDs(amongDescendantsOf: 0), [])

        // An SSH profile's session runs it2ssh itself.
        XCTAssertEqual(locator.it2sshConnectionPIDs(amongDescendantsOf: 120), [130, 120])

        // After it2ssh is gone, nothing is left to end: a plain ssh run later is left alone.
        inspector.processes[120] = nil
        inspector.processes[130] = nil
        XCTAssertEqual(locator.it2sshConnectionPIDs(amongDescendantsOf: 100), [])
    }
}
