# iTermSSHHelpers (full path)

Files: sources/FileTransfer/iTermSSHHelpers.h (30 lines) and .m (46), ARC, iTerm2SharedARC only; checked 2026-12-18 at
faca03abd. An NSObject subclass with no state and three class methods: `+defaultConfigFiles` (the ssh config files
iTerm2 reads, in precedence order), `+resolver` (an `NMSSHConfigResolver` over them) and `+resolverForFiles:`
(`NS_SWIFT_NAME(resolver(forFiles:))`, a resolver over the given files whose log handler writes to DLog).
Both NMSSH types are Swift classes of the NMSSH submodule (`SSHConfigFile`, `SSHConfigResolver`), bridged by
`<NMSSH/NMSSH-Swift.h>` in the bridging header (241 to 243). Evidence: /Users/gnachman/git/iterm2-migration-nightly/tmp/iTermSSHHelpers-evidence/ (census, snapshot, runs).

## Qualify and census
- qualify_unit.py (`--db-base faca03abd`): `Path: full (not trivial: T8)`; FAIL 7 (stands, below); MANUAL 2, 3d, 3e,
  3f, 4g, 5c, settled below. All T1 to T7, T9, T10 PASS (25 body lines; no ivar, static, lock, C++, pointer).
- FAIL 7, evidence "iTermSSHHelpers.m:19 ... sends -applicationSupportDirectory to NSFileManager, which stores
  (NSFileManager+iTerm.m:136 sends customSuiteDirectoryName to iTermUserDefaults)". What that method does: it reads
  `+[iTermUserDefaults customSuiteDirectoryName]`, which reads no user default but the process global
  `gCustomSuiteName` set from `-suite` at launch (iTermUserDefaults.m 16, 70, 77 to 89; a suite named iterm2 in any
  letter case gets `.suite` appended), falling back to the bundle's executable name; then `findOrCreateDirectory:` creates
  ~/Library/Application Support/<name> (NSFileManager+iTerm.m 65 to 111, 135 to 160) and returns its path, or nil
  after a once-per-process iTermWarning (`NoSyncAppSupportFail`). The unit writes no key or file itself; the one side
  effect is that directory's creation. The FAIL is never overridden: the unit is on the full path.
- 2 (evidence "3 files outside the unit use it"): SCPFile.m 389 (`[[iTermSSHHelpers resolver] hostConfigForHost:...]`),
  iTermHostnameFinder.swift 15 (`defaultConfigFiles()` as the default closure) and 24 (`resolver(forFiles:)`, which
  the tool did not list), and the unit's tests. Of the three files changed since the database,
  iTermShortcutsViewControllerTests.swift and iTermTip.swift do not mention the class (grep); the bridging header's
  line 172 is the import. A grep of sources, ModernTests, ThirdParty, api and tools for `iTermSSHHelpers` finds only
  these. Two app users: settled in the unit's favour.
- 3d, 3e, 4g (evidence "none" with the changed files to read): no entry in reflective-sites.md (grep); the unit has
  no reflective site, no property and no ivar; the changed files do not mention it. Settled.
- 3f (evidence "AIConversation.swift mentions resolver, ... and 19 more"): those are other types' `resolver`
  identifiers. No selector or string literal names the three selectors (grep); the only send ending `resolver]` is
  SCPFile.m 389; no other Objective-C header declares either name. Census (entry_points.py class, INCOMPLETE only for
  12 unrelated uncommitted files): objc 1 each, swift 1 for two, selref, by-name, KVC, registry, IB, scripting 0.
- 5c: see the concurrency table. Not one thread, but the unit holds no state.

## Behavior rows (T: pinned by an existing test in ModernTests/SSHConfigLookupTests.swift; N: a new test)
1. `+defaultConfigFiles` returns four files in this order: <app support>/ssh_config, `~/.ssh/config` tilde-expanded,
   /etc/ssh/ssh_config, /etc/ssh_config, with isUserConfig YES, YES, NO, NO (T: count, order, flags, paths 2 to 4,
   and only the suffix `/ssh_config` of path 1). Path 1 is exactly the application support directory plus
   `ssh_config` (N).
2. When `applicationSupportDirectory` returns nil, `[nil stringByAppendingPathComponent:]` is nil, its length 0, and
   iTerm2's own file is left out (three files). Any non-nil directory, even "", gives a non-empty path, so the length
   test is exactly a nil test. No test reaches it (the directory exists in the test host); the port binds the
   optional and checks it by a temporary change (lifecycle.md section 1, "Verifying runtime behavior", item 2):
   the directory forced to nil in a scratch build gives three files. `~/.ssh/config` expanded is never empty.
3. `+resolver` is `+resolverForFiles:` over a fresh `+defaultConfigFiles`, a new resolver per call (N: its file list,
   read by reflection, equals defaultConfigFiles; no real config file is read).
4. `+resolverForFiles:` makes a resolver over exactly the given files in the given order (T:
   testUnreadableFilesDoNotStopOthers; N: the list) and sets a log handler that DLogs `ssh config: <message>`
   (N: the handler is set and callable, on both resolvers). The message text is not observable from a test
   (DLog is off); the reviewer reads it.

## Threads (concurrency table) and ownership
| Method | Runs on | How known |
|---|---|---|
| `+resolver` | an SCP transfer thread | SCPFile.m 182 and 362 "This runs in a thread", 389 |
| `+defaultConfigFiles`, `+resolverForFiles:` | whatever thread builds a ParsedSSHArguments (its init looks the host up, ParsedSSHArguments.swift 232) | iTermHostnameFinder callers: Conductor.swift 637, 679, ParsedSSHArguments.swift 129, NSDictionary+Conductor.swift 24 |

No lock, queue, thread API or shared state; every call builds new objects. Not one thread, so no thread assertion
(concurrency.md section 9). Ownership: returns new autoreleased objects; holds nothing; the log handler block
captures nothing. No delegate, timer or observer.

## Nullability, nil, conversions, unsafe
- Header under NS_ASSUME_NONNULL: all results and the `files` parameter nonnull; every caller passes a non-nil array
  (iTermHostnameFinder's closure result, defaultConfigFiles). Results are never nil (`alloc]init` of Swift classes,
  a mutable array).
- Messaging nil: row 2 only. Unannotated dependency: NSFileManager+iTerm.h `-applicationSupportDirectory` (no
  NS_ASSUME_NONNULL; Swift sees `String!`; returns nil on failure). The port treats it as optional; no annotate.
- Implicit conversions: none. Arithmetic table: no row. Unsafe constructs: none. Assertions worth adding: none.

## Checks that found nothing
- Strict-set warnings: 0 by `warning_survey.py file` (no strict run compiled the file); by reading, no conversion.
- Superclass NSObject; no subclass (census, grep), category, protocol, xib, storyboard, sdef or responder action.
- Stored state: none (it names config files that NMSSH only reads; no NSCoding, defaults key, profile, arrangement).
- Hot path: no. Called once per SCP transfer and per ParsedSSHArguments, never per character, cell or line.

## Plan and planned declaration
1. Preparation: none. `annotate`: the header's claims hold, and the unannotated dependency becomes an optional in
   Swift. `arc`: already. `undynamic`, `decxx`, `explicit`: nothing to do. No enum or macro needed (Swift has DLog).
2. `test`: rows 1, 3, 4 (Tests below).
3. `port`: iTermSSHHelpers.swift in sources/FileTransfer, .h and .m deleted with pbxproj_swap.py; the bridging
   header loses line 172; SCPFile.m drops its import of iTermSSHHelpers.h (it already imports
   iTerm2SharedARC-Swift.h, line 19). iTermHostnameFinder.swift is unchanged.
4. Declaration: `@objc(iTermSSHHelpers) class iTermSSHHelpers: NSObject` with
   `@objc class func defaultConfigFiles() -> [SSHConfigFile]`, `@objc class func resolver() -> SSHConfigResolver`
   and `@objc(resolverForFiles:) class func resolver(forFiles files: [SSHConfigFile]) -> SSHConfigResolver`,
   keeping the selectors and the Swift name `resolver(forFiles:)`. Body of row 2: `if let appSupport =
   FileManager.default.applicationSupportDirectory()`; tilde expansion stays `NSString.expandingTildeInPath`
   (String has none). Not `final`, and `resolver()` calls `resolver(forFiles: defaultConfigFiles())` through
   `self`, as the Objective-C sends to self (translation-rules.md section 7).

## Tests and runtime snapshot
New in ModernTests/SSHConfigLookupTests.swift; no real config file read (the test host's application support
directory is a per-run `iterm2-tests.<pid>-...` suite directory). Mutations, one build, `TEST_RUNNER_` switch:
- testDefaultConfigFilesStartWithSSHConfigInApplicationSupport (row 1): M1, path 1 under `<app support>/mutant`.
- testResolverReadsTheDefaultConfigFiles (row 3; resolver's private `files` read by Mirror): M2, `+resolver` drops
  the last file.
- testResolversHaveALogHandler (row 4, and its file list): M3, no log handler set.
Switch off: 22 tests pass, Verdict PASS. Each mutation fails only its own test.
Runtime snapshot (runtime_snapshot.sh, /Users/gnachman/git/iterm2-migration-nightly/tmp/iTermSSHHelpers-evidence/before.txt): `language objc`, NSObject, no ivar or property;
`+defaultConfigFiles` and `+resolver` `@16@0:8`, `+resolverForFiles:` `@24@0:8@16`. Expected after: `language swift`.
