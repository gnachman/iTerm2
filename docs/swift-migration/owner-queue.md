# Owner queue

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

Items that need the owner's attention. The orchestrator adds an entry here
instead of waiting, then continues with other work
([workflow.md §3](workflow.md)). It reads this file at the start of each
night.

How to use it:

- **The owner** answers an item by writing under "Answer" and moving the item
  to "Answered", or by deleting it if no record is needed.
- **The orchestrator** acts on answered items, records any resulting rule in
  `decisions.md`, and then removes them from this file.
- Each item says what is needed, why, what is blocked until it is answered,
  and what the orchestrator is doing in the meantime.
- Newest items go at the top of each group.

## For the owner, when back at the computer

Things only the owner can do, noted on 2026-11-20 at his request.

5. **`WebExtensionsFramework/.claude/settings.local.json`**: no longer
   tracked (the owner said it was committed by mistake, 2026-11-20). The
   file is still on disk and is still in the history.
10. **Review and push:** `git log origin/master..master` lists what is local.

## For information

Notes that need nothing from the owner, kept while they are true.

- **The closing checks of 2026-12-28 failed, naming no unit** (2026-12-29).
  Both combined runs stopped as stalled (status 124) after their test
  counts were whole; the thread run, the x86_64 build, the refresh and the
  lints passed (`tmp/closing-checks/latest-result.txt` in the nightly
  clone). The one failure, `PointerPreferencesViewControllerTests
  .testEachControlWritesItsSetting`, ended its test host with no sanitizer
  report and no crash log, and passed in the second run. A targeted
  combined run of that class and the bug 1 fix's tests was started on
  2026-12-29 and stopped unfinished: as an exclusive queue job its clean
  address sanitizer build held every author's job for an hour. The units
  landed on 2026-12-28 stay landed, closing checks pending (bugs.md, “Test
  runs stall at teardown after every test has reported”).

- **Commit hooks in `~/git/iterm2-alt5`** (2026-12-19). `core.hooksPath`
  is set to `tools/git-hooks` in every other checkout (decisions.md,
  2026-12-19), but not there: that checkout has a pre-commit hook of its
  own (a link to `hooks/pre-commit-check-team-id`), which the setting
  would switch off, so the nil-lock check does not run on its commits.
- **`TaskIOMonitorCharacterizationTests.testStress` failed once** in a
  parallel whole suite at a load average over 100, and passed when its
  class was rerun alone. It is not disabled; if it fails again it is
  disabled and logged in bugs.md as a flaky test.
- **Stacked web page notifications, checked by hand only for a single
  banner** (2026-12-03). Clicking one of several notifications stacked in
  Notification Center, from one page and from pages in different browser
  sessions, should reveal the right session and run the right page's
  handler. This is the orchestrator's pending hands-on check on VM2; it
  needs nothing from you.
- **`AsyncFilterDeliveryQueueTests.testDeliveriesQueuedDuringCatchUp` is
  skipped as flaky** (one failure in a full parallel run; bugs.md).
  Whether the test or `AsyncFilter` is at fault has not been debugged.
- **A second Metal false report is in the thread baseline** (entry 2.3 of
  thread-baseline.md): the scheduled handler of
  `-[iTermMetalDriver finishDrawingWithCommandBuffer:frameData:]`, the
  same mechanism as entry 2.1, judged from the source.
  `TabLifetimeWitnessTests` draws with Metal, if you prefer excluding
  Metal tests (concurrency.md section 10).
- **Kitty graphics, security:** a `t=f` transmission lets a program,
  perhaps on a remote host, learn whether a readable file exists outside
  the deny list and a lower bound on its size, and a `t=s` transmission
  unlinks any shared memory object of the user's that it names, once
  opened. kitty does both the same way.
- **The kitty base64 decoder is about twice as slow as Foundation's**
  (15.8 ms against 7.5 ms for a 24 MiB image, measured by a reviewer). A
  follow-up commit is to speed it up.
- **Not confirmed:** restoring a session that was in the alternate screen
  sets the current grid without telling the kitty image stores which
  screen is hidden. No placements are restored, so no effect was found;
  it matters if session restoration of kitty images is added.
- **To confirm with a clean build:** Swift concurrency warnings were once
  reported in `sources/Companion/CompanionMainThreadMonitor.swift` (the
  default `runOnMain` closure that calls `DispatchQueue.main.async`) and
  `sources/Companion/CompanionWizardWindowController.swift` (a
  `runModalAsync` completion that calls `self?.close()`); reading the code
  shows no plain cause.
- **Interactive sessions and local allow rules:** this checkout's local
  allow rules (such as `Bash(git *)`) apply to interactive orchestrator
  sessions. No agent has pushed, but that protection is instructions,
  not mechanism. `git log origin/master..master` shows what is local.
- **Ported code is held to a stricter standard than existing Swift.** A
  survey of the 981 Swift files in scope (2026-11-19) found 920 force
  unwraps, 158 `as!`, 67 `try!`, 79 `fatalError` or `assert`, 384 unsafe
  pointer uses without a marker and 2,691 uses of Swift concurrency. This
  is as designed.
- **Not seen by eye: the HDR block cursor over bold colored text**
  (fixed on 2026-12-07). On an HDR display, with the HDR cursor and Smooth
  Blink on and a red custom Bold color, the letter under a fading block
  cursor should fade between its own color and the cursor's text color in
  both renderers, without turning reddish or jumping.
- **Selector collisions not scanned in Swift:** the 2026-11-20 scan for
  category methods that collide with Apple's covered Objective-C
  categories only; Swift `@objc` extensions on framework classes were
  never scanned.

## Needs a decision

### Q55. Five old files at the top of `SearchableComboListView/` (2026-12-19)

- **Added:** 2026-12-19, by the orchestrator, while recording your answer
  to Q15 of 2026-11-20, that stale files are to be deleted.
- **What:** the commit “Delete stale duplicate files that no project
  compiles” deleted the stale files that matched their copies, and left
  five at the top level of `SearchableComboListView/` because they differ
  from their counterparts in `SearchableComboListView/SearchableComboView/`.
  No project or target compiles or references them: the
  `SearchableComboListView.xcodeproj` group that holds these names has the
  path `SearchableComboView`, so it builds the subdirectory's copies;
  `iTerm2.xcodeproj` links only the built framework; and none of the
  repository's five `Package.swift` manifests names them. All five were
  last changed in a commit of 2020-01-24 (“checkpoint”), and the
  subdirectory's copies have been changed since. How each differs:
  - `SearchableComboView.swift`: an early version, with a header comment
    naming `iTerm2SharedARC`, internal rather than public members, and a
    `class`-constrained delegate protocol.
  - `SearchableComboListViewController.swift`: 131 lines against 208; it
    lacks the public delegate outlet, the maximum height callback and the
    widest item width.
  - `SearchableComboTableView.swift`: 22 lines against 143; it lacks the
    table view's delegate protocol and its click and key handling.
  - `SearchableComboTableViewController.swift`: 396 lines against 622; it
    lacks the custom row view and the mouse-observing selection drawing.
  - `SearchableComboView.xib`: saved by an older Interface Builder, with
    an `iTermClearView` content view where the copy has
    `SearchableComboContentView`.
- **Choices:** (1) delete them as stale, as for the others; (2) keep them.
- **Recommended:** (1). They are early drafts of the subdirectory's files,
  nothing builds them, and the history keeps them.
- **Blocked:** nothing.
- **Meanwhile:** they stay as they are.

## Parked units

Units set aside after four review rounds without converging, or waiting on
something above. Each entry names the unit, the step it reached, the
outstanding findings with the author's position on each, and where the saved
patch is.

### `iTermStatusBarAttributedTextComponent`: the dossier (2026-12-16, night)

- **Step reached:** the dossier (full path, step 2), after five review
  rounds; the fifth ran past the cap because rounds 3 and 4 found only
  narrow gaps in the planned annotate. Round 5 found a wrong claim about
  real code, so the loop is not converging (workflow.md §2).
- **Outstanding (round 5, blocking):**
  1. The dossier says no nullability-sanitizer report is expected from the
     planned tests, but .m 249 sends `isEqualToAttributedString:` a nil
     `_attributedStringUsedForLayout` on the first update (the SDK
     parameter is nonnull), so two planned tests would abort the
     `-nullability` run. The reviewer suggests a behavior-keeping guard
     in a commit of its own (nullability.md §7).
  2. The sweep says the `textField` parameter of `-shouldUpdateValue:inField:`
     and `-setValueInField:compressed:` is always the view, but the status
     bar setup screen updates the Git component before its view exists
     (iTermStatusBarSetupElement.m 33, Git .m 98, .m 246 to 235), as does
     `statusBarSetConfiguration:` (iTermStatusBarBaseComponent.m 307).
- **The author's position:** not asked after round 5; the author accepted
  every earlier finding as stated.
- **The orchestrator's reading:** each round found nil flows the last
  missed, because the class's nil behavior is shaped by its two
  Objective-C subclasses and the setup screen. The next attempt should
  start from the subclass units (iTermStatusBarGitComponent, then the RPC
  file) or port the three together as interop.md allows, rather than
  extend this dossier.
- **Saved:** `tmp/parked/iTermStatusBarAttributedTextComponent-dossier-r5.patch`
  in the nightly clone, with its message, all five reviews and the
  evidence (`tmp/parked/dossier-attrtext/`, `tmp/parked/dossier-attrtext-probe/`).

## Rule changes proposed

A rule in the process files that an agent believes is wrong or missing, with
the evidence. Nothing changes until the owner agrees.

- **A targeted sanitizer run at night needs its own slot** (2026-12-29).
  `sanitizer_tests.sh combined TEST ...` runs as an exclusive build queue
  job and makes a clean address sanitizer build. On 2026-12-29 it held all
  four authors' shared jobs for an hour (00:13 to 01:12) and was stopped
  unfinished. Proposal: when the closing checks fail, run the targeted
  attribution run only when no author is queued, or let the closing checks
  run it themselves with their combined build still in place.

## Hot paths

Requests to start work on a deferred hot path, each with its plan and
benchmarks ([performance.md §2](performance.md)).

None.

## Tier transitions

A request to begin the next tier ([plan.md §1](plan.md)), with what was done
in the current one and what crash reports have been attributed to its
ports.

None.

## Answered

### Q36. Thirteen questions about filed bugs (2026-12-04)

- **Added:** 2026-12-04, by the orchestrator, from the bugs in `bugs/`
  that waited on the owner or had a fix needing his word. Asked one at a
  time on 2026-12-04; each answer is quoted as he chose it.
- **What, with each answer:**
  1. **The Show Alert trigger's disabled flag race**
     (`bugs/3-latent-alert-trigger-disabled-flag-crosses-threads-without-synchronization.md`).
     The fix's race test has not been run under the thread sanitizer, the
     only run in which it could be seen failing. Land the fix without that
     run? **Answer:** “Land it as is”. The bug file stays until the fix
     lands and deletes it; the acceptance is in decisions.md.
  2. **The cursor guide drawn above the text**
     (`bugs/2-wrong-behavior-cursor-guide-drawn-above-text-covers-the-block-cursor-only-in-the-gpu-renderer.md`).
     Should the cursor's cell show the block cursor untinted, as the
     legacy renderer draws it, or tinted by the guide, as the GPU renderer
     does? **Answer:** “Cursor untinted”. The GPU renderer changes; the
     bug stays open with the decision in its file.
  3. **The cursor outline setting**
     (`bugs/2-wrong-behavior-cursor-outline-setting-works-only-in-the-legacy-renderer.md`).
     Draw the outline in the GPU renderer, or fall back to the legacy
     renderer while it is on? **Answer:** “Leave it legacy-only”.
     Declined: the file is removed and the decision is in bugs.md.
  4. **The cursor guide and badge hidden under a block cursor fading over
     a kitty image**
     (`bugs/2-wrong-behavior-a-fading-block-cursor-over-a-kitty-image-hides-the-cursor-guide-and-badge.md`).
     Fix the guide only, take the clip-based option, or leave it?
     **Answer:** “Leave it”. Declined: the file is removed and the
     decision is in bugs.md.
  5. **The GPU block cursor fading over a kitty image drawn opaque in a
     transparent window**
     (`bugs/2-wrong-behavior-gpu-fading-block-cursor-over-a-kitty-image-is-opaque-in-a-transparent-window.md`).
     Fix it with a new blending mode and pipeline? **Answer:** “Leave it”.
     Declined: the file is removed and the decision is in bugs.md.
  6. **A cursor just right of a right margin taken for a pending wrap**
     (`bugs/2-wrong-behavior-cursor-just-right-of-a-right-margin-is-taken-for-a-pending-wrap.md`).
     Is a pending-wrap flag kept apart from the cursor position wanted?
     **Answer:** “Leave it”. Declined: the file is removed and the
     decision is in bugs.md.
  7. **An OSC string over 1 MiB**
     (`bugs/2-wrong-behavior-osc-over-1mib-prints-rest-as-text.md`). Queue
     the discarding parser state that skipping like xterm (his choice of
     2026-11-28) needs? **Answer:** “Leave it”: the truncate-and-print
     behavior stays and the work is not queued. Declined: the file is
     removed and the decision is in bugs.md.
  8. **Saving the screen before a repaint under ISO protection**
     (`bugs/2-wrong-behavior-saving-the-screen-before-a-repaint-erases-unprotected-text-and-leaves-kitty-images-by-folds.md`).
     Save the whole screen, protected text included, or not save at all?
     **Answer:** “Leave it”. The ISO half is declined and recorded in
     bugs.md; the file keeps only the kitty images left behind at a fold,
     which needed no decision, renamed
     `bugs/2-wrong-behavior-saving-the-screen-above-a-fold-leaves-kitty-images-behind.md`.
  9. **A color reset after a preset changed the separate light and dark
     colors setting**
     (`bugs/2-wrong-behavior-settings-light-dark-toggle-undone-by-later-color-reset.md`).
     What should the reset show? **Answer:** “Put the setting back”: once
     every color the preset changed that can be reset has been reset, the
     profile's separate colors setting is restored, so the session shows
     the profile's colors again. Stays open with the decision in its file.
  10. **The SetProfile escape sequence keeping the old profile's name**
     (`bugs/2-wrong-behavior-setprofile-escape-sequence-keeps-the-old-profiles-name.md`).
     Give an unrenamed session the new profile's name? **Answer:** “Keep
     the old name”. Declined: the file is removed and the decision is in
     bugs.md. The Change Profile key binding bug stays open.
  11. **The scroll wheel arrow key offer and the custom scroll strings**
     (`bugs/2-wrong-behavior-scroll-wheel-arrow-key-offer-and-custom-scroll-strings-never-work.md`).
     Restore the offer, make the strings work, or both? **Answer:**
     “Both”. Stays open with the decision in its file.
  12. **The session picker's help popover**
     (`bugs/2-wrong-behavior-session-picker-help-popover-never-appears.md`).
     Which test VM may be used to find the cause? **Answer:** “Hold on
     this. I'll let you know when a vm frees up”. It keeps a `Waiting on
     the owner` line until he says a VM is free.
  13. **The two fixes inside the reserved `sources/Settings/`**
     (`bugs/2-wrong-behavior-imported-triggers-are-not-saved.md`,
     `bugs/2-wrong-behavior-edit-session-use-selected-profile-keeps-old-overrides.md`). May they be fixed now? **Answer:** “Still reserved.
     Talk to claude code instance iterm2-alt5-09 using SendMessage to
     coordinate the fix; I don't care which one of you does it as long as
     you don't step on each other's work”. Both keep `Waiting on the owner`
     lines saying that the fix is being coordinated with that session
     (asked 2026-12-04, answer pending) and is not to be started without
     its agreement.
- **Not asked again:** the browser extensions bug keeps its `Waiting on
  the owner` line from his deferral of 2026-11-28.
- **Blocked:** item 12 until a VM is free; item 13 until the session
  reworking `sources/Settings/` agrees.
- **Answer:** 2026-12-04, as quoted under each item.

### Q33. Three questions from the bug folder (2026-11-27)

- **Added:** 2026-11-27, by the orchestrator, with the change that made
  `docs/swift-migration/bugs/`.
- **What:**
  1. **Bugs first by day too?** You said “Normally bug fixing should be
     part of the nightly job. Do bugs first, then ports.” The rules now
     say a day session takes the same order unless you ask for something
     else; that part is the migration's reading. Is it right?
  2. **DCH and ECH when a wrap is pending.** Right after a line is printed
     to the last column, the cursor sits past the right margin waiting to
     wrap. There `CSI P` (`-[VT100Grid deleteChars:startingAt:]`, which
     requires the cursor within the margins) and `CSI X` (the early return
     at the top of `-[VT100ScreenMutableState eraseCharactersAfterCursor:]`,
     near line 2059 of `VT100ScreenMutableState.m`) do nothing. xterm is
     believed, not verified, to act on the last column. Should iTerm2? No
     bug file is written until you answer.
  3. **May bug 1 be fixed although its file is reserved?**
     `bugs/1-crash-profile-preference-observer-traps-on-missing-profile.md`
     is a crash in `sources/Settings/iTermProfilePreferenceObserver.swift`,
     which is under the reserved prefix `sources/Settings/` while another
     agent reworks that directory. The fix is a few lines in the five
     accessors.
- **Blocked until answered:** bug 1 (it waits; the next bug is taken);
  nothing else.
- **Meanwhile:** day sessions fix bugs first, as at night; DCH and ECH stay
  as they are.
- **Answer:** 2026-11-27. 1, bugs first by day: “Night only”; the
  scheduled night session fixes bugs first, and by day a session does
  what the owner asks. 2, DCH and ECH: “Check xterm's code”, and after it
  was read, “File and fix to match xterm”; the bug file is
  `bugs/2-wrong-behavior-dch-and-ech-do-nothing-when-a-wrap-is-pending.md`.
  That file is gone: the bug was fixed for a wrap pending at the last column
  of the screen (EditingWithPendingWrapTests). A wrap pending at a right
  margin left of the last column was filed separately; on 2026-12-04 the
  owner chose to leave it (Q36 item 6), and it is recorded in bugs.md, “A
  cursor just right of a right margin is taken for a pending wrap”.
  3, bug 1: “Fix it now”; reserved.md names the one file excepted. The
  rules are recorded in decisions.md.

### R7. Duplicate selectors that belong to Apple, not to the unit

- **Added:** 2026-11-25, by the nightly orchestrator, with unit
  `NSLocale(iTerm)` (trivial path).
- **What:** phase0.md section 9 (“A snapshot marks each duplicate, and a
  comparison involving it fails”) and lifecycle.md section 3 (the trivial
  path: “`compare_runtime_snapshots.sh` passes”) make every category on a
  system class whose own method list has a duplicate unportable.
  `NSLocale`'s method list holds `-initWithCoder:` and `-encodeWithCoder:`
  twice: once with `image=Foundation` and once with no image recorded. The
  duplicates are Apple's, in every snapshot of the class, whatever iTerm2
  does: comparing the before snapshot with itself fails the same way.
  The `NSLocale(iTerm)` port left the snapshot byte-identical (`diff`
  exit 0). Its only method, `-commasAndPeriodsGoInsideQuotationMarks`, has
  `image=iTerm2.debug.dylib` in both.
- **Proposed:** a duplicate stops failing the comparison when two things
  hold: no implementation of the selector is in an iTerm2 image, and the
  same duplicate line is in both snapshots. Such a duplicate is listed as
  information. A duplicate with an implementation in an iTerm2 image, or
  one that appears or changes across the port, still fails. That is a
  change to phase0.md section 9, `compare_runtime_snapshots.sh` and
  `ModernTests/RuntimeSnapshotComparison.swift`, made in a `tool` commit
  through the loop.
- **Meanwhile:** the `NSLocale(iTerm)` port is parked. Its saved patch and
  its state are in claims.md. Apart from this comparison, it is done. Its
  one review had no blocking findings, and its one non-blocking finding was
  fixed. It passed the trivial path's gate: the build, and 164 targeted
  tests with 0 failures. If you agree, run the comparison again under the
  new rule, then commit the patch as it stands. Other categories on system
  classes with such duplicates will hit the same failure.
- **Answer:** 2026-11-25, to “may the comparison ignore a duplicate that is
  present identically in both snapshots and isn't in the unit's own
  code?”: “Yes, of course. It is absurd to stop on something like this,
  and it is absurd that it would take over an hour to port three lines of
  code.” Done in the `tool` commit `tool-defects-2026-11-25`
  (phase0.md section 9); the real `NSLocale` pair now passes.

### Q14. vm1 does not accept this Mac's ssh key
- **Added:** 2026-11-19.
- **What:** `tools/vm/qa.sh --host vm1 sh true` fails with
  `gnachman@192.168.64.3: Permission denied (publickey,password,keyboard-interactive)`.
  The VM answers and its host key matches `known_hosts`, but it rejects
  `~/.ssh/id_rsa` for the user `gnachman`, and the ssh agent holds no
  identities. In `~/.ssh/config`, `Host vm1` has no `User` line; `Host vm4`
  has the same address with `User qa` and `ProxyJump vmhost`. The agent did
  not try another user, alias or password.
- **Needed:** either add this Mac's public key to the account on vm1 that
  `qa.sh` should use, or correct the `vm1` entry in `~/.ssh/config`, so that
  `tools/vm/qa.sh --host vm1 sh true` works.
- **Blocks:** the stored-state corpus from older releases, and any hands-on
  QA on vm1.
- **Also found, for when it works:** `docs/vm-qa.md` and `tools/vm/qa.sh`
  assume a build made by `qa.sh build` and launched with `-suite qa`. For
  old release builds they have no way to launch a downloaded app, their
  process lookup and `clean` only know the `qa` suites, `launch` turns
  window restoration off, and there is no general way to copy files back.
  The corpus work needs a small extension of that tooling.
- **Answer:** 2026-11-19: the ssh configuration was wrong and is fixed.
  `tools/vm/qa.sh --host vm1 sh` works (macOS 27.0.1, arm64).

### R1. Additions to `phase0.md` section 9 and `lifecycle.md` section 2
- **Added:** 2026-11-18, from the runtime snapshot's author and its first
  reviewer.
- **Proposed:**
  - Say that a property can legitimately appear more than once in a class's
    property list (the `NSObject` protocol's properties repeat once per
    category that adopts a protocol derived from it), so repeated properties
    are duplicates only when their attributes differ. Method duplicates
    always are.
  - Say that direct members never appear in a snapshot.
  - Say that the before and after snapshots must come from the same
    architecture and build configuration.
  - Add ivars (name and type encoding) to what the snapshot records, because
    key-value coding and xib outlets can reach ivars that have no property.
    The tool is being extended to do this.
  - In `lifecycle.md` section 2, name a second source of duplicate
    selectors: a property declared in the class interface whose accessor is
    written only in a category, which makes the compiler synthesize a second
    one. `PTYTask` has this today (see Q8).
  - Describe what the snapshot now records beyond the original list: the
    language each class is defined in, the image of the class and of any
    method implemented elsewhere (including methods a system framework adds
    at run time), a header with architecture, build configuration and
    sanitizer variant, and property ownership labels that say `unrecorded`
    when the property's own attributes do not state it. Also the exception
    for `+load` in duplicate detection. Ivar ownership is not recorded yet;
    it was split into its own Phase 0 item.
  - Say that the snapshot lists ivars sorted by name, so a change in
    declaration order is not reported, although that order decides teardown
    order under ARC ([arc.md](arc.md)). The dealloc audit has to cover it.
  - Say that a snapshot records the process as it is when taken, including
    methods and classes that system frameworks add at run time, which is why
    the script runs it as the only test; and document the comparison's
    report format and exit codes (0 match, 1 difference or no verdict,
    2 error).
- **Meanwhile:** the tool does these things or is being changed to, except
  ivar ownership as noted; only the documents lag.
- **Answer:** 2026-11-19: yes. Errors in the documents can always be fixed
  without asking.

### R2. Corrections to `baseline.md`
- **Added:** 2026-11-18, from the inventory script's author. Not yet
  confirmed by review.
- **Proposed:** three figures were measured in ways that undercount or
  overcount, and the file should say how each is measured:
  - Retain and release sites in `PTYSession.m`: 489, not about 303. The
    earlier search missed nested sends such as
    `[[[Foo alloc] init] autorelease]`.
  - Files in the non-ARC target: 180 in scope, not 210. The 210 was every
    `.m` in the target, including other third-party and generated files.
  - Headers with two or fewer importers: 424 counting the bridging header as
    an importer, 455 not counting it. The earlier 448 did not count it.
- **Meanwhile:** agents use the script's figures, not the file's.
- **Answer:** 2026-11-19: yes. Errors in the documents can always be fixed
  without asking.

### R3. Corrections to `objcxx.md`
- **Added:** 2026-11-18, from the inventory script's author. Not yet
  confirmed by review.
- **Proposed:** the table says `iTermBackgroundColorRenderer.mm` uses no
  C++. It uses `iTerm2::PIUArray` and `static_cast`. Correct the row, and
  drop it as the example of a file that can simply be renamed to `.m`.
- **Meanwhile:** the inventory script classifies each `.mm` file itself and
  does not rely on the table.
- **Answer:** 2026-11-19: yes. Errors in the documents can always be fixed
  without asking.

### Q10. xcodebuild hangs on this machine (blocks everything that builds)
- **Added:** 2026-11-19, about 02:30.
- **What:** every `xcodebuild` command, even `xcodebuild -list`, hangs
  before printing anything. A sample shows it waiting in
  `DVTCoreDeviceLocator.startLocating()` on the CoreDevice service.
  `CoreDeviceService` (pid 5708 when checked, running for 35 days) appears
  to be stuck. It began mid-run: a full parallel suite passed 3,450 tests,
  then all ten test hosts went silent at once.
- **Likely remedy:** `killall CoreDeviceService` (launchd restarts it on
  demand), or a reboot. The orchestrator did not do this itself, because it
  is a service outside the repository that other sessions and a connected
  device may be using.
- **Blocks:** builds, the Xcode test suite, and the runtime snapshot tool,
  in every checkout on this machine. Python-only work is unaffected.
- **Resolved without an answer:** the machine rebooted on 2026-11-19 and
  `xcodebuild` has worked since. The question that remains is whether the
  orchestrator may run `killall CoreDeviceService` itself if this recurs.
- **Answer:** 2026-11-19: yes, the orchestrator may run
  `killall CoreDeviceService` if the hang recurs.

### Q4. Warnings as errors in every configuration
- **Added:** 2026-11-18
- **Needed:** treating warnings as errors is a build setting in only some
  configurations today. Decide whether to turn it on everywhere once the
  project-wide warning group is clean ([warnings.md](warnings.md)).
- **Blocks:** nothing yet. The gate treats warnings as errors regardless.
- **Answer:** 2026-11-19: yes, in every configuration, once the warning group is
  clean.

### Q9. Two existing tests failed once under the parallel suite
- **Added:** 2026-11-18, seen by the runtime snapshot's author.
- **What:** in one `tools/run_tests.expect -parallel` run,
  `AsyncFilterTemporaryLineTests.testOnCompleteCallback` and
  `PTYSessionEndedMessageTests.testShortOutputMovesToTheBottomOfTheScreen`
  failed. Both passed when run alone, and a second full parallel run
  passed. Neither is related to the migration work. That they are flaky
  under load is a guess; nobody has found the cause.
- **Needed:** whether you want these investigated now. The process forbids
  retrying a test until it passes and forbids disabling one.
- **Blocks:** nothing, but a gate run that hits one of them will fail and
  have to be looked at each time.
- **Meanwhile:** when a gate run fails only on one of these two, the
  orchestrator reruns that test alone, records the occurrence here, and
  does not treat a pass on the rerun as proof for anything else.
- **Occurrences:** 3 on 2026-11-18. In a second full run,
  `PTYSessionEndedMessageTests.testShortOutputMovesToTheBottomOfTheScreen`
  failed again together with
  `AsyncFilterStateMachineTests.testStateTransitionsWithPendingDeliveries`;
  all passed alone. In a third, with the machine heavily loaded by other
  builds, the stall detector killed the run inside
  `StatusPriorityPopoverLayoutTests`, which passed alone in 192 seconds.
- **Answer:** 2026-11-19: disable flaky tests and tell the owner, who will
  have another agent debug each flake. This replaces the rule that no test
  is disabled without the owner. To do: disable the three tests that have
  failed, list every disabled test in `bugs.md` with how it failed, and
  update [test-speed.md §3](test-speed.md) and
  [orchestration.md §10](orchestration.md).

### Q2. Time budget for the fast test tier
- **Added:** 2026-11-18
- **Needed:** the wall-clock limit for the tests the gate runs on every
  commit, including the build ([test-speed.md §3](test-speed.md)).
- **Blocks:** nothing until the fast tier exists.
- **Proposed:** set it after the Phase 0 measurement, at about the measured
  time plus a quarter.
- **Answer:** 2026-11-19: fine as proposed.

### Q1. Ceiling for a single test
- **Added:** 2026-11-18
- **Needed:** confirm or change the proposed limit of 10 seconds for any one
  test in any tier, above which the gate fails
  ([test-speed.md §2](test-speed.md)).
- **Blocks:** nothing. The slowest tests are being fixed regardless.
- **Answer:** 2026-11-19: 10 seconds is fine as the ceiling. Most tests
  should take under 1 second; treat that as the target for new tests and
  for the ones being fixed.

### Q3. How long a port soaks, and how often crash reports are checked
- **Added:** 2026-11-18
- **Needed:** the number of nightly builds a port must be in before its
  dependents are ported, per tier, and how often the orchestrator checks
  crash reports and beta assertion failures
  ([lifecycle.md §1](lifecycle.md), step 7).
- **Blocks:** porting anything that depends on a recent port.
- **Meanwhile:** units with no recently ported dependencies.
- **Proposed:** one nightly for the leaf tier; check reports at the start of
  every night.
- **Answer:** 2026-11-19: do not wait for nightly builds. Bug reports from
  nightly users are rare, so a soak tells little. Dependents may be ported
  without waiting. To do: remove the wait from
  [lifecycle.md §1](lifecycle.md) step 7 and [workflow.md §5](workflow.md),
  keeping the check of crash reports as something done when reports arrive.

### Q6. A VM for unattended QA
- **Added:** 2026-11-18
- **Needed:** `CLAUDE.md` says to ask which VM to use for hands-on QA. Name
  a VM that may be used without asking each time, or say that VM QA always
  waits for the morning.
- **Blocks:** closing any unit whose runtime check is VM QA (units with
  First Responder actions or many xib connections).
- **Meanwhile:** such units are taken up to that step and parked.
- **Answer:** 2026-11-19: vm1 is permanently assigned to the migration.
  Agents may use it without asking. It is not running; the owner starts it
  when asked, so ask when work that needs it is ready.

### Q7. Stored state from old releases
- **Added:** 2026-11-18
- **Needed:** real arrangements, restorable window state, keyed archives,
  profile JSON, and user defaults from several released versions, to build
  the persistence corpus ([stored-state.md](stored-state.md)). Agents cannot
  source these.
- **Blocks:** the end of Phase 0, and any unit that encodes or decodes
  stored state.
- **Meanwhile:** the rest of Phase 0.
- **Answer:** 2026-11-19: agents can produce the corpus themselves.
  - For the current version: run the app with `-suite` and drive it with
    AppleScript or the Python API to generate the data. On the owner's Mac
    do not use accessibility APIs (`CLAUDE.md`).
  - For older versions: `-suite` is a recent addition, so old releases
    cannot be isolated that way. Use the VMs and the QA process in
    `docs/vm-qa.md`. Downloading old release builds on the VMs is fine.

### R4. "Identical snapshots" cannot hold when a class changes language
- **Added:** 2026-11-18, from the second review of the runtime snapshot.
- **The problem:** [phase0.md §9](phase0.md) and
  [hidden-callers.md §1](hidden-callers.md) require the runtime snapshot to
  be identical before and after a port, apart from a short fixed list. That
  works while a class stays in Objective-C. When a whole class moves to
  Swift it cannot: the compiler orders property attributes differently,
  names backing ivars without the underscore, encodes some ivar types as
  unknown, and adds `-init`. A reviewer's test showed 13 differences for a
  semantically identical four-property class.
- **Proposed:** for a class that changes language, the rule becomes
  "identical in meaning": methods, type encodings, protocols, superclass and
  decoded property attributes must match exactly, and the systematic
  differences are classified by the tool and listed for the reviewer instead
  of failing. Anything the runtime cannot verify (weak versus unowned) is
  listed as needing a check against the source.
- **Meanwhile:** the tool refuses to give a verdict for a class that changed
  language. A new Phase 0 item builds the classified comparison. Incremental
  ports, where the class stays in Objective-C, are unaffected.
- **Also to state in the documents:** the tool can only snapshot the build
  configuration that the test scheme builds, so code that exists only in
  beta or release builds is not seen.
- **Answer:** 2026-11-19: agreed as proposed.

### R5. `unsafe_unretained` and `assign` object references have no allowed Swift form
- **Added:** 2026-11-18, from the second review of the runtime snapshot.
- **The gap:** [lifetimes.md](lifetimes.md) says an `assign` or
  `__unsafe_unretained` back-pointer becomes `weak` only as a deliberate,
  separate change. The lints ban `unowned` and `unowned(unsafe)`. So when a
  class with such a reference moves to Swift, the only faithful translation
  (`unowned(unsafe)`) is banned and the only allowed one (`weak`) changes
  behavior. There are about 35 `assign` object properties and 18
  `__unsafe_unretained` uses.
- **Proposed:** require the reference to be changed to `weak` in Objective-C,
  in its own `fix` commit with a lifetime test, before the class's state
  moves to Swift. `unowned` stays banned.
- **Related:** the runtime cannot tell Swift `weak` from `unowned` or
  `unowned(unsafe)`; all three look the same. The snapshot will say so
  instead of printing "weak", and the ban on `unowned` in migration files is
  what actually prevents the mistake.
- **Blocks:** nothing until a class with such a reference reaches its flip.
- **Answer:** 2026-11-19: agreed. Change each such reference to `weak` in
  Objective-C first, in its own commit with a test. The owner does not
  expect this to introduce bugs; the test is there for the one known
  difference, a reference read while its target is being deallocated.

### P1. `phase0-inventory-state` (the ivar and static table), parked at the cap
- **Added:** 2026-11-19.
- **Step reached:** fourth review, with blocking findings. Rounds one to
  three found 4, 6 and 4 blocking findings; each was fixed with a failing
  test first. The fourth found the four below. All are wrong answers on real
  classes, so the proposed rule in R6 also says to park.
- **Saved patch:** `tmp/parked/phase0-inventory-state-round4.patch`. It
  applies to the tree at the inventory core commit with
  `git apply --index`. It includes a small fix to the committed
  `inventory.py` (declaration lines in `parse_ivar_block` were off by one
  after `@public` and similar, for 182 ivars). `tmp/` is not committed, so
  the patch exists only on this machine.
- **Also set aside:** `phase0-inventory-verify`, which imports this module
  and has not been reviewed, at
  `tmp/parked/phase0-inventory-verify-unreviewed.patch`.
- **Outstanding findings.** No author has responded to them:
  1. A C array ivar passed by bare name is classified `read` although the
     callee writes through it. `iTermColorMap.m:372` and `:558` (`memmove`),
     `iTermMetalDriver.m:309` and `:353`. At least 4 ivars are reported
     read-only that are written. Proposed fix: a bare array name outside
     `sizeof` counts as `addr`.
  2. A protocol-qualified class type, `X<P> *`, is treated as a generic and
     the protocol's visibility is not checked. 3 rows, including
     `PTYTab._variablesScope`, are "degraded" where
     [objc-state.md §1](objc-state.md) says not imported.
  3. Block and function-pointer types are always "importable"; parameter
     and return types are not classified. 5 rows, for example
     `iTermURLActionFactory._completion`.
  4. The group explanation prints "(the cap was reached first)" when it was
     not. 9 files. The cause is one condition near line 1852.
- **What every review found sound:** the ivar list. It matched the built
  binary exactly across 947 classes, and declaration lines are right for
  7,592 of 7,594 rows.
- **The pattern:** each round fixed what was found, and the next reviewer
  found a different class of text-analysis gap in the use kinds, the
  importability verdict or the accessor verdict. The ivar list, statics and
  ARC-based ownership have not produced a finding since round one.
- **Options:**
  1. One more fix round and review. The four findings are small.
  2. Split: commit the ivar list, declaration sites, statics and ownership
     as one piece, and treat use kinds, importability and accessor verdicts
     as separate pieces, each reviewed alone.
  3. Take importability, inherited accessors and ownership from the runtime
     and the compiler in the verify step, and keep the text tool to what
     text can establish.
- **Meanwhile:** the orchestrator moved to Phase 0 items that do not need
  this table.
- **Answer:** 2026-11-19: discard the text version and rebuild the table as
  queries on the code database, with types and importability from the
  compiler.

### Q8. An existing duplicate selector in `PTYTask`
- **Added:** 2026-11-18, found by the runtime snapshot tool and confirmed by
  its reviewer.
- **What:** `PTYTask` has two `-processInfoPID` methods. `PTYTask.h` declares
  the property in the class interface, the getter is written only in the
  category in `sources/Tasks/PTYTask+ProcessInfo.m`, and the compiler also
  synthesizes a getter and an ivar in the main implementation. Which one
  runs is not defined. It is the only duplicate among the roughly 2,000 app
  classes.
- **Needed:** agreement to fix it in a `fix` commit (most likely by moving
  the property declaration into the category, or marking it `@dynamic`),
  after checking which implementation runs today.
- **Blocks:** any snapshot comparison involving `PTYTask`, which fails by
  design while a duplicate exists.
- **Meanwhile:** nothing depends on `PTYTask` yet.
- **Answer:** 2026-11-19: fine to fix, provided nothing breaks. Fixed the same day
  with `@dynamic` in `PTYTask.m`; the category's getter was the one running
  before, so callers see no change.

### Q13. Which other directories are in scope
- **Added:** 2026-11-19.
- **Decided:** the owner's code in `SignedArchive/` (39 Objective-C and C
  files and headers), `pidinfo/` (13) and `iTerm2SandboxedWorker/` (9) is
  to be migrated.
- **Assumed from the same rule, to confirm:** `ColorPicker/` (57 files),
  `SearchableComboListView/` (4), `BetterFontPicker/` (3) and
  `ShellLauncher/` (1). [README.md §2](README.md) lists them as in scope.
  Say if any of them should stay as they are.
- **Not included:** `Companion/` (3 vendored C files in an iOS app that is
  otherwise Swift), `tests/`, `Applescript Tests/`, `PerformanceTests/`.
- **Follow-up work:** `inventory.py` still defines scope as `sources/` and
  `ThirdParty/PSMTabBarControl`. Its scope list, counts and leaf ordering
  need a `tool` commit; see the checklist.
- **Answer:** 2026-11-19: yes, all four are in scope.

### R6. The four-round cap, and a deviation from it
- **Added:** 2026-11-19.
- **What happened:** the runtime snapshot tool (after ivar ownership was
  split out) had blocking findings in its fourth review. They were one
  one-line parser bug, the wording of the pass caveat, and two missing
  tests. [workflow.md §2](workflow.md) says to split or park at that point.
  No further split made sense, and parking would have stopped all of
  Phase 0, because every other item depends on this tool or the inventory.
  The orchestrator ran a fifth round instead. This is a deviation from the
  rule as written, recorded here so it is not silent.
- **Second occurrence, same night:** the inventory core (after its split)
  also had blocking findings in its fourth review. All three came from two
  recently added features, the transitive stored-state wrapper discovery
  and the Swift selector-site scan; the review confirmed everything else by
  its own scripts. The orchestrator asked a fresh author to replace the
  discovery with a simpler rule whose reasons can be checked, and will run a
  fifth review.
- **Proposed rule:** the cap stays at four, but the orchestrator may run
  further rounds while findings are converging, meaning each review has
  fewer or narrower blocking findings than the last and none of them is a
  wrong result on the real tree. Each extra round is recorded in the night's
  report. A review whose blocking findings are as broad as the previous
  one's still means split or park.
- **Also proposed, from the same experience:**
  - Authors run out of context after two or three rounds on a large item.
    Say in workflow.md that a fresh author taking over from a handback note
    is normal, and that an author who is near its limit stops and writes
    that note instead of starting a round.
  - Give reviewers the labeling guidance that worked: blocking means a wrong
    result or false statement on real code, a file or verdict that would
    mislead an agent, or a rule that matters with no test; leniency that
    only hand-edited input or a contrived class can reach is non-blocking.
  - Size Phase 0 items so that one author can finish in one context. The two
    tools started as single items and had to be split into six.
- **Answer:** 2026-11-19: continuing past four rounds was fine, and
  findings that are unlikely to occur in practice can be let slide. The
  rule is now in [workflow.md](workflow.md) sections 1 and 2. The other
  proposals in this entry (fresh authors from handback notes, labeling
  guidance for reviewers, sizing Phase 0 items) are followed in practice
  and are not yet written into the process files.

### Q11. Where Swift callers of Objective-C methods come from
- **Added:** 2026-11-19.
- **What:** the code database is built from the Clang AST, which does not
  contain Swift. To know which Swift code calls an Objective-C method, or
  names it with `#selector`, and what Swift can import from a bridged
  header, a second source is needed. The one that was measured to work is
  Xcode's index store, with `swift-synthesize-interface` for importability,
  and both are ruled out by the decision not to depend on Xcode's tooling.
- **Options:**
  1. `swiftc -dump-ast` or `-emit-symbol-graph` on the Swift sources, with
     the compile commands captured from the build. The compiler is still
     the one Xcode ships, but the interface is the compiler's own.
  2. An open-source Swift toolchain from swift.org at a pinned version,
     with SourceKit or `swift-syntax`. No Xcode at all, but a second
     toolchain to install, and it must be able to build against this SDK.
  3. `swift-syntax` alone, which parses without types. It finds calls by
     name but cannot say which declaration a call resolves to.
  4. Text search over Swift for selector base names, as the parked census
     does, kept as the stated limit.
- **Meanwhile:** the Objective-C side is being built first. Nothing is
  ported that has Swift callers until this is answered, or the dossier
  lists the Swift callers by reading.
- **Answer:** 2026-11-19: use the Swift compiler's own AST dump
  (option 1). The owner expects it to be the most complete. A spike
  confirms what it contains before the item is built.

Items the owner has answered and the orchestrator has not yet acted on.

None.
