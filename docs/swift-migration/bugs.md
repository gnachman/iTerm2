# The migration's ledger of bugs and notes

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

The migration's own ledger: defects in its tools, flaky, slow and disabled
tests, notes about the machine and the test hosts, unconfirmed suspicions,
findings the owner chose to leave, and code with no users. Bugs in the app
that still exist and are worth the owner's attention are not kept here: each
has its own file in [bugs/](bugs/), under the rule in
[README.md §7](README.md). An entry here whose bug moved to a file keeps its
heading, so that references to it still resolve, and points to the file; an
entry whose bug was fixed keeps its heading and one line saying so.

Each remaining entry has where it is, a description, how to reproduce it,
and what the migration does about it in the meantime.

## Six attributed string builder tests fail in a serial whole-suite run

Fixed 2026-12-12 (“Make the attributed string builder tests independent of test order”): the tests expected metal font ID 0 for Menlo 11, but -[NSFont it_metalFontID] numbers fonts in first-use order across the test host, so they now compare the attribute with the ID of the string's own font.

## A data race on `iTermSlowOperationGateway`'s `ready`

Fixed on 2026-12-12 by “Make iTermSlowOperationGateway's ready flag atomic”: the property is atomic, so its accessors are atomic loads and stores, which the thread sanitizer does not report as a race; `SlowOperationGatewayReadyRaceTests` makes the race report on every thread-sanitized run if the accessors become nonatomic again.

## `batch_gate.py` cannot read a patch made with mnemonic prefixes

- **Where:** `tools/swift_migration/batch_gate.py`, the check of the
  `--swap` arguments in `save` and `replace`.
- **What:** with `diff.mnemonicPrefix` set, `git diff` writes `c/` and `i/`
  in place of `a/` and `b/`. The check then finds no project-file line in
  the patch and refuses with “the --swap arguments do not make the
  project-file change in the patch”, which names the wrong cause.
- **How to see it:** `git -c diff.mnemonicPrefix=true diff --cached >
  p.patch` for a port, then `batch_gate.py save UNIT --patch p.patch
  --swap ...`.
- **Meanwhile:** make every patch with `git -c diff.mnemonicPrefix=false
  diff`, or with `--src-prefix=a/ --dst-prefix=b/`. The owner's
  configuration sets the option, so a patch made the ordinary way meets
  this (again on 2026-12-14).
- **Found:** 2026-12-12.

## `batch_gate.py save` records a unit whose file is unmerged in the index

- **Where:** `tools/swift_migration/batch_gate.py save`.
- **What:** after `git apply --index --3way` left a file unmerged, `save`
  still recorded the unit as staged. `assemble` later left it out, so
  nothing wrong landed, but the record was misleading. The project file
  conflicts this way whenever two staged units change adjacent lines.
- **How to see it:** stage two ports whose project-file hunks touch
  neighboring lines, then `save` the second.
- **Meanwhile:** before `save`, check `git diff --name-only
  --diff-filter=U`; for the project file, check out HEAD's copy and run
  each unit's `pbxproj_swap.py` command again, in order.
- **Found:** 2026-12-12.

## A test that fails on the unmodified tree since the rich tabs introduction

- **Where:** `ModernTests/SettingsRouterRevealTests.swift`,
  `testEveryLinkedSettingIsListed`.
- **What:** the test scans `sources/` for links to settings and wants each
  one in its own lists. `RichTabsFollowUpWindowController.swift`, which
  came with the rich tabs introduction, links to
  `KEY_SHOW_RICH_TAB_CONTENT`, which is in neither list, so the test fails
  every time: “Add these to linkedGlobalSettings or linkedProfileSettings”.
  The test is out of date; it does not show that the link is broken.
- **How to see it:** `tools/run_tests.expect
  ModernTests/SettingsRouterRevealTests`. It failed in the baseline whole
  suite of 2026-12-11, before anything of that night landed, and again
  when run alone.
- **Meanwhile:** a whole suite whose only failure is this test is judged as
  passing for the unit, and the commit message says so. Adding the key to
  `linkedProfileSettings`, with the page it is on, fixes it. It was left
  to the Settings rework, whose test it is; that rework has landed and
  `sources/Settings/` is no longer reserved (the owner, 2026-12-12), so
  the fix no longer waits on it.
- **Found:** 2026-12-11.

## The usage check no longer reads the output of `claude /usage`

Fixed on 2026-12-11: `RESETS_RE` in `tools/swift_migration/usage_check.py` now skips an optional “· day N of 7” part, with the real output of that day as a test fixture.

## Six attributed string builder tests fail only in the parallel combined run

Fixed 2026-12-12 (“Make the attributed string builder tests independent of test order”): the tests expected metal font ID 0 for Menlo 11, but -[NSFont it_metalFontID] numbers fonts in first-use order across the test host, so they now compare the attribute with the ID of the string's own font.

## The usage check's 120-second default is too short under a clean build

- **Where:** `tools/swift_migration/usage_check.py --run`, its `--timeout`
  default of 120 seconds for `claude /usage`.
- **What:** on 2026-12-12 at 00:07, while the closing checks' combined run
  made a clean build in a lane (load average 239), `claude /usage` did not
  answer within 120 seconds, twice in a row, and the check said usage was
  unknown (exit 2), which by the rules stops the night. The same check with
  `--timeout 400` answered in 98 seconds at 00:11 (89% used).
- **How to see it:** `python3 tools/swift_migration/usage_check.py --run`
  during a clean build of the app.
- **Meanwhile:** the night of 2026-12-12 ran the check with `--timeout 400`.
  Raising the default, or retrying once before giving up, would keep a busy
  machine from stopping a night.
- **Found:** 2026-12-12, by the orchestrator.

## Stopping a build queue job can leave a mutation run going

- **Where:** `tools/swift_migration/build_queue.py stop`.
- **What:** a script run by a job that starts each test run in a session
  of its own, as mutation scripts do, is stopped, but its `expect`,
  `xcodebuild` and test host are not. On 2026-12-11 one such run went on
  outside the queue from 05:30 to 06:26, using a whole core and writing a
  log of over 1 GB, until the author found and killed it.
- **Meanwhile:** after stopping a job whose script starts sessions, look
  for processes whose paths are in the lane. Since 2026-12-28 mutations
  run in `mutation_run.py`, which passes the stop on: its test run's
  `suite_guard.py` kills xcodebuild's group and the test hosts, and the
  tool kills what is left after 30 seconds (its unit test stops a job
  whose xcodebuild hangs and checks that the hung process is gone).
- **Found:** 2026-12-11, by the author of `iTermSwipeTracker`.

## Nullability reports that failed the closing checks of 2026-12-11

Fixed on 2026-12-11 by “Stop passing nil to three nonnull parameters found by the closing checks” (each of the three places checks for nil and gives the result it gave before); its three test classes pass under the nullability sanitizer, and the next closing checks' combined run gives the verdict over everything.

## Lint findings on the ports of 2026-12-11

Fixed on 2026-12-11 by “Clear the lint findings on the ports of 2026-12-11”, except the five findings that the next entry records as a lint defect (cleared on 2026-12-12).

## The stage-one concurrency lint reports test code that must use the main actor

Fixed on 2026-12-12, in the same commit as this record, by the owner's decision on R10 (decisions.md, 2026-12-12): the `stage-one-concurrency` lint no longer reports test code (a directory whose name ends in `Tests`, or `AILiveHarness`), for now. The five findings in `ModernTests/iTermGlobalSearchResultTests.swift` are gone, and so are 227 more in two other test files.

## Also open from the closing checks of 2026-12-11, older than that night

- **Where:** `docs/swift-migration/macro-classification.tsv`, for
  the `SLog` macro (`DebugLogging.h:130`, added on 2026-12-05); and
  `sources/API/iTermWebSocketFrame.m`, in the code database's cross-check.
- **What:** `codedb.py macrolint` wants a row for `SLog` in
  `macro-classification.tsv`, and `codedb.py crosscheck` has three
  unexplained differences in `iTermWebSocketFrame.m`. Both predate the
  night of 2026-12-11; its closing checks found them.
- **How to see it:** `codedb.py macrolint` and `codedb.py crosscheck` on a
  current code database.
- **Meanwhile:** neither affects the app or a unit's tests. The `SLog` row
  needs a classification; the crosscheck differences need reading against
  the file.
- **Found:** 2026-12-11.

## Disabled flaky tests

Each test below is flaky by the definition in
[test-speed.md §3](test-speed.md) and is disabled by a first statement of
`try XCTSkipIf(true, "FLAKY-DISABLED: <date>, see docs/swift-migration/bugs.md")`,
with the date it was disabled.
It still appears in the test log, as skipped. To find every disabled test,
search `ModernTests` for `FLAKY-DISABLED`. To re-enable one, delete that line
(and the `throws` added to its signature, if nothing else in it throws), then
remove its entry here. The owner has been told (owner queue Q9) and has
another agent debug each one. Which assertion failed was not recorded in any
of the occurrences below, because a parallel run names a failing test but not
its assertion.

### Flaky test `AsyncFilterTemporaryLineTests.testOnCompleteCallback`

- **Where:** `ModernTests/AsyncFilterTests.swift`, class
  `AsyncFilterTemporaryLineTests`, `testOnCompleteCallback`. Not the test of
  the same name in `AsyncFilterIntegrationTests`, which is still enabled.
- **What:** failed once, on 2026-11-18, in a full
  `tools/run_tests.expect -parallel` run, together with
  `PTYSessionEndedMessageTests.testShortOutputMovesToTheBottomOfTheScreen`.
  It passed when run alone, and a second full parallel run passed. The cause
  is unknown; that it depends on timing under load is a guess. Nobody has
  reproduced the failure with the test run alone.
- **Reproduce:** not reliably. Full parallel runs on 2026-11-19 passed.
- **Meanwhile:** disabled on 2026-11-19 with the `FLAKY-DISABLED` marker.
- **Found:** 2026-11-18.

### Flaky test `AsyncFilterStateMachineTests.testStateTransitionsWithPendingDeliveries`

- **Where:** `ModernTests/AsyncFilterTests.swift`, class
  `AsyncFilterStateMachineTests`, `testStateTransitionsWithPendingDeliveries`.
- **What:** failed once, on 2026-11-18, in a full
  `tools/run_tests.expect -parallel` run, together with
  `PTYSessionEndedMessageTests.testShortOutputMovesToTheBottomOfTheScreen`.
  It passed when run alone. The cause is unknown; that it depends on timing
  under load is a guess. Nobody has reproduced the failure with the test run
  alone.
- **Reproduce:** not reliably. Full parallel runs on 2026-11-19 passed.
- **Meanwhile:** disabled on 2026-11-19 with the `FLAKY-DISABLED` marker.
- **Found:** 2026-11-18.

### Flaky test `PTYSessionEndedMessageTests.testShortOutputMovesToTheBottomOfTheScreen`

- **Where:** `ModernTests/PTYSessionEndActionTests.swift`, class
  `PTYSessionEndedMessageTests`, `testShortOutputMovesToTheBottomOfTheScreen`.
- **What:** failed twice, both on 2026-11-18, in full
  `tools/run_tests.expect -parallel` runs: once together with
  `AsyncFilterTemporaryLineTests.testOnCompleteCallback`, and once together
  with `AsyncFilterStateMachineTests.testStateTransitionsWithPendingDeliveries`.
  It passed when run alone each time. The cause is unknown; that it depends
  on timing under load is a guess. Nobody has reproduced the failure with the
  test run alone.
- **Reproduce:** not reliably. Full parallel runs on 2026-11-19 passed.
- **Meanwhile:** disabled on 2026-11-19 with the `FLAKY-DISABLED` marker.
- **Found:** 2026-11-18.

### Flaky tests `CompanionBrowserInputTests.testInputReachesPageInWindowThatIsNotKey` and `testInputReachesPageWithNoWindow`

- **Where:** `ModernTests/CompanionBrowserInputTests.swift`, both tests
  call `exercise(inWindow:)`.
- **What:** both failed on 2026-11-20 in one full
  `tools/run_tests.expect -parallel` run (log `tmp/full-slow-review.log`),
  each after about 15 seconds, while another process was compiling. Run
  alone on the same commit, all 14 tests of the class passed. Three other
  full runs the same night passed them. Belief, not verified: the tests
  wait in real time, with a 15 second limit, for a web view to load a page
  and report a caret position, and under load the page did not get there
  in time.
- **Reproduce:** not reliably.
- **Meanwhile:** both disabled on 2026-11-20 with the `FLAKY-DISABLED`
  marker.
- **Found:** 2026-11-20.

### Flaky test `AIPluginClientLifetimeTests.testCancelledRequestFreesItsObjects`

- **Where:** `ModernTests/AIPluginClientConcurrentCancelTests.swift`, class
  `AIPluginClientLifetimeTests`, `testCancelledRequestFreesItsObjects`.
- **What:** failed once, on 2026-11-20, in one of two full
  `tools/run_tests.expect -parallel` runs on the same commit (log
  `tmp/full-binding-review.log`); the other run passed. The failing run
  took 21.2 seconds against about 1.1 seconds normally. The log names the
  test twice under "Failing tests" but, being a parallel run, carries no
  assertion text, and its result bundle no longer exists. Run alone three
  times on 2026-11-20, the class passed each time, this test taking 1.07,
  1.07 and 1.06 seconds. Belief, not verified: the test has two real-time
  waits of 10 seconds each, one for the URL protocol to see the transfer
  stop and the completion to run after `cancel()`, and one
  (`assertEverythingFreed`) polling for the client, JS context, delegate
  and token to be freed. 21 seconds is both timing out, which suggests
  that under load the cancellation did not reach the URL protocol and the
  completion within 10 seconds, so the objects the in-flight request holds
  were still alive at the second wait and its assertions failed too.
- **Reproduce:** not reliably. It passed in the other full parallel run and
  in three solo runs.
- **Meanwhile:** disabled on 2026-11-20 with the `FLAKY-DISABLED` marker.
- **Found:** 2026-11-20.

### Flaky test `TabLifetimeWitnessTests.testClosedTabIsFreedWithItsSession`

- **Where:** `ModernTests/LifetimeWitnessTests.swift`, class
  `TabLifetimeWitnessTests`, `testClosedTabIsFreedWithItsSession`.
- **What:** failed once, on 2026-11-21, in a full serial thread sanitizer
  run (`tools/swift_migration/sanitizer_tests.sh thread`, unit
  `phase0-test-items`, lane-1, on a heavily loaded machine), after 473
  seconds: `XCTAssertEqual failed: ("["session", "session.screen",
  "session.textview", "session.terminal", "session.tokenExecutor"]") is not
  equal to ("[]") - A closed tab and its session must be freed`
  (line 573, `assertAllFreed`). Run alone in thread mode on the same build
  minutes later, the class passed (this test 3.8 s). It passed in the
  address sanitizer full parallel runs before (3.25 s in lane-1's gate run
  of the same day). What the log shows during the 473 seconds, unexplained:
  the test process had 25 `PseudoTerminal`s alive (windows left by earlier
  test classes, presumably), and `kRefreshTerminalNotification` was posted
  about 450 times, each time refitting all 25 windows (11,250
  `refreshTerminal: trigger=kRefreshTerminalNotification` lines, with
  `tabBarShouldBeAccessory` alternating between YES and NO) over about 450
  seconds. Belief, not verified: that kept the main thread busy, and the
  30-second deadline of `LifetimeWitnessSupport.spin(until:)`, which is
  checked only between run loop passes, could not end the wait sooner. Who
  posted the notification so often was not found. The
  run's log is `tmp/sanitizers/runs/thread-20261121-192129/test.log` in
  lane-1 (not committed), lines 253461 to 718293.
  The review read the same log: this looks like a refresh feedback loop
  that starves the main thread, not random flakiness and not a leak in
  closing a tab (the tab was freed; only the session, waiting on the main
  thread, survived). The refresh rate was steady for the whole 473 seconds,
  so one run loop pass probably lasted about 440 seconds, which points to
  a nested run loop or a re-entrant posting loop. Prime suspect, not
  proven: `+[iTermPreferences setHideTabBarSuppressedDuringDrag:]`
  (`iTermPreferences.m`), which posts a refresh on every change and is
  driven by the tab drag begin and end notifications through
  `-[PseudoTerminal draggingDidBeginOrEnd:]`; the class that ran just
  before was `TabGroupSubgroupDragOutTests`, a tab drag class. Running
  those two classes together in the address sanitizer build did not
  reproduce it (0.46 s). The storm belongs to this test: its two siblings
  ran right after with the same 24 leftover windows and passed. Separate
  defect: some earlier test classes leave 24 windows open, and no witness
  catches that.
- **Reproduce:** not reliably; it passed alone. Perhaps a full serial
  thread-mode run, where earlier classes leave windows open.
- **Owner's explanation (2026-11-21):** running the full suite sometimes
  uses up all of memory, and then everything gets very slow. He attributes
  the 473 seconds of the full serial thread sanitizer run to that; memory
  pressure was not recorded during the run. The refresh storm is not
  investigated further.
- **Resolved (2026-11-21, re-enabled):** disabled earlier that day with the
  `FLAKY-DISABLED` marker, then, as the owner asked, run by itself: the
  class `TabLifetimeWitnessTests` passed five times in a row in the normal
  build (`tools/run_tests.expect ModernTests/TabLifetimeWitnessTests`, this
  test 0.35 s each time) and once alone under the thread sanitizer
  (`tools/swift_migration/sanitizer_tests.sh thread
  ModernTests/TabLifetimeWitnessTests`, 3 of 3 passed, verdict PASS), all
  in lane-1. The skip is removed. If it fails again in a full run, record
  the machine's memory pressure at the time (for example `memory_pressure`
  or Activity Monitor's memory pressure graph, and the swap in use) before
  disabling it.
- **Found:** 2026-11-21.

### Flaky tests `ExecutionPermitsTests.testWakeIsCalledWithoutTheLockHeld` and `FramerPaneJobManagerTests.testInputSizeAndKillGoToThePane`

- **Where:** `ModernTests/ExecutionPermitsTests.swift` and
  `ModernTests/FramerPaneJobManagerTests.swift`.
- **What:** both failed once, on 2026-11-24, in one full
  `tools/run_tests.expect -parallel` run (the gate of
  `iTermApplication+Scripting kind=test`, at `f1e606764` plus that change),
  in the same test host (pid 18605): the first after 10.0 s, the second
  after 90.1 s, both looking like waits that timed out. Run alone on the
  same tree, both passed (3.1 s together). The same commit's earlier
  whole-suite run (with only a Python change) did not fail them. The cause
  is unknown; the 9 `TabBarSearchWindowTests` that failed in the tree then
  (below) ran in the same run, and another lane was building and testing at the
  same time.
- **Reproduce:** not reliably.
- **Meanwhile:** disabled on 2026-11-24 with the `FLAKY-DISABLED` marker.
- **Found:** 2026-11-24.

Re-enabled 2026-11-24. A reviewer ran each test alone three times with the skip removed and each passed every time (0.001 s; about 3.1 s). Both failures were waits that ran to their full timeout in the same test host while another lane was building and testing, which is what a starved host looks like, not a fault in the code under test. The machine's memory pressure was not recorded when they failed. If either fails again in a whole-suite run, record `memory_pressure` and `sysctl vm.swapusage` and run it alone before disabling it.

## `@synchronized` sites whose lock can be nil

Found by the Phase 0 nil-lock audit ([concurrency.md §2](concurrency.md)).
That audit put `ITNonnilLock` (`DebugLogging.h`) on every site that locks on an
ivar or on the result of a call; none of those can be nil. The sites below lock
on a local or a global, which section 2 does not ask the audit to assert, so
they have no assertion yet. The port of each one asserts as section 2 requires.

### `helper` in `+[iTermAPIHelper debugStartInProcessOnlyServer]`

- **Where:** `sources/API/iTermAPIHelper.m`,
  `+debugStartInProcessOnlyServer`, both `@synchronized (helper)` blocks.
  Compiled only in `DEBUG` builds.
- **What:** `helper` is `[self sharedInstance]`, which returns nil when the
  API server is disabled in settings, the process is not running unit tests,
  and the user declines the prompt in `-initWithExplicitUserAction:`. The
  first block would then lock nothing and dereference `helper->_apiServer`
  through a nil pointer, which crashes; the nil lock is the lesser problem.
- **Reproduce:** not reachable today. The only caller is
  `ModernTests/SSHIntegrationLiveHarness.swift`, which runs in the test host,
  where `-initWithExplicitUserAction:` skips the prompt and never returns nil.
- **Meanwhile:** left as it is, with no assertion (a local, outside the
  audit's scope). The port asserts the lock is non-nil per section 2.
- **Found:** 2026-11-19.

### `gThreads` in `+[iTermThread currentThread]`

- **Where:** `sources/Infrastructure/iTermThreadSafety.m`, `+currentThread`,
  `@synchronized (gThreads)`. Compiled only when `CHECK_DOUBLE_INVOKES`, which
  is `BETA`.
- **What:** `gThreads` is a global assigned under `dispatch_once` in the first
  `-[iTermThread initWithQueue:stateFactory:]`. Until some `iTermThread` has
  been initialized it is nil. `+currentThread` is called from
  `-[iTermThread dispatchAsync:]` (an `iTermThread` exists, so not nil there)
  and from `-[iTermCallback invokeWithObject:]`, whose callback may have been
  created with `+onThread:block:` and a nil thread. In that case, with no
  `iTermThread` yet created, the block runs with no lock. It only iterates the
  nil array and returns nil, so nothing goes wrong beyond the missing lock.
- **Reproduce:** not observed. `+[iTermThread main]` and the other threads are
  created early in the app's life, so in practice `gThreads` is set before any
  callback is invoked.
- **Meanwhile:** left as it is, with no assertion (a global, outside the
  audit's scope). The port asserts the lock is non-nil per section 2.
- **Found:** 2026-11-19.

## `StatusPriorityPopoverLayoutTests` is slow under load

- **Where:** `ModernTests`, class `StatusPriorityPopoverLayoutTests`.
- **What:** slow, not flaky: it has never failed. On 2026-11-18, with the
  machine heavily loaded by other builds, the stall detector killed a full
  parallel run inside it; it passed alone in 192 seconds. Its tests took 39
  to 49 seconds each in one loaded run. In a full parallel run on 2026-11-19,
  five of its seven tests took 44 to 50 seconds each.
- **Meanwhile:** stays enabled. It is to be fixed as a slow test
  ([test-speed.md §2](test-speed.md)).
- **Found:** 2026-11-18.

## Most of the load average of 467 on 2026-11-23 is unexplained

- **Where:** the build machine, during migration test and build jobs.
- **What:** the causes found by unit `suite-load-causes` (the entries
  below, and the test host crash and relaunch storm of aborting
  nullability runs and the uncapped parallel workers, both to be fixed by unit
  `suite-script-options`) do not add up to most of it. By arithmetic,
  about 16 test hosts, 15 simulation threads, 40 to 50 compile jobs of
  three builds and 10 to 20 crash reporting and symbolizer threads come to
  roughly 100. At a load average of 125 to 157 on 2026-11-23, only about
  6 to 10 busy cores were counted among the processes libproc could read
  (root processes cannot be read, so this undercounts), and many daemons
  showed several threads runnable while using almost no CPU (BambuStudio
  5.3 runnable threads at 0.05 cores). A hypothesis, not verified: the
  load average counts background-priority threads queued for the four
  efficiency cores, so on this Mac it overstates how busy the cores are.
  The root causes of the 467 are therefore not fully found.
- **Reproduce:** during a heavy job, compare `uptime` with the CPU usage
  line of `top -l 2 -n 0`, and sum each process's running threads and CPU
  time with libproc (`proc_pidinfo` `PROC_PIDTASKINFO`, as
  `tools/swift_migration/test_load_profile.py` reads it).
- **Meanwhile:** left as it is; no load-average threshold is used
  anywhere (the owner, 2026-11-23).
- **Found:** 2026-11-23, unit `suite-load-causes`.

## Every sanitizer report starts `atos` in the test host

- **Where:** `tools/swift_migration/sanitizer_tests.sh`, modes
  `nullability`, `integer` and `integer-sign` (`UBSAN_OPTIONS` with
  `print_stacktrace=1` and the default `symbolize=1`).
- **What:** to print a report's stack the UBSan runtime starts
  `atos -i -p <host>` in the reporting process and keeps it for the
  process's life; `atos` reads the debug information of the whole app.
  Measured on 2026-11-23: 0.5 to 2.2 CPU seconds each, 15 to 19 threads,
  once 13 running at one instant; in one 45-second window of an aborting
  run, 25 started. A non-aborting run starts one per reporting host too,
  so the cost remains wherever reports are many and hosts are relaunched.
- **Reproduce:** build a two-line Objective-C program that passes nil to
  a `_Nonnull` parameter twice, with `-fsanitize=nullability
  -fsanitize-recover=nullability`, run it with
  `UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=0:log_path=<dir>/r`
  and list its children while it sleeps: `/usr/bin/atos -i -p <pid>` is
  one of them.
- **Meanwhile:** left as it is. Proposal: `symbolize=0`, with the reports
  symbolized afterwards by `sanitizer_summary.py --symbolize` as the
  thread mode does, once nothing needs function names at run time
  (suppressions matched by function name would).
- **Found:** 2026-11-23, unit `suite-load-causes`.

## Builds and test hosts are not limited by the callers' settings

- **Where:** `tools/build.sh`, `tools/run_tests.expect` and every other
  caller of `xcodebuild` that passes no `-jobs`.
- **What:** a build runs one compile job per core (16 on this Mac) unless
  given `-jobs`, so three builds at once have about 48 compile processes
  wanting a core. `tools/build.sh` and `tools/run_tests.expect` accept no
  job limit. `nice -n 15` on a test run reaches xcodebuild and its build
  but not the test hosts, which launchd starts at nice 0.
- **Reproduce:** start any build and count `clang` and `swift-frontend`
  processes with `ps`; start `nice -n 15 tools/run_tests.expect <test>`
  and read the test host's nice value with `ps -o nice= -p <pid>`.
- **Meanwhile:** left as it is.
- **Found:** 2026-11-23, unit `suite-load-causes`.

## Dispatch threads pile up in a long-running test host

- **Where:** unknown code driven by ModernTests; the stacks are in
  AppKit.
- **What:** two address sanitizer test hosts sampled at a stall on
  2026-11-22 (the report `tmp/test-stall-20261122-220155.txt` in lane-12,
  not committed) had 66 and 79 threads on the user-interactive dispatch
  queue, each parked in `-[NSAnimation _runBlocking]` in a run loop of its
  own, entered from a `dispatch_async` block. Both hosts had reached the
  dispatch soft limit (`Dispatch Thread Soft Limit: 80 reached in 721 of
  721 samples`) and had footprints of 7.9 and 6.0 GB after 11 and 4
  minutes. In the first,
  `TokenBudgetTests.testConcurrentRegisterAndReleaseNeverLosesOrDuplicatesAWakeup`
  had deadlocked: its 15 `concurrentPerform` workers each waited in
  `DispatchGroup.wait()` for work sent to the global queue, which could
  get no thread. Who starts those animations was not found: no app code
  sets `NSAnimationNonblockingThreaded`. Related, also unexplained: in a
  serial run of `PSMTabGroupDragInvariantTests` followed by
  `PTYTabManualTitleRefreshTests`, the host's threads jump from 8 to 85 at
  the first run loop spin of the second class (in
  `testManualTitleWinsOverSessionName`, whichever test runs first) and are
  idle dispatch threads (`__workq_kernreturn`) half a second later; run
  alone, `PTYTabManualTitleRefreshTests` stays at 18 threads. Something
  the first class leaves queued sends dozens of blocking tasks to the
  dispatch pool at once.
- **Reproduce:** `python3 -B tools/swift_migration/test_load_profile.py run
  ModernTests/PSMTabGroupDragInvariantTests
  ModernTests/PTYTabManualTitleRefreshTests` and read the `thr` column; the
  `NSAnimation` threads only after a long run, such as a full
  `run_tests.expect -parallel`.
- **Meanwhile:** the TokenBudget test no longer blocks dispatch threads on
  dispatch work (unit `suite-load-causes`); before, with 120 global-queue
  tasks blocked first, it hung until killed, and now it passes.
- **2026-11-24, cause of the `NSAnimation` threads (unit
  `test-host-window-animations`):** stall reports written by
  `tools/run_tests.expect`'s watchdog while the screen was locked (one on
  2026-11-22 at 22:01, three on 2026-11-24 at 02:31, 02:54 and 03:19) show
  test hosts with 80 or 81 threads parked in `-[NSAnimation _runBlocking]`
  on the user-interactive global queue (`-[NSRunLoop runMode:beforeDate:]`,
  `mach_msg`), at the dispatch soft limit of 80. A debugger run by day
  showed each is AppKit's `_NSWindowTransformAnimation`, the zoom AppKit
  plays when a window is ordered in or out: started from
  `-[NSWindow _doOrderWindow:]` under `-[iTermWindow orderWindow:relativeTo:]`
  (by `makeKeyAndOrderFront:` in
  `-[PseudoTerminal insertTab:atIndex:openInBackground:]`, from
  `TerminalWindowTestFixture.addTab`), and from `orderOut:` by
  `-[NSWindow _close]` in `TerminalWindowTestFixture.close()`. Each holds a
  dispatch thread until it has had enough display frames to finish. By day
  (screen unlocked) they finish within a second and at most 2 or 3 existed
  at once in five runs of up to 459 tests; every pile-up whose lock state is
  known happened with the screen locked, none unlocked. That a locked
  screen delivers no frames is inferred, not confirmed (a locked-screen
  experiment was planned in another lane). Once the pool is exhausted,
  `DispatchQueue.global().async` work and XPC replies are no longer
  delivered in the host, and any test with an unbounded wait hangs: on
  2026-11-24 five hosts hung so, in
  `iTermBrowserPageSaverTests.testBasicPageSaving` (twice),
  `KittyStalePlacementTests.testDeleteByImageIdZeroKeepsOtherIdlessPlacements`,
  `AdvancedSettingsThreadSafetyTests.testReadingOffMainWhileMainChangesASetting`
  and `WorkgroupUsageTests.test_runCommand_findsClaudeOnSuppliedPath`.
  **Fix:** test hosts now run with `-NSAutomaticWindowAnimationsEnabled NO`
  (ModernTests and Benchmark test plans), so no window animation starts
  ([test-speed.md §4](test-speed.md));
  `TestHostWindowAnimationTests` (in
  `ModernTests/TerminalWindowTestFixtureTests.swift`) fails if the
  argument is missing or if opening and closing fixture windows leaves a
  thread inside `-[NSAnimation _runBlocking]`. The waits in
  `AdvancedSettingsThreadSafetyTests` and in
  `iTermBrowserPageSaverTestHelper` (page loads, JavaScript evaluations
  and the page save) now time out after 60 seconds and fail the test.
  `iTermApplicationScriptingTests.testCurrentScriptingWindowIsTheCurrentTerminalsEvenWhenNotKey`
  failed after `TabBarSearchWindowTests`, whose title-editing test
  activates the host app (`-[PseudoTerminal openEditTabTitleWindow]`); it
  now sets up its “current but not key” state whether or not the app is
  active, and `TabBarSearchWindowTests` deactivates the app again in
  tearDown if a test activated it. The jump from 8 to 85 idle threads in the
  `PSMTabGroupDragInvariantTests` sequence above was not re-examined.
- **Found:** 2026-11-23, unit `suite-load-causes`.

Confirmed by observation, 2026-11-24 15:46 to 15:54, with the screen locked by the owner: one test host running `TabBarOrderWindowTests` then `TabBarSearchWindowTests` (address sanitizer build, animations on) had 20, 45, 62 and then 80 threads inside `-[NSAnimation _runBlocking]` in samples 30 seconds apart; `sample` reported the dispatch thread soft limit from the fourth sample on, and the count stayed at 80 for the remaining five minutes without falling. In that host, afterwards, `TokenBudgetTests.testAcquireWaitsForRelease` (one `DispatchQueue.global().async` block awaited for 30 seconds) failed because the block never ran, where it takes a millisecond unlocked, and `WorkgroupModelThreadSafetyTests.testReadingOffMainWhileMainReplacesTheList`, which waits with no deadline, started and never finished; 62 assertions failed in the tab bar classes. The same minute, a host launched with `-NSAutomaticWindowAnimationsEnabled NO` ran `TabBarOrderWindowTests` locked with no such thread in any sample, and a host with animations on, locked, had 19 after one minute. Unlocked, the same build had 0 to 3. So the locked screen is the trigger and the launch argument removes it. Not observed: whether the parked threads finish when the screen is unlocked.

## App code waits forever for work delivered on a global queue

- **Where:** `sources/XPC/iTermSandboxedWorkerClient.m`,
  `+performSynchronously:` (line 47), used by `+imageFromData:` and
  `+imageFromSixelData:`; `sources/CommandExecution/iTermCommandRunner.m`,
  `-blockingRun` (line 151) and `-blockingRunWithTimeout:` (line 176).
- **What:** `performSynchronously:` waits with `DISPATCH_TIME_FOREVER` for
  the reply of the sandboxed image decoder over XPC (or its connection
  error handler). XPC delivers both on a dispatch thread, so with no thread
  free, or a decoder that never answers, the caller (an image decode for a
  Kitty, iTerm2 or sixel image, from the token executor) blocks forever.
  `blockingRunWithTimeout:` waits up to the timeout, then kills the
  command and waits with `DISPATCH_TIME_FOREVER` for the completion block,
  which runs on the default-priority global queue; `blockingRun` waits for
  it with no timeout at all. With no thread free, the caller blocks forever
  despite its timeout. A deadline would turn a permanent hang of the
  calling thread into a failed decode (no image shown) or a command result
  of failure; it would also need care that a late reply after the deadline
  writes into nothing that has been freed.
- **Reproduce:** in a test host, occupy every global-queue thread (for
  example 100 blocks that each wait on one semaphore), then decode an image
  through `iTermSandboxedWorkerClient` or run `iTermCommandRunner`
  `blockingRunWithTimeout:` with a short timeout on a command that sleeps.
- **Decision:** neither changes. Asked on 2026-11-24 whether to add a
  deadline to both, only the command runner, or neither, the owner
  answered “I wouldn't change it”. The tests that reach them
  (`KittyStalePlacementTests`, `WorkgroupUsageTests`) still hang in a
  starved host; with window animations off the known cause of starvation
  is gone. Known, not new: do not raise it again.
- **Found:** 2026-11-24, unit `test-host-window-animations`.

## The real app may park a thread per window opened or closed while the screen is locked (unconfirmed)

- **Where:** AppKit's window ordering animation for terminal windows. No
  app code sets `animationBehavior` on a terminal window (only xib windows
  set it, to `default`), and `-[iTermWindow orderWindow:relativeTo:]` calls
  `super`, so PseudoTerminal windows get the same zoom animation as in the
  test host.
- **What:** if a locked screen delivers no display frames, as the test-host
  stalls suggest, each terminal window the app opens or closes while locked
  (from a script, the API, a trigger, tmux, or a restored arrangement)
  would hold one user-interactive dispatch thread until frames resume.
  About 80 would exhaust the dispatch pool, after which the app's own
  global-queue work and XPC replies stop. Whether the threads drain at
  unlock is not known; the animation waits on frames, so they probably do.
  Not observed in the real app.
- **Reproduce:** on a test VM, with a Development build, lock the screen,
  open and close about 20 windows from a script, and count the app's
  threads in `-[NSAnimation _runBlocking]` with `sample` before unlocking
  and again a few seconds after.
- **Decision:** not investigated. Asked on 2026-11-24 whether to find out,
  the owner answered “leave it”. It stays unconfirmed, with no action
  planned; do not raise it again.
- **Found:** 2026-11-24, unit `test-host-window-animations`.

## Test hosts may post real user notifications as iTerm2 (unconfirmed)

- **Where:** unknown; a hypothesis. Test hosts run with the app's bundle
  identifier, `com.googlecode.iterm2`, so a `UNUserNotificationCenter`
  request from one would reach `usernoted` as the owner's iTerm2.
- **What:** the notification database keeps the last 100 deliveries per
  app. Those of `com.googlecode.iterm2` on 2026-11-22 and 23 come in
  bursts of about seven within a few minutes, at times that match suite
  runs (21:40 to 22:20, 00:10, 01:20, 01:40, 13:30 to 13:40), and seldom
  in between. That is a timing correlation only: no delivery was traced
  to a test host, and which tests would post them was not found.
  `usernoted` has used 100 to 150% of a core for days; seven deliveries a
  run do not obviously explain that, so this is a lead, not a cause.
- **Reproduce:** count the deliveries of `com.googlecode.iterm2` in
  `usernoted`'s database before and after a suite run, with no other
  iTerm2 activity in between.
- **Meanwhile:** left as it is.
- **Found:** 2026-11-23, unit `suite-load-causes`.

## nil reaches non-optional Swift parameters from Objective-C (pending per site)

- **Fixed, every named site** (checked 2026-11-27):
  `switchToTmuxPoller(tmuxController:)` takes `TmuxController?`; the saved
  colors slot takes and keeps optional colors (the owner's “Keep a saved
  colors slot when one of its colors is missing”);
  `metalView(_:drawableSizeWillChange:)` takes `iTermMetalView?`; the
  titlebar accessory nanny's `has(viewController:)` takes an optional.
- **Still open, unchecked:** the bridged-value cases listed in
  `nullability/classification.txt` (a nil String, Array, Dictionary or Data
  arriving as an empty value). Nobody has gone through them one by one.
- **Left, arguably intended:** popping a saved colors slot that lacks a
  color leaves that color as it is; the slot lacks it because the
  profile's value was not a color, so there is nothing to restore.
- **Found:** 2026-11-20, nullability collection.

## A color baseline outlives a change of the session's profile

Fixed: switching or repairing a session's profile now forgets the saved colors (ProfileSwitchColorBaselineTests).

## `MarkCache.copy(with:)` is not `-copyWithZone:`

- **Where:** `sources/DataStructuresAlgorithms/MarkCache.swift`, the method `copy(with:)`.
- **What:** the class does not adopt `NSCopying`, so the method's selector is
  `copyWith:`, not `copyWithZone:` (the compiler's USR confirms it). Swift
  callers that write `copy(with: nil)` reach it; Objective-C code that sends
  `-copy` or `-copyWithZone:` to a `MarkCache` would not.
- **Reproduce:** not observed; found by reading the code database's Swift
  declarations.
- **Meanwhile:** preserved.
- **Found:** 2026-11-20, by the code database's Swift side.

## `iTerm2.sdef` names properties that nothing implements

Fixed as the owner chose: the eleven properties that had no setter are
read-only in the dictionary, and the session property “use underline color”
is implemented (AppleScriptDictionaryAccessTests and
BindingTests.testScriptingDefinition). The four deprecated window
properties position, origin, size and frame stay unimplemented by his
choice and remain in the binding tests' known failures. The tab property
“index” is now read-only like the others; its other problems (the word
compiles to AppleScript's own `index`, and through its raw code it is
zero-based) are left as they were.

2026-11-27: the sixteen properties were tested with `osascript` on a real
build addressed by its full path, after the owner asked to make sure the
system does not handle them (“sdef files are dark magic. Make sure the
system doesn't somehow handle these”). The system handles none of them: the
five unimplemented properties failed on read and on set with error -10000;
nine of the eleven failed on set with -10000 and `contents` with -10006;
`index of tab` failed even on read as normally written. The owner then
chose “Mark read-only + implement one”.

## Dead outlet in `SearchableComboView.xib`

- **Where:** `SearchableComboListView/SearchableComboView/SearchableComboView.xib`,
  the Content View's `tableView` outlet.
- **What:** `SearchableComboContentView` has no such property (dead since
  817462d8d, 2021). AppKit logs "Failed to connect (tableView) outlet" on
  every load of the searchable combo popup. The xib's File's Owner also
  names module `iTerm2SharedARC` for a class that is compiled into
  `SearchableComboListView`; that is harmless at run time.
- **Reproduce:** open any searchable combo popup and read the log.
- **Meanwhile:** preserved; listed in the binding tests' known failures.
- **Found:** 2026-11-20, by the binding tests.

## Assignment where a comparison was meant in `iTermWebSocketFrame`

- **Where:** `sources/API/iTermWebSocketFrame.m`, `-closeFrameCode` (line
  241) and `-closeFrameReason` (line 251).
- **What:** each begins with
  `ITAssertWithMessage(self.opcode = iTermWebSocketOpcodeConnectionClose, @"Not a close frame")`.
  That is an assignment. Each call sets the frame's opcode to
  ConnectionClose through `setOpcode:`, and the condition is always
  nonzero, so the assertion can never fire: calling either method on a
  frame that is not a close frame silently turns it into one. The object
  file confirms it (the assertion's failure branch is not emitted). No
  caller exists outside the file today.
- **Reproduce:** read the two lines; or call `closeFrameCode` on a text
  frame and read its `opcode` afterwards.
- **Meanwhile:** preserved. A port keeps the assignment until a `fix`
  commit, test first, makes it a comparison.
- **Found:** 2026-11-20, by the object-file cross-check.
- **2026-11-27:** still so, and still no caller anywhere; listed under “Code
  with no users, found while porting” below.

## Integer truncated into `BOOL` on Intel: the fn key state is always NO

Fixed: the fn key state is stored with a comparison (iTermApplicationFunctionKeyStateTests; the failing evidence is the x86_64 code of the expression, as the owner accepted).

## Other integer or float values stored into `BOOL`

- **Where:** `sources/.../iTermFileDescriptorMultiClientChild.m:128`
  (`-terminationStatus` copies an `int` wait status into a `__block BOOL`:
  wrong on both architectures, since a status of 256 becomes 0 on Intel
  and any nonzero status becomes 1 on arm64; the getter has no caller
  today); `iTermApplicationDelegate.m:602` (an `NSInteger` count returned
  as `BOOL`: wrong on Intel only at multiples of 256);
  `PTYSession.m:6811` (a float preference passed as `BOOL`: 0.5 is YES on
  arm64 and NO on Intel; the stored value is 0 or 1 in practice).
- **What:** as above. Eleven further sites the survey flags are correct on
  both architectures because the value is 0 or 1 by construction.
- **Meanwhile:** preserved; each is fixed in Objective-C before its file is
  ported, since `-Wobjc-signed-char-bool` is in the strict set.
- **Found:** 2026-11-20, by the warning survey.
- **2026-11-27:** all three still so. `-terminationStatus` still has no caller;
  it is listed under “Code with no users, found while porting” below.

## `iTermProfilePreferenceObserver.value(_:)` traps when its profile is missing

Fixed: the accessors read the defaults when the profile is missing (ProfilePreferenceObserverMissingProfileTests).

## ICH, DCH, DECIC and DECDC with a huge count pass a size near 2^64 to memmove

Fixed on 2026-11-20 by “Clamp CSI counts and positions that overflowed, and bound the tab loops” (`-insertChar:...` and `-deleteChars:startingAt:` now compare without adding); checked 2026-11-27. Left over, a test limit: `StressStreamReplayTests.testEditingWithHugeCounts` still sends huge counts only at column 5 and sends no huge DECIC or DECDC, as its comment asks, which the fix no longer requires; widening it is a test change nobody has made.

## Cursor movement by a huge count overflows `int` and lands at the wrong edge

Fixed on 2026-11-20 by “Clamp CSI counts and positions that overflowed, and bound the tab loops” (each count is clamped to the grid before the sum, also in ECH); checked 2026-11-27.

## CHT and CBT: the huge-count freeze is fixed; a test limit remains

- **Where:** `sources/VT100/VT100Terminal.m`, `case VT100CSI_CHT:` (the loop
  calling `terminalAppendTabAtCursor:`), and
  `-[VT100ScreenMutableState backTab:]`, reached from `case ANSICSI_CBT:`.
- **What:** as found, `CSI n I` and `CSI n Z` ran their loop n times, and n
  can be 2147483639; once the cursor reached the last tab stop (or column 0
  for CBT) every further pass did nothing. The loop runs inside one token on
  the session's mutation queue, and the main thread's next join with that
  session waits for it, so the whole app's UI froze until it ended (by
  reading; measured in the Development test build with the address
  sanitizer at about 320 seconds for `CSI 2147483639 I` and 30 seconds for
  `CSI 2147483639 Z`).
  - Now bounded (unit `integer-findings-fixes-2`): CBT stops at column 0,
    and CHT is capped at the screen width, or at 65535 (as REP is) when the
    advanced setting `tabsWrapAround` is on, because then every tab moves
    the cursor.
  - `tabsWrapAround` with the 65535 cap, measured 2026-11-22 with a
    temporary test (not committed) in the ModernTests build:
    Development configuration, address sanitizer on, with the test plan's
    MallocScribble, MallocGuardEdges, MallocStackLogging and NSZombieEnabled,
    on a machine with a load average of about 20 to 30. `CSI 65535 I` on an
    empty screen, one token: 80x25 0.46 s, 200x60 0.49 s, 10x3 (two stops a
    line, the most wrapping measured) 0.66 s. Sent as sixteen tokens of 4096
    or fewer, the totals were 0.50 s, 0.50 s and 0.70 s, no token over
    0.06 s. Each run pushed lines off the top as the tabs wrapped: 6,529
    lines at 80x25, 2,562 at 200x60, 32,765 at 10x3; with a scrollback limit
    of 1,000 lines, 1,000 stayed in scrollback and the rest were dropped. A
    Deployment build was not measured; without the sanitizer it is
    expected to be faster, not slower. So the earlier statement here and in the owner queue,
    "a stall of several seconds", is false, also under the sanitizer, and so
    is the old comment in `CSIHugeCountTests.testForwardTabWithWraparound`
    that 65535 wrapping tabs take more than five seconds in a test build
    (corrected in unit `terminal-fixes`).
- **Reproduce:** `printf '\e[2147483639I'` in a session; it now runs at
  most a screen width of tabs (65535 with `tabsWrapAround`).
- **Meanwhile:** the owner does not believe the wrap-around stall exists
  (decisions.md, 2026-11-22) and the measurement agrees; CHT is left as
  it is. The parked patch `tmp/parked/integer-findings-fixes-4b.patch`
  (owner's checkout, not committed) had a CHT change that skipped whole
  lines of wrapping tabs; it was not landed, because its review found it
  can loop about 2^31 times on a double-width line (a tab there neither
  moves nor wraps). The patch's other fixes landed in unit
  `terminal-fixes`. Still open: `ModernTests/StressStreamReplayTests.swift` sends CHT
  and CBT only counts up to 65536 (`countIsSafeForTabLoops`), a limit the
  bounded loops no longer need; widening it is a test change nobody has
  made.
- **Found:** 2026-11-20, unit `phase0-integer-discovery-2`.

## Execution permits health check wraps an unsigned difference and crashes Development builds

Fixed on 2026-11-22 by “Don't report a just-heard-from execution permit holder as silent” (`checkHealth()` treats `last > now` as no silence); checked 2026-11-27. `Client.description(now:)` still subtracts with `&-`, which only affects a log line.

## Inline images in a session without a screen get an infinite size

Fixed on 2026-11-21 by “Bound program-controlled sizes in the kitty and inline image protocols” (`VT100InlineImageHelper` treats a zero or non-finite scale factor as 1); checked 2026-11-27.

## Copying, dragging or opening an image without encoded data gives no usable image

- **Where:** `sources/InlineImages/iTermImageInfo.m`,
  `-nameForNewSavedTempFile` and `-pasteboard:item:provideDataForType:`;
  `sources/TerminalView/PTYTextView.m`, `-_dragImage:forEvent:`.
- **What:** these use the image's encoded data. An image with none (the
  session-ended divider, `BrokenPipeDivider`, the only native image; or an
  inline image whose payload decodes to no bytes) opens as a zero-byte
  temporary file, copies with no image data, and starts no drag. Saving
  it works, because saving renders the image.
- **Meanwhile:** left as it is. Kept out of [bugs/](bugs/): nobody copies
  or drags the divider. A fix would render the image as
  `-dataForSavingFilename:` does.
- **Found:** 2026-11-20; still so on 2026-11-27.

## `-[iTermParsedExpression string]` and `-description` abort for an expression made from a nil string

Fixed: the parser makes the Nil expression from a nil interpolated string (ExpressionLanguageNullabilityTests, `testParsedInterpolatedStringOfNilIsTheNilExpression` and `testParsedInterpolatedStringOfNilWithEscapingIsTheNilExpression`).

## Kitty graphics: smaller problems left after the hardening

- **Where:** `sources/InlineImages/KittyImageController.swift`.
- **What:**
  - Fixed: the reply to the final chunk of a chunked transmission, including
    one abandoned for its size, now uses the first chunk's keys (i=, I=, q=),
    and a chunked transmit-and-display gets one reply
    (KittyProtocolRobustnessTests).
  - Fixed: a FIFO under `/tmp` named like a `t=t` temporary file no longer
    blocks the session. Files are checked with `lstat` to be regular files
    and opened with `O_NONBLOCK` (master, 2026-12-02, “Read kitty graphics
    files and shared memory as kitty does”).
  - `t=f` reads any regular file the user can read except a denylist, by the
    protocol's design. The owner did not decide to restrict it further
    (decisions.md, 2026-11-22). Its two defects, three denylist entries
    that never matched and error replies that told which paths exist, were
    fixed on 2026-11-22 (unit `kitty-file-denylist`): the denylist matches
    after resolution, and every `t=f` failure gets the specification's one
    reply, `EBADF:Failed to read image file`. A file over the data budget is
    still refused, where kitty reads part of it.
  - Still distinguishable after that fix, by timing only: a missing,
    denied or oversized path fails before any read, while a readable file
    that is not an image is read in full (up to the cap) before it fails.
    Checked 2026-12-02.
  - Fixed for symlinks: `t=f` now checks the path of the file actually
    opened (`F_GETPATH`), resolves the name again and compares device and
    inode, so swapping a symlink between the check and the read is caught.
    A hard link to a denied file, made by a local program that can already
    read it, is still not caught, because `F_GETPATH` reports the name
    looked up most recently. Checked 2026-12-02.
  - Fixed: `t=t` and `t=s` no longer reply by cause. Every failure to read
    gets `EBADF:Failed to read image file`, as in kitty; data that was read
    but is not a usable image gets kitty's decoder reply. That a transmission
    succeeds still tells a program that the file or object exists, as in
    kitty (decisions.md, 2026-12-02 answers recorded on 2026-12-19).
  - Fixed: `S=` and `O=` are honored for files, temporary files and shared
    memory, and `o=z` is inflated for every medium.
  - An OSC string cut at 1 MiB, the rest printed as text: left as it is by the owner's decision of 2026-12-04, below, “An OSC string over 1 MiB is cut off and the rest printed as text”. An APC string over 1 MiB is now dropped.
- **Meanwhile:** the items not marked fixed and not linked to a file are
  left as they are: by design or needing a local program (the `t=f`
  items).
- **Found:** 2026-11-21, units `integer-findings-fixes-3` and `-4` and their
  reviews; the remaining `t=f`, `t=t` and `t=s` items on 2026-11-22, unit
  `kitty-file-denylist`.

## DCH right after printing in the last column deletes nothing

- Fixed for a wrap pending at the right edge of the screen: DCH, ICH and
  ECH act on the last column and cancel the wrap, as in xterm
  (EditingWithPendingWrapTests). A wrap pending at a right margin left of
  the last column is fixed too, since 2026-12-08 (below, “A cursor just
  right of a right margin is taken for a pending wrap”).

## `-screenRestoreState:` receives nil while a session is created

- **Where:** `sources/VT100Screen/VT100ScreenMutableState.m`,
  `-reallyPerformBlockWithJoinedThreads:delegate:topmost:`, line 7190:
  `[delegate screenRestoreState:oldState]`, where `oldState` came from
  `[delegate screenSwitchToSharedState]` a few lines earlier. The parameter
  is declared `_Nonnull` (`VT100ScreenDelegate.h:524`).
- **What:** during `-[PTYSession initSynthetic:]`, which joins threads,
  `screenSwitchToSharedState` returns nil and the nil is passed back to
  `screenRestoreState:`. The nullability sanitizer reports it
  (`invalid-null-argument`) and, in its aborting mode, stops the test host,
  so any test that creates a `PTYSession` cannot run clean under
  `tools/swift_migration/sanitizer_tests.sh nullability`. Not in the
  suppression list, so not triaged before.
- **Reproduce:** `tools/swift_migration/sanitizer_tests.sh nullability
  ModernTests/iTermCacheableImageSessionTests` (any test that calls
  `PTYSession(synthetic: false)` does it).
- **Which way nil arrives:** the delegate is nil. `-[PTYSession
  initSynthetic:]` calls `-[VT100Screen performBlockWithJoinedThreads:]`
  right after creating the screen (to set the flow ledger), before
  `_screen.delegate = self` (set later, in `-[PTYSession
  setScreenSize:parent:]`, `PTYSession.m` about line 2953). Messaging the nil
  delegate for `screenSwitchToSharedState` yields nil, and the
  `screenRestoreState:` call site passes it on. The sanitizer's stack
  confirms it: the report is at the call site
  (`VT100ScreenMutableState.m:7190`) with
  `-[PTYSession initSynthetic:]` below it and no `PTYSession` delegate
  frame above. No implementer ever runs with nil: with a delegate,
  `-[VT100Screen switchToSharedState]` returns the screen's `_state`, which
  `-[VT100Screen initWithOptionalMutationQueue:ownsQueue:]` sets to a copy
  of the mutable state, so it is never nil.
- **Resolved (2026-11-21, wrong annotation):** unit
  `screenRestoreState-nullability` (kind `annotate`) declares the
  parameter of `-[VT100ScreenDelegate screenRestoreState:]` `_Nullable`,
  with a comment saying why. The return of `screenSwitchToSharedState` and
  `-[VT100Screen switchToSharedState]` / `-restoreState:` keep their
  nonnull claims, which are true. The Swift conformers and their overrides
  in ModernTests and PerformanceTests take `VT100ScreenState?` and return
  early on nil (which cannot happen there, since they run only as a
  delegate). No behavior change. The nullability sanitizer run of
  `iTermCacheableImageSessionTests` no longer reports this path; it now
  stops at the next violation on the same session-creation path,
  `iTermGenericEvaluator.m:214` (nil passed to `-[NSMutableSet unionSet:]`
  from `-[iTermGenericEvaluator evaluateSynchronously:sideEffectsAllowed:completion:]`,
  reached from `-[iTermGenericEvaluator initWithScope:...]` in
  `-[PTYSession initSynthetic:]`), which is not triaged yet.
- **Follow-up (2026-11-22, unit `session-nullability-guards`, kind
  `fix`):** the next violations on the session and window creation paths
  were worked through one at a time with
  `tools/swift_migration/sanitizer_tests.sh nullability`. Each fix keeps
  today's behavior: a guard that skips a call whose result with nil is
  already known (checked with a small probe program against the SDK where
  it returns a value), or one annotation made nullable. Fixed, in the order
  the sanitizer reached them:
  1. `iTermGenericEvaluator.m`, `-evaluateSynchronously:sideEffectsAllowed:completion:`:
     `-unionSet:` with a nil `missing` (the evaluator's `missingValues` is
     nil for an expression with no function call) is skipped.
  2. `iTermScriptFunctionCall.m`, `-evaluateParametersWithScope:...`: the
     same, for an argument's `innerMissing`.
  3. `iTermProfilePreferences.h`, `iTermAmendedColorKey()`: the `profile`
     parameter is now `_Nullable` (wrong annotation). `-[PTYSession
     updateConfigurationFields]` passes the nil profile it has before
     `-setProfile:`, and the function only passes it to
     `+boolForKey:inProfile:`, which is nullable. No Swift caller.
  4. `ProfileModel.m`, `-bookmarkWithGuid:`: returns nil at once for a nil
     GUID (`-[PTYSession profileName]` passes one before the profile is
     set); `-isEqualToString:nil` is NO for every profile, so the search
     found nothing anyway.
  5. `PseudoTerminal.m`, `-windowDecorationColor`: no selected tab while
     the window is set up; `-indexOfTabViewItem:nil` is `NSNotFound`, so a
     nil item counts as not the first tab (and a nil tab view still counts
     as index 0, as before).
  6. `iTermKeyboardHandler.m`, `-stringForEventWithoutSideEffects:encoding:`:
     nil key mapper data becomes empty data; `-initWithData:nil` gives the
     same empty string as empty data in all 105 available encodings.
  7. `PTYSession.m`, `-setBadgeFormat:` and 8. `-setSubtitleFormat:`: the
     current format is nil the first time; the early return is skipped for
     nil, as `-isEqualToString:nil` is NO.
  9. `iTermSessionHotkeyController.m`, `-removeSession:`: no registration
     (no hotkey) skips `-removeObject:nil` and `-unregister`, both no-ops.
  10. `iTermBroadcastInputHelper.m`, `-shouldBroadcastToSessionWithID:fromSessionWithGUID:`:
      a nil domain skips `-intersectsSet:nil`, which is NO.
  11. `PseudoTerminal.m`, `-autoCommandHistoryEnabledForSession:`: a nil
      auto command history GUID skips `-isEqualToString:nil`.
  12. `PseudoTerminal+TouchBar.m`, `-updateTouchBarIfNeeded:`: a nil
      current customization identifier counts as different, as before.
  13. `iTermTouchbarMappings.m`, `+loadGlobalTouchBarMap`: a nil plist path
      (the resource is missing from the bundle) skips
      `-dictionaryWithContentsOfFile:nil`, which is nil.
  14. `SessionTitleView.m`, `-setTitle:`: a nil current title skips
      `-isEqualToString:nil`.

  `iTermCacheableImageSessionTests`, `PTYSessionEndActionTests`,
  `PTYSessionNullabilityTests` and `PTYSessionSendTextSlowlyTests` now run
  clean under the nullability sanitizer.
- **Follow-up (2026-11-22, unit `window-nullability-guards`, kind `fix`,
  with one `annotate` commit):** the owner then allowed guards anywhere,
  hot paths included, “as long as you're sure they have no
  behavior-changing effect”. Tests that open a window or a tab were run with
  `sanitizer_tests.sh nullability --collect` until no report was left. Each
  guard keeps the old result for every combination of nil and non-nil
  operands, with the same calls in the same order apart from skipped
  side-effect-free getters; results for nil were checked with probe
  programs against the SDK. Guarded:
  1. `iTermMutableAttributedStringBuilder.m`, `-setAttributes:` (hot path,
     per-row text drawing): `[attributes isEqualToDictionary:_attributes]`
     with nil `_attributes` (the first attributes on a builder) became
     `_attributes && [...]`, one nil test. `-isEqualToDictionary:nil` is NO
     for every dictionary class tried, and a nil `attributes` gives NO as a
     nil receiver either way.
  2. `iTermProfileModelJournal.m`, `+journalWithAction:bookmark:model:index:identifier:`:
     a nil `KEY_TAGS` gets `[[NSArray alloc] init]`, the same `__NSArray0`
     singleton `-initWithArray:nil` returned.
  3. `ProfileModel.m`, `-bookmark:differsJournalablyFrom:`: each field is
     compared by a helper that fetches a's value, then b's (the old
     receiver-then-argument order), counts a missing b value as a
     difference when a's value is nil or a string (an array for tags),
     which is what `-isEqualToString:nil`/`-isEqualToArray:nil` and a nil
     receiver gave, and otherwise sends the same message as before, so a
     value of another class in a malformed profile (an `NSNumber`, which
     has an `-isEqualToString:` category, or a string under `KEY_TAGS`)
     still gets it with nil. A field absent from both profiles still
     counts as a difference, as before.
  4. `iTermAutomaticProfileSwitcher.m`, `-setHostname:...`: each
     `-isEqualToString:` against a last value (nil before the first update
     or for an unknown field) and against a nil current GUID is skipped
     for a nil argument. The parameters are strings from session
     variables, which only app code sets (the API sets only `user.`).
     The same path in `iTermRule.m`,
     `-scoreForHostname:username:path:job:commandLine:expressionValueProvider:`,
     skips `-isEqualToString:` against a rule's nil `username` (found by
     `AutomaticProfileSwitcherTests`).
  5. and 6. `iTermExpressionEvaluator.m`, the interpolated-string and array
     paths: `-unionSet:` with a nil `missingValues` is skipped (no test
     reached these; the same proof as in `iTermGenericEvaluator`).
  7. `IntervalTree.m`, `-objectsWithSmallestLimitAfter:fromNode:` and
     `-objectsWithLargestLimitBelow:fromNode:`: `-addObjectsFromArray:`
     with a nil array (a subtree not searched) is skipped; it is a no-op.
     `-objectsWithSmallestLimitFromNode:` has the same shape, was not
     reached, and is unchanged.
  8. `iTermController.m`, `-indexOfTerminal:`: nil returns `NSNotFound`, or
     0 when the array is nil after `-cleanUpIfNeeded`, as
     `-indexOfObject:nil` and the nil array gave.
  9. `PseudoTerminal.m`, `-hideAutoCommandHistoryForSession:` (reached),
     `-wantsCommandHistoryUpdatesFromSession:` and
     `-updateAutoCommandHistoryForPrefix:inSession:popIfNeeded:` (same
     test, not reached): a nil auto command history GUID skips
     `-isEqualToString:`, as in `-autoCommandHistoryEnabledForSession:`.
  10. `PseudoTerminal.m`, `-nextTabGroupColorForParentGroupID:movingTabs:`:
      a nil parent group ID skips `-isEqualToString:`.
  11. `PseudoTerminal.m`, `-addTabGroupNestingItemsToMenu:forGroupID:`: a
      nil parent of the group skips `-isEqualToString:`;
      `-parentIDOfTabGroup:` is now called before `uniqueIdentifier` is
      read (both pure).
  12. (Made later, with the owner's leave: see below. The site is in
      `ThirdParty/PSMTabBarControl`.)
  13. `VT100ScreenState.m`, `-blockMarkWithID:`: a nil block ID (a line in
      no foldable block) returns nil at once; `-objectForKeyedSubscript:nil`
      is nil for every dictionary class tried.
  14. `iTermRootTerminalView.m`, both status bar layout methods: with no
      status bar view controller, `-addSubview:nil` is skipped. A probe
      showed it changes no subviews and calls none of the view's
      overridable hooks (`-didAddSubview:`, `-setNeedsLayout:`,
      `-setNeedsDisplay:`), unlike a real add.

  Annotations made nullable (outward positions, or an inward one every use
  tolerates; no Swift caller or conformer):
  `-[iTermSearchResultsMinimapViewDelegate searchResultsMinimapViewLocations:]`
  return (`SessionView` forwards it to its weak delegate; every caller
  treats nil as empty), and the `tabStyle` parameter of
  `-[iTermTheme statusBarTextColorForEffectiveAppearance:marginColor:colorMap:tabStyle:mainAndActive:]`
  (passed on to
  `-terminalWindowDecorationTextColorForBackgroundColor:effectiveAppearance:tabStyle:mainAndActive:`,
  which only casts it to `PSMMinimalTabStyle`; that method's own
  parameter is still nonnull, see Remaining).

  `TabLifetimeWitnessTests`, `WindowLifetimeWitnessTests`,
  `SessionLifetimeWitnessTests`, `PTYSessionTabColorResetTests`,
  `SwapSessionPaneTitleTests`, `ProfileColorsReloadTests`,
  `SessionNoteFocusTests`, `PTYSessionScreenWindowIndexTests`,
  `DuplicateWindowLocationLockTests`, `TabGroupNewGroupColorTests`,
  `PTYSessionSelectedCommandSearchTests`, `DuplicateTabSavedProgramTests`,
  `TabGroupMenuAppearanceTests`, `TabGroupRestoreValidationTests`,
  `WindowStyleChangeFocusTests` and `PaneFocusFollowsMouseIntegrationTests`
  now run clean under the nullability sanitizer, and so do
  `AutomaticProfileSwitcherTests`, `IntervalTreeBasicsTests`,
  `IntervalTreeForwardLocationEnumeratorTests`,
  `IntervalTreeSmallestLocationBugTests`,
  `AttributedStringBuilderSpacingMarkTests`,
  `InterpolateBuiltInFunctionTests`, `TriggerInterpolatedParameterTests`
  and the four session classes above. **Fixed 2026-11-22 with the
  owner's leave** (unit `psm-nullability-guards`; decisions.md), two
  sites that stopped a test class, both needing an edit under
  `ThirdParty/PSMTabBarControl`, which otherwise stays unedited until the
  owner says so:
  - `ThirdParty/PSMTabBarControl/source/PSMTabBarControl.m:5070`,
    `-setTabGroupIdentifiers:parentIdentifiers:forTabViewItems:`: nil
    passed to `-isEqualToString:` when a parent identifier is `NSNull`.
    Stopped `TabGroupSubgroupDragOutTests` (3 of 6 tests). The guard is a
    nil test before the comparison; the group identifier test beside it
    has the same shape.
  - `sources/TerminalView/PseudoTerminal.m`,
    `-minimalTabStyleBackgroundColor`: returns nil while the window has no
    current session, through the nonnull return of
    `-[PSMMinimalTabStyleDelegate minimalTabStyleBackgroundColor]` in
    `PSMMinimalTabStyle.h`. Stopped `MinimalWindowSubtitleLayoutTests` (both
    tests). The fix is `nullable` on that return; 
    `-[PSMMinimalTabStyle tabBarColor]` already uses black for nil, and
    the callers in `PseudoTerminal.m` send `isDark` to the result, which
    is NO for nil as before.

  Also remaining, seen while reading and not reached by these tests:
  - `-[iTermTheme terminalWindowDecorationTextColorForBackgroundColor:effectiveAppearance:tabStyle:mainAndActive:]`
    receives the same nil `tabStyle` in the minimal theme (its parameter is
    nonnull) and then returns nil from its nonnull return. Both claims are
    in `iTermTheme.h`; the methods of `PTYWindow.h` that forward the color
    are unannotated. Not changed, since the sanitizer did not reach it and
    the return claim needs its callers checked.
  - `TerminalWindowTestFixtureTests` and `PTYTabTiledSessionsTests` skip
    unless on-screen tests are enabled (`OnscreenTestGate`), so they were
    not checked.
- **Found:** 2026-11-21, unit `iTermCacheableImage`, step 3.


## Clicking a notification posted without a window reveals a session in the first window

Fixed: a notification now names its session by stable ID, found among the tab's sessions (hidden panes of a maximized tab included) when it is posted, and a click looks up the session in a tab with that stable ID (iTermNotificationControllerClickTests).

## `AsyncFilterDeliveryQueueTests.testDeliveriesQueuedDuringCatchUp` is flaky

- **Where:** `ModernTests/AsyncFilterTests.swift`.
- **What:** the test failed once in a full parallel run of the suite
  (2026-11-21, in a build lane, during unit `iTermCacheableImage`'s `fix`
  and `annotate` steps, which touch nothing it uses) and passed when its
  class was run alone on the same tree. It passed in the full runs before
  and after. It starts a second filter with a 1 ms cadence and expects a
  line delivered while that filter is catching up to be counted after
  `syncProcessToCompletion()`, so it probably depends on how far the
  timer-driven catch-up got when the line was delivered. Whether the test
  or `AsyncFilter` is at fault is not known.
- **Reproduce:** not reliably; `tools/run_tests.expect -parallel` on a busy
  machine.
- **Meanwhile:** the test is skipped (`XCTSkipIf(true, ...)`), by the flaky
  test rule of test-speed.md section 3. Not debugged.
- **Found:** 2026-11-21, unit `iTermCacheableImage`.

## `-[NSColor labColor]` swaps green and blue

Fixed: the conversion reads green and blue in order (NSColorLabColorTests and
iTermColorSuggesterTests.testBackgroundLightnessIsFarEnoughFromAGreenDefault).

## `iTermColorSuggester` reseeds and draws from the process-wide `drand48` generator

- **Where:** `sources/TryingTooHard/iTermColorSuggester.swift`, the
  initializer (`srand48`, then two `drand48` calls per attempt). The
  Objective-C did the same; the port kept it.
- **What:** `srand48` and `drand48` share one generator for the whole
  process, with no locking. Each suggestion resets the sequence of anything
  else in the process that uses the family (nothing else in `sources/`
  does; linked libraries were not searched), and two threads constructing
  a suggester at once would interleave draws and get colors that do not
  match their seeds. Every caller is on the main thread, and the
  initializer asserts it in beta builds, which the owner judged the right
  guard (2026-11-21).
- **Reproduce:** by reading; `testOneAttemptTakesTwoNumbersFromTheSharedGenerator`
  pins the shared use.
- **Meanwhile:** left as it is. A fix that changes no colors: seed a local
  three-word state as `srand48` does (the seed's low 32 bits, then
  `0x330E`) and draw with `erand48`.
- **Found:** 2026-11-21, unit `iTermColorSuggester`.

## The inventory's parser misses a method written with a semicolon before its body

- **Where:** `tools/swift_migration/inventory.py`, `ObjCFile` (the method
  parser). Seen at `ColorPicker/ColorPicker/CPKFavorite.m:25`,
  `+ (BOOL)supportsSecureCoding; {`.
- **What:** Objective-C allows a `;` between a method's declarator and its
  body in an `@implementation`. The parser does not list such a method, so
  the inventory's method counts and anything built on them miss it. The
  compiler records it.
- **Reproduce:** `codedb.py verifyinventory CPKFavorite` reports
  `method database only: +[CPKFavorite supportsSecureCoding]` as
  unexplained.
- **Meanwhile:** left as it is; no tool decision depends on the inventory's
  per-method list.
- **Found:** 2026-11-21, unit `phase0-class-state-table`.

## `verifyinventory` compares `null_resettable`, which the database does not record

- **Where:** `tools/swift_migration/codedb/verify_inventory.py`,
  `KNOWN_ATTRIBUTES`. Seen at
  `sources/SearchingFiltering/iTermFindPasteboard.h:13`.
- **What:** the comparison of property attributes is meant to leave
  nullability out, because `objc_property.attributes` holds the attributes
  without it, but `null_resettable` is in the set it compares. Every
  `null_resettable` property is reported as an unexplained difference.
- **Reproduce:** `codedb.py verifyinventory iTermFindPasteboard` reports
  `property differs: stringValue ... inventory (copy,nonatomic,null_resettable,readonly), database (copy,nonatomic,readonly)`.
- **Meanwhile:** left as it is: one unexplained line on the whole tree.
  The fix is to drop `null_resettable` from `KNOWN_ATTRIBUTES`, with a
  fixture property that shows the line first.
- **Found:** 2026-11-21, unit `phase0-class-state-table`.

## A paused side effect may change mutation-queue state from the main queue (unconfirmed)

- **Where:** `sources/VT100/TokenExecutor.swift`, `TokenExecutorImpl.pause()`,
  reached from `-[VT100ScreenMutableState setColor:forKey:]` through
  `-mutateColorMap:` and `-addPausedNoDelegateSideEffect:name:` (see
  `terminalSetColorTableEntryAtIndex:color:`).
- **What:** a paused side effect running on the main queue outside a join
  calls `pause()`. `pause()` itself is safe on any queue. The open question
  is that such a side effect changes mutation-queue state while
  high-priority tasks can still run there. A queue assertion in `pause()`
  under `#if DEBUG` was the witness; Swift's `DEBUG` is set in no
  configuration of iTerm2SharedARC, so it never compiled. When it was tried
  under `ITERM_DEBUG` (2026-11-20), it and the `discardTokensFromPTY()`
  assertion fired in four tests between them, and it fired from that app
  path. The owner had the dormant blocks deleted on 2026-11-22
  (decisions.md, 2026-11-22), so the
  witness is gone; this entry keeps the question.
- **Reproduce:** put `iTermGCD.assertSafe(forMutationQueue: queue)` back at
  the top of `TokenExecutorImpl.pause()` and run the `TokenExecutor` and
  screen test classes in a Development build.
- **Meanwhile:** left as it is. Nobody has shown a race; whether it is a
  real threading violation or a wrong assertion is undecided.
- **Found:** 2026-11-20, unit `swift-build-conditions`; witness deleted
  2026-11-22, unit `dormant-debug-blocks`.

## DECCRA differs from xterm in three ways

- **Where:** `sources/VT100/VT100Terminal.m` (`executeDECCRA:`) and
  `-copyFrom:to:` in `sources/VT100Screen/VT100ScreenMutableState.m`.
- **What:** read from xterm's source (`charproc.c`, `screen.c`) during
  the review of unit `terminal-fixes`; not run against xterm.
  - In origin mode xterm clips the copy to the margins. iTerm2 clips only
    to the screen.
  - xterm clamps a destination beyond the region to the last row or
    column. iTerm2 drops the copy.
  - xterm takes an omitted destination row or column as 1, as the VT510
    manual says. iTerm2 does nothing when either is omitted.
- **Meanwhile:** left as they are. The destination's offset by the margins
  in origin mode, fixed in `terminal-fixes`, matches xterm.
- **2026-11-27:** the third item is not so: the CSI parser gives an
  omitted destination row and column the default 1 for DECCRA
  (`VT100CSIParser.m`, `iTermParserSetCSIParameterIfDefault` for
  parameters 5 and 6, since 2021). The first two are differences from
  xterm, left out of [bugs/](bugs/) as arguably intended.
- **Found:** 2026-11-22, review of unit `terminal-fixes`.

## A Python environment with no version gives a path under `versions/bin`

- **Where:** `-[iTermPythonRuntimeDownloader executableNamed:atPyenvRoot:pythonVersion:searchPath:]`
  (`sources/API/iTermPythonRuntimeDownloader.m`).
- **What:** when no version is found (the `versions` directory is empty, or
  no installed version matches a two-part version), the best version is nil,
  and appending a nil (now `""`) path component leaves the path as it is. The
  `versions` directory itself then passes the existence check, and the method
  returns `<root>/versions/bin/<name>`, which does not exist, instead of nil.
  `+[iTermAPIScriptLauncher environmentForScript:checkForMain:checkForSaved:]`
  tests the result for existence and is unaffected; the callers that use
  `pip3At:` (`iTermPythonRuntimeDownloader.m`, `iTermDependencyEditorWindowController.m`)
  were not checked.
- **Reproduce:** `APIScriptLauncherUvTests.testPyenvWithNoVersionNamesBinUnderTheVersionsDirectory`
  pins it.
- **Meanwhile:** preserved by unit `nullability-baseline-guards`, which
  appends `""` in place of the nil (the same result).
- **Found:** 2026-11-23, unit `nullability-baseline-guards`.

## Canceling the Internet-Free install during its dotfile step leaves the helper shell in a here-document

Fixed (2026-11-28): the dotfile step has a helper state of its own, for which Cancel types a line ending the
here-document and then a syntax error, which makes sh discard the whole if statement unrun, and the helper is
idle once fi is typed. Pinned by the `testCancelAfterTheDotfile*`, `testCancelInTheDotfileHereDocumentExitsTheHelperWhenTheUserTypes`,
`testDiscoveryAfterCancelInTheDotfileStepAsksTheUserShell` and `testSendAgainInTheDotfileStepAmendsTheDotfileOnce`
tests in `ShellIntegrationOfflineTcshFromZshInstallerTests` and its subclasses.

## A tab dragged in from another copy of iTerm2 reaches the tab bar's drop code with no source

- **Where:** `ThirdParty/PSMTabBarControl/source/PSMTabBarControl.m`,
  `-draggingEntered:` and `-draggingUpdated:`, and
  `-[PseudoTerminal tabView:shouldDropTabViewItem:inTabBar:moveSourceWindow:]`.
- **What:** a tab drag puts `com.iterm2.psm.controlitem` on the drag
  pasteboard, which every process sees. When the drag comes from another
  running copy of iTerm2, `-draggingSource` is nil (Apple documents this for
  a source in another application) and the receiving process has no dragged
  cell, so the delegate is asked about a nil tab view and a nil tab view
  item, and then passes nil to `-[NSTabView indexOfTabViewItem:]`. All three
  are declared nonnull. Found by reading; not reproduced.
- **Reproduce:** run two copies of iTerm2 and drag a tab from one over the
  other's tab bar.
- **Meanwhile:** left as it is.
- **Found:** 2026-11-23, review of unit `psm-nullability-guards`.

## A tmux client's queued mode change runs after the session ended

- **Where:** `-[PTYSession setTmuxMode:]` (`sources/PTYSession/PTYSession.m`), which
  queues `-reallySetTmuxMode:` with `dispatch_async` on the main queue, and
  `-reallySetTmuxMode:`, whose `TMUX_CLIENT` case installs the tmux title,
  foreground job, status bar and other option monitors from
  `_tmuxController.gateway`.
- **What:** if the session is terminated, or its controller detaches (which
  clears the controller's gateway and terminates its buried sessions), in the
  same main-queue turn that made it a client (`-setTmuxPane:` during a restore
  from a tmux layout), the queued `TMUX_CLIENT` block runs afterwards on the
  dead session: `_tmuxController` (or its gateway) is nil, and it installs
  monitors with a nil gateway after `-terminate` already uninstalled them. In
  the app that ordering needs the reply that opens the panes and the end of
  the connection to be handled in one turn (one batch of tmux lines). The
  monitors tolerate the nil gateway (they only message it), so nothing worse
  is known than monitors that never update on a session that is gone.
- **Reproduce:** many tests do it (they make a session a client and then
  terminate it, or detach its controller in `tearDown`, before the main queue
  runs); `OrchestratorQuitRestorationTests.testWillTerminateNotificationReportsTmuxClient`
  is one.
- **Meanwhile:** left. Unit `nullability-zero-claims` made the gateway
  parameter of `-[iTermTmuxOptionMonitor initWithGateway:...]` nullable,
  since this ordering passes nil.
- **Found:** 2026-11-23, unit `nullability-zero-tests`.

## `codedb.py update` never re-extracts a unit recorded with parse errors

- **Where:** `tools/swift_migration/codedb/codedb.py`, `update` (the test
  for whether a unit is current).
- **What:** a unit whose last extraction recorded parse errors counts as
  current when its inputs have not changed since, so a plain `update` skips
  it and the database stays incomplete: queries exit 3, `macrolint` exits 3
  and `crosscheck` leaves the unit out ("database rows not current (parse
  errors)"). On 2026-11-24, after a fresh capture and a whole `update
  --accept-removals` that reported "extracted 634 (0 with parse errors)",
  48 ModernTests units still had parse errors from an earlier extraction.
  `update --file <path> --force` on each extracted every one of them with
  no parse error, so the errors came from the earlier run (probably one
  made while a capture was incomplete), not from the files.
- **Reproduce:** not reproduced on purpose. The symptom is "N units in the
  database have parse errors" at the end of an `update` that extracted none
  with parse errors.
- **Meanwhile:** `tools/swift_migration/codedb/refresh.sh` does this
  once per database refresh: when the update fails and the database
  records units with parse errors, it runs `update --file PATH --force`
  for each such file, then the update once more, and fails (exit 12,
  naming the files) only if errors remain. By hand there remains only a
  file that still fails after that, or a forced file between database
  refreshes: `codedb.py update --file PATH --force`, while no database
  refresh is running (the list is in `crosscheck`'s "not compared"
  section; strip the trailing colon).
- **Found:** 2026-11-24, the nightly orchestrator's cold start.

## `TabBarSearchWindowTests` and `TabBarOrderWindowTests` fail on the tree as it stands

- **Where:** `ModernTests/TabBarSearchWindowTests.swift` and
  `ModernTests/TabBarOrderWindowTests.swift`, added or changed by the
  commits “Add an order control to the vertical tab bar”, “Add section
  headings to the sorted vertical tab bar” and “Leave room for the section
  guide beside Tahoe's tabs” (2026-11-23, evening).
- **What:** in the whole-suite run of 2026-11-24 (`run_tests.expect
  -parallel` in the full-suite lane, at `4cb83604f` plus a Python-only tool
  change that the app and the tests do not use), 66 of the 90 tests of
  `TabBarSearchWindowTests` and 33 of the 36 of `TabBarOrderWindowTests`
  failed, and nothing else. Run alone,
  `TabBarSearchWindowTests` failed 9 tests, the last nine in alphabetical
  order (from `testSwipingGoesAmongShownTabs` to
  `testTypingHidesTabsThatDontMatch`), each at
  `TabBarSearchWindowTests.swift:46`: “Asynchronous wait failed: Exceeded
  timeout of 5 seconds, with unfulfilled expectations: "titles shown"”.
  The class's tests take 1.3 to 3.4 s each when they pass, so something
  appears to accumulate in the test host as the class runs, until the
  5-second wait no longer suffices. Another lane was building at the same
  time, so load may contribute. They fail consistently, so by test-speed.md
  section 3 they are failures, not flakes, and were not disabled.
- **Reproduce:** `tools/run_tests.expect ModernTests/TabBarSearchWindowTests`
  on `f1e606764`.
- **Meanwhile:** the night's gate runs count these two classes as failures
  that were already in the tree (orchestration.md section 1, step 4.5) and
  judge each commit by the failures it adds; the list is in
  `tmp/baseline-failures-2026-11-24.txt` of the nightly clone.
- **Resolved:** the cause was the locked screen, not the tests: the test
  hosts were parked at the dispatch thread limit in AppKit's window
  animation (above). Test hosts have run with window animations off since
  2026-11-24, and the whole suite, these two classes included, has passed
  since 2026-12-05.
- **Found:** 2026-11-24, the nightly orchestrator's gate for
  `pbxproj-move-target`.

## A tab bar search test ran out of its 5 seconds once on an overloaded machine

- **Where:** `TabBarSearchWindowTests.testMovingTheHiddenSelectedTabKeepsTheSearch`,
  the wait at `TabBarSearchWindowTests.swift:57` (“titles shown”).
- **What:** it failed in the thread sanitizer whole suite of 2026-12-11.
  The load average was then 75 to 85 on this Mac, with swap nearly full.
  Run alone in the same thread build, and in the plain build, all 90 tests
  of the class passed. It passed in the combined run and in every gate of
  that night.
- **Meanwhile:** it stays enabled. If it fails again on a machine that is
  not overloaded, it is a failure.
- **Found:** 2026-12-11, closing checks.

## An image dropped on the mutation thread may live until that thread's pool drains (unconfirmed)

- **Where:** objects autoreleased during a joined block or on the mutation
  queue (`VT100ScreenMutableState`), which can hold an inline image's mark.
- **What:** found while fixing six `InlineImageReleaseTests` that failed
  under the nullability and thread sanitizer builds: an object autoreleased
  inside a joined-block read held an image mark until the enclosing pool
  drained. On the main thread a pool drains every pass of the run loop. A
  dispatch queue's pool drains when its thread goes idle unless the queue
  was created to drain per work item; how the mutation queue is created was
  not checked. In a busy session a dead image could then live somewhat
  longer than expected, never for good.
- **Meanwhile:** nothing changed in the app; the tests give their reads
  their own pools.
- **Found:** 2026-11-25, in review of unit `inline-image-nullability`.

## Two timing tests failed once each in whole-suite runs with swap nearly full

- **Where:** `KeePassXCAccountNameTests.testOtherAdaptersReceiveAccountNameVerbatim`
  (a 30-second wait ran out, in the integer sanitizer whole suite) and
  `FramerFlowLedgerTests.testABackgroundSessionCountsWhatItRunsWhileAnotherIsBusy`
  (a 5-second wait ran out, in a plain whole suite), both 2026-11-26.
- **What:** each failed once and passed in the other whole-suite runs of
  the same hour. Run alone three times in the same build, each passed
  every time (the second in 0.016 s). When they failed, `sysctl
  vm.swapusage` showed 21.2 to 21.9 GB of 22.5 GB of swap in use, and test
  jobs from other checkouts were running.
- **Meanwhile:** both stay enabled. The whole suite was run again and
  passed. If either fails again with swap free, treat it as flaky by
  test-speed.md section 3.
- **Again 2026-12-01:** the FramerFlowLedger test failed once more (5.099
  s, its 5-second wait) in the gate's whole suite for the auto composer
  fix, which touches nothing it uses; `vm.swapusage` showed 29.7 GB of
  30.7 GB in use, with other lanes building. The whole suite was run again
  and passed.
- **Again 2026-12-02:** the FramerFlowLedger test failed twice more in
  whole-suite runs during the kitty graphics work, again at about 5.1 s
  under machine load, in changes that touch nothing it uses.
- **Again 2026-12-18:** the KeePassXC test failed once (30.032 s, its
  30-second wait) in the gate's whole suite for night batch 2 (three
  ports and a test commit, none touching password managers);
  `vm.swapusage` showed 18.4 GB of 19.5 GB in use, with other lanes
  building. It was run alone three times and the whole suite again.
- **Again 2026-12-31:** the KeePassXC test failed once (30.305 s, its
  30-second wait) in the gate's whole suite for night batch 19 (the
  trigger.input fix and the iTermUserNotificationTrigger port, neither
  touching password managers); `vm.swapusage` showed 32.0 GB of 32.8 GB
  in use, with author lanes building. Run alone it passed (4 tests); the
  whole suite was run again.
- **Why it depends on timing:** the test holds one session's executor
  paused, sends five bytes to a second session marked as a background
  session, and then loops calling `sync()` until the ledger has counted
  five executed bytes or a wall-clock deadline of five seconds
  (`Date(timeIntervalSinceNow: 5)`) passes. A background session yields to
  the busy one after each token, so how soon its tokens run depends on how
  the executor threads are scheduled; on a loaded machine that can take
  more than five seconds, the loop gives up with fewer than five bytes
  counted, and the assertion fails. Nothing in the test is wrong in logic;
  it needs a condition to wait on instead of a deadline (for example an
  expectation fulfilled by the ledger's wake-up callback, with a generous
  timeout), or the deadline raised well past any scheduling delay.
- **Not done:** the test was not disabled or changed here. By test-speed.md
  section 3 it probably meets the definition of flaky (it failed in full
  runs and passed when run alone on 2026-11-26; whether it was run alone
  on the commits of 2026-12-02 was not recorded); disabling it, and reporting it in
  owner-queue.md, is the orchestrator's step.
- **Found:** 2026-11-26, closing checks and a gate.

## Loose ends in the combined sanitizer run

- **Where:** `tools/swift_migration/sanitizer_tests.sh combined` and
  `sanitizer_summary.py --combined`.
- **What:** found in review, none affecting a verdict on what the tree
  produces today. Exit status 1 means three things (nullability failed, no
  test ran, the summary failed), and `verdicts.txt` writes `nullability=FAIL`
  for a summary failure too; a stall (124) with no stall record can be
  turned into 4 by a nullability failure; a report file holding an
  `AddressSanitizer:DEADLYSIGNAL` line before its report would be counted
  as unparsable; it is not verified that the explicit
  `-enableAddressSanitizer YES` keeps the test plan's
  `detectStackUseAfterReturn`, nor that the address sanitizer accepts the
  shared `suppressions=` file once it has entries; `whole_suite.sh`'s
  header still names the closing checks as a use.
- **Meanwhile:** read `verdicts.txt` and `summary.txt`, not the exit
  status alone.
- **Found:** 2026-11-26, review of unit `combined-sanitizer-runs`.


## A second notification subscription on one owner cancels the first

Fixed: the owner's associated object now holds an array of removers, one per subscription (iTermBaseNotificationSubscriptionTests).

## “Use Selection for Find” in the notes tool and the AI chat input posts a notification nobody receives

- **Where:** `-[ToolNotes performFindPanelAction:]` and
  `ChatInputTextFieldContainer`'s `performFindPanelAction(_:)` post
  `iTermSetFindStringNotification`.
- **What:** nothing in the tree subscribes to it. The one subscriber was
  removed by the commit “Improve how the find pasteboard is used” (issue
  8782). Whether the find string still reaches the find bar another way,
  for example through the find pasteboard in `super`, was not checked.
- **Found:** 2026-11-27, port of `iTermSetFindStringNotification`; the
  port keeps the posts as they are.
- **2026-11-27, checked:** dead code rather than a bug, so it has no file in
  [bugs/](bugs/). In the AI chat the input view hands the action to
  `ChatViewController.performFindPanelAction(_:)`, which sets the find
  pasteboard through `iTermFindPasteboard` and opens its find bar; the post
  is only on the fallback path for an input view outside a chat. The notes
  tool calls `super` after the post, and `NSTextView` handles “Use Selection
  for Find” by writing the selection to the find pasteboard; iTerm2's find
  fields read that pasteboard (`-[iTermFindPasteboard stringValue]`, when
  the advanced setting `synchronizeQueryWithFindPasteboard` is on, its
  default) and refresh when a window becomes key. Not run: whether
  `NSTextView` does this for the notes view depends on its
  `usesFindPanel`, which the notes view never sets, and Apple's header
  states no default.

## `LocalizationHygieneTests.testNoStrayOKCancelButtonKeys` fails on the tree as it stands

Fixed upstream on 2026-11-27 by “Use General.OK and General.Cancel in the tab content editor”.

## `qualify_unit.py` does not count a file that uses only a unit's exported constants

- **Where:** light condition 2 (ten or fewer files outside the unit use
  it), which counts sends and Swift imports from the code database.
- **What:** `iTermTipData.m` uses the C string constants that `iTermTip.h`
  exports 318 times and sends the class nothing the database attributes to
  it, so it was not counted, and `iTermTip` printed light with four outside
  users. A port must move those constants, which changes that file.
- **Meanwhile:** an author greps the unit's exported constants and
  functions as well; `iTermTip` goes to the full path.
- **Found:** 2026-11-27, authoring `iTermTip`.

## A “<” in a tip of the day is shown as “&lt;”

Fixed: `-[iTermTip attributedString]`, whose only caller is the tip window's Share button, now escapes `&` before `<`, so shared text holds a `<` as written, not as the four characters `&lt;` (iTermTipAttributedStringTests).

## Code with no users, found while porting

- `iTermIntegerNumberFormatter` (in `iTermIntegerNumberFormatter.m`) is
  used nowhere; the app delegate imports its header and does not use it.
  `iTermSaneNumberFormatter`, in the same file, is used.
- `RoundedRectView` draws nothing: it installs a clear layer, and
  `ToastWindowController` creates one only to carry a content size; it is
  never added to a view. Its port renamed it `iTermTransparentLayerView`.
- `-[iTermWebSocketFrame closeFrameCode]` and `-closeFrameReason` have no
  caller. Their bodies are also wrong: each “assertion” is an assignment,
  `self.opcode = iTermWebSocketOpcodeConnectionClose`, so it never fires
  and turns any frame it is asked about into a close frame. Whoever revives
  them writes `==` (see the entry above).
- `-[iTermFileDescriptorMultiClientChild terminationStatus]` has no reader.
  Its getter is also wrong: it copies the `int` wait status into a
  `__block BOOL`, so it returns 0 or 1 on Apple silicon and only the low
  byte on Intel (an exit status of 1, wait status 256, reads as 0).
  Whoever revives it makes the local an `int`.
- `-[iTermDirectoryTree removePath:]` has no caller. Its body is also
  wrong: `-[iTermDirectoryTreeNode removePathWithParts:]` recurses only
  while more than one part remains, so the node for the last component is
  never decremented and stays in its parent's children when the parent
  survives (after adding `/a/b` and `/a/c` and removing `/a/b`, `b` is
  still under `a` with a count of 1), and a one-component path is never
  removed. Whoever revives it recurses for the last part as well.
- **Found:** 2026-11-27. The owner was told of the first two; ports keep
  them. The last three come from the entries above and from reading
  `iTermDirectoryTree`, all checked on 2026-11-27.
- `-[iTermSocketUnixDomainAddress isLoopback]` and `-port` have no
  caller. `-[iTermSocketAddress isEqualToSockAddr:]` and its override had
  none either; they were deleted in dd67bf462.
- **Found:** 2026-12-11, porting `iTermSocketUnixDomainAddress`.
- The instance variable `_socketAddress` in `iTermLSOF.m` is never read
  or written, a leftover of code deleted in 2020.
- **Found:** 2026-12-14, by the reviewer of the `iTermSocketAddress`
  `improve` commits.
- `-[MovingAverage pauseTimer]` and `-resumeTimer` have no sender in the
  app; the port keeps them.
- **Found:** 2026-12-14, porting `MovingAverage`.
- `iTermQuotedRecognizer`'s own scan (`recogniseTokenInString:currentTokenPosition:`)
  and its three class factories are never reached in the app: the only
  instances are of its subclass `iTermSwiftyStringRecognizer`, made with
  that class's own initializer, which overrides the scan without calling
  super. Only tests send the factories.
- **Found:** 2026-11-29, porting `iTermQuotedRecognizer`.
- `-[TmuxHistoryParser parseDumpHistoryResponse:...]` returns nil when
  `-dataForHistoryLine:...` gives nil, but that method always returns the
  `NSMutableData` it made, so the check never fires, and the comment above
  `-dataForHistoryLine:...`, “Returns nil on error”, is false.
- `ToolJobs.tableView(_:pasteboardWriterForRow:)` (ToolJobs.swift) reads
  the private `processInfos`, which nothing assigns, so it would write the
  pid 0 for any row; and no table has a `ToolJobs` as its data source: the
  job tree's outline view takes its controller, the xib's File's Owner.
  Its private `fixCursor()` is never sent to a `ToolJobs` (the other tools
  send `fixCursor` only to themselves), so `hasShutDown` gates only that
  dead method, and its private `killable` property is never read or
  written.
- **Found:** 2026-11-29, reading `ToolJobs` and `TmuxHistoryParser` for
  ports that were stopped.
- `iTermSwiftyStringParser`'s callback at an unescaped quote (a block
  together with `stopAtUnescapedQuote`) is never reached: the only parser
  that sets the flag, `iTermSwiftyStringRecognizer`'s, passes no block.
  Its range is also off by one: it drops the character before the quote,
  and when the quote begins the string or directly follows an expression
  it asks `NSString` for a length of -1, which raises or crashes. Whoever
  revives it passes `i - start` as the length.
- **Found:** 2026-11-29, porting `iTermSwiftyStringParser`.

## The classifier's “stores nothing” condition checks only the unit itself

- **Where:** `tools/swift_migration/qualify_unit.py`, light condition 7
  (the unit stores nothing).
- **What:** the condition looks only at the unit's own code for encoding,
  archiving and user defaults. `iTermKeyLabels` passed it and printed light,
  but its user `PTYSession` saves the objects' dictionary form in the
  arrangement under “Key Labels Stack” and reads it back, so a change to
  that form changes what saved arrangements hold.
- **Meanwhile:** an author checks how a data object's dictionary or archive
  form is used by its users (search the unit's dictionary and archive
  methods' callers for arrangement, user defaults and archiver writes)
  before accepting the light path.
- **Found:** 2026-11-27, authoring `iTermKeyLabels`.

## The classifier calls a category trivial although it uses its class's instance variable

- **Where:** `tools/swift_migration/qualify_unit.py`, trivial condition T2
  (no instance variable).
- **What:** for a category the condition asks only whether the category
  adds storage. `PTYTask(ProcessInfo)` prints trivial, but two of its
  methods read and write `_haveBumpedProcessCache`, an instance variable
  declared in `PTYTask+Private.h`. Swift cannot see an Objective-C
  instance variable (objc-state.md section 1), so the port first needs a
  preparation commit that makes it a property, and `PTYTask+Private.h`
  made visible to Swift: more than the trivial path covers.
- **Meanwhile:** before a trivial category unit is briefed, its file is
  searched for instance variables of its class. `PTYTask(ProcessInfo)` was
  passed over on 2026-12-10 for this reason; it is not parked.
- **Found:** 2026-12-10, choosing the night's units.

## The classifier checks only the first class of a file with several

- **Where:** `tools/swift_migration/qualify_unit.py`, the conditions that
  look for a class by its name (seen for light condition 3a, and its 2, 3f
  and 6 lists).
- **What:** `--classify` and `qualify_unit.py` given the first class of a
  file answer for that class alone, although the unit is the whole file.
  `sources/Popups/DirectoriesPopup.m` holds `DirectoriesPopupEntry` and
  `DirectoriesPopupWindowController`: the first prints light with 3a PASS,
  the second prints full, because it is the File's Owner of
  `DirectoriesPopup.xib` and has outlets there. `tmp/classify.txt` lists
  the unit as light.
- **How to see it:** `qualify_unit.py DirectoriesPopupEntry` and
  `qualify_unit.py DirectoriesPopupWindowController`.
- **Meanwhile:** before a unit whose classify row names several classes is
  briefed, `qualify_unit.py` is run for each of them, and the heaviest path
  is the unit's.
- **Found:** 2026-12-10, choosing the night's units.

## `whole_suite.sh` is stopped by the 300-second watchdog while it is still building

- **Where:** `tools/run_tests.expect`'s no-output watchdog, as run by
  `tools/swift_migration/whole_suite.sh`.
- **What:** the watchdog counts the build that `xcodebuild test` does
  before any test runs. On 2026-11-30 at 00:20 the baseline run in lane 3,
  building from nothing while a code database capture and an author's
  build ran, printed “Emitting module for iTerm2SharedARC” and then
  nothing for 300 seconds; the watchdog killed it with no test run
  (`<lanes>/lane-3/tmp/test-stall-20261130-002023.txt`, log
  `<lanes>/lane-3/tmp/baseline-whole-suite-1-stalled.log`). The Swift
  module emit is one silent step that takes longer than 300 seconds under
  that load.
- **Meanwhile:** run it again; the second build is incremental. A build
  before the suite (`tools/build.sh` does not build the ASan test
  variant) or a watchdog that starts at the first test would avoid it;
  `run_tests.expect` is the owner's script.
- **Recurred 2026-12-15:** the night's first two baselines were stopped
  the same way at a load average of about 160; the third, with
  `RUN_TESTS_STALL_SECONDS=1500`, passed.
- **Fixed 2026-12-15:** `whole_suite.sh` now runs `sanitizer_tests.sh
  nullability` (decisions.md, 2026-12-15), which builds in a step of its
  own with no watchdog and watches only the test step, so no stall limit
  needs setting. `run_tests.expect` is unchanged.
- **Found:** 2026-11-30, the night's baseline whole suite.

## Suspicions from the erase-with-pending-wrap fix, not yet confirmed

- **DECSEL keeps a pending wrap.** `-terminalSelectiveEraseInLine:` calls
  `selectiveEraseRange` directly rather than the EL method that the fix of
  2026-11-30 changed, so a selective erase in line after a character in the
  last column probably still leaves the wrap pending, unlike xterm's
  `do_erase_line(..., DEC_PROTECT)`. Confirmed by reading the same night
  and filed, then withdrawn the same day: EL, ED, DECSED and DECSEL keep
  a pending wrap on purpose; see the next section.
- **Protected ASCII loses its protection.** While writing tests, the author
  saw ASCII printed after `CSI 1"q` (DECSCA) or ESC V (SPA) erased by a
  selective erase as if unprotected, while `é` kept its protection; it
  suspects the ASCII fast path drops the protected attribute. Not read in
  the source. Confirm and file in `bugs/` if real.
- **Found:** 2026-11-30, authoring the fix for
  `2-wrong-behavior-erase-in-line-and-display-keep-a-pending-wrap`.

## Erase in Line and Erase in Display keep a pending wrap on purpose

- **Where:** `-eraseLineBeforeCursor:afterCursor:decProtect:` (EL,
  `CSI K`) and `-eraseInDisplayBeforeCursor:afterCursor:decProtect:` (ED,
  `CSI J`, and DECSED, `CSI ? J`) in
  `sources/VT100Screen/VT100ScreenMutableState.m`, and
  `-terminalSelectiveEraseInLine:` (DECSEL, `CSI ? K`) in
  `VT100ScreenMutableState+TerminalDelegate.m`.
- **What:** after a character is printed in the last column, no mode of
  EL, ED or DECSED, and neither DECSEL 0 nor DECSEL 2, clears the pending
  wrap, so the next character goes to the start of the next line, as in
  kitty. This was measured with kitty 0.48.2 on 2026-11-30 by the harness
  in `tests/terminal-compat/` (the cases named `wrap-*` and `grep-*`),
  which lands in a separate commit. EL 0 and DECSEL 0 erase nothing while
  the wrap is pending. xterm instead erases from the last column and
  clears the wrap (ClearRight and ClearInLine2 in util.c). DECSEL 1 also
  overwrote the row's end-of-line code while a wrap was pending; that bug
  is fixed, tested by `EraseWithPendingWrapTests`
  (`testDECSEL1WithWrapPendingKeepsTheRowsHardEndOfLine`), and DECSEL 1
  keeps the wrap pending too.
  Erase Character (ECH) is not covered here: it still erases the last
  column and clears the wrap (EditingWithPendingWrapTests).
- **Why it stays:** the owner, 2026-11-30: “I think we should aim for
  kitty compatibility.” This supersedes the owner's decision of 2026-11-28
  to make these sequences match xterm. It was found when a build that
  followed xterm made `printf '%*s\n' "$COLUMNS" foo | grep
  --color=always foo` show “fo”: GNU grep sends SGR 0 and EL 0 right
  after a colored match, and when the match ends in the last column,
  erasing from the last column removes its final character. The DECSEL
  bug file was withdrawn for the same reason.
- **ED 0 and DECSED 0:** with a wrap pending they used to erase the last
  column, which kitty does not. The owner, 2026-12-01, said to follow
  kitty: they now erase only the rows below the cursor's row, and nothing
  when the cursor is on the last row.
- **Tests:** `EraseWithPendingWrapTests`.

## `FontTable` overrides `isEqual` but not `hash`

- **Where:** `sources/Fonts/FontTable.swift`.
- **What:** two separate but equal font tables have different,
  address-based hashes. No `Set`, dictionary or `NSSet` of font tables
  exists in the tree, so nothing is affected today; a future collection
  of them would misbehave.
- **Meanwhile:** nothing. Override `hash` from the same fields `isEqual`
  compares if a collection of font tables is ever added.
- **Found:** 2026-11-30, by the author of the font table zoom fix.

## Two nullability reports outside the baseline, first seen 2026-11-30

- **Where:** the combined run of the closing checks of 2026-11-30
  (`<lanes>/lane-3/tmp/sanitizers/runs/combined-20261130-032423`, log
  `tmp/closing-combined-20261130.log`), tests passing, nullability
  verdict FAIL:
  - `sources/OpenQuickly/iTermOpenQuicklyModel.m:1491`,
    `-qualityOfMatchWithMatcher:document:indexSet:` passes the result of
    `iTermMinimumSubsequenceMatcher.indexSet(forDocument:)`, an
    `IndexSet?` that is nil for no match, to `-addIndexes:` (nonnull).
    The line predates the night; the night's Open Quickly fix added
    `iTermOpenQuicklyModelHighlightTests`, which probably reach it for the
    first time under the sanitizer. Adding nil does nothing, so no
    behavior is wrong.
  - `sources/Notifications/iTermNotificationController.m:364`,
    `-notificationWasClicked:` passes `[NSURL URLWithString:]` a nil
    `clickContext[@"URL"]`. Reached, probably, by
    `iTermNotificationControllerClickTests`, added by the owner's commit
    a016587a1 (2026-11-28) after the last combined run. Not the night's.
- **Meanwhile:** both units stay landed, closing checks pending.
- **Done 2026-12-01:** both were read and judged `sdk-claim`: nil reaches
  an Apple method on an everyday app path, and nothing a user sees is
  wrong. Each has a row in nullability-triage.tsv (nullability-triage.md
  section 14) and was fixed by a guard that skips the call for nil and
  keeps today's result (unit `openquickly-notification-nullability-guards`);
  the nullability baseline stays empty. Both test classes report their
  site in the targeted sanitizer run before the guards and pass after.
  The combined check runs again at tonight's closing checks.
- **Outcome, 2026-12-02:** the night's closing checks, run in the night
  clone's full-suite lane over the night's four fix commits and those of
  the two nights before, passed: the combined run (log
  `tmp/closing-combined-20261202.log` in the night clone) gave tests PASS
  and nullability PASS with no report outside the empty baseline (integer
  informational, 15 reports at 12 locations, as before); the thread run
  and the x86_64 build passed too. The units this entry kept pending left
  claims.md (the night's report, `tmp/swift-migration-night-2026-12-02.md`
  in the night clone).
- **Found:** 2026-11-30, the night's closing checks.

## A WebSocket client that sends close and then never reads keeps its connection, noted 2026-12-01

- **Where:** `sources/API/iTermWebSocketConnection.m`, the open-state close
  case of `-handleFrame:`, as changed by the fix for the API server abort
  (2026-12-01). The state becomes Closed before the reply close frame is
  flushed, and `-performClose` runs in the flushed block.
- **What:** a client that sends close, then neither reads (its receive
  buffer full) nor closes, keeps the write pending, so `-performClose`
  never runs and a later `-reallyAbort` (the Terminate button, server
  stop) does nothing because the state is already Closed. The flushed
  block's strong reference keeps the connection alive meanwhile. Before
  the fix the same client also kept the descriptor and reader, so this is
  not worse; only a client that misbehaves on purpose reaches it.
- **Meanwhile:** nothing. A later improvement could let `-reallyAbort`
  call `-performClose` when the state is already Closed. Found by the
  review of that fix; not a file in `bugs/` because it is not a regression
  and needs a deliberately broken client.

## Edge cases left in the auto composer's prompt-redraw check, noted 2026-12-01

- **Where:** `sources/VT100/PromptStateMachine.swift`, `handleFinalTermToken`
  (case "A") and `handleFinalTermA`, as changed by the fix for the auto
  composer losing unsent text on a prompt redraw (2026-12-01).
- **What:** three things the review of that fix noted, none reachable
  with the shell integrations in the tree:
  - an empty `aid=` parses as `""`, so two prompts that both send it count
    as a redraw, while `-[VT100Terminal aidFromArgs:]` treats an empty aid
    as none;
  - after an A that starts a redraw, a second A with a different aid
    before the prompt is captured lands in `receivingPrompt`, which leaves
    the redraw flag set;
  - unverified suspicion: when a redraw puts the prompt at the same
    absolute position, `-[VT100ScreenMutableState promptDidStartAt:...]`
    and `-promptEndedAndCommandStartedAt:shortCircuitDups:` return early,
    so the prompt may never be captured, the composer stays hidden with
    the text saved, and the next real prompt's reset discards it (zsh
    `zle reset-prompt`, a resize that keeps the row). Not seen in the app.
- **Meanwhile:** nothing. The first two are one-line changes for a later
  fix; the third needs a run in the app before it is filed in `bugs/`.

## Five nullability reports outside the baseline in the combined run of 2026-12-01

- **Where:** the closing checks' combined run of 2026-12-01
  (`<lanes>/lane-3/tmp/sanitizers/runs/combined-20261201-035028`, log
  `tmp/closing-combined-20261201.log`): tests PASS, nullability FAIL.
  - `sources/API/iTermWebSocketFrame.m` near line 245, `-data` appends
    `self.payload`, nil for the payload-less close frame, to
    `-appendData:` (nonnull). Old code, reached for the first time under
    the sanitizer by `iTermHTTPConnectionCloseTests`
    (`testClientInitiatedCloseReceivesCloseFrameBeforeEndOfFile`), added by
    the night's fix for the API server abort. Appending nil does nothing.
  - Four from one test host, all in the set-up of
    `CompanionTerminalFrameSourceDetachedTests` (added by the owner's
    commit 4028a5aaf on 2026-11-30, after the previous combined run), which
    sizes a session that has no profile: `-[PTYSession setScreenSize:parent:]`
    near line 3056 (`+[iTermFontTable fontTableForProfile:nil]`, declared
    in the generated Swift header), and `-[PTYSession textViewBadgeColor]`
    near line 15813 with its two callees in `iTermProfilePreferences.m`
    near lines 1387 and 1394 (nil profile). The badge line passed the same
    nil before the night's badge color fix, which reads `_profile` the same
    way when no recorder is installed.
- **Meanwhile:** the night's six fix commits stay landed, closing checks
  pending. The next session triages these by decisions.md (behavior-keeping
  guards for the SDK call; for the session without a profile, a guard or a
  test that gives the session a profile, which is the owner's test), with
  rows in nullability-triage.tsv, then runs the combined check again.
- **Done 2026-12-02:** the WebSocket close frame report was judged
  `sdk-claim` and fixed by a guard that skips appending a nil payload,
  which did nothing. The four profile reports were judged `test-only`:
  every app path sets a session's profile, which `-setProfile:` asserts
  is non-nil, before `-setScreenSize:parent:` creates the text view, so
  only the test reached those lines with a nil profile, and the test now
  gives its session the default profile. Rows in nullability-triage.tsv
  (nullability-triage.md section 15); the baseline stays empty (unit
  `combined-run-nullability-reports-2026-12-01`). Both test classes
  report the five locations in the targeted sanitizer run before the
  change and none after. The combined check runs again at tonight's
  closing checks.
- **Outcome, 2026-12-02:** the night's closing checks, run in the night
  clone's full-suite lane over the night's four fix commits and those of
  the two nights before, passed: the combined run (log
  `tmp/closing-combined-20261202.log` in the night clone) gave tests PASS
  and nullability PASS with no report outside the empty baseline (integer
  informational, 15 reports at 12 locations, as before); the thread run
  and the x86_64 build passed too. The units this entry kept pending left
  claims.md (the night's report, `tmp/swift-migration-night-2026-12-02.md`
  in the night clone).
- **Found:** 2026-12-01, the night's closing checks.

## A lane's first test run can be killed by run_tests.expect's watchdog during a cold compile, noted 2026-12-02

- **Where:** `tools/run_tests.expect`, its 300-second no-output watchdog,
  in a build lane whose build products are cold or stale.
- **What:** the first targeted run of the night in lane 1 was stopped by
  the watchdog before any test ran: the address-sanitized compile printed
  nothing for 300 seconds on the loaded machine. Setting
  `RUN_TESTS_STALL_SECONDS=1500` for targeted runs avoided it.
- **Meanwhile:** the night's briefs tell authors and reviewers to set
  `RUN_TESTS_STALL_SECONDS=1500` for targeted runs. The watchdog of the
  whole suite was left as it is.
- **Since 2026-12-15:** targeted runs use `-nullability`, which hands the
  run to `sanitizer_tests.sh nullability`: its build is a step of its
  own with no watchdog, so the setting is no longer needed for them; a
  targeted run without `-nullability` still has the 300-second limit.
- **Recurred 2026-12-03:** twice in lane 1 for the night's save panel
  fix, while the code database capture was building; an
  `xcodebuild build-for-testing` with run_tests.expect's signing flags
  first, then the targeted run, avoided it.
- **Found:** 2026-12-02, by the author of the night's fix for the kitty
  chain depth limit (that fix was later dropped in favor of master's).

## The full-suite lane's build failed once on a stale precompiled header, noted 2026-12-02

- **Where:** `<lanes>/lane-3/Build/Intermediates.noindex/PrecompiledHeaders`.
- **What:** the gate's `tools/build.sh` failed at once with “File
  .../GeneratedModuleMaps/BrowserExtensionShared.modulemap has been
  modified since the precompiled header ... was built” (target
  iTerm2SharedARC). The change being gated touched only Swift sources and
  a test. Removing that `PrecompiledHeaders` directory and building again
  passed, so the products, not the change, were at fault.
- **Meanwhile:** if it recurs, remove the directory and build again.
- **Recurred 2026-12-03:** the same message, in the gate of the night's
  save panel fix (lane 3 last reset at b40b189b0); removing the directory
  and building again passed.
- **Recurred 2026-12-09 and 2026-12-10:** both times in the first
  `tools/build.sh` in the full-suite lane after the closing checks'
  `x86_64` build there, which is probably what changes the module map; the
  2026-12-02 and 2026-12-03 cases were not checked for that. Remove the
  directory before building in that lane after an `x86_64` build.
- **Recurred 2026-12-14:** in lane 4, in the first plain `tools/build.sh`
  after that lane's test runs (the address sanitizer variant) of the
  `iTermProgressIndicator` port, with no `x86_64` build in the lane;
  removing the directory and building again was the remedy.
- **Found:** 2026-12-02, the gate of the night's fix for the kitty chain
  depth limit (that fix was later dropped in favor of master's).

## kitty ignores an unterminated escape code past 256 KiB; iTerm2's limit is 1 MiB, noted 2026-12-02

- **Where:** `sources/VT100/VT100XtermParser.m`, `kXtermParserMaxStringLength`
  (1 MiB); kitty's `MAX_ESCAPE_CODE_LENGTH` (`BUF_SZ / 4`, 256 KiB) in
  `kitty/vt-parser.c` at tag v0.51.1.
- **What:** an APC string (a kitty graphics command) over iTerm2's limit is
  now dropped and holds at most 1,048,576 bytes (an `ESC ]` kept inside it
  counts against the limit). The byte that would pass the limit and
  everything after it are given back to be parsed as ordinary output, so
  the rest of the payload is printed as text, which is what kitty does past
  its own limit. One exception: when the bytes at the limit are an `ESC ]`
  inside the APC, both are given back, they begin an OSC, and the rest of
  the APC is read as a malformed OSC and swallowed silently up to its
  terminator instead of printed (and that malformed OSC is never capped;
  see the OSC file). kitty's 256 KiB limit applies only while the
  terminator has not yet arrived: `accumulate_st_terminated_esc_code` in
  vt-parser.c checks the length only when it has not found the
  terminator in the bytes read so far, and accepts a code of any length
  whose terminator is already there. So an APC between 256 KiB and 1 MiB
  that arrives over several reads is usually ignored by kitty, which then
  prints the rest, while iTerm2 carries it out.
  kitty also sends an over-long OSC 52 in parts instead of ignoring it.
  The OSC side, cut at 1 MiB and carried out, is left as it is by the
  owner (below, “An OSC string over 1 MiB is cut off and the rest printed
  as text”).
- **Meanwhile:** left as it is; kept out of [bugs/](bugs/) because carrying
  out a command kitty would ignore harms nothing that a well-behaved
  program sends (kitty's protocol asks for chunks of 4096 bytes).
- **Found:** 2026-12-02, in the review of the APC parser fix; corrected the
  same day after master's commit “Read kitty graphics commands and answer
  failures as kitty does” began dropping over-long APC strings.

## `iTermKeystrokeSerializationTests.testCtrlAIsNotAPhysicalMatchForUntrustedCtrlHome` failed once in a parallel run, noted 2026-12-03

- **Where:** `ModernTests/iTermKeystrokeSerializationTests.swift`,
  `testCtrlAIsNotAPhysicalMatchForUntrustedCtrlHome`; the code under test
  is `-[iTermKeystroke hasPhysicalKeyMatchInDictionary:]` and
  `-keyMatchingPhysicalIdentityInDictionary:keyCodelessCharacterMatch:` in
  `sources/Keyboard/iTermKeystroke.m`.
- **What:** failed once in a parallel whole-suite run
  (`tools/run_tests.expect -parallel`) on 2026-12-02 and passed when run
  alone. The parallel run names the failing test but not the assertion.
  The test builds a binding dictionary with the three-part key
  `0xf729-0x40000-0x0` (control-Home written with key code 0) and asserts
  that control-A (key code 0) has no physical-key match in it. The
  suspicion was order dependence on the language-agnostic key bindings
  preference (`kPreferenceKeyLanguageAgnosticKeyBindings`), which other
  tests in the class set and `tearDown` restores. Reading the code does not
  support it: `hasPhysicalKeyMatchInDictionary:` does not read that
  preference (only `-keyInBindingDictionary:` does). The only global state
  on its path is `iTermKeyCodeZeroCharacters` (its `testingOverride`,
  which `setUp` sets to empty and `tearDown` sets to nil, and its cache of
  the enabled keyboard layouts), reached when the three-part key is parsed
  to decide whether key code 0 is trusted. For `0xf729`, a function key,
  `characterIsNeverPlausibleForKeyCodeZero:` answers yes before either is
  consulted, so the key should always parse without a key code and the
  test should always pass. The cause is unknown.
- **Reproduce:** not reliably; the test passes alone.
- **Meanwhile:** not disabled. If it fails again, rerun its class without
  `-parallel` to see the assertion, and disable it with the
  `FLAKY-DISABLED` marker under the rule for flaky tests.
- **Found:** 2026-12-02, in a parallel whole-suite run.

## A nullability report outside the baseline in the combined run of 2026-12-03

- **Where:** the closing checks' combined run of 2026-12-03
  (`<lanes>/lane-3/tmp/sanitizers/runs/combined-20261203-020036`, log
  `tmp/closing-combined-20261203.log` in the night clone): tests PASS,
  nullability FAIL, integer informational (14 reports at 12 locations).
  The one report: `invalid-null-argument` at
  `sources/SessionCreation/iTermSessionFactory.m:282:23`, in
  `-[iTermSessionAttachOrLaunchRequest substitutionsAfterPrompting]`,
  `[allVars unionSet:pwdVars]` with `pwdVars` nil (a request with no
  custom working directory), declared nonnull in NSSet.h. No test was
  named (the stack did not show one); the host, pid 24255, was running
  RemoteGitStateParityTests among others at the time. Passing nil to
  `-unionSet:` does nothing. `nameVars` can be nil the same way, and a nil
  `cmdVars` makes `allVars` nil.
- **Not the night's change:** the night's only commit (83f691b00, the save
  panel fix) touches `iTermModernSavePanel.swift`, its test, the release
  notes and the bug folder. The reported code is unchanged since
  2026-11-30. The combined run of 2026-12-02 passed with no report, so a
  test that arrived with the owner's commits of 2026-12-02 (or a change
  in which host runs which test) probably reaches it now; ModernTests
  that create attach-or-launch requests include
  SplitPaneStaleTargetTests and TabBarVisibilityWindowSizeTests.
- **Meanwhile:** the save panel fix stays landed, closing checks pending.
  The next session finds the test with a targeted
  `sanitizer_tests.sh nullability CLASS` run, triages the report by
  decisions.md (a behavior-keeping guard for the SDK call, likely
  `sdk-claim`), adds a row to nullability-triage.tsv, and runs the
  combined check again.
- **Recurred 2026-12-08, with fifteen more locations:** the combined run
  of 2026-12-08 on 1ce0f0afb, before anything landed that night
  (`<lanes>/lane-3/tmp/sanitizers/runs/combined-20261208-000327`, log
  `tmp/closing-combined-20261208.log` in the night clone): tests PASS,
  nullability FAIL with 19 reports at 16 locations (the baseline has no
  entries), integer informational (17 reports at 14 locations). Besides
  `iTermSessionFactory.m:282` (2 processes): `ModernTests/PTYMouseHandlerScrollWheelDispositionTests.m`
  210 to 213 (`setUp`), `ModernTests/PTYTextViewAlternateScrollVerticalOnlyTests.m:131`,
  `iTermTextDrawingHelper.m:1183` (`drawStripesInRect:virtualOffset:`),
  `iTermVariables.m:381` and `:420` (2 processes each),
  `iTermMetalCellRenderer.m:31`, `iTermMetalFrameData.m:534`
  (`cellConfiguration`), `PTYSession.m:25792` (null return from
  `statusBarDefaultTextColor`), `PTYSession.m:3992` (a block in
  `startProgram:...`), `iTermStatusBarViewController.m:351` (null return
  from `statusBarComponentDefaultTextColor`), `PseudoTerminal.m:11762`
  (`resolveDroppedTabGroupMembership:insideGroupWithID:`) and
  `iTermTheme.m:214`. The tree had only the owner's commits since
  2026-12-03, so none is a migration unit's; most arrived with code or
  tests added between 2026-12-04 and 2026-12-07. Not triaged tonight: the
  usage margin (42% against a ceiling of 42.9%) left no room for the
  triage's reviewed changes. This run is also the night's nullability
  baseline: a unit landed tonight is judged only on reports not in this
  list.
- **Second run 2026-12-08:** the combined run over the night's two ports
  (52205ecbc, `<lanes>/lane-3/tmp/sanitizers/runs/combined-20261208-023446`,
  log `tmp/closing-combined-20261208-2.log`): tests PASS; nullability 13
  locations, every one also in the first run (the two null returns from
  the status bar text color and `iTermTheme.m:214` were not reached this
  time); no new location.
- **Fixed 2026-12-08, every location** (the owner: “Fix it now”):
  nullability-triage.md section 16 gives each location's verdict and fix.
  Eight were nil that a test passed and the app never does (fixed in the
  tests), two were SDK calls given nil that did nothing (guarded) and the
  other six were declarations that claimed nonnull for a value that is
  legitimately nil (made `nullable`). No behavior changed in the app. The
  baseline stays empty.
- **Found:** 2026-12-03, the night's closing checks.

## A thread sanitizer report outside the baseline in the thread run of 2026-12-03

- **Where:** the closing checks' thread run of 2026-12-03
  (`<lanes>/lane-3/tmp/sanitizers/runs/thread-20261203-022518`, log
  `tmp/closing-thread-20261203.log` in the night clone): 15,887 tests,
  0 failed, 707 skipped; one group outside the thread baseline, a data
  race in one process between `-[iTermSlowOperationGateway ready]` and
  `-[iTermSlowOperationGateway setReady:]` (heap block of size 48), in
  `sources/SlowOperationXPC/iTermSlowOperationGateway.m`. `ready` is a
  nonatomic `BOOL` property set in the XPC connection's callbacks (near
  lines 78 and 85) and read by every request method (`if (!self.ready)`)
  on whatever thread calls them. The other three reports were accepted by
  baseline entries 2.1 and 2.3.
- **Not the night's change:** the night's only commit (83f691b00) touches
  only the save panel code, its test, the release notes and the bug
  folder. The thread run of 2026-12-02 passed with no report outside the
  baseline, so this race is old code reached by a different interleaving
  or a newly arrived test.
- **Meanwhile:** the save panel fix stays landed, closing checks pending.
  The next session triages the race (thread-baseline.md: a baseline entry
  with the reason, or a fix commit, for example making `ready` atomic or
  reading it under the gateway's lock), then runs the thread check again.
- **Not seen 2026-12-08:** the thread run of 2026-12-08 on 1ce0f0afb
  (`<lanes>/lane-3/tmp/sanitizers/runs/thread-20261208-002732`, log
  `tmp/closing-thread-20261208.log`) had no report outside the baseline
  (3 reports accepted by entries 2.1 and 2.3). The race is still in the
  code; an interleaving reaches it only sometimes.
- **Found:** 2026-12-03, the night's closing checks.

## `KittyGraphicsReplyTests.testPNGLargerThanKittysLimitIsRefused` failed in the thread run of 2026-12-08

- **Where:** the closing checks' thread run of 2026-12-08 on 1ce0f0afb
  (`<lanes>/lane-3/tmp/sanitizers/runs/thread-20261208-002732`, log
  `tmp/closing-thread-20261208.log`, line 38871): 16,764 tests, 1 failed,
  718 skipped. The third image of the test, which should decode, got
  `EBADPNG:Invalid PNG data` instead of `OK`. Just before, the system
  logged that the `NSXPCConnection` to `com.iterm2.sandboxed-worker`
  caught an exception while decoding the reply to
  `decodeImageFromData:withReply:` and called the failure block.
- **Not the night's change:** nothing had landed that night; the tree held
  only the owner's commits. The same test passed in that night's combined
  run (address sanitizer), so it failed only under the thread sanitizer,
  where the sandboxed worker's reply could not be decoded.
- **Failed again 2026-12-08:** in the night's second thread run, on
  52205ecbc after two trivial ports that do not touch kitty images or the
  sandboxed worker (`<lanes>/lane-3/tmp/sanitizers/runs/thread-20261208-025153`,
  log `tmp/closing-thread-20261208-2.log`), the same test failed the same
  way. Two of two thread runs, so it looks deterministic under the thread
  sanitizer rather than flaky.
- **Meanwhile:** not disabled (it is not flaky by test-speed.md section 3,
  and it passes in the plain and combined runs). If it fails again under the thread sanitizer,
  run the class alone under `sanitizer_tests.sh thread KittyGraphicsReplyTests`
  and look at what the exception says about the reply's decoding.
- **Found:** 2026-12-08, the night's closing checks.

## The cursor outline advanced setting works only in the legacy renderer, left as it is 2026-12-04

- **Where:** `sources/Settings/iTermAdvancedSettingsModel.m`,
  `drawOutlineAroundCursor`; read only by `-drawRanges:...` in
  `sources/Drawing/iTermTextDrawingHelper.m`. `iTermMetalDriver.m` never
  reads it.
- **What:** “Draw outline around underline and vertical bar cursors using
  background color” draws its outline in the legacy renderer only. With
  the GPU renderer the setting does nothing and does not make the app fall
  back to the legacy renderer.
- **Reproduce:** turn the setting on, use a vertical bar cursor, and
  compare the cursor with the GPU renderer on and off.
- **Decision:** asked on 2026-12-04 whether to draw the outline in the GPU
  renderer or fall back to the legacy renderer while the setting is on,
  the owner answered “Leave it legacy-only”. Its file in `bugs/` is
  removed; do not raise it again.
- **Found:** 2026-12-02, in the cursor layering work for kitty graphics
  images.

## A block cursor fading over a kitty image hides the cursor guide and the badge in its cell, left as it is 2026-12-04

- **Where:** `-cursorRefillRect:fillColor:virtualOffset:` in
  `sources/Drawing/iTermTextDrawingHelper.m`;
  `-applyFadeOfTransientState:toDescription:` in
  `sources/MetalRenderer/Renderers/iTermCursorRenderer.m`, with
  `fadeBackground` from `-drawBlockCursorWithKittyImagesWithFrameData:` in
  `sources/MetalRenderer/iTermMetalDriver.m`.
- **What:** with Smooth Blink and a block cursor in a cell that a kitty
  image reaches, both renderers fill the cursor's cell opaquely during the
  fade, mixing the cursor's color over the cell's background color alone,
  so a cursor guide or badge in that cell is painted over for the whole
  fade. Without an image at the cursor they show through.
- **Reproduce:** Highlight Cursor Line and Smooth Blink on, a kitty image
  sent with `a=T,z=-1`, the cursor moved into it; watch the guide in the
  cursor's cell during a fade.
- **Decision:** asked on 2026-12-04 whether to fix only the guide, take
  the clip-based option (keeping the guide, the badge and a background
  image), or leave it, the owner answered “Leave it”. Its file in `bugs/`
  is removed; do not raise it again.
- **Found:** 2026-12-02, in the reviews of the cursor layering work for
  kitty graphics images.

## In a transparent window the GPU renderer draws a block cursor fading over a kitty image opaque, left as it is 2026-12-04

- **Where:** `-applyFadeOfTransientState:toDescription:` in
  `sources/MetalRenderer/Renderers/iTermCursorRenderer.m`, which sets the
  color's alpha to 1, and `-drawBlockCursorWithKittyImagesWithFrameData:`
  in `sources/MetalRenderer/iTermMetalDriver.m`.
- **What:** with Smooth Blink, window transparency, and a block cursor in
  a cell that a kitty image reaches, the GPU renderer fills the cursor's
  cell opaquely for the whole fade; the legacy renderer keeps the cell as
  transparent as its neighbors in proportion to the fade. A fix would need
  a new blending mode and a second block cursor pipeline.
- **Reproduce:** transparency at 50 percent, Smooth Blink on, a kitty image
  sent with `a=T,z=-1` covering the cursor's cell; compare a fade with the
  GPU renderer on and off.
- **Decision:** asked on 2026-12-04 whether it should be fixed, the owner
  answered “Leave it”. Its file in `bugs/` is removed; do not raise it
  again.
- **Found:** 2026-12-02, in the cursor layering work for kitty graphics
  images.

## A cursor just right of a right margin is taken for a pending wrap, fixed 2026-12-08

- **Where:** `sources/VT100/VT100Grid.m`, the printing loop in
  `-appendCharsAtCursor:...` (the test `cursor_.x <= scrollRight + 1`);
  `-cancelPendingWrapRespectingMargins:` and
  `-eraseCharactersAfterCursor:` in
  `sources/VT100Screen/VT100ScreenMutableState.m`; the ICH, IL, DCH and DL
  handlers in `VT100ScreenMutableState+TerminalDelegate.m`.
- **What:** with left and right margins set and the right margin left of
  the last column, a wrap pending at the right margin and a cursor moved
  by CUP to the column just right of it are the same state. A character
  printed after such a CUP wraps instead of appearing in that column; with
  a wrap pending at the margin, DCH, ICH, IL and DL do nothing and ECH
  erases the column outside the margin and keeps the wrap. xterm keeps a
  separate pending-wrap flag and acts on the margin's column. kitty has no
  left and right margins.
- **Reproduce:** on a 10-column screen print `0123456789`, send
  `CSI ?69h`, `CSI 3;6s`, `CSI 1;3H` and `abcd`, then `CSI X`: column 7 is
  erased and the next character goes to column 3 of the next row (seen in
  a test run on 2026-11-27). `tests/terminal-compat/` lists the case as
  `margin-pending-wrap-ech`.
- **Decision:** asked on 2026-12-04 whether a pending-wrap flag kept apart
  from the cursor position is wanted, the owner answered “Leave it”. On
  2026-12-07 the owner asked for it after all.
- **Fixed:** 2026-12-08. The grid keeps the cursor one column past the
  right margin, as before, and a flag (`wrapPendingAtMargin`, saved and
  restored with the grid) tells a pending wrap from a cursor really in
  that column. The flag is set only when the right margin is left of the
  last column. Reports and edits use the margin's column while a wrap is
  pending there (`pendingWrapAwareCursorX`). Tests: the `PendingWrap*`
  files in ModernTests. Without margins, LF, IND, RI and VPA now cancel a
  pending wrap and BS cancels it and stays on the last column, as in
  kitty. esctest2 run before and after on 2026-12-08: the only change is
  `test_BS_CursorStartsInDoWrapPosition`, which expects xterm's BS.
- **Found:** 2026-11-27, while making DCH, ICH and ECH match xterm when a
  wrap is pending at the right edge.

## An OSC string over 1 MiB is cut off and the rest printed as text, left as it is 2026-12-04

- **Where:** `sources/VT100/VT100XtermParser.m`,
  `+parseNextCharsInStringFromContext:...` (the OSC truncation at
  `kXtermParserMaxStringLength`), and the failing state in
  `+decodeFromContext:...`.
- **What:** the parser stops collecting an OSC string at 1,048,576 bytes
  and carries out the command with its data cut short; the bytes after it,
  up to the terminator, are printed as ordinary output (for example a
  large OSC 52 clipboard write). Separately, a malformed OSC whose mode is
  not a number, and the body of an `OSC 1337 ; File=` image, are never
  capped: until the terminator arrives the input stream keeps every byte,
  up to `VT100ByteStreamAppend`'s limit of about 2.1 GB, after which
  output is lost. Skipping like xterm needs a new discarding parser state
  that keeps no bytes and watches only for the terminator.
- **Reproduce:**
  `printf '\e]52;c;%s\a' "$(head -c 900000 /dev/zero | base64)"` should
  print the tail of the base64 text. Read from the code; not run.
- **Decision:** on 2026-11-28 the owner chose “Skip like xterm”; the first
  fix stalled the input stream (kept outside the tree as
  `refs/ports/fix-osc-1` in the main checkout) and the parser work it
  needs was put to him. Asked on 2026-12-04 whether to queue that work, he
  answered “Leave it”: today's truncate-and-print behavior stays and the
  discarding parser is not queued. Its file in `bugs/` is removed; do not
  raise it again. APC strings are dropped past the limit, as kitty does
  (the owner, 2026-12-02; decisions.md).
- **Found:** 2026-11-21, hardening of the kitty graphics protocol.

## Under ISO protection, saving the screen before a repaint erases unprotected text without saving it, left as it is 2026-12-04

- **Where:** `-saveScreenToScrollbackIfCursorMovedAboveCommandOutput` in
  `sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`, which
  calls `-eraseScreenKeepingKittyImages` and so the ED 2 path in
  `sources/VT100Screen/VT100ScreenMutableState.m` with `decProtect:NO`.
- **What:** when a program leaves ISO protected mode on (`ESC V` without
  `ESC W`) and then moves the cursor above its output, the save, done as
  an erase of the whole screen, honors the protection: it moves nothing
  into the scrollback and erases every unprotected character, which is all
  the text written before the `ESC V`.
- **Reproduce:** with shell integration and output on the screen, run
  `printf '\eV'`, then `printf '\e[1;1H'`. Read from the code; not run.
- **Decision:** asked on 2026-12-04 whether to save the whole screen
  (protected text included) or not save at all, the owner answered “Leave
  it”. The other half of the same file, kitty images left behind by the
  fold variant, needed no decision and was fixed on 2026-12-04, tested by
  KittyScreenStateTests/testSavingTheScreenAboveAFoldMovesAnImageStartingOnTheFoldIntoTheScrollbackWhole
  and testSavingTheScreenAboveAFoldDeletesAnImageTallerThanTheScreenStartingOnTheFold.
  Do not raise the ISO half again.
- **Found:** 2026-12-02, while fixing kitty images in the command-output
  variant.

## The SetProfile escape sequence keeps the old profile's name, left as it is 2026-12-04

- **Where:** `-[PTYSession screenSetProfileToProfileNamed:]` in
  `sources/PTYSession/PTYSession.m`, which calls
  `-setProfile:preservingName:YES`.
- **What:** a session that was never renamed keeps the old profile's name
  after `OSC 1337 ; SetProfile=P ST`, where Open Quickly's Change Profile
  gives it the new profile's name. Programs and shell integrations that
  switch profiles (for example on ssh) may rely on the name staying.
- **Reproduce:** `printf '\e]1337;SetProfile=P\a'` in a session with
  profile B: the settings change to P's and the name stays “B”.
- **Decision:** asked on 2026-12-04 whether the sequence should give an
  unrenamed session the new profile's name, the owner answered “Keep the
  old name”. Its file in `bugs/` is removed; do not raise it again. The
  Change Profile key binding action, which keeps the name the same way,
  is a separate question and stays filed in
  [bugs/2-wrong-behavior-change-profile-key-binding-keeps-the-old-profiles-name.md](bugs/2-wrong-behavior-change-profile-key-binding-keeps-the-old-profiles-name.md).
- **Found:** 2026-12-03, while fixing the same behavior in Open Quickly's
  Change Profile.

## `pbxproj_swap.py` cannot add a Swift file for a port that keeps its `.m`, noted 2026-12-08

Fixed: `pbxproj_swap.py --m <the .m> --add-swift <the .swift> [--target NAME]` adds a new Swift file beside a `.m` that stays (test_pbxproj_swap.py, `AddTests`). Still to do: move the `iTermThemeFrame` block out of `sources/TerminalView/iTermWindowBorderView.swift` into its own `sources/TerminalView/iTermThemeFrame.swift` (`--m sources/TerminalView/PTYWindow.m --target iTerm2SharedARC`, since PTYWindow.m is in iTerm2Shared).

## `compare_runtime_snapshots.sh` fails on `-[NSString isNumeric]`, a duplicate outside the unit present identically in both snapshots, noted 2026-12-08

Fixed for `NSString`: the app's method is now `-[NSString(iTerm) it_isNumeric]`
(the owner's decision of 2026-12-09), so only FMCore defines `-isNumeric`. On
2026-12-09 a snapshot of `NSString` from the ModernTests test host listed
`-isNumeric` once (FMCore) and `-it_isNumeric` once (iTerm2.debug.dylib), and
comparing that snapshot with itself passed (exit 0); the remaining duplicates
on `NSString` are all between system images and are ignored by the existing
rule.

- **Still open:** the tool still ignores a duplicate only when every
  definition is in a system image, which is narrower than the owner's rule
  (2026-11-25, lifecycle.md section 3, trivial path step 3): a duplicate
  present identically in both snapshots and not in the unit's own code is
  ignored. The next duplicate between the app and a system framework will
  fail every unit that snapshots its class again. Wanted: the comparison
  applies the owner's rule as stated (a `tool` commit through the loop).
- **What the duplicate did in the app:** when FMCore is loaded after launch,
  its category method replaces the app's (a probe that defines its own
  `-[NSString isNumeric]` and then loads FMCore with `dlopen` gets FMCore's
  answer afterwards). FMCore's version answers YES for the empty string,
  where the app's answered NO; for every other input tried (ASCII,
  Arabic-Indic, fullwidth and mathematical digits, signs, spaces, a newline,
  a decimal point, letters) the two agree. FMCore is loaded in the
  ModernTests test host, which is iTerm2.app itself, and XCTest alone does
  not load it; whether the app loads it outside tests was not established.
  Only the Find My frameworks (FMCoreUI, FMFCore, FMIPCore, FMNetworking,
  FindMyDeviceUI, SPShared) link it, and none of the app's linked system
  libraries load it. No release note was written for that reason.
- **Found:** 2026-12-08, by the author of the NSString(CommonAdditions) port.

## `swift_interface.py check --rev` cannot build the old side when the range deletes a header, noted 2026-12-08

Fixed: the REV side also finds a header deleted since REV by its file name, in a directory searched after the build's header maps (test_swift_interface.py, `RevDeletedHeaderTest`). The closing check `swift_interface.py check --rev` over the NSString(CommonAdditions) port is still to be run.

## `swift_ast_lints.py --staged` cannot use the main checkout's capture from a lane, noted 2026-12-08

Fixed: `--capture-root <main>` reads the main checkout's capture and takes its paths as the lane's, apart from the main checkout's `Build/`, and the lane's project file decides which Swift files each captured module compiles, so a file the lane adds to a target is linted (test_swift_ast_lints.py, `CaptureFromAnotherCheckoutTests` and `CaptureRootMappingTests`; the recipe is in phase0.md section 6). Headers found through the build's header maps, and other targets' Swift modules, still come from the main checkout, which the report says.

## `swift_interface.py snapshot_module` loses the REV side's removed Swift files under `--accept-stale`, noted 2026-12-08

- **Where:** `tools/swift_migration/swift_interface.py`, `snapshot_module`.
  When the capture is stale, `added, removed = mismatch` rebinds the
  parameter `removed` (the Swift files deleted or renamed away since REV)
  to the capture's mismatch list, before `rev_file_list(root, module,
  removed, member_at_rev)` reads it.
- **Effect:** only with `--accept-stale` and `--rev`: the REV side is
  compiled without the Swift files deleted since REV, so their
  declarations show as unchanged or missing instead of removed. The
  default refuses a stale capture, so normal runs are unaffected.
- **Wanted:** a different name for the mismatch lists, with a test that
  fails first (a `tool` commit).
- **Found:** 2026-12-08, by the reviewer of the `--rev` deleted-headers fix.

## Three `test_sanitizer_tests_sh` tests failed once in a loaded whole tools suite, noted 2026-12-08

- **Where:** `SuiteOptionTests.test_jobs_limits_the_build_and_the_test_step`,
  `SuiteOptionTests.test_skip_works_with_no_build_and_collect` and
  `ThreadModeStatusTests.test_baseline_report_only_passes`, in a run of
  the whole tools suite on 2026-12-08 that took 65 minutes on a loaded
  machine. All three failed within seconds of each other and passed when
  run alone.
- **What:** each time the fake `xcodebuild` printed its test lines and
  exited 0, but the run's `test.log` had no lines ("Tests executed: 0").
  The reviewer's reading: the test step runs under `suite_guard.py run
  --pty`, whose `watch()` turns an `OSError` from reading the pty master
  into end of output; on macOS a pty master can return EIO once a fast
  child has closed the slave with output still unread, so the output is
  lost. Unconfirmed; if right, a real command that finishes very fast
  could lose its output too.
- **Meanwhile:** the tests stay enabled; a recurrence should be checked
  against this entry.
- **Found:** 2026-12-08, by the author of the pbxproj_swap add mode, with
  the reviewer's diagnosis.

## `pbxproj_swap.py` cannot replace a `.m` in one target and drop it from another, noted 2026-12-09

- **Where:** `tools/swift_migration/pbxproj_swap.py`.
- **What:** for a `.m` compiled in two targets, the swap either refuses
  (“iTermCancelable.m is in 2 targets (iTerm2SharedARC, pidinfo); pass
  --all-targets to replace it in every one”) or, with `--all-targets`,
  puts the Swift into every target, including one with no Swift bridging
  header (pidinfo), where the Swift cannot see the project's Objective-C.
  There is no mode that swaps in one target and removes the `.m` from the
  others when nothing there uses the unit.
- **Meanwhile:** the `iTermBlockCanceller` port (2026-12-09) used
  `--m sources/Infrastructure/iTermCancelable.m --add-swift
  sources/Infrastructure/iTermBlockCanceller.swift --target
  iTerm2SharedARC`, leaving `iTermCancelable.m` holding only its import,
  still compiled in both targets. A later `tool` change could add the
  missing mode and delete that file.
- **Found:** 2026-12-09, by the author of the `iTermBlockCanceller` port.

## Thread sanitizer: `VT100Grid currentDate` race again, in the kitty restoration tests, noted 2026-12-09

Fixed on 2026-12-09 (unit `tsan-races-kitty-restoration-and-byte-count-tests`): a test fixture fault, not the app. `KittyPlaceholderTests` and `KittyRestorationTests` made every screen the delegate of one `ReportingSession`, whose `screenRestore(_:)` forwards to the screen made last, so joining the first screen merged the second while its mutation queue ran; each screen now has its own session, as in `FlagAcrossWritesTests` (thread-baseline.md entry 2.2).

## Thread sanitizer: a race inside `TokenExecutorByteCountTests`, noted 2026-12-09

Fixed on 2026-12-09 (same unit): test code. A paused executor with no permits still runs `execute()` for queued tokens, executes none and reports zero bytes, which read the delegate's `onDidExecute` on the executor's queue while `runCoalescedGroup` set it on the main thread; the delegate's mutex now guards `onToken` and `onDidExecute`.

## `compare_runtime_snapshots.sh` fails on the attribute order of a property moved to a Swift extension, noted 2026-12-10

- **Where:** `ModernTests/RuntimeSnapshotComparison.swift`.
- **What:** a category property of a class that stays in Objective-C is
  compared by its raw attribute string. When its category becomes a Swift
  extension, swiftc writes the same attributes in another order
  (`TB,N,R` where clang wrote `TB,R,N`), so the comparison fails although
  every decoded attribute it prints is the same. The different order is
  already accepted for a class that itself moves to Swift.
- **How to see it:** port a category with
  `@property (nonatomic, readonly)` and compare the snapshots of its class.
- **Meanwhile:** a comparison whose only DIFFERENCES are such lines, with
  equal decoded attributes, is read by hand as passing. Such a change to
  the tool needs its own `tool` commit.
- **Found:** 2026-12-10, by the author of the `iTermRemoteGitStateObserver`
  port (`age` of `iTermGitState` and `gitDirtyBoolValue` of `NSString`).

## `compare_runtime_snapshots.sh` has no way to accept removed private helpers, noted 2026-12-10

- **Where:** `tools/swift_migration/compare_runtime_snapshots.sh` and
  [phase0.md](phase0.md) section 9.
- **What:** [translation-rules.md](translation-rules.md) section 7 lets a
  private Objective-C method become a `private` Swift method once the census
  shows that nothing names its selector. The method then leaves the runtime
  class, and the comparison exits 1. Nothing says how such a result is
  accepted or recorded, so each port explains it in its commit message.
- **Seen:** the port of `iTermStatusBarBaseLayoutAlgorithm` (four helpers)
  and, before it, 8c0cd29ca (13 helpers).
- **Possible fix:** an option that names the expected removals and fails on
  any other difference.
- **Found:** by the reviewer of the night of 2026-12-10.

## The build queue is not fair, noted 2026-12-10

- **Where:** `tools/swift_migration/build_queue.py` (`acquire`).
- **What:** two limits, both accepted for now. First, the queue is not
  first come, first served: a waiting job tries the lock every 15 seconds,
  while a new caller tries at once, so the gate's next command, started as
  soon as its last one ends, usually gets the lock ahead of waiting
  authors, and one waiting job can lose to others again and again. With at
  most three authors and the gate this is not expected to starve anyone
  for long, but nothing bounds it. Second, the suite scripts
  (`whole_suite.sh`, `sanitizer_tests.sh`, `fast_tests.sh` and
  `coverage_tests.sh`) hold the queue while they wait for the machine-wide
  whole-suite lock, so while the session's baseline (which runs outside
  the queue) or another checkout's whole suite holds that lock, every
  author's build in the checkout waits too. Taking the whole-suite lock
  before the queue would remove the wait but allows a deadlock (one run
  holding the whole-suite lock and waiting for the queue, another holding
  the queue and waiting for the whole-suite lock), so the order stays.
- **Meanwhile:** nothing changes. The baseline's result is needed before
  the first light or full commit's whole suite is judged
  ([orchestration.md §1](orchestration.md), step 4), so the first gate
  waits for it in any case.
- **Possible fix:** a ticket counter in a file beside the lock, taken
  under the same flock, would make the queue first come, first served.
- **Seen on 2026-12-14:** with six authors, jobs submitted at 12:00 and
  12:03 still waited at 13:05 while later ones got the lock in minutes.
  A fix that gives each waiter a ticket and lets only the oldest live one
  try the lock is in review.
- **Since then:** the first limit is gone: waiters take tickets and only
  the oldest live one tries, so the queue is first come, first served
  (with one exception since 2026-12-17: a shared job may pass another
  lane's shared job that waits only for a job of its own lane). The
  second limit still holds.
- **Found:** by the reviewer of the change that added the queue, 2026-12-10.

## Build queue jobs that never recorded a status are kept forever, noted 2026-12-10

- **Where:** `tools/swift_migration/build_queue.py`, `remove_old_jobs`.
- **What:** a job directory older than two days is removed only when it
  holds a `status` file. A job whose runner was killed by SIGKILL or by
  the night's hard-limit sweep has none, so its directory and log (a
  whole suite's log is several megabytes) stay in `build-queue-jobs/`
  until someone deletes them.
- **Possible fix:** also remove an old job whose runner is no longer
  alive (`job_alive`).
- **Found:** by the third reviewer of the change that added the queue,
  2026-12-10.

## Ported Swift that keeps C idioms the rule of 2026-12-11 forbids, noted 2026-12-11

- **Where:** `sources/API/iTermSocketUnixDomainAddress.swift` among the
  ported sources; `ModernTests/RetrospectiveLogPrivacyTests.swift` among
  the migration's test files. The survey of 2026-12-11 (written to
  `tmp/safe-swift-survey.md` in the lane that made it, not committed)
  has the table.
- **What:** [translation-rules.md §9](translation-rules.md) (the owner,
  2026-12-11) came after these were written. Of the 191 migration files
  (95 under `sources/`, 96 under `ModernTests/`), one ported source file
  breaks it: the socket address class has a
  `strncmp`, a `%s` given a pointer, a computed property that returns a
  pointer into its storage for those two, and a `copy(with:)` that passes
  its own storage back through the pointer initializer. Three of its ten
  shim markers cover code that no boundary forces, and a fourth (the
  `NSData` copy) says what its line does instead of naming the boundary.
  Four more shim reasons in ported sources (`iTermSwiftyStringParser`
  twice, the escape replacer of the two quoted recognizers) do not name
  the Objective-C declaration that forces them, although one does. Among
  the migration's test files, `RetrospectiveLogPrivacyTests` searches with
  `memmem` and `memchr` through unmarked pointers. Outside the migration's
  files, `--all-swift` finds 11 C library calls in 6 files and 586
  unmarked unsafe pointer uses in about 125 files; those are not ported
  code and the rule does not reach them.
- **How to see it:** `tools/swift_migration/swift_lints.py` (tree mode)
  reports the `c-library-call` findings; `--all-swift` gives the counts
  for the rest.
- **Meanwhile:** nothing changes in those files. Making the socket
  address class safe is a commit of its own with tests first (`improve`
  is the nearest kind, although the class still has Objective-C users),
  and its
  `description` needs a decision first, because `%s` decodes in the
  system's default C string encoding and the obvious Swift replacement
  decodes UTF-8. `String(bytes:encoding: String.defaultCStringEncoding)`
  gave the same string as `%s` for every one-byte input and sampled
  two-byte inputs (a reviewer compared every two-byte pair, 4,335 of
  them, and a non-Latin UTF-8 path), on one machine whose default C
  string encoding is Mac OS Roman; that encoding follows the system's
  settings, which were not varied. The filling of `sun_path` would take
  the new `SWIFT-MIGRATION-UNSAFE(system)` marker, as would five shim
  markers in migration test files that cover a system boundary, not
  unported Objective-C, and so could never be removed:
  `ModernTests/iTermSwipeTrackerTests.swift` near lines 346 (an
  `Unmanaged` autorelease), 785 and 829 (calling an IMP),
  `ModernTests/iTermGlobalSearchResultTests.swift` near line 258
  (`class_getProperty`) and `ModernTests/iTermImageComparisonTests.swift`
  near line 67 (`NSBitmapImageRep`'s `getPixel`).
- **Found:** by the survey that went with the rule, 2026-12-11.

## `warning_survey.py` has no `--root`, so a lane's copy finds no units, noted 2026-12-12

- **Where:** `tools/swift_migration/warning_survey.py`. `ROOT` is computed
  from the script's own location (near line 120), and `load_units` (near
  lines 242 to 284) keeps only fragments whose file is under `ROOT`.
- **What:** a dossier brief asks the author to run the strict-set survey
  from a lane, which has no capture of its own. Given the main checkout's
  fragments, the lane's copy counts every file as outside the repository,
  prints “warning_survey: no units to check” and exits 2.
  `qualify_unit.py` and `entry_points.py` take `--root`; this tool does
  not.
- **How to reproduce:** from a lane, `python3
  tools/swift_migration/warning_survey.py --out <scratch> run --only
  sources/Services/iTermServiceProvider.m --fragments
  /Users/gnachman/git/iterm2-alt/tmp/codedb/cdb-fragments`.
- **Meanwhile:** run the main checkout's copy of the script with `--out`
  in the lane, then its `file` subcommand with the same `--out`; it writes
  nothing outside `--out`.
- **Possible fix:** a `--root` option, as the other two tools have.
- **Found:** by the author of the `iTermServiceProvider` dossier, confirmed
  by its reviewer, 2026-12-12.

## `swift_interface.py check` in a lane reads the main checkout's headers, noted 2026-12-12

- **Where:** `tools/swift_migration/swift_interface.py`, `check`.
- **What:** run in a lane with `--fragments` from the main checkout, the
  captured command finds project headers through the main checkout's
  header maps, on both the work-tree side and the `--rev` side. A header
  change staged only in the lane therefore shows as 0 changes. The same
  limitation is recorded above for `swift_ast_lints.py` (headers found
  through the build's header maps still come from the main checkout).
- **Seen:** the `annotate` commit of `iTermServiceProvider`, which made a
  block parameter in `iTermSessionLauncher.h` nullable. The lane's
  work-tree snapshot still showed `@escaping (PTYSession) -> Void`, the
  main checkout's unchanged declaration, and `check --sections import
  --rev HEAD` reported 0 added, 0 removed and 0 changed.
- **Meanwhile:** run the check in the main checkout with the change
  applied, or treat a lane's result for a header change as no evidence.
- **Found:** by the reviewer of the `iTermServiceProvider` port, 2026-12-12.

## The thread sanitizer's runtime deadlocked a test host in the closing checks, noted 2026-12-13

- **Where:** `sanitizer_tests.sh thread`, a whole-suite run on 8ac84fba8.
- **What:** after about 20 minutes the stall watchdog stopped the run
  (exit 124). In the one test host, the main thread was in
  `MultiTabSelectionActionsTests.testARestoredArrangementOpensTheSelectedTabsInOrderWithTheActiveTabOnShow`,
  inside `-[PseudoTerminal(TouchBar) functionKeysTouchBarItem]` making
  an `NSScrollView`, and was blocked in `__tsan::SlotLock` under the
  runtime's `os_unfair_lock_unlock` wrapper. At least five other
  threads (dispatch queue callbacks and the dispatch manager) were
  blocked in the same `__tsan::SlotLock`, entered from
  `__tsan::Acquire`, `__tsan::Release` and `__tsan::TraceSwitchPartImpl`.
  No app code holds that lock; it is the runtime's own. The same suite
  under the thread sanitizer passed on fa2c9d5c0 at 01:45 the same
  night, and none of the night's four fixes is on any stack.
- **Evidence:** `<lanes>/lane-7/tmp/sanitizers/runs/thread-20261213-041240/stall/`
  (sample-28263.txt, in-progress.txt).
- **Meanwhile:** a stall in the runtime is rerun once; a second stall
  in the same place would be a reason to skip that class under the
  thread sanitizer and ask the owner.
- **Found:** by the orchestrator, in the closing checks of 2026-12-13.

## `batch_gate.py passed --lane` takes a path and crashes on a lane number, noted 2026-12-13

- **Where:** `tools/swift_migration/batch_gate.py`, `passed`.
- **What:** `passed --lane 7` ends in a FileNotFoundError traceback. The
  option wants the lane's path
  (`<lanes>/lane-7`), which is not what `lane_clone.py`'s commands take.
- **Meanwhile:** pass the full lane path.
- **Found:** by the orchestrator, 2026-12-13.

## `swift_ast_lints.py REV` is incomplete for a port file changed by a later commit, noted 2026-12-13

- **Where:** `tools/swift_migration/swift_ast_lints.py`, commit mode.
- **What:** the AST is compiled from the working tree, so a port commit
  whose Swift file a later `improve` commit changed reports “its content
  in commit ... differs from the working tree” and INCOMPLETE. Four of
  the six ports of 2026-12-12 did so in the closing lints.
- **Meanwhile:** lint those files as they are now with `--paths`, which
  covers the later commits too (clean for all four on 2026-12-13).
- **Found:** by the orchestrator, in the closing checks of 2026-12-13.

## `swift_lints.py REV` reports old lines of a test file a fix commit touched, noted 2026-12-13

- **Where:** `tools/swift_migration/swift_lints.py`, commit mode.
- **What:** on the `fix` commit 8ac84fba8, the lint linted the whole of
  `ModernTests/RetrospectiveLogPrivacyTests.swift` as a migration file
  and gave 23 findings (unmarked unsafe pointers, `memmem`, force
  unwraps), all on lines from earlier commits (45d3036150, 5a8bb341ff,
  8ad56fb32c) that the fix did not touch. A test file is not ported code.
- **Meanwhile:** the closing lints run over port commits only; a fix
  commit's findings on lines it did not change are not the fix's.
- **Found:** by the orchestrator, in the closing checks of 2026-12-13.

## The runtime snapshot comparison fails on a read-write `override var` of an inherited SDK property, noted 2026-12-14

- **Where:** `tools/swift_migration/compare_runtime_snapshots.sh` (phase0.md section 9's expected cases).
- **What:** a Swift port that overrides an inherited SDK property's setter
  (`NSAnimation`'s `currentProgress` in `iTermSplitViewAnimation`) must use
  `override var`, which adds a getter with the inherited encoding and lists
  the property on the class. The comparison accepts only the readonly form
  and exits 1 with two DIFFERENCES lines.
- **Meanwhile:** the orchestrator checks such a difference by hand with the
  unit's reviewer (decisions.md, 2026-12-14) and commits the unit, saying so
  in its message and the night's report.
- **Found:** by the `iTermSplitViewAnimation` author, 2026-12-14.

## Three tests failed on upstream code after e656faaef and 8fdcf7785, noted 2026-12-14

- **Where:** `GermanFormalAddressTests`, `SettingsToolTipTests.testClassicToolTipsAreShown`
  and `SettingsSnapshotTests.testSettingsMatchSnapshots`.
- **What:** the night's starting baseline whole suite on c73ff4348, with no
  migration work in it, failed these three: the new tmux tooltip's German
  (and, the reviewer found, Hungarian) translation addressed the user
  informally, the tooltip test looked the new window's synthetic checkbox up
  under the classic key, and the General and Advanced snapshot golden files
  lacked the tooltip and the new shared GPU command queue setting.
- **Meanwhile:** fixed the same night by the `fix` commit
  `settings-tests-behind-tmux-tooltip-and-gpu-queue` (decisions.md, 2026-12-14).
- **Found:** by the orchestrator's baseline, 2026-12-14.

## `compare_runtime_snapshots.sh` does not classify an `override var` of an SDK property with a custom getter, noted 2026-12-14

- **Where:** `ModernTests/RuntimeSnapshotComparison.swift`, the rule for a
  readonly property listed only after a move to Swift
  ([phase0.md](phase0.md) section 9).
- **What:** Swift can override `-[NSView isOpaque]` only with
  `override var isOpaque`, which lists a property `opaque` with the
  attributes `TB,N,R` and no `GisOpaque` code. The rule accepts such a
  property when its getter is a method of the class with the same
  encoding before and after; it looks for `-opaque`, which does not
  exist, so the comparison fails although the method list is unchanged
  (`-isOpaque`, `B16@0:8`, before and after).
- **How to see it:** the snapshots of `iTermProgressIndicator` before and
  after its port (2026-12-14), or of `RoundedRectView` (2026-12-11).
- **Meanwhile:** a comparison whose only DIFFERENCES line is such a
  property is read by hand as passing, and the commit message's Snapshot
  line says so. Teaching the rule the SDK's getter name needs its own
  `tool` commit.
- **Found:** 2026-12-14, by the author of the `iTermProgressIndicator`
  port.

## `swift_ast_lints.py` cannot lint a test file that names a class newer than the capture, noted 2026-12-14

- **Where:** `tools/swift_migration/swift_ast_lints.py --staged
  --capture-root`.
- **What:** a new test file that names a class the capture root's build
  predates (a port's Swift class, or one whose bridged header a staged
  port deleted) does not compile in the tool, which reports INCOMPLETE
  and exits 3, so nothing in the file is linted.
- **Meanwhile:** on 2026-12-14 every port's test file was checked for
  unsafe constructs by reading only. The closing checks' lints run after
  a refresh and cover the files then.
- **Cause:** the capture's paths under the main checkout's `Build/`
  (header maps, other targets' Swift modules) describe the main
  checkout's last build: a test file naming a class the lane added, or a
  module whose bridging header imports a header added since, does not
  compile. It is how the two ports' `integer-init-nonliteral` findings
  that failed the closing checks of 2026-12-15 went unseen.
- **Fixed 2026-12-15:** `swift_ast_lints.py --build-dir DIR` takes those
  paths from the lane's own ModernTests build in a directory of its own
  (`tmp/sanitizers/nullability/Build`, left by the `-nullability`
  targeted run), and `gate_lints.py` passes it. In lane 2, at the night's
  tip, the three files that were incomplete without it compiled and gave
  the closing checks' five findings. A file still not compiled is named
  as not checked, with the reason.
- **Found:** 2026-12-14, by the authors of the `MovingAverage`,
  `iTermRawKeyMapper` and `iTermKeyLabels` ports.

## `git apply --index --3way` refuses a file another staged unit changed, noted 2026-12-14

- **Where:** collecting a unit's patch while other units are staged.
- **What:** `git apply --index --3way` refuses a file that another staged
  unit already changed in the index (“does not match index”), where a
  plain `git apply --index` of the same patch succeeds.
- **Meanwhile:** try the plain form first, and `--3way` only if it fails.
- **Found:** 2026-12-14, by the orchestrator.

## `pbxproj_swap.py` cannot add a header-only file to a target, noted 2026-12-14

- **Where:** `tools/swift_migration/pbxproj_swap.py`.
- **What:** it has no mode for adding a header with no implementation
  file, which an `extract` commit that moves a declaration to a new
  header needs, so such a commit edits the project file by hand.
- **Meanwhile:** the edit is made by hand and read by the commit's
  reviewer.
- **Found:** 2026-12-14, by the author of the `iTermActionsMenuController`
  preparation (“Move the applyAction: category declaration to its own
  header”).

## Two shell-integration installer test hosts ended at the same moment, noted 2026-12-14

- **Where:** `ShellIntegrationOfflineTcshFromZshDeferredCompletionInstallerTests.testDiscoveryDoesNotWaitForeverForThePreviousInstaller`
  and `ShellIntegrationOfflineTcshFromZshInstallerTests.testInstallUtilitiesReportsFailureWhenTheArchiveDoesNotExtract`,
  in the parallel whole suite.
- **What:** during the gate of `iTermKeyLabels`, at about 15:50, the
  test hosts running these two tests ended at the same instant. Each test
  was reported failed at 0.000 seconds, and the next tests of each class
  ran in new hosts. No crash report was found. Both classes passed alone
  on the same tree (72 tests), and the whole suite passed on the rerun.
- **Cause:** not established. Either something outside killed both
  hosts, or the two classes interfere when run in parallel: both drive
  tcsh-from-zsh installers at the same time.
- **Meanwhile:** the unit landed on the rerun and no test was disabled
  (decisions.md, 2026-12-14). On 2026-12-19 the owner chose not to look
  for interference on one occurrence (decisions.md): a whole suite that
  fails this way again is run again, and a second occurrence is
  investigated then.
- **Found:** 2026-12-14, by the orchestrator, at the gate.

## An evaluator made without a scope may hand nil to a nonnull scope parameter, noted 2026-12-15

- **Where:** status bar setup and layout code, which creates components
  with `scope:nil` (`iTermStatusBarSetupElement.m`,
  `iTermStatusBarSetupViewController.m`, `iTermStatusBarViewController.m`),
  and `iTermSwiftyStringPlaceholder` (`iTermSwiftyString.m`), which passes
  `scope:nil`; the receivers are
  `-performFunctionCallFromInvocation:receiver:scope:timeout:sideEffectsAllowed:completion:`
  (`iTermScriptFunctionCall+Private.h`, under `NS_ASSUME_NONNULL`) and the
  Swift `@objc evaluate(invocation:receiver:timeout:sideEffectsAllowed:scope:completion:)`
  in `Subexpression.swift` and `iTermIndirectValue.swift`, whose `scope`
  parameter is non-optional.
- **What:** an evaluator made without a scope keeps nil and, when the
  string it evaluates contains a function call, a subexpression or an
  indirect value, appears to pass that nil on to those parameters. In
  Swift a nil arriving in a non-optional `iTermVariableScope` is undefined
  behavior and may crash when it is used.
- **Unconfirmed:** seen by reading the code on 2026-12-15 while making
  the evaluator's scope parameters nullable; not run. Whether any
  scope-less evaluator reaches those calls with such a string (a status
  bar component's preview in the setup window is the likely path) is
  not established.
- **Meanwhile:** nothing; it is not in `bugs/` until a run or a closer
  reading shows a user can reach it.
- **Found:** 2026-12-15, by the author of the evaluator nullability change.

## `qualify_unit.py` condition 7 fails on the word “arrangement” in a selector, noted 2026-12-17

- **Where:** `tools/swift_migration/qualify_unit.py`, condition 7 (“It
  stores nothing in user defaults, a profile, an arrangement or a file”).
- **What:** it printed `7 FAIL: defines -supportsOpenArrangement: (an
  arrangement)` for `iTermOpenQuicklyCommand`, whose classes store
  nothing; the evidence is a text match on the selector's name. A FAIL is
  never overridden, so the unit takes the full path (it does anyway for
  T4).
- **Meanwhile:** the dossier records the FAIL and why it is a false
  positive; the path stays full.
- **Found:** 2026-12-17, by the author of the `iTermOpenQuicklyCommand`
  unit.

## `pbxproj_swap.py` cannot remove a header-only file reference, noted 2026-12-17

- **Where:** `tools/swift_migration/pbxproj_swap.py`.
- **What:** the companion of the entry above on adding a header-only
  file: a port that deletes a header with no implementation file
  (`iTermParsedExpression+Tests.h`, a file reference and a group child,
  no build file) has no mode to remove it, so the port removed the two
  lines by hand and was saved with `batch_gate.py save --project-hunks`.
- **Seen:** 948f593c3 (port of `iTermParsedExpression`).
- **Found:** 2026-12-17, by its author.

## `batch_gate.py save --swap` cannot read a patch with this clone's diff prefixes, noted 2026-12-17

- **Where:** `tools/swift_migration/batch_gate.py`, the swap check.
- **What:** `git diff --cached` in a checkout with `diff.mnemonicPrefix`
  writes `c/` and `i/` prefixes; the swap check then counts no
  project-file lines and reports that the swap does not match.
- **Meanwhile:** regenerate the patch with `git diff --cached
  --src-prefix=a/ --dst-prefix=b/`.
- **Found:** 2026-12-16, by the orchestrator of the nightly run.

## `gate_lints.py` on a batch lints every staged Swift file with the message's kind, noted 2026-12-16

- **Where:** `tools/swift_migration/gate_lints.py`, run in a gate lane
  holding several units.
- **What:** with a `kind=port` message, another unit's added test file
  is linted as port code (two `integer-init-nonliteral` findings in the
  `iTermParsedExpression` tests, gated with the knob color port).
- **Meanwhile:** lint each unit with only its own paths staged (`git
  restore --staged` the others, lint, `git add` them back).
- **Found:** 2026-12-16, by the orchestrator of the nightly run.

## A lane's stale build leaves `gate_lints.py` NOT CHECKED for a file that needs a header new at HEAD, noted 2026-12-17

- **Where:** `tools/swift_migration/swift_ast_lints.py` as run by
  `gate_lints.py` in a reviewer's lane.
- **What:** a lane acquired after a commit that added a header
  (`iTermParsedExpressionType.h`, 33da946fa) compiles staged Swift with
  the main checkout's header maps, which do not know the new header; the
  run ends `Gate lints: NOT CHECKED (1 file(s))`, with a warning that the
  lane's build is older than the staged file.
- **Seen:** the reviews of the `iTermDisclosableView`,
  `iTermParsedExpression` and `iTermPreferencesSearch` ports.
- **Meanwhile:** the gate's fresh build reruns the lints per unit before
  landing; each of the three passed there.
- **Changed 2026-12-28:** the nullability build records the tree it
  compiled, by content (`built_tree.py`), and `gate_lints.py` runs the
  type-aware lint only on a build of the tree being linted. Such a lane
  now ends `Gate lints: ERROR` instead of NOT CHECKED, naming the
  targeted `-nullability` run to make first; a reviewer still needs that
  run before the type-aware lint checks anything.
- **Found:** 2026-12-17, by those reviewers.

## `closing_checks.py` does not check an `annotate` commit's import diff, noted 2026-12-16

- **Where:** `tools/swift_migration/closing_checks.py`.
- **What:** `swift_interface.py check --sections import` runs from the
  parent of the oldest `kind=port` commit, so an `annotate` commit's own
  import changes are checked only as part of the port's diff. From a
  lane, `swift_interface.py` cannot run at all (the main checkout's
  capture predates new Swift files), so annotate authors compared
  interfaces with `xcrun swift-synthesize-interface` instead.
- **Owed tonight:** the import diffs of the annotates 3592f2aa4,
  92100e26c, 5fa26d72a, 22f1a08b2 and bb0e20eeb (claims.md lists each
  expected change).
- **Found:** 2026-12-16, by the reviewer of the `iTermSwiftyString`
  annotate.

## The runtime snapshot comparison does not tell an inherited initializer from a trapping stub, noted 2026-12-16

- **Where:** `tools/swift_migration/compare_runtime_snapshots.sh`.
- **What:** it lists each initializer under CHECK AGAINST THE SOURCE,
  whether the port inherits a real one (CommandHistoryPopup,
  `iTermParsedExpression`) or gets a trapping stub (`iTermDisclosableView`),
  so every port answers by reading. traps.md: an initializer that is
  `NS_UNAVAILABLE` in the superclass gets no stub.
- **Found:** 2026-12-16, by the orchestrator of the nightly run.

## Agents cannot keep a foreground wait longer than about 180 seconds, noted 2026-12-16

- **Where:** the agent harness, against lane_clone.py's documented
  `build_queue.py wait` loop.
- **What:** a foreground `wait` longer than about 180 seconds is moved
  to the background, so authors loop on `build_queue.py wait --seconds
  170` instead.
- **Found:** 2026-12-16, by the author of the knob color port.
- **Fixed:** 2026-12-17: `build_queue.py wait` waits 170 seconds by
  default (`WAIT_SECONDS`). On the run of 2026-12-16 the harness moved
  119 subagent waits to the background at 180 seconds although each had
  a Bash timeout of 600000 ms; authors then ended their turns to wait,
  were made to hand back, and stopped three queued jobs unrun
  (20261216-1413, -1540, -1607).

## A gate stopped to be assembled again loses its place in the build queue, noted 2026-12-17

- **Where:** `build_queue.py start`, used for the gate's commands
  (orchestration.md §3, "Gating reviewed units in batches").
- **What:** when a reviewed unit's review ends while a gate's job still
  waits for the queue, the orchestrator stops that job and starts the
  gate again for the larger batch; the new job takes a ticket behind
  every job queued meanwhile. On 2026-12-16 this happened five times
  (jobs 20261216-1336, -1353, -1715, -1912, -2022; only the first had
  started, for 2 minutes), and once the orchestrator judged that the
  restart "keeps about the same position", which it does not.
- **Meanwhile:** before stopping a queued gate to enlarge it, weigh the
  jobs queued behind it: they all go ahead of the new gate.
- **Possible fix:** `build_queue.py start --in-place-of JOB`, which stops
  JOB while it still waits and gives the new job JOB's ticket number
  (tickets are ordered by number, then pid, so the new ticket sorts where
  the old one was); refused when JOB already runs its command.
- **Found:** 2026-12-17, from the build queue's job records of the night
  of 2026-12-16.

## `test_nightly_start.py` fails from 08:53 to 09:00 local time, noted 2026-12-17

- **Where:** `tools/swift_migration/tests/test_nightly_start.py`, every
  test that starts a session (64 tests, one error, on 2026-12-17).
- **What:** the tests fake the start time with `NIGHTLY_NOW`, but the
  live supervisor (`deadline_run.py`) computes its hard limit from the
  real clock and the default `NIGHTLY_STOP_AT` of 09:00. Run between the
  stop sequence's start (about 08:53:30) and 09:00, the session is
  stopped at once and `nightly_start.sh` exits 5 ("session stopped at the
  time limit"). The nudge test had a wider window, 08:15 to 09:00, and
  now sets a stop time well ahead of the real clock.
- **Meanwhile:** run the module outside that window.
- **Possible fix:** give the live supervisor the same fake clock as the
  rest of the script under `NIGHTLY_NOW`, or have the test harness set a
  `NIGHTLY_STOP_AT` far from the real clock for every test that does not
  test the stop time itself.
- **Found:** 2026-12-17, by the author of the shared build queue change.

- translation-rules.md (the rule that says to call `intValue` as the Objective-C did) does not say that Swift's `NSNumber.intValue` is Objective-C's `integerValue`; the Swift form of Objective-C's truncating `-intValue` is `int32Value`. The iTermMultiServerMessage dossier's first plan used `intValue` for a descriptor, which does not compile against `close(_: Int32)` and keeps 2^31 where the Objective-C guard rejected it. Found 2026-12-17; the rule could name `int32Value`.

- `BidiCopyLogicalRangeTests.testVisualFullLineSweepCopiesLogicalSentence` failed once in a parallel whole-suite run on 2026-12-17 (job 20261217-053929-24535-0, a gate for a change to iTermMultiServerMessage.h and its tests only) and passed in two serial runs of its class right after (job 20261217-055610-33821-0). The parallel log does not name the assertion. A flaky test outside the migration; it held a gate for one more whole-suite run.

## `-[iTermVariableDesignator initWithVariables:path:]` gets nil for its nonnull parameters, noted 2026-12-18

- **Where:** `sources/Language/iTermVariableScope.m`, `designatorForPath:` (near line 341) passing the results of
  `ownerOfTerminalForPath:forWriting:terminal:` to the private initializer declared under `NS_ASSUME_NONNULL` (near line 28).
- **What:** a path whose first part names no frame (`nosuch.x`) has no owner and no terminal name, so both arguments are nil.
  The nullability sanitizer reports `invalid-null-argument` at iTermVariableScope.m:346. Behavior is fine: such a designator
  equals no other, so it never closes a cycle. A user reaches it with a badge, auto name or title format that refers to a
  scope that does not exist (a typo such as `\(sesion.name)`), when the session checks its strings for a cycle.
- **Meanwhile:** iTermSwiftyStringGraph's port leaves out the test of an unresolvable path, which ends the test host under
  `-nullability`.
- **Possible fix:** declare both parameters of `initWithVariables:path:` `nullable`, which changes no behavior, and add
  to ModernTests/iTermSwiftyStringGraphTests.swift a test that adds an edge from `nosuch.x` to itself in a scope with one
  unnamed frame and expects no cycle. That test fails the `-nullability` verdict without the declaration change and passes
  with it.
- **Found:** 2026-12-18, by the iTermSwiftyStringGraph author's first `-nullability` run of its tests.

## iTermWindowOcclusionChangeMonitor never hears a change of Space, noted 2026-12-19

- **Where:** `-[iTermWindowOcclusionChangeMonitor init]` (now `iTermWindowOcclusionChangeMonitor.swift`), which registers
  for `NSWorkspaceActiveSpaceDidChangeNotification` on the default notification center.
- **What:** NSWorkspace posts that notification only on `NSWorkspace.sharedWorkspace.notificationCenter` (PTYSession,
  iTermPresentationController and iTermOpenQuicklyWindowController observe it there), so the registration never fires and
  a Space change alone does not invalidate the windows' cached occlusion. Unconfirmed as visible: a Space change usually
  also changes the key or main window, which the monitor does observe, and the cached value only decides whether a
  window on an integrated GPU drops out of Metal rendering when more than half covered.
- **Meanwhile:** the port keeps the registration on the default center, with a comment, and a test posts it there.
- **Possible fix:** register on the workspace's center, after showing a stale occlusion value after a Space change.
- **Found:** 2026-12-19, by the iTermWindowOcclusionChangeMonitor author, reading the code.

## Three tests fail on upstream's Clone Session commits, noted 2026-12-20

- **Where:** `BindingTests.testFirstResponderActions` (`ModernTests/BindingFirstResponderTable.swift`) and
  `ProfileCommandWrappingTests.testSSHProfileWithShellIntegrationOffPassesTheFlag` /
  `testSSHProfileWithShellIntegrationOnDoesNot` (`ModernTests/ProfileCommandWrappingTests.swift`).
- **What:** the night's starting baseline (whole suite with `-nullability` on 9061d1385a, lane 9,
  `tmp/sanitizers/runs/nullability-20261220-000209` there) failed exactly these three, nothing else. The Clone Session
  commits added First Responder actions (`cloneSessionInFloatingPane:`, `cloneSessionInNewTab:` and others, implemented by
  `PseudoTerminal`) without adding them to the recorded table; and 6ced1cb28 deliberately made the it2ssh path bare
  when it needs no quoting (nushell and xonsh took the quoted path as a string), while the two tests still expect
  `/it2ssh'` with a closing quote. Both are stale tests, not app bugs.
- **Meanwhile:** a gate's whole suite failing on exactly these three is judged inherited (lifecycle.md section 5),
  said in each commit message, until the test-only fix lands.
- **Fixed:** 2026-12-20, test-only (`inherited-test-failures-2026-12-20 kind=tool`): the table has the lines the test
  printed (also six Copy Special actions from 496fc6db8, implemented by `PTYTextView` and `iTermComposerTextView`),
  and the two tests expect `programWordForLoginShell(_:)` of the it2ssh path.
- **Found:** 2026-12-20, by the night's starting baseline.

## Every `-nullability` run rebuilds the whole app and its tests, noted 2026-12-20 (withdrawn the same night)

- **Where:** `tools/swift_migration/sanitizer_tests.sh`, which exports `TEST_RUNNER_UBSAN_OPTIONS` with a `log_path`
  under a run directory named after the run's start time.
- **What was claimed:** that the per-run `TEST_RUNNER_UBSAN_OPTIONS` reaches every build task's environment and makes
  every run rebuild about 2,750 Swift tasks on an unchanged tree.
- **Not so:** two runs in a row of `tools/run_tests.expect -nullability
  ModernTests/iTermWindowOcclusionChangeMonitorTests` on an unchanged lane-4 at 9061d1385 (one queued job): the
  first, after the lane's reset, built 2,794 SwiftCompile and 311 CompileC tasks in 314 seconds
  (lane-4 `tmp/sanitizers/runs/nullability-20261220-041426`); the second built no CompileC task and only the three
  module-level SwiftCompile tasks of an up-to-date build, in 82 seconds, and its test step compiled nothing
  (`nullability-20261220-042048`), although its `TEST_RUNNER_UBSAN_OPTIONS` named a different run directory. The
  lane's older runs agree: on 2026-12-19 a dozen runs in a row (`nullability-20261219-030408` onwards) built 3 tasks
  each while both `TEST_RUNNER_UBSAN_OPTIONS` and `TEST_RUNNER_MEMUTIL_MUTATION` changed from run to run. The 82
  seconds of an up-to-date build are xcodebuild's fixed work (176 ExecuteExternalTool, 86 CopyStringsFile, 7
  CodeSign tasks and the like), not compiles.
- **What the iTermStoplightHotbox runs saw:** their consecutive runs (`nullability-20261220-020141` to `-025857`)
  recompiled every Swift file of iTerm2SharedARC and ModernTests and no Objective-C file, while the exported
  environment differed only in the log path. Something in the Swift modules' inputs changed between those runs (not
  established; a rewritten header reached only through the bridging header, or a Swift edit per mutation, would do
  it). A mutation driver that keeps every mutation behind a run-time switch and touches no file between runs builds
  once.
- **Found:** 2026-12-20, by the iTermStoplightHotbox author; withdrawn 2026-12-20 by the sanitizer-tests-rebuild
  author, from the runs above.

## Opening Configure Status Bar passes nil to four nonnull parameters, noted 2026-12-20

- **Where:** the setup screen's palette (`-[iTermStatusBarSetupViewController loadElements]` makes one component of
  every kind without a session) and its `-awakeFromNib`.
- **What:** a `-nullability` run that opens the real screen stops at each of these in turn:
  `-[iTermStatusBarActionComponent action]` passes a nil dictionary to `-[iTermAction initWithDictionary:]`;
  `iTermStatusBarGitComponent` passes a nil scope in its initializer; `iTermStatusBarHostnameComponent` passes a nil
  scope through `initWithPath:configuration:scope:`; and `-[iTermStatusBarSetupViewController awakeFromNib]` passes a nil
  color to `initializeColorWell:` when the layout has no colors. Every user who opens Configure Status Bar reaches them;
  no crash was seen (the receivers tolerate nil), so they are sanitizer findings, not known user-visible faults.
- **Meanwhile:** the status bar Cancel fix's tests use a subclass with an empty palette to avoid them.
- **Possible fix:** a nullability unit for the four sites (make the parameters nullable where nil is legitimate, or
  stop the nil earlier).
- **Found:** 2026-12-20, by the author of the status bar Cancel fix, one queued run at a time.
- **Update 2026-12-31:** the first of the four is gone: the Swift port of `iTermStatusBarActionComponent` treats a
  missing action dictionary as no action and no longer calls `-[iTermAction initWithDictionary:]` with nil.

## A closed settings pane still asserts in `-preferenceDidChangeFromOtherPanel:`, noted 2026-12-28

- **Where:** `-[iTermPreferencesBaseViewController preferenceDidChangeFromOtherPanel:]`,
  `sources/Settings/iTermPreferencesBaseViewController.m`, near line 1225.
- **What:** the same root cause as the synthetic getter crash fixed on
  2026-12-28 (`1-crash-loading-a-settings-panel-calls-a-nil-synthetic-getter`)
  and the `-updateControlForKey:` guard of upstream a22a3b03e: closing a
  panel empties `_keyMap` but not `_keys`, and every pane observes
  `kPreferenceDidChangeFromOtherPanel` with no object filter. A closed pane
  that is still alive passes the `_keys` check for a key another panel
  changed, `-infoForKey:` returns nil, and `assert(info)` aborts.
- **How to see it:** after the fix's `closedGeneralPane()` in
  `ModernTests/SettingsClosedPanelSyntheticValueTests.swift`, post that
  notification with the key `kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic`.
  Seen by reading the code (the fix's reviewer); not run.
- **Why not in `bugs/`:** no user scenario keeps a closed pane alive (the
  fix's author traced the window close: the panel is released and the
  infos die before another window can load); like the synthetic getter
  crash it is expected only in a test host that builds several windows in a
  row, where it would abort the host and stall a whole suite.
- **Meanwhile:** nothing; a whole-suite stall whose stack ends in this
  assert points here.
- **Found:** 2026-12-28, by the reviewer of the synthetic getter fix.

## Test runs stall at teardown after every test has reported, noted 2026-12-28

- **Where:** the test runner, not the app: `tools/run_tests.expect` and
  `whole_suite.sh` under `suite_guard.py`'s 420-second watchdog.
- **What:** the night's starting baseline (lane 9, 00:02) reported every
  test of the suite (19872 passed and the 4 inherited failures, the same
  set the 05:05 gate's whole suite ran plus that night's three new tests),
  then went 420 seconds with no event from xcodebuild or any test host and
  was stopped as stalled at 00:43 (status 124). No test host was running
  and no crash report was written. Records:
  `lane-9/tmp/sanitizers/runs/nullability-20261228-000239/stall/` (lost
  when the lane was reset; the log is `tmp/baseline-night-2026-12-28.log`
  in the nightly checkout). The same night three authors saw targeted runs
  whose tests had all reported, most with failures under a mutation, hang
  in xcodebuild's teardown until the watchdog fired.
- **Cost:** each such run holds the build queue 7 minutes longer, and a
  whole suite that stalls this way reads as failed although every test
  passed or failed on its merits.
- **Meanwhile:** read the test counts before judging a status 124: a run
  whose counts are whole stalled at teardown and names no unit. Mutation
  runs use `mutation_run.py`, which stops xcodebuild 30 seconds after the
  top-level suite has reported and keeps the results, with a note in its
  record; its first real run, on 2026-12-28, met one such stall (14 of 18
  tests failing under one mutation; the host had exited and xcodebuild
  printed nothing more for 150 seconds).
- **Found:** 2026-12-28, by the orchestrator, from the baseline's log and
  the authors' reports.
- **Seen again:** the closing checks of 2026-12-28 (05:52 to 07:36 on
  d9a6732d8): both combined runs stopped with status 124 after their counts
  were whole (19943 passed, 1 failed, 843 skipped; then 19944 passed, 0
  failed, 843 skipped; the thread run executed 20789). No sanitizer report
  was written. The one failure,
  `PointerPreferencesViewControllerTests.testEachControlWritesItsSetting`,
  ended its test host at 0.000 s with no report and no crash log, and passed
  in the second run. Noted by the orchestrator on 2026-12-29.

## `build_queue.py stop` does not reach a test run started in its own session, noted 2026-12-29

- **Where:** `tools/swift_migration/build_queue.py stop`, and drivers under
  a lane's `tmp/` that start `tools/run_tests.expect`.
- **What:** stopping a job kills its process group, but `run_tests.expect`
  starts xcodebuild in a session of its own (and one author's Python driver
  used `start_new_session`), so xcodebuild and its compilers kept running.
  Two authors on 2026-12-29 (lanes 2 and 3) killed the leftovers by pid.
- **Cost:** a stopped job keeps the machine loaded and may keep writing to
  the lane.
- **Found:** 2026-12-29, from the authors' reports.

## A `-nullability` run in a lane recompiles all Swift on an unchanged tree, noted 2026-12-29

- **Where:** `tools/run_tests.expect -nullability` in lane 1.
- **What:** every run compiled about 2850 Swift files and then built again
  in the test step, with no source change between runs, whether a mutation
  switch was an environment variable or a file. Evidence:
  `lane-1/tmp/sanitizers/runs/nullability-20261229-032513` (2851
  SwiftCompile, 0 CompileC). This contradicts the withdrawn entry
  “Every -nullability run rebuilds the whole app”, which was measured in
  lane 4. Not reproduced by the orchestrator.
- **Cost:** a runtime mutation switch saves no builds there; each author's
  job took 6 to 10 minutes of build on a machine at load average 100 or
  more, on top of 25 to 60 minutes of queue wait.
- **Found:** 2026-12-29, by the `iTermMultiServerMessageBuilder` author.

## `pbxproj_swap.py` has no mode that removes files, noted 2026-12-29

- **What:** deleting the `iTermLRUDictionary` wrapper with no Swift
  replacement needed a hand-written script
  (`tmp/resume/2026-12-29/lru-port/pbx_remove.py` in the nightly clone).
  `erased_generics.py due` also said that the deleted class should be made
  generic again while it was still listed in stage-two.md; that stopped on
  2026-12-31, when the entry was removed (the class was deleted and
  committed, so `lint` no longer needs it).
- **Found:** 2026-12-29, by the `iTermLRUDictionary` author.


## The snapshot comparison flags NSFastEnumeration's forced q for Q, noted 2026-12-30

- **What:** `compare_runtime_snapshots.sh` reports a DIFFERENCE for
  `-countByEnumeratingWithState:objects:count:` when a class that adopts
  NSFastEnumeration is ported: the return value and the `count:` argument
  are encoded `q` instead of `Q`. Swift imports NSUInteger as Int there, so
  every Swift adopter gets `q`; the register and the bits are the same, and
  both an Objective-C for-in and a Swift `NSFastEnumerationIterator` read
  the same value. The comparison exits 1, so the port cannot pass it.
- **Fix:** accept `Q` to `q` for that selector only, at the return value
  and the third argument, with every other part of the encoding identical.
- **Found:** 2026-12-30, by the `PopupModel` author; its reviewer
  confirmed the difference is harmless.

## `mutation_run.py` blames a test when its `--out` directory is reused, noted 2026-12-30

- **Where:** `tools/swift_migration/mutation_run.py`, run a second time with
  the same `--out` directory.
- **What:** xcodebuild refuses to write over the earlier run's result
  bundle (`Existing file at -resultBundlePath ...`, exit status 64), and the
  tool then reports the baseline as `INVALID (xcodebuild exited with status
  64; failed with the switch off: <a test>)`, naming a test that failed in
  the earlier run, apparently read from the stale log. The run itself never
  started the test host.
- **Reproduce:** run it twice with the same `--out DIR`, the first run
  with a failing baseline.
- **Meanwhile:** give each run a fresh `--out` directory (or the default).
- **Found:** 2026-12-30, by the `iTermPythonArgumentParser` author.

## `gate_lints.py` lints a fix's Swift as ported code when a port is in the same batch, noted 2026-12-30

- **Where:** `tools/swift_migration/gate_lints.py --staged`, given several
  `--message` files at once, as `batch_gate.py`'s gate step does for a batch.
- **What:** with one `kind=port` message among them, every Swift file the
  staged change adds counts as a migration file and is linted whole, and
  every changed line of another Swift file is linted as a ported line, even
  when the file belongs to a `kind=fix` unit of the same batch. A fix whose
  own lints passed (with its own message) then fails at the gate: batch 11
  failed on three implicitly unwrapped `ProfileModel.sharedInstance()` in
  a fix's test, and batch 15 on six of those and two force unwraps in a
  fix's new test file and one changed line of `ProfileListActions.swift`.
- **Reproduce:** stage a fix that adds a Swift test using
  `ProfileModel.sharedInstance()` unbound together with any port, and run
  the gate lints with both messages.
- **Meanwhile:** gate fixes and ports in separate batches, or have fix
  authors satisfy the port lints as well.
- **Fix:** decide per unit: lint each unit's paths under its own message.
- **Found:** 2026-12-30, by the night orchestrator, at the gate of batches
  11 and 15.

## `gate_lints.py` reports ERROR in a fresh lane before a build, noted 2026-12-30

- **What:** the type-aware lints read the build's index, so in a lane that
  has not built since it was made they end in ERROR rather than linting.
- **Meanwhile:** build once before running the gate lints.
- **Found:** 2026-12-30, by the night orchestrator.

## +[NSColor colorPreservingColorspaceFromString:] is declared nonnull but returns nil

- **Where:** `sources/Categories/NSColor+iTerm.h` declares it nonnull (inside NS_ASSUME_NONNULL); the implementation returns nil when a part of the string names no color.
- **What:** a wrong annotation, not a bug a user sees. iTermHighlightLineTrigger's `-sanitize` reaches the nil return when one of its two colors is unset (common in triggers the Python API reads), so the Objective-C call trips the nullability sanitizer and Swift callers must bind the result as `NSColor?` (nullability.md section 6) to read nil reliably.
- **Suggested fix:** annotate the return `_Nullable` in its own commit and check its callers; the iTermHighlightLineTrigger port compiles unchanged either way.
- **Found:** 2026-12-31, by the author of the iTermHighlightLineTrigger port; not yet fixed.


## Freeing a TextViewWrapper outside a window crashed the test host later, noted 2027-01-01

- **What:** an unconfirmed suspicion. In the first run of `TextViewWrapperTests` against the
  Objective-C, each test host crashed after three to seven wrappers had been made and freed, in
  `-[NSConcreteMapTable rehashAround:]` under `-[NSView _setDrawDelegate:]`, reached from
  `-[NSView dealloc]` of a later wrapper or from `-[NSView setAlphaValue:]` in its
  `-addSubview:`: AppKit's table of views with a changed alpha held a freed object. One possible
  cause: `-willRemoveSubview:` sets the wrapper's alpha, and NSView's dealloc removes subviews,
  so a wrapper freed with subviews sets its alpha while it is being freed. A comment in
  `PTYTextView.swift` (`addPortholeView`) says adding portholes to the wrapper “somehow causes
  TVW to be overreleased”. A standalone program with the same alpha calls did not crash.
- **Meanwhile:** the tests keep every view they make until the host exits.
- **In the app:** -[PTYSession terminate] removes the text view from the wrapper before the
  wrapper is freed, so a wrapper is normally freed with no subviews.
- **Reproduce:** make and free several wrappers in the test host, each after `addSubview:`.
- **Found:** 2027-01-01, by the author of the TextViewWrapper port; not reported in the app.

## The snapshot comparison fails a subclass's -init when its superclass moves to Swift in the same port, noted 2026-12-31

- **What:** `compare_runtime_snapshots.sh` fails `changed instance-method -init` on a class whose `-init` was also implemented by NSObject before and by its own superclass after, when that superclass moved from Objective-C to Swift in the same port. Swift lists `-init` on every class it defines, so the superclass now implements it, and only the `also-implemented-by` field changes (`-NSObject` to `-<superclass>`); the encoding and the class's own `-init` are unchanged. The rule for initializers of a Swift class (a check each) does not cover this field.
- **Reproduce:** ports that move a base class and its subclass to Swift together: c698b3bf0 (iTermSocketAddress, iTermSocketUnixDomainAddress) and the iTermPromptOnCloseReason port (iTermPromptOnCloseCompoundReason, which implements `-init` itself in both languages: the Objective-C overrode it, and Swift emits the inherited initializer). Run compare_runtime_snapshots.sh on that port's before and after snapshots.
- **Meanwhile:** the reviewer checks the line by hand: the superclass's `-init` is the one Swift inherits from NSObject, so the chain has the same meaning.
- **Suggested fix:** classify a changed `also-implemented-by` of an initializer as a check when the class it now names is itself a class of the comparison that moved to Swift.
- **Found:** 2026-12-31, by the author of the iTermPromptOnCloseReason port.

## mutation_run.py reports an earlier run's results when its --out directory already exists, noted 2027-01-01

- **What:** run again with an existing `--out` directory, `mutation_run.py` let xcodebuild refuse to overwrite the old `baseline.xcresult` (exit 64) and then read the earlier bundle's results as the new run's.
- **Meanwhile:** authors use a new `--out` directory for each run.
- **Suggested fix:** refuse an existing `--out` directory, or clear its `results/` first, and treat an xcodebuild exit of 64 as an error.
- **Found:** 2027-01-01, by the author of the iTermGenericStatusBarContainer port.

## The thread run failed on a thread leak that Apple's DebugSymbolsDT framework created, noted 2027-01-01

Fixed 2027-01-01 (“Let the thread run pass a thread leak that system code created”): `sanitizer_summary.py` attributed a thread that DebugSymbolsDT created in `WaitForSpotlightQueryToReachState` to the test on its stack (`CharsetPerformanceTests.testPerf_ascii`), which failed the closing checks' thread runs `thread-20270101-083702` (night clone) and `thread-20270101-095152` (lane-12) with `Verdict: FAIL: 2 report(s) outside the baseline, 0 unmatchable; 3 accepted.`; such leaks are now listed and counted without failing (thread-baseline.md section 3, “Thread leaks created by system code”).
