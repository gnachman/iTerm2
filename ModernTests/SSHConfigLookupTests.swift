//
//  SSHConfigLookupTests.swift
//  ModernTests
//
//  How iTerm2 uses its ssh config files: iTermSSHHelpers lists them and makes a resolver that
//  reads them as one pass, SCP builds an NMSSHSession from what it resolves, and the SSH
//  integration resolves hostnames (and so SSHIdentity) with iTermHostnameFinder. Everything here reads fixture files from a temporary directory; nothing
//  reads the real ~/.ssh or /etc/ssh, and nothing connects to a server.
//

import XCTest
@testable import iTerm2SharedARC

final class SSHConfigLookupTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SSHConfigLookupTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Writes `contents` to a fixture file and returns its path.
    private func write(_ name: String, _ contents: String) throws -> String {
        let url = root.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func missingPath(_ name: String) -> String {
        return root.appendingPathComponent(name).path
    }

    private func files(_ paths: [String]) -> [SSHConfigFile] {
        return paths.map { SSHConfigFile(path: $0, isUserConfig: true) }
    }

    private func finder(_ paths: [String]) -> iTermHostnameFinder {
        return iTermHostnameFinder(configFiles: { self.files(paths) })
    }

    // MARK: - iTermSSHHelpers

    func testDefaultConfigFilesInPrecedenceOrder() {
        let files = iTermSSHHelpers.defaultConfigFiles()
        XCTAssertEqual(files.count, 4)
        XCTAssertTrue(files[0].path.hasSuffix("/ssh_config"), files[0].path)
        XCTAssertEqual(files[1].path, ("~/.ssh/config" as NSString).expandingTildeInPath)
        XCTAssertEqual(files[2].path, "/etc/ssh/ssh_config")
        XCTAssertEqual(files[3].path, "/etc/ssh_config")
        XCTAssertEqual(files.map(\.isUserConfig), [true, true, false, false])
    }

    /// iTerm2's own ssh_config is the file named ssh_config directly inside the application
    /// support directory (whose name depends on the -suite argument), not merely some file
    /// with that name.
    func testDefaultConfigFilesStartWithSSHConfigInApplicationSupport() throws {
        let appSupport = try XCTUnwrap(FileManager.default.applicationSupportDirectory())
        let files = iTermSSHHelpers.defaultConfigFiles()
        XCTAssertEqual(files.first?.path, (appSupport as NSString).appendingPathComponent("ssh_config"))
    }

    /// The resolver's file list is a private stored property of NMSSHConfigResolver, so it is
    /// read by reflection. Comparing lists avoids reading the real config files, whose
    /// contents vary by machine.
    private func configFiles(of resolver: AnyObject) -> [SSHConfigFile]? {
        return Mirror(reflecting: resolver).children.first { $0.label == "files" }?.value as? [SSHConfigFile]
    }

    /// resolver() reads exactly the default config files, in the same order.
    func testResolverReadsTheDefaultConfigFiles() throws {
        let files = try XCTUnwrap(configFiles(of: iTermSSHHelpers.resolver()))
        let expected = iTermSSHHelpers.defaultConfigFiles()
        XCTAssertEqual(files.map(\.path), expected.map(\.path))
        XCTAssertEqual(files.map(\.isUserConfig), expected.map(\.isUserConfig))
    }

    /// resolver(forFiles:) reads the files it is given and reports problems in them to a log
    /// handler, which writes them to the debug log. resolver() gets a log handler too.
    func testResolversHaveALogHandler() throws {
        let given = files([missingPath("a"), missingPath("b")])
        let resolver = iTermSSHHelpers.resolver(forFiles: given)
        XCTAssertEqual(try XCTUnwrap(configFiles(of: resolver)).map(\.path), given.map(\.path))
        let handler = try XCTUnwrap(resolver.logHandler)
        handler("a problem found by a test")
        XCTAssertNotNil(iTermSSHHelpers.resolver().logHandler)
    }

    /// Missing files, empty paths, and files that aren't UTF-8 don't stop the others from
    /// being read, and the first file to set a value wins.
    func testUnreadableFilesDoNotStopOthers() throws {
        let notUTF8 = root.appendingPathComponent("binary").path
        try Data([0x48, 0x6f, 0x73, 0x74, 0x20, 0xff, 0xfe, 0x0a]).write(to: URL(fileURLWithPath: notUTF8))
        let first = try write("first", "Host *\n    Hostname first.example.com\n")
        let second = try write("second", "Host *\n    Hostname second.example.com\n    Port 2222\n")

        let config = iTermSSHHelpers.resolver(forFiles: files([missingPath("missing"), "", notUTF8, first, second]))
            .hostConfig(forHost: "x", user: nil, port: nil)
        XCTAssertEqual(config.hostname, "first.example.com")
        XCTAssertEqual(config.port, 2222)
    }

    func testEmptyFileContributesNothing() throws {
        XCTAssertEqual(finder([try write("empty", "")]).sshHostname(forHost: "web"), "web")
    }

    // MARK: - iTermHostnameFinder

    func testHostnameFinderFallsBackToHostAsTyped() throws {
        let path = try write("config", "Host other\n    Hostname other.example.com\n")
        XCTAssertEqual(finder([path]).sshHostname(forHost: "web"), "web")
        XCTAssertEqual(finder([]).sshHostname(forHost: "web"), "web")
    }

    func testHostnameFinderUsesFirstMatchingBlockWithinFile() throws {
        let path = try write("config", """
            Host web
                Hostname web.example.com
            Host *
                Hostname fallback.example.com

            """)
        XCTAssertEqual(finder([path]).sshHostname(forHost: "web"), "web.example.com")
        XCTAssertEqual(finder([path]).sshHostname(forHost: "db"), "fallback.example.com")
    }

    /// The first file whose matching blocks set a HostName wins.
    func testHostnameFinderPrefersEarlierFile() throws {
        let user = try write("user", "Host web\n    Hostname user.example.com\n")
        let system = try write("system", "Host web\n    Hostname system.example.com\n")
        XCTAssertEqual(finder([user, system]).sshHostname(forHost: "web"), "user.example.com")
    }

    /// A file that matches but sets no HostName doesn't stop the search.
    func testHostnameFinderSkipsFileWithoutHostname() throws {
        let user = try write("user", "Host web\n    Port 2222\n")
        let system = try write("system", "Host web\n    Hostname system.example.com\n")
        XCTAssertEqual(finder([user, system]).sshHostname(forHost: "web"), "system.example.com")
    }

    /// The finder rereads the files on every lookup, so edits take effect immediately.
    func testHostnameFinderSeesEditsWithoutRestart() throws {
        let path = try write("config", "Host web\n    Hostname before.example.com\n")
        let finder = finder([path])
        XCTAssertEqual(finder.sshHostname(forHost: "web"), "before.example.com")
        _ = try write("config", "Host web\n    Hostname after.example.com\n")
        XCTAssertEqual(finder.sshHostname(forHost: "web"), "after.example.com")
    }

    // MARK: - SSHIdentity

    /// The SSH integration's identity uses the resolved hostname. Its stringIdentifier keys
    /// “Always Allow This Host” grants and the file panel's remembered folder, so a change in
    /// resolution changes those keys.
    func testIdentityUsesResolvedHostname() throws {
        let path = try write("config", "Host web\n    Hostname web.example.com\n")
        let parsed = ParsedSSHArguments("-p 2200 me@web", booleanArgs: "", hostnameFinder: finder([path]))
        XCTAssertEqual(parsed.host, "web")
        XCTAssertEqual(parsed.identity.hostname, "web.example.com")
        XCTAssertEqual(parsed.identity.stringIdentifier, "me@web.example.com port 2200")
    }

    func testIdentityForUnconfiguredHost() throws {
        let path = try write("config", "Host other\n    Hostname other.example.com\n")
        let parsed = ParsedSSHArguments("web", booleanArgs: "", hostnameFinder: finder([path]))
        XCTAssertEqual(parsed.identity.hostname, "web")
        XCTAssertEqual(parsed.identity.stringIdentifier, "web")
    }

    /// When a HostName applies, the identity also takes the config's Port and User, as ssh
    /// connects with them. That keeps apart hosts that share a HostName.
    func testIdentityTakesConfigPortAndUserWithHostName() throws {
        let path = try write("config", """
            Host web
                Hostname web.example.com
                Port 2222
                User alice

            """)
        let parsed = ParsedSSHArguments("web", booleanArgs: "", hostnameFinder: finder([path]))
        XCTAssertEqual(parsed.identity.port, 2222)
        XCTAssertEqual(parsed.identity.username, "alice")
        XCTAssertEqual(parsed.identity.stringIdentifier, "alice@web.example.com port 2222")
    }

    /// An explicit -p, -l or user@ beats the config's, as with ssh.
    func testExplicitPortAndUserBeatTheConfig() throws {
        let path = try write("config", """
            Host web
                Hostname web.example.com
                Port 2222
                User alice

            """)
        let parsed = ParsedSSHArguments("-p 2200 bob@web", booleanArgs: "", hostnameFinder: finder([path]))
        XCTAssertEqual(parsed.identity.stringIdentifier, "bob@web.example.com port 2200")
        let withL = ParsedSSHArguments("-l carol web", booleanArgs: "", hostnameFinder: finder([path]))
        XCTAssertEqual(withL.identity.stringIdentifier, "carol@web.example.com port 2222")
    }

    /// Without a HostName, the host is already distinct by name, so its identity keeps the
    /// command line's port and user, as before.
    func testIdentityIgnoresConfigPortAndUserWithoutHostName() throws {
        let path = try write("config", "Host web\n    Port 2222\n    User alice\n")
        let parsed = ParsedSSHArguments("web", booleanArgs: "", hostnameFinder: finder([path]))
        XCTAssertEqual(parsed.identity.stringIdentifier, "web")
    }

    /// Lima, OrbStack, Colima and Vagrant write hosts that all have HostName 127.0.0.1 and
    /// differ only in Port. Included, each must still get its own identity.
    func testIncludedHostsSharingAHostNameStayDistinct() throws {
        let limaA = try write("lima-a.config", "Host lima-a\n    HostName 127.0.0.1\n    Port 60022\n")
        let limaB = try write("lima-b.config", "Host lima-b\n    HostName 127.0.0.1\n    Port 60023\n")
        let config = try write("config", "Include \(limaA)\nInclude \(limaB)\n")
        let a = ParsedSSHArguments("lima-a", booleanArgs: "", hostnameFinder: finder([config])).identity
        let b = ParsedSSHArguments("lima-b", booleanArgs: "", hostnameFinder: finder([config])).identity
        XCTAssertEqual(a.stringIdentifier, "127.0.0.1 port 60022")
        XCTAssertEqual(b.stringIdentifier, "127.0.0.1 port 60023")
        XCTAssertNotEqual(a, b)
    }

    /// A split pane reconnects with the identity's commandLine. It names the host as typed so
    /// ssh applies that host's block again: an included Lima host's IdentityFile and host key
    /// settings would be lost connecting to 127.0.0.1 directly.
    func testCommandLineNamesTheHostAsTyped() throws {
        let lima = try write("lima.config", """
            Host lima-a
                HostName 127.0.0.1
                Port 60022
                User alice
                IdentityFile ~/.lima/_config/user

            """)
        let config = try write("config", "Include \(lima)\n")
        let identity = ParsedSSHArguments("lima-a", booleanArgs: "", hostnameFinder: finder([config])).identity
        XCTAssertEqual(identity.hostname, "127.0.0.1")
        XCTAssertEqual(identity.commandLine, "-l alice -p 60022 -- lima-a")
    }

    /// ANT-2026-8TEA19M4: the host and user come from what conductor.sh reported, which printed
    /// text could forge, and a split pane's shell ran the command line. Each must stay one word,
    /// and a host must not be read as an option.
    func testCommandLineQuotesTheHostAndUser() throws {
        let config = try write("config", "")
        let parsed = ParsedSSHArguments(#"-l 'me;touch /tmp/pwned' -- 'x$(id)\(1)` ;y'"#,
                                        booleanArgs: "", hostnameFinder: finder([config]))
        let identity = parsed.identity
        let words = (("ssh " + identity.commandLine) as NSString).componentsInShellCommand()
        XCTAssertEqual(words, ["ssh", "-l", "me;touch /tmp/pwned", "--", "x$(id)\\(1)` ;y"],
                       identity.commandLine)
    }

    func testCommandLineKeepsAHostThatLooksLikeAnOptionAHost() throws {
        let config = try write("config", "")
        let parsed = ParsedSSHArguments("-- -oProxyCommand=sh", booleanArgs: "", hostnameFinder: finder([config]))
        let words = (("ssh " + parsed.identity.commandLine) as NSString).componentsInShellCommand()
        XCTAssertEqual(words.suffix(2), ["--", "-oProxyCommand=sh"], parsed.identity.commandLine)
    }

    // MARK: - NMSSHSession (SCP)

    /// Builds a session the way SCPFile does.
    private func session(host: String,
                         paths: [String],
                         defaultPort: Int = 22,
                         defaultUsername: String = "defaultuser") -> NMSSHSession {
        let hostConfig = iTermSSHHelpers.resolver(forFiles: files(paths)).hostConfig(forHost: host, user: nil, port: nil)
        return NMSSHSession(host: host,
                            hostConfig: hostConfig,
                            withDefaultPort: defaultPort,
                            defaultUsername: defaultUsername)
    }

    /// SCP reads every file as one pass, with the first value winning.
    func testSessionMergesAcrossFiles() throws {
        let user = try write("user", "Host web\n    Port 2222\n")
        let system = try write("system", """
            Host web
                Hostname web.example.com
                Port 1
                User alice

            """)
        let session = session(host: "web", paths: [user, system])
        XCTAssertEqual(session.host, "web.example.com")
        XCTAssertEqual(session.port, 2222)
        XCTAssertEqual(session.username, "alice")
    }

    func testSessionFallsBackToDefaults() throws {
        let path = try write("config", "Host other\n    Hostname other.example.com\n")
        let session = session(host: "web", paths: [path], defaultPort: 2200, defaultUsername: "bob")
        XCTAssertEqual(session.host, "web")
        XCTAssertEqual(session.port, 2200)
        XCTAssertEqual(session.username, "bob")
    }

    func testSessionCollectsIdentityFiles() throws {
        let user = try write("user", "Host web\n    IdentityFile /keys/a\n")
        let system = try write("system", "Host *\n    IdentityFile /keys/b\n")
        let session = session(host: "web", paths: [user, system])
        XCTAssertEqual(session.hostConfig?.identityFiles as? [String], ["/keys/a", "/keys/b"])
    }

    /// The config's User and Port beat the ones SCP passes in (from the transfer's path), as
    /// NMSSHSession.h documents. OpenSSH gives a user or port named on the command line
    /// precedence over the config.
    func testSessionConfigBeatsExplicitUserAndPort() throws {
        let path = try write("config", "Host web\n    Port 2222\n    User alice\n")
        let session = session(host: "web", paths: [path], defaultPort: 2200, defaultUsername: "bob")
        XCTAssertEqual(session.port, 2222)
        XCTAssertEqual(session.username, "alice")
    }
}
