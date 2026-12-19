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

1. **Enable the commit hooks in each checkout** (done by the owner in
   `~/git/iterm2-alt` on 2026-11-20, which covers its linked worktrees;
   `~/git/iterm2-alt11` and `~/git/iterm2` remain): run `make install-hooks`
   (it runs `git config core.hooksPath tools/git-hooks`). It is not
   enabled in `~/git/iterm2-alt`; check `~/git/iterm2-alt11` and the
   others. The nil-lock check in `tools/git-hooks/pre-commit` protects
   only checkouts where this has been run. Linked worktrees inherit it
   from their main checkout; fresh clones do not.
2. **The nil-lock line for `CLAUDE.md`**: added as written, with the
   owner's permission (2026-11-20).
3. **The stored-state corpus commit**: the owner looked and the files
   are fine (2026-11-20). Kept here for the record: look at the stored-state corpus commit (“Add a sanitized stored-state corpus and the tools that make and check it”) before
   pushing: it adds data.
4. **Set up the nightly clone** if the nightly start is to be used:
   `tools/swift_migration/nightly_clone.sh setup`, then accept Claude
   Code's workspace trust dialog in the clone once by hand. Nothing is
   installed until the launchd plist is installed by hand.
5. **`WebExtensionsFramework/.claude/settings.local.json`**: no longer
   tracked (the owner said it was committed by mistake, 2026-11-20). The
   file is still on disk and is still in the history.
6. **The website's dynamic profiles page**: corrected in
   `~/iterm2-website` (the current page and the 3.7 copy), with the
   owner's permission; not committed there. It now says errors appear in
   an alert and in the Script Console.
7. **Twelve Swift `#if DEBUG` blocks were left dormant** (commit
   "Change Swift #if DEBUG to #if ITERM_DEBUG where it is safe to
   enable"; Swift's `DEBUG` is set in no configuration, so these have
   never compiled). Each needs your decision:
   - the browser's debug autofill code no longer compiles
     (`iTermBrowserManager.swift:2062`,
     `iTermBrowserViewController.swift:1077`,
     `iTermBrowserToolbar.swift:49, 370, 470`):
     `safelyEvaluateJavaScript` changed signature;
   - `TokenExecutor.pause()` and `discardTokensFromPTY()` have queue
     assertions that fire in four tests and from app code on the main
     queue (`terminalSetColorTableEntryAtIndex` to
     `addUnmanagedPausedSideEffect` to `mutateColorMap` to
     `addPausedNoDelegateSideEffect` to `pause()`): a real threading
     violation, or a wrong assertion?
   - the `Unpauser` deinit assertion (`TokenExecutor.swift`, three linked
     sites) would turn the logged "Unpause in deinit!" into a crash;
   - `CompanionPairingController.swift:781` writes the pairing URL (the
     static key and pairing nonce) to a world-readable file in `/tmp`. If
     you want the automation hook, it should write mode 0600 to a
     per-user directory;
   - `iTermBrowserUserState.swift:59` sets the browser logger to debug,
     which sends page message bodies to the system log.
   Also `SearchEngine.swift:602` says `#if DEUG` (a typo; dead either
   way), and `ThirdParty/PSMTabBarControl/source/PSMTahoeTabStyle.swift:2331`
   has one `#if DEBUG` (a commented-out print) left alone because the
   tab bar is frozen.
   **Answered (2026-11-22):** “Dormant #if DEBUG: Delete them since they
   were never used”. Two had already gone before the answer: the pairing
   URL hook (removed at your request, commit “Remove the Companion pairing
   URL automation hook”) and the `discardTokensFromPTY()` assertion (made
   live under `ITERM_DEBUG`, commit “Make the discardTokensFromPTY queue
   assertion live; fix tests that skipped the join”). The other ten and
   the `#if DEUG` block are deleted (unit `dormant-debug-blocks`): the
   five browser debug autofill sites, including the “Debug Autofill
   Fields” menu item, which was inside one of them, so Q23 item 5 is moot;
   the `pause()` queue assertion; the three `Unpauser` sites; the browser
   logger verbosity; and the `fatalError()` under `#if DEUG`. The object
   code of the six files is unchanged apart from line number constants.
   The open question the `pause()` assertion stood for is kept in bugs.md.
   Still `#if DEBUG` in Swift: the PSMTahoeTabStyle print (frozen), one
   test in `ModernTests/TerminalWindowAutoLayoutFloorTests.swift`
   (ModernTests sets `DEBUG` in Development, so it compiles and runs),
   the `#if ITERM_DEBUG || DEBUG` around `TokenExecutor.assertQueue()`
   (live through `ITERM_DEBUG`), and fifteen sites in the Companion iOS
   app, whose Debug configuration sets `DEBUG`, so they are live there.
8. **Seven category methods collide with Apple's own methods of the same
   name** (found 2026-11-20 by comparing the app's categories with the
   methods the frameworks implement at run time on macOS 27.0). A
   category method with the same selector replaces or is replaced by the
   other for every instance in the process; which one wins depends on
   load order. Rename each with an `it_` prefix?
   **ANSWERED 2026-11-22**, in the owner's words: “Colliding category
   methods: rename to it_”. Done for the seven (unit
   `category-collisions`, kind `fix`): each is now `it_<name>`, with every
   caller changed, and
   `NSStringITermCategoryTests.testCollidingSelectorsAreNotImplementedOutsideTheSystem`
   fails if code outside the system's images implements one of the old
   selectors again. Before the rename the app's method won for the app's
   callers, so they see no change: every framework that implements these
   selectors and that the app links at launch (CoreHandwriting,
   libmecabra, AnnotationKit, CoreFoundation, PencilKit, PDFKit) is in
   the shared cache, and a category in an image outside it is attached
   after them and wins. A scratch program that links what the app links
   showed that, and showed that a framework loaded later with `dlopen`
   wins over the app's method from then on. Apple's frameworks now get
   their own methods back; libmecabra's `firstCharacter` returns an
   object where the app's returned a `UTF32Char`. A scan of every
   framework on macOS 27.0 found more implementers that the app does not
   load at launch: `-[NSArray objectPassingTest:]` in OpusFoundation and
   `-[NSImage CGImage]` in MediaPlayer, SiriUI, UXKit, GameCenterUICore
   and IMSharedUI. For the inputs tried, with all of them loaded together
   the winning one behaves like the app's; one of MediaPlayer's two differs
   (it returns the largest representation at 1x) and could have won had
   MediaPlayer been loaded alone, which the app never does. After the
   rename the app's callers get the app's method whatever is loaded. `it_lastComposedCharacter`
   has no caller: it could be deleted. Still open, below, are the milder
   five.
   - `-[NSString lastComposedCharacter]` (`NSStringITerm.m:1900`) against
     a category in the private CoreHandwriting framework, which AVKit,
     Quartz and QuickLookUI load. The two DIFFER: for a half-width
     katakana with a voiced mark Apple's returns both characters and
     iTerm2's splits off the mark. The app never calls its own.
   - `-[NSString firstCharacter]` (`NSStringITerm.m:2005`) against
     libmecabra.
   - `-[NSString stringByTrimmingLeadingWhitespace]` (`:1019`) and
     `-stringByTrimmingTrailingWhitespace` (`:1049`) against AnnotationKit.
   - `-[NSArray objectPassingTest:]` (`NSArray+iTerm.m:145`) and
     `-[NSMutableArray removeObjectsPassingTest:]` (`:761`) against
     private CoreFoundation methods, on every release back to macOS 13.
   - `-[NSImage CGImage]` (`NSImage+iTerm.m:738`) against PencilKit.
   Milder, colliding only with private subclasses: `+[NSObject
   object:isEqualToObject:]`, `-[NSObject performBlock:afterDelay:]`,
   `+[NSView animateWithDuration:animations:completion:]`, `-[NSView
   insertSubview:atIndex:]`, `-[NSView snapshot]` (the last against
   `NSRemoteView`, `SCNView` and `SKView`). Swift `@objc` extensions on
   framework classes were not scanned yet.
   **ANSWERED 2026-11-22: “I don't want to rename those”, then “Actually, rename the NSView ones”.** The three `NSView` methods are renamed to `it_`; the two `NSObject` methods keep their names (the earlier answer covered the seven). Done in unit `category-collisions-nsview`, with
   `SessionView`'s override of `-insertSubview:atIndex:`. Views no longer
   answer the three old selectors, so the frameworks were searched for
   anything that sends them to a view or tests a view for them: all 85
   system libraries the app links were loaded (982 images) and their code
   scanned. None does. The one sender of `insertSubview:atIndex:` is a
   SwiftUICore helper reached only on SwiftUI's UIKit path; AppKit's send
   of `animateWithDuration:animations:completion:` goes to its own
   `_NSUIAnimator`; every `snapshot` send goes to a data source, a layout
   or a model object (one site is attributed by its surroundings, not by
   name). Not covered: images loaded later on demand (input methods,
   Services, accessibility bundles). The scan
   of every framework found that three of these also collide on `NSView`
   itself, in frameworks the app does not load at launch: `+animateWithDuration:animations:completion:`
   in GameCenterUICore, `-insertSubview:atIndex:` in UXKit and
   GameCenterUICore, `-snapshot` in OpusFoundation. If one of those is
   ever loaded, its method replaces the app's for the app's callers too.
   What a rename would touch, from the code database (499 of its units
   were stale, so the counts may be off by a few), with no caller in
   `ThirdParty/` (the tab bar included), in xibs, or in strings:
   - `+[NSObject object:isEqualToObject:]`: 91 Objective-C sends in 44
     files plus 2 Swift calls (`SortedArray.swift`,
     `iTermProfilePreferenceObserver.swift`). Mechanical.
   - `-[NSObject performBlock:afterDelay:]`: no caller at all (only the
     example in the header comment). Could be deleted instead.
   - `+[NSView animateWithDuration:animations:completion:]`: 11
     Objective-C sends in 8 files (one in `NSView+iTerm.m` itself) and 1
     Swift call (`CommandInfoViewController.swift`).
   - `-[NSView insertSubview:atIndex:]`: 19 Objective-C sends in 9 files
     and 2 Swift calls (`PortholeContainerView.swift`); `SessionView`
     overrides it and calls `super`, so its override is renamed with it.
   - `-[NSView snapshot]`: 6 sends bind to it (`NSColor+iTerm.m`,
     `iTermStatusBarSetupDestinationCollectionViewController.m`,
     `iTermStatusBarSetupViewController.m`, `PseudoTerminal.m`, and two
     on a `SessionView` in `PTYSession.m`). `-[PTYSession snapshot]` and
     `-[iTermTemporaryDoubleBufferedGridController snapshot]` are other
     classes' methods of the same name and stay.
9. **`TaskIOMonitorCharacterizationTests.testStress` failed once** in a
   parallel full-suite run at a load average over 100, and passed when
   its class was rerun alone. Not disabled yet; if it fails again it
   will be disabled and logged in bugs.md per your rule for flaky tests.
10. **Review and push.** `git log origin/master..master` lists what is
   local.
11. **Check by hand: clicking a web page notification when several are
   stacked** (added 2026-12-03). The fix “Reveal the session and run the
   page's handler when a web notification is clicked” was checked
   hands-on with a single banner only. Not checked: clicking one of
   several notifications stacked in Notification Center, from one page
   and from pages in different browser sessions, to see that the right
   session is revealed and the right page's handler runs. The bug by
   which notifications from different sessions, frames and page loads
   shared identifiers and replaced each other was fixed on 2026-12-03
   (test:
   `testWebPageNotificationsFromDifferentSessionsAndPageLoadsHaveDistinctIdentifiers`
   in `iTermNotificationControllerClickTests`). The iframe bug was fixed
   on 2026-12-05 (tests: `WebNotificationFrameTests`): an iframe with the
   page's origin gets its permission answer and may post, a cross-origin
   iframe is refused, and a click runs the posting frame's handler. The
   banners a page posted are removed from Notification Center when its
   main frame commits a navigation, when its web view is torn down, and
   when the app quits normally. A user clearing a banner is not reported
   to the page, by your decision of 2026-12-05 (decisions.md). Nothing is
   blocked meanwhile; it needs a test VM of your choosing.

## Needs a decision

### Q54. iTermStatusBarMemoryUtilizationComponent: a Swift subclass of a lightweight generic class is hidden from Objective-C (2026-12-19)

- **Added:** 2026-12-19, by the night's orchestrator.
- **What:** the port of `iTermStatusBarMemoryUtilizationComponent` is authored and its own tests pass, but it is not reviewed or landed. Its grandparent `iTermStatusBarGraphicComponent<T>` is a lightweight generic, so Swift gives the new class generic ancestry: the generated `iTerm2SharedARC-Swift.h` leaves it out and the object file defines no `_OBJC_CLASS_$_` symbol, though the class is still registered under its name. `[iTermStatusBarMemoryUtilizationComponent class]` in `-[iTermStatusBarSetupViewController loadElements]` no longer compiles, so the patch changes that line to `NSClassFromString(@"iTermStatusBarMemoryUtilizationComponent")`.
- **Choices:** keep the by-name lookup (the class name is already persisted by name; a reflective-sites.md entry would be added), or defer this unit and the other sparkline and graphic component subclasses until the generic is removed from `iTermStatusBarGraphicComponent`.
- **Where:** `tmp/resume/iTermStatusBarMemoryUtilizationComponent.patch` in the nightly clone, with its evidence in `tmp/night1218c/memutil-evidence/` and message in `tmp/iTermStatusBarMemoryUtilizationComponent-port.msg`. The patch also adds a traps.md entry describing this.
- **Blocked:** this unit, and any port of another `iTermStatusBarGraphicComponent` subclass named from Objective-C.

### Q53. A thread report outside the baseline in the closing checks of the night of 2026-12-16 (2026-12-17)

- **Added:** 2026-12-17, by the day's orchestrator.
- **What:** the thread run reported one data race, once, in
  `TabBarOrderWindowTests.testASectionHeadingShowsTheFullPathAsItsToolTip`:
  the main thread read `iTermProcessInfo.parent` (walking a foreground
  job's ancestors from `-[PTYSession setCurrentForegroundJobProcessInfo:]`)
  and the process cache's queue later released the last reference to the
  same object and freed it (`-[iTermProcessMonitor setProcessInfo:]`). No
  test failed. The other closing checks passed.
- **The orchestrator's reading:** not from the night's commits (none
  touches the file, and the thread run of 2026-12-15 passed) and probably
  benign: the read ended before the free, which reference counting orders
  and the sanitizer does not see. Not yet confirmed by reading the code end
  to end.
- **What is needed:** nothing now. Say so if you want it fixed in the code
  or accepted in the thread baseline; by the rule (decisions.md, 2026-12-10)
  nothing is added to the baseline meanwhile.
- **Blocked:** the night's units stay *landed, closing checks pending*
  until a thread run passes.
- **Meanwhile:** the next closing checks run the thread run again.
- **Seen again (2026-12-18):** the closing checks of the night of 2026-12-18
  reported the same race once more, in the same test: the
  `@objc iTermProcessInfo.__ivar_destroyer` against
  `iTermProcessInfo.parent.getter`. No test failed and the other checks
  passed. The object's `parent` became a strong reference in your commit
  “Retain foreground-job ancestors via strong parent links”, so
  the destroyer now releases it; no migration unit touches the file. It
  now recurs, so a thread run is unlikely to pass until you decide.

### Q52. Look for interference between two shell-integration installer test classes? (2026-12-14)

- **Added:** 2026-12-14, by the day's orchestrator.
- **What is needed:** a yes or no: should an agent look for interference
  between `ShellIntegrationOfflineTcshFromZshDeferredCompletionInstallerTests`
  and `ShellIntegrationOfflineTcshFromZshInstallerTests` when they run in
  parallel?
- **Why:** in a gate's whole suite one test of each ended with its test
  host at the same instant, at 0.000 seconds and with no crash report;
  both classes passed alone and the rerun passed. Both drive tcsh-from-zsh
  installers at the same time. bugs.md (“Two shell-integration installer
  test hosts ended at the same moment”) has the details.
- **Blocked:** nothing.
- **Meanwhile:** a whole suite that fails this way is run again; no test
  is disabled.

### Q37. Questions left by the day's bug fixes (2026-12-05)

- **Added:** 2026-12-05, by the orchestrator's housekeeping after the day
  lanes stopped; items 7 to 9 added on 2026-12-05 with the answers to
  items 1 to 5. The code stays as it is for every open item until you
  answer.
- **What:**
  1. **Two test failures inherited from origin.** Answered on
     2026-12-05, “You can fix the inherited test failures”, and recorded
     in decisions.md. Both were fixed that day, and the whole suite has
     passed with no failures since.
  2. **Cross-origin iframes and notification permission.** Answered on
     2026-12-05, “Keep refusing”, and recorded in decisions.md.
  3. **The HDR cursor's bold rule ignores the cell's background.**
     Answered on 2026-12-05, “Leave it”, and recorded in decisions.md.
  4. **Open Quickly ranks initials below substrings.** Answered on
     2026-12-05, “Keep the new ordering”, and recorded in decisions.md.
  5. **HDR text under a block cursor fading over a kitty image.**
     Answered on 2026-12-05, “accept the difference”, and recorded in
     decisions.md; its bug file is removed.
  6. **Stacking of kitty Unicode placeholder images.** Answered on
     2026-12-05 and recorded in decisions.md: both renderers draw
     placeholder images with the images under the text, and they are not
     sorted among direct placements at z -1 as kitty sorts them. Its bug
     file was removed the same day. Nothing is left to decide.
  7. **The retrospective log sites under `sources/Settings/`.** The
     `RLog` call sites there that put private text into the always-on log
     are not redacted yet, because the directory is reserved for the
     Settings rework
     (`bugs/2-wrong-behavior-paths-and-other-private-text-go-to-the-always-on-retrospective-log.md`
     lists them). The most frequently hit is the computed login command,
     which includes the account name, in `ITAddressBookMgr.m`, logged on
     ordinary session launches. Answered 2026-12-06: the session doing
     the Settings rework was asked to redact that one line; the rest wait
     for the rework. That rework has landed and you ended the reservation
     on 2026-12-12. The remaining sites were redacted on the night of
     2026-12-13 (“Keep commands, names and file contents out of the
     retrospective log in Settings”). The two settings controls that
     still log the expression they are bound to stay as they are, by your
     answer of 2026-12-13: “Not all settings are confidential. Use
     judgment when it comes to deciding what can be logged.” Recorded in
     decisions.md and README.md §7. Nothing is left to decide.
  8. **The 1Password `op signin` error output (the orchestrator's
     decision, which you may override).** What `op signin` writes to its
     standard error is redacted in the always-on log, although errors
     otherwise keep their full text there by your answer of 2026-12-05.
     Answered 2026-12-06: keep the redaction.
  9. **The HDR block cursor over bold colored text.** Fixed on
     2026-12-07 and its bug file removed. Not seen by eye: on an HDR
     display, with the HDR cursor and Smooth Blink on and a red custom
     Bold color, the letter under a fading block cursor should fade
     between its own color and the cursor's text color in both
     renderers, without turning reddish or jumping.
- **Blocked:** nothing. Items 1 to 8 are answered; item 9 keeps
  its current behavior until you say otherwise. Also on 2026-12-06 you
  allowed `.claude/agents/migration-reviewer.md` to carry the two rules
  for which bugs to report.
- **Meanwhile:** the redaction of item 8 stays; the bug of item 9 is
  taken by a night in the folder's order.

### Q35. Kitty graphics after the rework to match kitty 0.51.1, and three other items (2026-12-02)

- **Added:** 2026-12-02, by the orchestrator's housekeeping after the eight
  kitty graphics commits on master (the first is “Fix kitty graphics
  crash, hangs and memory growth from image lifetimes”). Each question
  gives the choice now in the code; the code stays as it is until you
  answer. The model adopted is in decisions.md. Items 13, 15 and 16 are
  not about kitty graphics; they are here so that the night's other loose
  ends are in one place.
- **What:**
  1. **ED 2 and RIS on the main screen.** For both, kitty deletes every
     image that reaches the screen. iTerm2 moves the screen's text into the
     scrollback first, and now deletes the images afterwards, so those that moved with the
     text stay with it (`placementsFollowErasedTextIntoHistory = true` in
     `KittyImageController.swift`; false would delete them first, as
     kitty). Keep?
  2. **CSI 3 J and Edit > Clear Scrollback Buffer.** kitty's ED 3 also
     erases the screen and deletes every image. iTerm2 erases only the
     scrollback (your decision of 2026-12-01), and now keeps the images on
     the screen on their text (`clearingScrollbackKeepsOnScreenPlacements
     = true`; false would delete every image, as kitty). Keep?
  3. **One reply for every `t=f` failure.** iTerm2 answers every failure
     of a file transmission `EBADF:Failed to read image file`, including a
     file that was read but is not an image
     (`fileMediumAnswersEveryFailureAlike = true`); kitty answers such data
     with the decoder's reply, such as `EBADPNG:Not a PNG file`, which tells
     a remote program what kind of data a local file holds. Keep the single
     reply?
  4. **`t=t` and `t=s` over the data budget.** These used to be refused;
     they are now read up to a bound, as in kitty (a `t=f` file over the
     budget is still refused). Confirm, or restore the refusal?
  5. **`t=t` outside the temporary directories.** iTerm2 reads a
     temporary file only from `/tmp` or the temporary directory and only
     when its path contains `tty-graphics-protocol`. kitty reads it
     anywhere and only deletes it under those conditions. Keep the
     restriction?
  6. **Two limits across the alternate screen**
     (both fixed; the bug file was removed on 2026-12-05):
     alternate-screen images in the scrollback vanished after leaving the
     alternate screen (fixed 2026-12-03, tested by
     KittyScreenStateTests/testAlternateScreenImagesInTheScrollbackAreDrawnAfterLeavingIt),
     and the hidden screen's placeholder images in the scrollback are
     looked up in the shown screen's store (fixed 2026-12-04, tested by
     KittyPlaceholderTests). Nothing is left to decide.
  7. **Animation replies (`a=f`, `a=c` on an image that exists).**
     Replaces Q34 item 1. iTerm2 sends nothing; kitty replies OK, which here
     would claim a frame was loaded. Recommended: reply
     `EINVAL:Animation is not supported`, so that a waiting program falls
     back. Error, OK, or silence?
  8. **Feature queries (`e=`) and the indexed formats `f=8` and `f=16`.**
     Replaces Q34 item 2. Fixed (the owner, 2026-12-02: “Build both”):
     feature queries are answered from a table of supported keys and the
     indexed formats are loaded and recolored when the palette changes, as
     in kitty, tested by KittyFeatureQueryTests, KittyFeatureTableTests,
     KittyIndexedColorTests and KittyIndexedColorScreenTests.
  9. **CSI 14 t and CSI 16 t report points.** kitty reports device
     pixels, the same as `TIOCGWINSZ`, and so does iTerm2's `TIOCGWINSZ`;
     iTerm2's CSI 14 t and 16 t report points, deliberately (a comment in
     `VT100Terminal.m` says so). A program that sizes an image from CSI 16 t
     on a Retina display makes it half the intended size. Keep points?
  10. **z order in a real kitty window.** kitty 0.51.1 cannot open a window
     on vm1 (no accelerated OpenGL), so z 0 over text, negative z over
     colored cells, equal-z ordering and `c` with `r` stretching were
     compared with kitty's layer list and shader source only, not with
     pixels. Could you look at them in kitty on a real Mac, or provide a
     machine where kitty can open a window?
  11. **Placeholder images: exact z -1 ordering and anchors above the
     visible area.** The z order was answered on 2026-12-05 (decisions.md:
     placeholder images stay unsorted among direct placements). The
     anchors of placements relative to placeholder cells that scrolled out
     of view were dropped the same day as out of reach of real programs,
     and the bug file was removed. Nothing is left to decide.
  12. **APC over the length limit.** You decided on 2026-11-28 to skip an
     over-long OSC or APC to its terminator, like xterm. An APC over 1 MiB
     is now dropped and the rest printed as text, which is what kitty does
     past its own 256 KiB limit (seen in kitty); kitty applies that limit
     only while the terminator has not yet arrived, and accepts a longer
     code whose terminator it has already read. Keep kitty's behavior for
     APC and skip only OSC, or skip both?
  13. **The IntRange release note overclaims.** The note for “Fix IntRange
     subtraction of an inner range returning pieces that overlap it”
     (already pushed) says a tmux window could be sized one row or column
     too small; that was modelled, not seen in the app. Proposal: remove
     the note in a new commit. Yes?
  14. **For your information, security:** a `t=f` transmission lets a
     program, perhaps on a remote host, learn whether a readable file
     exists outside the deny list and a lower bound on its size (raw data
     of a chosen size succeeds or fails), and a `t=s` transmission unlinks
     any shared memory object of the user's that it names, once opened.
     kitty does both the same way. No change proposed.
  15. **For your information, a flaky test:**
     `FramerFlowLedgerTests.testABackgroundSessionCountsWhatItRunsWhileAnotherIsBusy`
     failed twice more in whole-suite runs under load on 2026-12-02 (about
     5.1 s against its 5-second wall-clock deadline; bugs.md, “Two timing
     tests failed once each”). It has NOT been disabled yet. test-speed.md
     section 3 calls for disabling it (the orchestrator's step) and for
     another agent to debug it; the fix is to wait on a condition instead
     of a deadline.
  16. **To confirm with a clean build:** Swift concurrency warnings were
     reported at `sources/Companion/CompanionMainThreadMonitor.swift:120`
     (the default `runOnMain` closure that calls `DispatchQueue.main.async`)
     and `sources/Companion/CompanionWizardWindowController.swift:606` (the
     `runModalAsync` completion that calls `self?.close()`). Reading the
     code does not show a plain cause; no build was run for this.
  17. **Not confirmed:** restoring a session that was in the alternate
     screen sets the current grid without telling the kitty image stores
     which screen is hidden. No placements are restored, so no effect was
     found; noted in case session restoration of kitty images is added.
  18. **Three deviations from kitty chosen by the orchestrator, not by
     you** (decisions.md), during the screen-state fix of 2026-12-01. Keep
     each, or follow kitty?
     - A scroll of a region at the top of the screen whose lines go into
       the scrollback keeps an image whole in the scrollback with its text.
       kitty clips the image at the region's top and leaves images in its
       history at their screen rows.
     - A whole-screen scroll of the alternate screen with no scrollback
       clips an image at the screen's top. kitty does not clip it (it has
       nothing above the alternate screen); iTerm2 shows the scrollback
       there.
     - Leaving the alternate screen with mode 1047 clears the alternate
       screen's images along with its text. kitty keeps both the text and
       the images.
- **Blocked:** nothing; every item has a provisional choice or is
  information.
- **Meanwhile:** the bug files for items 6, 7, 8 and 11 stay in `bugs/`;
  items 7 and 8 carry `Waiting on the owner` lines.
- **Answer:** 2026-12-02, asked one item at a time.
  1, 2, 3, 5: keep. 4: confirmed. 6 and 11: leave them in the bug
  folder's order. 7: reply with an error (done, “Refuse kitty graphics
  animation frames with an error reply”). 8: “Build both” (done, “Answer
  kitty graphics feature queries” and “Show kitty graphics images in the
  indexed color formats”; indexed images follow later palette changes, as
  in kitty). 9: keep points. 10: “You can run kitty locally on this
  machine”; done that day in a separate kitty window: z order, the order
  of images with equal z and `c` with `r` stretching all matched. 12: “If
  we need longer codes to properly support kitty's image protocol we
  should bump the limit up. Then, APC as kitty, skip OSC”; no bump is
  needed (kitty's own limit is 256 KiB and a chunk is at most 4096
  bytes), and skipping an over-long OSC to its terminator stays filed in
  `bugs/`. Later, on 2026-12-04, he chose to leave the OSC side as it is
  (Q36 item 7): the bug file is removed and the decision is in bugs.md.
  13: remove the note (done). 15: fix it now; it was a real bug, an
  uncounted batch when token execution paused, fixed in “Count a batch
  of output that finishes just as token execution pauses”. 18: keep all
  three. 14, 16 and 17 were information.

### Q34. Kitty graphics, the reserved Settings code, and a slower decoder (2026-12-01)

- **Added:** 2026-12-01, by the orchestrator, after the kitty graphics
  fixes.
- **What:**
  1. **Animation commands for an image that exists (`a=f`, `a=c`).**
     iTerm2 does not implement animation and sends no reply. kitty replies
     OK, which here would claim a frame was loaded. Reply
     `EINVAL:Animation is not supported` (a reply kitty never sends, so a
     waiting program falls back), or stay silent? *Moved to Q35 item 7.*
  2. **Feature queries (`e=`).** A truthful answer needs a table of the
     keys and values iTerm2 supports for each action, kept in step with
     the controller by tests. Build it? *Moved to Q35 item 8.*
  3. **A chunk whose `i=` differs from the transmission in progress.**
     kitty appends it; iTerm2 abandons the stale transmission so that an
     interrupted program does not swallow the next program's image. Kept
     as it is unless you say otherwise. *Overtaken: master's “Read kitty graphics commands and
     answer failures as kitty does” (2026-12-02) follows kitty, so any
     direct transmission during an upload is its next chunk.*
  4. **Two fixes inside `sources/Settings/`**, which is reserved: Edit
     Session > Use Selected Profile keeps old overrides, and triggers
     imported by opening a `.it2triggers` file are not saved. You
     reproduced both on 2026-12-01. May they be fixed there now?
  5. **The relative placement chain with no depth limit**
     (`bugs/1-crash-kitty-graphics-relative-placement-chains-have-no-depth-limit.md`,
     read, not run). kitty caps the chain at 8. Fix now? *Done on
     master on 2026-12-02 in “Fix kitty graphics crash, hangs and memory
     growth from image lifetimes”, which refuses a chain deeper than 8
     with kitty's ETOODEEP; the night's own fix for it was dropped when
     the night was integrated, and the bug file is removed.*
  6. **The kitty base64 decoder is about twice as slow as Foundation's**
     (15.8 ms against 7.5 ms for a 24 MiB image, measured by a reviewer).
     The plan is a follow-up commit that speeds it up.
- **Blocked:** item 4 (items 1 and 2 moved to Q35). Nothing else.
- **Meanwhile:** the bug files carry `Waiting on the owner` lines for 4,
  and for 1 and 2 under Q35.
- **Answer:** item 4 was answered on 2026-12-04 in Q36 item 13: the
  prefix is still reserved, and the two fixes are to be coordinated with
  the session reworking `sources/Settings/`. On 2026-12-12 you ended the
  reservation (decisions.md), so neither fix waits on that session any
  more; a fix is made in both settings windows (reserved.md). Neither bug
  has a file in `bugs/`, and whether either still exists was not checked
  on 2026-12-12.

### Q32. Choices the migration made in the lighter process (2026-11-24)

- **ANSWERED 2026-11-24.** Item 3: “Bring it back for light and full”: the
  whole suite gates every code commit on the light and full paths again;
  trivial units have none. The parallel lanes question: “allow it” (at
  night). Everything else: “keep them as is”.

- **Added:** 2026-11-24, by the orchestrator, with unit `trivial-path`.
- **What:** you agreed to four changes (“Yes, do that”): a trivial path
  chosen by size, closing checks once per session, a dossier cap, and
  batching. Writing them down needed choices you did not state. They are in
  force as written until you change one:
  1. **The size threshold is 50 lines** of method and function bodies,
     counted by the compiler, with no stored state, locks, queues, timers,
     C pointers, C++, retained Core Foundation results, `+load`,
     `+initialize`, associated objects, swizzling or `-dealloc`. On the
     tree of 2026-11-24 that is 24 units of 780 (72 light, 684 full).
  2. **Still full whatever the size:** hot paths, anything that stores or
     archives data (Core Data included), and a class with an Objective-C
     subclass outside the unit.
  3. **No whole suite per commit on any path.** You decided that the
     sanitizer suites, the Intel build and the lints run once per session.
     The migration also dropped the plain whole-suite run that used to
     gate every commit on the light and full paths, so between a commit
     and the session's closing checks the tree is gated by the build and
     the unit's own tests only. A unit is not done until the closing
     checks pass; until then it is listed as “landed, closing checks
     pending”. Say if you want the per-commit whole suite back for the
     light and full paths (about nine minutes each).
  4. **Dossier caps:** none for trivial, 60 lines for light, and for full
     one line per line of implementation, at least 100 and at most 600.
  5. **Closing checks start 75 minutes before the session's stop time.**
  6. **A night prefers a batch of trivial units, smallest first,** with no
     limit on the batch but the clock.
  7. **A unit named in the AppleScript definition** gets a real `osascript`
     comparison before and after, against the build under test addressed by
     its full path. The night session may not run `osascript`, so such a
     unit stays pending until the orchestrator runs the comparison by day.
- **Also open:** may trivial units be written in parallel lanes, with
  commits landing one at a time, as the light path already allows?
- **Meanwhile:** all of the above is in force as written.

### Q30. Test hosts run with window animations off (2026-11-24)

- **ANSWERED 2026-11-24:** “confirm both” (the rule and the exception). On
  the three app questions: the locked-screen thread question, “leave it”;
  the two waits with no deadline, “I wouldn't change it”.

- **Added:** 2026-11-24, by the orchestrator.
- **What:** the test plans now launch every test host with
  `-NSAutomaticWindowAnimationsEnabled NO`. Stall reports taken with the
  screen locked showed test hosts with 80 threads parked in AppKit's window
  open and close animation, which is the dispatch pool's limit; after that
  background work stops in the host and tests that wait with no deadline
  hang. test-speed.md section 4 has the account.
- **Needed, when convenient:** your confirmation of two things the
  migration wrote into test-speed.md section 4 on its own: the rule “tests
  must not depend on display frames arriving”, and one exception to the rule
  against real-time waits in migration tests:
  `TestHostWindowAnimationTests.testOpeningAndClosingWindowsStartsNoBlockingAnimation`
  runs the run loop for up to 0.15 seconds twice, because AppKit starts the
  animation only when the run loop runs. It passes regardless of timing; only
  its failing direction could be missed on a very slow machine.
- **Also for you, no hurry:** bugs.md records three questions about the app
  itself that this raised: the sandboxed image decoder's synchronous call
  and the command runner's blocking run both wait forever for a callback,
  and the app may park one thread for each window opened or closed while
  the screen is locked.
- **Meanwhile:** both are in force as proposed.

### Q29. The new tab bar window tests fail in the whole suite (2026-11-24)

- **Added:** 2026-11-24, by the one-unit night.
- **What:** `TabBarSearchWindowTests` (66 of 90) and
  `TabBarOrderWindowTests` (33 of 36) failed in the night's whole-suite
  run, on a tree whose only change from `4cb83604f` was Python. Run alone,
  the last nine `TabBarSearchWindowTests` in alphabetical order time out in
  their 5-second “titles shown” wait. They arrived with the tab bar commits
  of the evening of 2026-11-23. bugs.md has the details.
- **Needed:** your word on whether another agent should fix them (they look
  like something accumulating in the test host, which the test-speed rules
  call a defect), and until then, confirmation that the gate may judge a
  commit by the failures it adds to these.
- **Meanwhile:** the night's gate runs treated them as failures already in
  the tree (orchestration.md section 1, step 4.5) and committed only what
  added no failure. Not disabled: they fail consistently, so they are not
  flaky by test-speed.md section 3.
- **Update, 2026-11-24, by day:** the cause appears to be the locked screen,
  not the tests: the same tree passed 36 of 36 and 90 of 90 by day with the
  screen unlocked, and the night's hosts were at the limit of 80 threads
  parked in AppKit's window animation (Q30). With animations off in test
  hosts these should pass at night too; the next locked run will show. No
  answer is needed unless they still fail.

### Q28. Nullability baseline entries that stay after the triage of 2026-11-23

- **Added:** 2026-11-23, by units `nullability-baseline-annotate` and
  `nullability-baseline-guards` (nullability-triage.md section 11).
- **What:** of the baseline's 69 entries, 45 are fixed (annotations made
  nullable, guards that keep today's result) and verified gone under the
  sanitizer; 24 stay. Three kinds need your word:
  1. **Test-only claims (7 entries).** A test passes nil to a parameter
     the app never passes nil to (verdict `test-only`, which keeps the
     claim): `-addClientOriginatedRPC:`, `iTermTmuxOptionMonitor`'s
     gateway, `-[SessionView takeStatusBarViewFrom:]` and
     `-takeFindDriverFrom:delegate:`, the paste indicator's view and
     `-showDropDownInView:`, `iTermPathCleaner`'s path, and the scope of
     `-tmuxSplitWindowCommand:...` (verdict `unclear`). Each implementation
     but the two `SessionView` ones tolerates nil. The entries stay in the
     baseline for as long as the tests do this. Options: (a) leave them;
     (b) change the tests to pass a value (no test is weakened, but each
     loses its nil case); (c) make the tolerant ones nullable, which is a
     claim the app does not need yet.
  2. **`VT100SavedColorsSlot`'s four colors (4 entries).** nil colors reach
     a non-optional Swift `NSColor` and are stored in `CodableColor`;
     making them optional means choosing what a slot saves for a missing
     color (bugs.md, “nil reaches non-optional Swift parameters from
     Objective-C”). Proposed: settle whether any app screen can lack those
     colors (nullability-triage.md section 5); if none can, leave the entries
     as test-only.
  3. **Two caller bugs (4 entries):** the broken-arrangement offer with a
     nil name and GUID (bugs.md, “Assigning a profile to a broken
     arrangement with no name raises”) and the throwaway conductor parser
     (bugs.md, “`VT100DCSParser` makes a throwaway conductor parser with a
     nil ID”). Each needs your word for a `fix` commit.
- **Not a question:** six entries are in `ThirdParty/PSMTabBarControl`
  (frozen, Q12), and three guarded entries were not reached by the
  targeted runs and stay until a whole-suite run does not see them.
- **Meanwhile:** all 24 stay in the baseline with a note saying where each
  is judged.
- **Answered 2026-11-23 (all three parts):** “Sounds like you need to
  triage the tabbar code, fix tests that pass bogus nil values, fix the real
  caller bugs, analyze the 4 VT100SavedColorsSlot instances, and correct
  calls to Apple methods that improperly pass nil.” Done outside the tab bar
  by units `nullability-zero-tests`, `nullability-zero-claims`,
  `nullability-zero-bugs`, `nullability-zero-colors` and
  `nullability-zero-guards` (nullability-triage.md section 13). The tmux
  option monitor's gateway turned out to be a wrong claim, not a test-only
  one, and was made nullable.
- **New questions from that work:**
  1. **The offer to repair a broken arrangement's profile.** It is now made
     only when the session was restored from a named arrangement and has a
     session GUID, because accepting it saves the chosen profile into that
     arrangement, found by that GUID. Before, a session restored without an
     arrangement name (window restoration at launch, buried sessions, tmux
     panes) got the offer too, and choosing a profile crashed iTerm2. (a)
     Should such a session get a different offer instead, for example one
     that applies the chosen profile to the session itself? (b) A session
     restored from a named arrangement but with no session GUID (very old
     arrangements) no longer gets the offer either; before, accepting it
     saved the arrangement unchanged. Is that acceptable?
  2. **What a saved color slot stores for a missing color.** XTPUSHCOLORS and
     SSH Integration save the four main colors with the 256 indexed ones. A
     color the session's color map lacks (a profile whose value for it is
     not a color dictionary) is written in a form that cannot be read back,
     so the whole slot is lost when it is read: on restoration the entire
     XTPUSHCOLORS stack comes back empty, and when an SSH Integration
     connection ends none of the saved indexed colors are restored. In
     memory, popping such a slot leaves that color as it is. Unit
     `nullability-zero-colors` kept all of that exactly. Proposed: store a
     missing color as an absent key and treat it as “unset” when popped, so
     push then pop puts things back as they were and the rest of the slot
     survives. Versions before the change would still fail to read such a
     slot, exactly as they fail on today's. This changes a stored format and
     needs your word.
     **Answered 2026-11-23:** “SUre, probably rare but better to do it
     properly”. Then, 2026-11-24: your own commit “Keep a saved colors slot
     when one of its colors is missing” fixed the decoding upstream with the
     stored form unchanged, and you called the migration's version of the
     fix redundant (“you may find that [it] is redundant and will have
     conflicts”), so it was dropped before being pushed. What yours does not
     do, and the dropped one did: popping a slot that lacks a color still
     leaves that color as it is. Nothing is pending unless you want that.

### Q27. The fast tier's budget no longer fits its worker count (2026-11-23)
- **Added:** 2026-11-23, by day, with unit `suite-script-options`.
- **ANSWERED 2026-11-23**, in the owner's words: “I don't want things to
  fail because of too tight a budget. Let it go for 300 seconds.” The
  budget is 300 s with two workers: test-tiers.md section 1, test-speed.md
  section 3 and the constant `FAST_TIER_BUDGET_SECONDS` in `fast_tests.sh`,
  which prints the whole command's time against it and fails only with
  `--enforce-budget`.
- **What was asked:** `fast_tests.sh` now runs two parallel workers unless
  `--workers N`, the cap of `tools/run_tests.expect -parallel` ("Limit
  parallel test runs to two workers"); before, xcodebuild chose about one
  test host per core. `coverage_tests.sh --parallel` took the same default.
  The fast tier's budget, 77 s (test-tiers.md section 1), came from a run
  with the uncapped count: a 40 s test phase, a serial sum of test times of
  156 s and a build of about 21 s. Two workers cannot do 156 s of tests in
  less than about 78 s, so with the build a run takes roughly 100 s, over
  the budget. The gate does not run the fast tier yet (step 3 runs the
  whole suite until you switch it), so the budget bound `fast_tests.sh`
  runs, and would bind the gate from that switch.
- **Needed (as asked):** either a new budget from a quiet two-worker run of
  `fast_tests.sh`, or your word that the fast tier may run more workers
  than two.

### Q26. Sanitizer whole-suite runs not done at the close of `iTermShellIntegrationPanel` (2026-11-23)
- **Added:** 2026-11-23, by the one-unit night, resumed by day.
- **What:** gate step 7 asks for the whole suite normally and in the
  sanitizer configuration at the close of a unit. The normal run passed
  on the port's tree (including `FramerFlowTwoHopSimulationTests`, before
  the owner's rule of 2026-11-23 to skip it). The sanitizer whole-suite
  runs (nullability, integer, thread) were started twice and killed both
  times: at 01:55 when the supervisor ended the session, and at about
  13:00 when the machine's load passed 400. Under the rules the owner set
  that day (one heavy job at a time, at most two workers for a sanitizer
  suite, never run `FramerFlowTwoHopSimulationTests`), they could not be
  run: `sanitizer_tests.sh` has no option to skip a test class or to cap
  the worker count (its `--parallel` leaves the count to xcodebuild).
  The targeted tests passed under the nullability and integer sanitizers
  before the port was committed, and the x86_64 build (gate step 8)
  passed.
- **Also not run:** the lints that need a fresh compile-command capture
  after a port (phase0.md section 6, "Where they run": the capture,
  `codedb.py update --accept-removals`, `swift_ast_lints.py`,
  `warning_survey.py`, `swift_interface.py` and `swift_lints.py` on the
  port commit). The capture is a clean build; at nice 15 it still drove
  the one-minute load past 40 within a minute, and the owner's rule is to
  stop a heavy job there. `capture_compile_commands.sh` has no option to
  limit xcodebuild's jobs. The code database in the clone therefore still
  describes the tree before the port. `swift_lints.py --staged` passed in
  the author's and the reviewer's lanes.
- **Needed:** an option in `sanitizer_tests.sh` to skip test classes (or
  the skip-by-default change reaching the clone) and a worker cap, then
  the three runs over the port, and a job limit for the capture so the
  post-commit lints can run; or your word that what ran is enough for
  this unit.
- **Meanwhile:** the unit is closed; this item is what remains of its
  checks.
- **Options added (2026-11-23, by day, after "You can add the missing
  options"):** `sanitizer_tests.sh --skip ModernTests/Class[/test]`
  (repeatable, `-skip-testing:`); `--parallel` now runs two workers, as
  `tools/run_tests.expect -parallel` does, and `--workers N` changes the
  count; `--jobs N` (xcodebuild `-jobs N`) on `sanitizer_tests.sh` and
  `capture_compile_commands.sh`, and on the other scripts that run a full
  build (`fast_tests.sh`, `coverage_tests.sh`, `sanitizer_app.sh`,
  `perf_baseline.py run`). No script checks the load. Under `nice -n 15`
  the build service and compilers run niced, the test hosts do not
  (orchestration.md section 3). After "Maybe there's a flag or option to
  change how it behaves on failure": a whole-suite nullability run no
  longer aborts on a violation; it fails afterwards on reports outside the
  nullability baseline (below), naming the tests, and a targeted aborting run
  exits without a crash report (`sanitizer_tests.sh` header). The three
  sanitizer runs over the port and the post-port capture and lints are
  still to be run, by the orchestrator.
- **EMPTY since the evening of 2026-11-23:** on your word (“Sounds like
  you need to triage the tabbar code, fix tests that pass bogus nil
  values, fix the real caller bugs, analyze the 4 VT100SavedColorsSlot
  instances, and correct calls to Apple methods that improperly pass
  nil.”) every entry was fixed, and a whole-suite run against the empty
  baseline then found one more wrong claim, corrected the same evening.
  With nothing in it, the rule is simply that the whole suite reports
  nothing; the question below matters only if an entry is ever proposed.
- **Nullability baseline (2026-11-23), PROPOSED, awaiting your
  confirmation:** judging gate step 7's nullability run against a baseline
  is a rule change the migration proposes; the orchestrator is asking you.
  A whole-suite nullability run now fails only on reports outside
  `docs/swift-migration/nullability-baseline.tsv`, compared after the run
  (nothing is hidden at run time; the suppressions file stays empty). An
  entry is keyed by check, file, function, argument number and the base
  name of the declaring header, so two violations in one function on the
  same argument whose declarations are in same-named headers share an
  entry (nullability.md section 7). The case that matters most: every
  Swift method Objective-C can call is declared in the one generated
  header, so once a caller function has an entry for argument N declared
  there, a port that adds a nil passed as argument N from that function
  to any other Swift method is accepted silently. That is the objection
  you gave to suppressions, narrowed to one caller and one argument
  position. It exists because the app has several hundred
  untriaged violations (the last collection, nullability-triage.md section
  1: 1,794 reports at 364 locations), so without it every unit's close
  would fail on reports unrelated to the unit. The
  orchestrator generated the first one on 2026-11-23 from a whole-suite
  `--collect` run with `sanitizer_summary.py --write-nullability-baseline`.
  Entries after that run: 69, for 75 locations and 92 reports (24 declared in NSString.h, 6 in NSArray.h, 6 in the generated Swift header); far fewer than the 364 locations of the earlier collection, most of which the guards and annotations of 2026-11-21 and 22 fixed. It shrinks as violations are
  fixed and never grows without an entry in nullability-triage.md.
  **Until you answer:** a unit's close runs the whole suite under the
  nullability sanitizer in this way and records the result, and a report
  outside the baseline blocks the close; if you decide against the
  baseline, the whole-suite nullability run leaves the gate until the
  existing violations are fixed, and units are checked on their own test
  classes only.

### Q25. Nightly builds cannot resolve Swift packages (2026-11-23)
- **Added:** 2026-11-23, by the one-unit night.
- **What:** in the nightly session every `xcodebuild` of the project
  failed at "Resolve Package Graph" with `fatal: transport 'file' not
  allowed` for Yams and swift-argument-parser. Swift Package Manager
  clones each package from its own bare repository (the cache under
  `~/Library/Caches/org.swift.swiftpm`, or `SourcePackages/repositories`
  in DerivedData) into `SourcePackages/checkouts` with a local git
  clone, and the session set `protocol.file.allow=user` with
  `GIT_PROTOCOL_FROM_USER=0` (nightly_start.sh). The clone and each lane
  have their own DerivedData folder (named from the checkout's path), and
  none had resolved packages yet, so the capture, the builds and the tests
  could not start. `-disablePackageRepositoryCache` does not help: the
  working copy is still made by a local clone.
- **What the night did:** copied an already resolved `SourcePackages`
  folder (Yams 6.2.2, swift-argument-parser 1.8.2, the revisions in
  `Package.resolved`) from one of your DerivedData folders into the
  clone's and each lane's DerivedData, and pointed each checkout's
  `objects/info/alternates` and `remote.origin.url` at its own copy. No
  git transport was used and the guard was left as it is. After that
  `xcodebuild -resolvePackageDependencies` succeeded and every build ran.
  The script is not committed; it was a scratch file of the session.
- **Needed:** choose a lasting fix, for example: `nightly_start.sh`
  resolves packages (or seeds DerivedData as above) before it sets the
  guard, and `lane_clone.py create` seeds each new lane; or the session
  allows the file transport for the SwiftPM cache path only. Until then a
  night whose clone or lanes lose their DerivedData cannot build. A change
  to `Package.resolved` would also need the seed redone.
- **Meanwhile:** the seeded folders persist, so later nights should build
  as long as DerivedData is kept.
- **Answer:** ANSWERED 2026-11-23, in the owner's words: “I don't
  understand why the nightly session can't clone. That is a senseless
  rule.” (decisions.md, 2026-11-23). Done in tool unit
  `nightly-allow-local-git`: `nightly_start.sh` no longer puts
  `protocol.file.allow=user` and `GIT_PROTOCOL_FROM_USER=0` in the
  session's environment, `NIGHTLY_ALLOW_LOCAL_GIT` is gone, and so are the
  deny rules on `protocol.file` and `GIT_PROTOCOL_FROM_USER`. The git
  commands SwiftPM runs (`git clone --mirror` into its repository cache,
  `git remote update -p`, a local `git clone --shared --no-checkout` into
  `SourcePackages/checkouts`, checkout, `git submodule update --init
  --recursive`) are tested in the session's environment. `xcodebuild` is
  expected to resolve packages in the clone and in each lane by itself,
  with no seeding: the failure was exactly `fatal: transport 'file' not
  allowed`, which the environment no longer causes, and neither package
  has submodules (git's own default still refuses a submodule clone from
  a local path). No `xcodebuild` has run in the session's environment, so
  this is to be confirmed on the next night. The `SourcePackages` folders
  that night copied into the clone's and the lanes' DerivedData are
  harmless leftovers (not inspected); they may be deleted or left. What
  the change makes possible is in `nightly_start.sh`'s header. A clone of
  the mirror by plain path no longer stops the nights:
  `nightly_clone.sh check` accepts the read-only object files it links.

### Q24. From the Phase 0 test items (2026-11-21, late evening)

Work continues without the answers.

1. **A flaky test is disabled:**
   `TabLifetimeWitnessTests.testClosedTabIsFreedWithItsSession` failed once,
   after 473 seconds, in the full thread sanitizer run, and passed alone in
   thread mode on the same build. It is skipped by the flaky test rule and
   recorded in bugs.md. While it waited, the test process had 25 terminal
   windows open (left by earlier test classes, presumably) and
   `kRefreshTerminalNotification` was posted about 450 times, refitting all
   25 windows each time; who posted it was not found. Someone should debug
   whether the test or the window code is at fault.
   **Answered (2026-11-21):** “Run that test by itself. When you run the
   full suite sometimes all of memory gets used up and everything gets very
   slow.” Run alone, the class passed five times in the normal build and
   once under the thread sanitizer, so the test is re-enabled and the
   refresh storm is not investigated further. If it fails again in a full
   run, record the machine's memory pressure before disabling it (bugs.md).
2. **A second Metal false report is in the thread baseline** (entry 2.3 of
   thread-baseline.md): the scheduled handler of
   `-[iTermMetalDriver finishDrawingWithCommandBuffer:frameData:]`, the
   same mechanism as entry 2.1. For your information; it was judged from
   the source, not suppressed. `TabLifetimeWitnessTests` is now known to
   draw with Metal, if you prefer excluding Metal tests (concurrency.md
   section 10).
3. **The fast tier budget and the build.** test-speed.md section 3 counts
   the build in the budget. A cold build of the plain directory took 145 s
   of the fast tier's 280 s on a loaded machine; a commit's gate normally
   meets an incremental build. Recommended: set the budget from a quiet run
   with the plain build up to date apart from a small change, and leave the
   cold build out. The orchestrator's quiet run (test-tiers.md section 1)
   waits for this only in what it records; it can measure both. Q23 item 4
   (the ceiling, the malloc settings) is still open.

### Q23. Questions from the evening of 2026-11-20

Recommendations are first in each item. Work continues without the answers
except where an item says it waits.

1. **Atomic properties.** ANSWERED 2026-11-21: port an atomic property as a
   Swift property stored in a `MutableAtomicObject`, whose accessors take a
   lock as the synthesized Objective-C ones did (decisions.md). The
   comparison is to list atomic becoming nonatomic as a check item, not a
   failure. Still open: `+load`, `+initialize` and a `-dealloc` whose port
   has no `deinit` fail the comparison until a rule exists
   ([phase0.md §9](phase0.md)).
2. **The stress harness.** `tools/perf/run_stress_test.sh` could not run beside
   another iTerm2 when this was asked (it drove the app by name; since
   2026-11-22 it addresses the app by path and process, and runs beside
   other instances). Recommended at the time: accept
   `ModernTests/StressStreamReplayTests.swift` in its place for the integer
   discovery run of [translation-rules.md §1](translation-rules.md). The
   replay does not reach PTY reading and task code, the text view, Metal or
   windowed paths. Otherwise run the harness by hand against a sanitized
   build with every other iTerm2 quit
   ([integer-findings.md](integer-findings.md), Limits).
3. **The performance regression rule.** ANSWERED 2026-11-22, and
   simplified by the owner on 2026-11-23. Time and rate metrics are
   estimated by the best sample (“Given the variance you should take the
   fastest time, since that's our best estimate.”; decisions.md). Asked
   next whether to keep the flat 5% for every scenario or to use 5% or the
   scenario's own run-to-run variation, whichever is larger, counting a
   flagged regression only if it shows up again when both versions are
   run back to back on the same machine, the owner answered:
   “per-scenario variation plus a back-to-back confirmation”
   (decisions.md). On 2026-11-23, asked about the variation measure (“the
   gap between a scenario's best run and its worst, ignoring the single
   worst”), he asked “Do we have to measure variation?”. Told that it was
   there only to reduce false alarms, that the back-to-back confirmation
   does the real work, and offered the simpler rule “Compare best time
   against best time; more than 5% slower means check it and triggers a
   back-to-back run; only a slowdown that survives the back-to-back run
   counts” at the cost of more “check it” results (10 false suspicions
   against 5 on the result files of identical code), he answered “Sure
   simplicity is good”. On memory and count metrics judged by the median:
   “That's fine”. On fewer than five samples meaning can't tell: “Sure”.
   On a timing never being “can't tell” because its runs vary: “Just pick
   the best value for timing”. So the variation half of the rule of
   2026-11-22 is superseded; the back-to-back confirmation stays.
   Implemented in `perf_compare.py` ([performance.md §3](performance.md),
   **Comparison**, **Metrics not compared** and **Confirming a suspected
   regression**): a flat 5% for every compared metric, the median for
   memory and counts with no noise rule, fewer than five samples
   inconclusive; one comparison gives at most a suspected regression, and
   `--confirm` decides (pooled against pooled with the same 5%, and worse
   in every candidate run than in every base run). The “10 against 5”
   counted the three unsteady app rates; with them not compared (item 18)
   the flat 5% gives 8 false suspicions on those files. Nothing is left to
   decide in this item. What was asked on 2026-11-20, as it was:
   [performance.md §1](performance.md) said "beyond noise" without
   defining it. Proposed, not confirmed, and implemented in
   `perf_compare.py` ([performance.md §3](performance.md), **Comparison**):
   a best-of metric whose best is worse by more than 5% is a regression;
   spread never makes a best-of row inconclusive; memory and count metrics
   keep the median, worse by more than the larger of 5% and three times the
   measured spread, with spread over 10% inconclusive; fewer than five
   samples is inconclusive for both. Evidence against the fixed 5%: a run
   alone on the same app and test code as the baseline
   (`busy-after-2026-11-22.json`, the nearest thing to a clean repeat)
   reads `screen.gang_fast_path` 7.81% and
   `screen.parse_execute_mixed_1mb` 5.86% worse best against best, and
   two busier runs flag three in-process time metrics each, by up
   to 10.7% ([performance.md §3](performance.md), "Read with care"). The
   alternatives are a wider threshold for best-of metrics, the old
   widening by spread (14.4% for gang) applied to the best, or requiring a
   quiet candidate and a rerun before a regression counts. Please confirm
   or change these. Where the baseline file lives was answered the same
   day (item 18).
4. **The fast test tier** ([test-tiers.md](test-tiers.md)). ANSWERED
   2026-11-22 for the ceiling: “Sure, median is fine”. The malloc settings
   were not answered and stay as they are. As asked: The 10 second
   ceiling is reported, not enforced, because 46 fast tests exceeded it in
   single runs on a loaded machine while their medians are under a second:
   judge by median, or fix those tests first? Should the fast tier also drop
   `MallocScribble`, `MallocGuardEdges` and `NSZombieEnabled`? The slow tier
   is derived from address sanitizer medians and is larger than needed;
   `TokenExecutorPermitTests` loses 20 of its 23 tests to it.
5. **The browser debug autofill tool.** ANSWERED 2026-11-22: “Leave it”.
   As asked: Its JavaScript function
   `window.debugAutofillFields` was deleted when `autofill-detector.js` was
   split, so the menu item would do nothing. Recommended: leave it dormant.
   Restoring it means bringing back about 100 lines of JavaScript and can
   only be checked by hand. **Superseded (2026-11-22):** the tool, menu
   item included, was deleted under item 7 of “For the owner, when back at
   the computer” (“Delete them since they were never used”).
6. **DECRQCRA checksums.** ANSWERED 2026-11-22: “Fix it”. The fix had
   already landed on 2026-11-21 in unit `integer-findings-fixes-3b`, with
   `CSIHugeCountTests.testChecksumSkipsPrivateCodes` (shown failing again
   on 2026-11-22 against the old code: 20017 instead of 20013 for a wide
   character, 111 instead of 97 for a tab and an X). Unit `terminal-fixes`
   also fixed the report's format (eight hex digits for a checksum of
   0x8000 or more) and added a release note. Compared with xterm: its
   manual says the default checksum matches DEC's terminals (negated,
   including video attributes, omitting blanks, cell values masked), which
   iTerm2's plain sum of characters does not do either before or after
   this fix; how xterm treats the right half of a wide character and cells
   a tab skipped was not established from its documentation. Its control
   sequence reference gives the reply's digits as 0-9 and A-F, and iTerm2
   sends lowercase; not changed. What was asked, as it was: the test for
   iTerm2's private codes in the checksum could never be true, so the
   right half of a wide character and tab fillers were summed. A fix that
   skips them changes the checksums of screens with wide characters or
   tabs (DECRQCRA is off by default). It is in review with the other
   terminal fixes; say if checksums must not change.
7. **Tab forward with `tabsWrapAround` on.** ANSWERED 2026-11-22: “I don't
   believe it can stall for seconds”. Measured the same day in the
   ModernTests build (Development, address sanitizer on, on a busy
   machine): `CSI 65535 I` with `tabsWrapAround` on takes 0.46 s at 80x25,
   0.49 s at 200x60 and 0.66 s at 10x3, pushing 6,529, 2,562 and 32,765
   lines off the top (into scrollback up to its limit). So the stall of
   several seconds was not true, even under the sanitizer; CHT is left as
   it is (bugs.md, “CHT and CBT”). What was asked, as
   it was: tab forward with `tabsWrapAround` on is capped at 65535 like
   REP, which is still a stall of several seconds. Proposed: a lower cap in
   that mode, such as the screen's cell count.
8. **Terminal fixes that change what users see.** ANSWERED 2026-11-22:
   “Fix”. Fixed in unit `terminal-fixes`, ported by hand from the parked
   patch with a test for each: an inline image more than 255 rows tall is
   narrowed in proportion instead of widened, an inline image too wide for
   the rest of the line is shrunk to the columns left instead of keeping
   the screen's width and being clipped, and DECCRA's destination honors
   origin mode. The patch's CHT change was not landed (item 7). What was
   asked, as it was: terminal fixes that change what users see, written
   and parked (`tmp/parked/integer-findings-fixes-4b.patch`, bugs.md):
   inline images too tall or too wide are shrunk in proportion instead of
   widened or clipped; DECCRA's destination honors origin mode. Approve,
   and the patch is repaired (its CHT change has a loop on double-width
   lines) and landed. Already landed, for your information: kitty `d=q`
   deletes take 1-based coordinates, as the protocol says.
9. **Kitty `t=f`** lets program output, including from a remote host, make
   iTerm2 read any regular file you can read into an image decoder, by the
   protocol's design; three of its denylist entries never match and its
   error replies reveal which paths exist (bugs.md). Recommended: fix the
   denylist. Restricting it further is your decision. ANSWERED 2026-11-22:
   “Fix”. Done in unit `kitty-file-denylist`: the denylist matches
   `/etc`, `/var/db` and `/var/root` however the path is spelled, and
   every `t=f` failure gets the one reply the kitty specification asks
   for. Restricting `t=f` further (an allowlist, a prompt, turning it off)
   was not decided and was not done.
10. **The fake screen delegate in `PerformanceTests`** (ANSWERED
   2026-11-22: “I don't care, you decide”; decided by the orchestrator:
   it stays as it is, with run-time conformance, so no app class becomes
   public for a test) gets its protocol
   conformance at run time, because a release build has no testability and
   three delegate methods take internal Swift classes. The alternative is to
   make those three classes public.
11. **A flaky test is disabled:**
    `AsyncFilterDeliveryQueueTests.testDeliveriesQueuedDuringCatchUp` failed
    once in a full parallel run and passed alone on the same tree. It is
    skipped by the flaky test rule and recorded in bugs.md; someone should
    debug whether the test or `AsyncFilter` is at fault.
12. **Any test that creates a `PTYSession` aborts under the nullability
    sanitizer:** `-screenRestoreState:` receives nil during
    `-[PTYSession initSynthetic:]` (bugs.md). Gate step 4 cannot pass for
    such tests until this is triaged as a wrong annotation or a bug. May
    it be fixed as an exception to "log, do not fix", since it blocks
    ports?
13. **Thread assertions in a port** (added 2026-11-21; ANSWERED
    2026-11-22: “Add assertions generously because the code could change
    later.” NARROWED 2026-11-24, when you asked of a port's main-thread
    assertion in `valueForUndefinedKey:` “How do we know
    value(forUndefinedKe:)y is only called on the main thread?”: we did
    not, and it was removed. A port now adds one only with evidence that
    every entry to the method is on that thread; concurrency.md §9).
    [concurrency.md §9](concurrency.md) adds a beta assertion at the entry
    of every ported method whose thread is known; README.md §4 allows it
    as the one addition to a translation. You called it appropriate where
    the code depends on confinement (unsynchronized state, AppKit,
    `drand48` in `iTermColorSuggester`). May the rule be narrowed to code
    that depends on confinement, adding nothing where the thread is merely
    known? Until you answer, ports add it wherever the thread is known and
    the commit message names the dependence, or says none was found.
14. **Further units after pilot 2** (added 2026-11-21; ANSWERED
    2026-11-22: “You can start it at midnight.” and “Have tonight's
    midnight run just do one unit. We can move to the regular 1/7 rule for
    the next night.” Parallel lanes were not answered: one unit at a time
    until he says). Both pilot units
    are committed; no further unit starts until you say so
    ([lifecycle.md §3](lifecycle.md)). Please review pilot 2
    (`git log --grep='Swift-Port: iTermColorSuggester'`) and say whether
    further light-path units may start, and whether in parallel lanes.
15. **MANUAL qualifying conditions** (added 2026-11-21).
    `tools/swift_migration/qualify_unit.py` prints some light-path
    conditions as MANUAL when the code database cannot decide them (a
    census hit on a selector another class shares, a key-value coding key
    sent to an object of unknown class, a send to a method that stores, a
    use from per-frame code, a timer). May an agent resolve a MANUAL
    qualifying condition by reading, or does any MANUAL mean the full path?
    ANSWERED 2026-11-21: an agent resolves it by reading (“the agent can
    figure that out better than me usually”); recorded in the dossier and
    checked by the reviewer ([lifecycle.md §3](lifecycle.md)).

16. **The census's error bar** (added 2026-11-21; ANSWERED 2026-11-22:
    “you can't delete anything until you're sure it's really dead code”.
    A sample's error bar is not enough: a method is deleted only when it,
    itself, has been shown to have no caller). 743 in-scope methods
    have no caller found. Two hand-checked samples (20 and 40 rows) found
    one missed mechanism, since fixed (protocols of prebuilt frameworks),
    and none after. That bounds the miss rate at about 7.5%, about 56
    methods. The checklist item is ticked on that evidence; say if you
    want a larger sample before any of that code is deleted. Nothing has
    been deleted.
17. **The lifecycle skill was not tracked** (added 2026-11-21; RESOLVED
    2026-11-22: the owner said "Now complete phase 0", the skill is the
    checklist's item, and it is tracked; what follows is as it was asked). `.gitignore`
    ignores `.claude/` except `agents/`, so
    `.claude/skills/swift-migration-unit/SKILL.md` exists only in this
    checkout. Allowing it takes `!/.claude/skills/`.
18. **The baseline is taken; three app rates in it are not steady** (added
    2026-11-22; ANSWERED 2026-11-22 with item 3, by a threshold of the
    larger of 5% and the scenario's variation, 59.3%, 42.6% and 35.1% for
    these three; that answer was superseded on 2026-11-23 when the owner
    chose a flat 5% (item 3). Under a flat 5% these rates would raise a
    false suspicion on most runs, so the orchestrator decided, recorded in
    decisions.md for you to overrule (you were asked and did not take the
    question up), that the iteration rates of `app.stress_normal_10tabs`,
    `app.stress_normal_1tab` and `app.stress_clearcodes_1tab` are still
    measured and recorded but left out of the pass or fail comparison
    until the reason for their two levels is found. They are listed with
    their evidence in `UNSTEADY_METRICS` in `perf_lib.py`, and
    `perf_compare.py` shows them as `not compared (unsteady)` with their
    numbers and a warning, in both modes, never as a pass. Their
    resident sizes are still compared: the data does not set them apart
    ([performance.md §3](performance.md), **Metrics not compared**). Say
    if you want them compared, or the list changed; what follows is as it
    was asked). The numbers are in [performance.md §3](performance.md).
    `app.stress_normal_10tabs` ran at two levels (about 950 and about 2,200
    iterations per second) within five runs, and `app.stress_normal_1tab`
    and `app.stress_clearcodes_1tab` ranged by half again. The cause is not
    known. DECIDED 2026-11-22: rates are estimated by their best sample
    (item 3). Under the proposed 5% threshold a clean candidate shows a
    false regression on at least one of those three rates about 70% of the
    time, if the levels are random; that and what else best against best
    does not protect against are in [performance.md §3](performance.md),
    "Read with care". Where the baseline file is kept was ANSWERED
    2026-11-22 (“Put the baseline with other port-related files”): it is
    `tools/swift_migration/perf_baselines/baseline-2026-11-22.json`.
19. **What the per-scenario threshold costs** (added 2026-11-22, after
    item 3 was answered; MOOT 2026-11-23: the owner replaced the
    per-scenario threshold with a flat 5% (item 3), so there is no
    variation measure left and the table of thresholds below no longer
    applies. Of the proposals at its end, the median for memory and
    counts, the five-sample floor and that spread never makes a timing
    inconclusive were accepted (item 3); the 10% noise limit for medians
    was dropped with the variation measure; discarding the first
    in-process sample no longer matters, since a slow first sample does
    not move the best. What the confirmation can and cannot see under the
    simple rule is in [performance.md §3](performance.md); its chance of
    confirming identical code is unchanged for timings, up to 1 in 6 with
    two runs a side and 1 in 20 with three, and three a side is what the
    procedure now asks for every scenario. What follows is as it was
    asked.) The rule is yours; the measure of a scenario's
    variation is ours, and it decides what a comparison can catch. For a
    best-of metric it is how far the reference's worst sample but one
    lies from its best (the single worst is set aside so that one hiccup,
    often XCTest's slow first iteration, does not set the threshold).
    Against the committed baseline that gives these thresholds; a
    slowdown smaller than its scenario's is never flagged:

    | Scenario | Threshold |
    |---|---|
    | `screen.char_at_a_time` | 5% |
    | `draw.attributed_strings_truecolor_ligatures` | 5.17% |
    | `screen.parse_execute_mixed_1mb` | 6.42% |
    | `app.stress_htop_unthrottled_1tab` | 6.69% |
    | `draw.attributed_strings_truecolor` | 6.93% |
    | `screen.gang_fast_path` | 6.99% |
    | `draw.attributed_strings_mono` | 7.23% |
    | `memory.scrollback_fill_20k` `clock_monotonic_time` | 7.38% |
    | `app.stress_buffer_1tab` | 8.28% |
    | `parse.mixed_1mb` | 10.18% |
    | `app.stress_clearcodes_1tab` | 35.09% |
    | `app.stress_normal_1tab` | 42.65% |
    | `app.stress_normal_10tabs` | 59.27% |

    The three unsteady app rates need a 35% to 59% drop before anything is
    flagged. On files of identical code the flat 5% raised 10 false
    suspicions on time and rate metrics, this measure 5, and the whole
    range without setting a sample aside 1 (it was rejected because one
    slow first sample gave `screen.char_at_a_time` 16.1%). Memory rows
    still read four false suspicions in one busy file, under the
    unchanged median rule. What the back-to-back confirmation can see: its
    threshold is the spread between the base runs' bests (5% at least),
    so with interleaved runs on one machine it catches slowdowns above
    5% that a single comparison cannot tell from a busy machine (the
    in-process single-comparison thresholds are 5% to 10.2%), and a base
    run that was busy throughout widens it by as much as that run was
    slowed. Nothing at or below 5% is ever caught. What it cannot see: a
    slowdown below that spread; anything the single comparison did not
    suspect first; for median metrics, a regression smaller than the
    spread of the base runs' medians even when every run is worse; and
    chance. On a best-of metric whose runs differ by more than 5%,
    identical code is confirmed as a regression whenever the candidate
    runs happen to be the worst: on the two-level app rates at least
    about 5% of the time per rate with two runs a side (1% with three, as
    the procedure asks), if run bests sat exactly on two levels, and up
    to 1 in 6 (1 in 20 with three) when run bests also vary by more than
    5% within a level; the same bound holds in process when interleaved
    runs drift by more than 5%. A confirmation whose warnings fire (not
    interleaved, more than one tree on a side, different lanes, a busy
    machine) is not valid evidence and is rerun, and an `inconclusive`
    one does not clear a suspicion. Open proposals for you: keeping the median
    for memory and counts, with its 10% noise limit; the five-sample floor
    (fewer than five samples on either side is inconclusive); and that
    spread never makes a best-of row inconclusive. A further proposal,
    not done: discard the first in-process sample in the harness, which
    would let the thresholds rest on steadier samples
    ([performance.md §3](performance.md), "Read with care" and
    **Comparison**).
20. **How much may memory grow before it is suspected?** (ANSWERED
    2026-11-24: “15”: memory and counts are suspected at more than 15%
    worse; times and rates stay at 5%. Added
    2026-11-24.) Your simple rule of 2026-11-23 is a flat 5% (item 3).
    Your words cover timings; applying the same flat 5% to memory and
    counts, judged by the median, with no allowance for their noise, was
    our reading of “Sure simplicity is good”, and that is what the code
    does until you answer. It raises false alarms often. Drawing five runs
    a side again and again from the committed baseline's own memory
    figures (identical code, 20,000 tries), a flat 5% wrongly suspects
    `app.stress_normal_10tabs` steady resident size 22% of the time, its
    peak 14%, `app.stress_normal_1tab` steady 14% and peak 5%, and
    `app.stress_htop_unthrottled_1tab` 12% each; every other memory
    figure under 0.5%. About 58% of port measurements would get at least
    one false memory suspicion, more when the machine differs between
    sessions. Each one costs a back-to-back confirmation of the app
    scenarios, three runs a side: six harness runs, each after a build,
    with test windows coming to the front. Proposed instead: a flat 15%
    for memory and counts (timings keep 5%). On the same draws it wrongly
    suspects about 4% of measurements, all on `app.stress_normal_1tab`,
    whose first run in the baseline used about 14% less memory than the
    other four; a flat 10% would give about 11%. The cost of 15%: memory
    growth under 15% in one comparison is never flagged. Choose: keep 5%,
    15% for memory, or another figure.

### Q22. Questions raised on 2026-11-20 and answered the same day

- **Swift `#if DEBUG` is never active.** The Development build defines
  `DEBUG=1` for C and Objective-C and `ITERM_DEBUG` for Swift, but not
  Swift's own `DEBUG` condition, so the 42 `#if DEBUG` blocks in Swift
  under `sources/` are compiled in no configuration. Owner: change those
  blocks to `#if ITERM_DEBUG`, site by site.
- **Build lanes.** Owner: yes to a clone per code-changing agent and up to
  three builds at once (decisions.md).

- **The two slowest tests** (`FramerFlowTwoHopSimulationTests`, up to 213
  and 94 seconds, 91 percent of it inside the app's `FramerFlowController`):
  owner: put them in the slow tier; they may not be needed again.
  `FramerFlowController` is not changed.

Work queued from these answers, not yet started when this was written:
replace `XLog` with `RLog` (Q21); change Swift `#if DEBUG` to
`#if ITERM_DEBUG`; delete the seven unused reflective helpers (Q21 item 5);
a pool of lane clones built on `nightly_clone.sh`; type-aware lints on the
Swift AST (Q20 item 2); the ten restorable-state databases committed
gzipped (Q18 item 2); secure decoding of the status bar setup element's
`componentFactory` (follow-up to the class-check fix); `run_tests.expect`
failing on a run that executes no tests (Q18 item 4); the wrong-lock fix in
`iTermSlowOperationGateway` and `NS_UNAVAILABLE` on
`-[iTermHTTPConnection init]` (Q18 item 6); whole-module compilation for
the Beta and Nightly configurations (Q17); the inventory counting the
remaining arithmetic-helper calls (Q17); a Swift `BETA` compilation
condition and the helpers using it (Q17); the helpers changed to do what C
does in release, with README.md and translation-rules.md section 1
rewritten to match, and beta assertions made to fail tests (Q17); the
stage-two marker, its check against the code database, and the lints
honoring it (Q17).

### Q21. Questions from the reflective registry, the macro lint and the cross-check

Owner, 2026-11-20, while reviewing the implicitly-unwrapped lint: "I don't
think global top-level variable should ever be used in Swift". Recorded as
a rule to add to decisions.md and translation-rules.md with the lint that
enforces it: migration Swift declares no file-scope `var`. A static or
global variable from Objective-C becomes a static property of a type. The
orchestrator read this as covering mutable variables, and the owner
confirmed on 2026-11-20 that a file-scope `let` constant is fine. Queued: the lint, the two
document edits, and the decisions.md row.

Owner's answers so far (2026-11-20):

- **Item 1: `macro-classification.tsv` is the home of macro readings**,
  and anything unexpected or surprising about a macro that porting will
  need is also written as a comment in the code at its definition.
  Whether unread rows fail the gate was not answered separately; the
  orchestrator's reading is that they do once the reading pass is done.
- **Item 2: nothing to do.** The two old class names are not looked up
  by anything today; the item was background, not a decision.
- **Item 3: fix both class lookups with a type check** (the status bar
  component archive and the interval-tree class name): the class must
  conform to the protocol its objects implement. No allowlist. Ordinary
  `fix` commits with a test each, before either class is ported. The four
  key-binding selector sites are left as they are.
- **Item 4: leave the four module-qualified Swift class names as they
  are.** The binding tests pin them. Pinning them with `@objc(Name)` and
  a compatibility read of the old names is a prerequisite for any change
  to the module's name or to which module those classes are in.
- **Item 5: dead code may be deleted** ("feel free to delete dead code"),
  under the conditions recorded in decisions.md for 2026-11-20.
- **The `XLog` mismatch** (found by the macro reading pass; the
  Objective-C macro always logs, the Swift function does not): replace
  `XLog` with `RLog` everywhere and remove `XLog`.
  A straight swap: the call sites are not classified for private data
  and `RLogRedact` is not added (owner, 2026-11-20). Note for whoever
  does it: `RLog` prints to stderr only in `ITERM_DEBUG` builds and never
  calls `NSLog`, so these messages leave the system log in release builds.
- **Item 7: answered.** The project-file rewrites were Xcode (see Q19).

Asked 2026-11-20. None blocks other work.

1. **Where macro readings live.** [hidden-callers.md](hidden-callers.md)
   section 2 says macros that hide callers are entered in the
   reflective-site registry. The macro lint (`codedb.py macrolint`) checks
   a separate file, `macro-classification.tsv`: 69 rows, all UNREVIEWED.
   Keep the readings there, or in the registry? And should UNREVIEWED rows
   fail the gate (the lint's default) once the reading pass is done?
2. **Old stored class names that no longer load.** `InteractiveScriptTrigger`
   was renamed to `CoprocessTrigger` and `iTermURLMark` was deleted, with
   no compatibility class, so triggers and marks saved under those names by
   old versions are dropped. Add compatibility, or accept?
3. **Six reflective sites take a name from outside the app with no
   allowlist** ([reflective-sites.md](reflective-sites.md), security
   section): status bar drag data unarchived without secure coding;
   interval-tree class names from saved data checked only for
   `initWithDictionary:`; four key-binding selector sites. Fix any?
4. **Four Swift classes are stored under module-qualified names**
   (`iTerm2SharedARC.PortholeMark` and three browser triggers) because
   they lack `@objc(Name)`. The binding tests now pin those names. Renaming
   the module or moving the classes would break old saved data. Pin them
   with `@objc` names plus a compatibility read of the old names, or leave?
5. **Seven generic reflective helpers have no callers** (two swizzling
   helpers among them; listed in the registry). Delete in separate
   commits?
6. **The census treats every method whose selector the SDK declares as
   possibly system-called**, never as "no caller found". That over-flags
   private methods that share a name with an SDK method. Acceptable?
7. **`project.pbxproj` was rewritten once during the night** by an agent
   running `tools/add_file_to_xcodeproj.rb` on a synchronized-folder file;
   the rewrite dropped settings and a test run hung. Restored. The agent
   definitions now forbid it for `ModernTests`, but the script itself
   should refuse or be fixed (see also Q18 item 5).

### Q20. Rule questions found while correcting the documents

Owner's answers so far (2026-11-20):

- **Item 2: both.** The token lints stay as the fast check on a staged
  change. Type-aware lints are added on the Swift AST dump the code
  database already reads, for the rules that need types, run at the close
  of a unit.
- **Item 1: implicitly unwrapped types outside properties are allowed
  with a marker comment and a reason**, to be removed once no longer
  needed. The lint requires the marker; unmarked ones are reported.
- **Item 5: `assertionFailure` and `preconditionFailure` are banned in
  migration Swift**, like `fatalError`, `assert` and `precondition`.
- **Item 6: the unsafe marker on `&x` passed as a pointer is enforced by
  the type-aware lints** (the AST knows whether `&x` becomes a pointer or
  an `inout`). Until that lint exists it is a review item.
- **Item 3: the commit-history rule for which files are migration Swift
  stays provisional** until the pilot; the document keeps "to be decided
  in the pilot" and describes what the tool does today.
- **Item 4:** settled by the work: the interface snapshot is built on the
  compiler's own emitters (`swift_interface.py`), not on
  `swift-synthesize-interface`.

Asked 2026-11-20. The documents were corrected where they were factually
wrong (commit "Correct the Swift migration documents to match the tools as
they are"). These seven would change a rule, so they were left alone.

1. **Implicitly unwrapped types outside properties.** The lint allows `T!`
   in parameter and return types, locals and `init!`; only properties and
   outlets are covered by a written rule. Report them, or allow them?
2. **The Swift lints are a hand-written token lexer**, while the decision
   of 2026-11-19 says tools that must understand source start from
   compiler output. What the lints cannot check (integer initializers,
   arithmetic, use of implicitly unwrapped values, bridging casts, optional
   lock arguments) is exactly the part that needs types. Record an
   exception for token-level lints, or queue rebuilding the type-dependent
   lints on the Swift AST dump the code database already reads?
3. **How migration files are identified.** phase0.md section 6 still says
   "to be decided in the pilot"; the lint uses the trailer history. Confirm
   that as the rule, or leave it for the pilot?
4. **The interface snapshot** (phase0.md section 5) names
   `swift-synthesize-interface`, which the no-Xcode-tooling decision rules
   out. The snapshot is being built on the compiler's own emitters
   instead. Confirm.
5. **`assertionFailure` and `preconditionFailure` pass the lint**, because
   the documents name only `fatalError`, `assert` and `precondition`. Ban
   them too?
6. **A call that passes `&x` to a pointer parameter must carry an unsafe
   marker** (translation-rules.md section 8), but no token-level tool can
   tell it from `inout`. Make it a review item, or drop it for calls that
   name no unsafe API?
7. **New Objective-C `@synchronized` on an ivar or call result:** should
   `ITNonnilLock` be required there, with a lint?

### Q19. The nightly start: approve, change or replace before installing

Owner, 2026-11-20, after the second review of the clone scripts: "you could
spend eternity trying to lock this down. Don't be too paranoid about the
agent trying to escape." The guards are against accidents. Routes that need
a session acting against its instructions are listed in the script
headers, are non-blocking in review, and get no further hardening rounds.

Asked 2026-11-20. Nothing is installed. `tools/swift_migration/nightly_start.sh`
and the launchd plist template are committed; the checklist item stays open.

What the unattended session gets: Opus, auto permission mode with prompts
denied, user settings only (this checkout's `.claude/settings.local.json`
allow rules such as `Bash(git *)` would otherwise let it push with no
classifier call: a reviewer demonstrated that against a throwaway
repository), every shell command sent to the classifier, deny rules for
push, `gh`, `osascript`, `launchctl`, `sudo`, `open`, `ssh`, `it2`, no MCP
servers or claude.ai connectors (Gmail was loaded before), and an
environment in which every push fails in git itself. A hard time limit
kills everything the run started.

What a misbehaving session could still do, stated plainly:

- Undo the environment guards (`unset`, `GIT_CONFIG_COUNT=0`). They stop
  accidents, not intent. Only the classifier and the deny rules remain.
- Send data out with `curl` or Python; only the classifier stops that.
- Act as you in your GUI session: call `osascript` or `it2` through an
  interpreter, or start processes through launchd or XPC that the final
  sweep cannot find.
- Damage local state: rewrite or reset local history, delete untracked
  files, switch branches, edit `CLAUDE.md`. The before and after log only
  makes it visible.
- Have a request approved by your user-level `PermissionRequest` hooks if
  they relay prompts to iTerm2 Buddy.

Owner's answers so far (2026-11-20):

- **Item 1: a separate clone.** The nightly session runs in its own clone
  whose remote cannot be written, not in the owner's working checkout.
- **Not headless.** The session runs as an ordinary Claude Code session
  inside tmux, on a custom socket path, so the owner can attach and watch.

- **Item 2: hooks stay enabled** in the nightly session.
- **The project file rewrites** (Q18 item 5, Q21 item 7) were Xcode itself,
  left open on this project, not an agent's script. Xcode was quit on
  2026-11-20 with the owner's permission; it need not be running.
- **Item 4: network access stays as it is** (no extra deny rules for
  `curl`, `wget` or web search).
- **Item 5: the times stand** (latest start 04:59, clean stop 06:15, hard
  limit 07:00 or six hours). The Mac never sleeps, so no wake schedule.
- **Separate macOS user: no.** After a review showed that a session
  under the owner's account can still reach his checkout by other routes,
  the orchestrator raised a separate user account again. The owner
  declined: multiple user accounts on macOS do not work well in his
  experience. The session stays in a clone under his account, with the
  guards and the tamper detection the review led to.
- **Item 6: track `.claude/agents/`.** The ignore rule becomes
  `.claude/*` with an exception for `.claude/agents/`, and the two agent
  definitions move there.

Decisions needed:

1. (Answered above.) Is this acceptable, or do you want a hard guarantee? The two that do
   not depend on the model: run the nightly session as a separate macOS
   user with no push credentials and no GUI session, or in a separate
   clone whose remote cannot be written.
2. May your user-level hooks run in the nightly session? If not, the
   session settings can disable all hooks.
3. Restricting the session to user settings also stops the project's
   `CLAUDE.md` loading automatically. The prompt and the agent
   definitions tell every agent to read it first. Enough, or should its
   text be appended to the system prompt?
4. Deny `curl`, `wget` and web search at night?
5. Numbers: start no later than 05:00, stop cleanly by 06:15, hard limit
   07:00 or six hours. And should the Mac be scheduled to wake at
   midnight (`pmset`, needs sudo)?
6. `.gitignore` ignores `.claude/`, so the agent definitions live in
   `.claude/agents/` and are passed on the command line.
   Track `.claude/agents/` instead, so interactive sessions get them?
7. The fixes made after the review were not reviewed again. Say if you
   want another review round before you read it yourself.
8. The same local allow rules apply to interactive orchestrator sessions
   such as the one that ran tonight. No agent pushed (every brief forbids
   it and the orchestrator commits by hand), but that protection was
   instructions, not mechanism. `git log origin/master..master` shows what
   is local.

### Q18. Questions from the stored-state corpus and the sanitizer runs

Owner's answers so far (2026-11-20):

- **Item 1: the corpus stays at `tests/stored-state-corpus/`.**
- **Item 2: commit all ten restorable-state databases, gzipped.** Tests
  decompress to a temporary directory.
- **Item 4: make `tools/run_tests.expect` fail when a run executes no
  tests** (a skipped test counts as executed).
- **Item 6:** fix the wrong-lock race in `iTermSlowOperationGateway`
  (with a test); mark `-[iTermHTTPConnection init]` unavailable; leave the
  two `pidinfo` lock sites without an assertion.
- **Item 5:** the project-file rewrites were Xcode, not the script (Q19).

Asked 2026-11-20. None of these blocks other work.

1. **Where the corpus lives.** [stored-state.md](stored-state.md) says
   `ModernTests/Resources`; it was committed at `tests/stored-state-corpus/`
   (4.7 MB, 81 files). Move it, or correct the document?
2. **How much restorable state to commit.** Four of the ten
   restorable-state databases are committed (3.4.0, 3.4.0 after a restore,
   3.7.8, and 3.4.0 upgraded to 3.7.8). The others are sanitized and proven
   but left out for size; some exceed 1 MB. Commit all ten gzipped (about
   1.4 MB in total)? The round-trip tests for session and arrangement
   restoration will want the 3.7.8 complex layout most.
3. **Please look at the corpus before pushing.** It is the only commit that
   adds data. A fresh reviewer extracted and read every string at every
   level and found only placeholders and made-up content, but a leak in a
   public repository cannot be undone.
4. **`tools/run_tests.expect` passes on a test name that does not exist**
   (it runs 0 tests and reports success). The sanitizer scripts now fail in
   that case. Should the normal runner fail too? Not changed.
5. **`tools/add_file_to_xcodeproj.rb` rewrites the project file** (about
   160 lines added and 270 removed, all reordering) when given a file in a
   synchronized folder, after printing that no change is needed. Authors
   revert it each time. Not changed.
6. **Three small items from the nil-lock audit:** assert at the two
   `pidinfo` ivar sites (that target has no beta assertion); mark
   `-[iTermHTTPConnection init]` unavailable; fix the wrong-lock race in
   `iTermSlowOperationGateway` (logged in [bugs.md](bugs.md)).

### Q17. Questions from the helper library and the Swift lints

Owner's answers so far (2026-11-20):

- **Whole-module compilation for Beta and Nightly: yes.**
- **The helper calls must be removed eventually**: they make the code
  hard to read. Recorded as a rule in decisions.md: scaffolding, removed
  in stage two, counted by the inventory.
- **Build type in Swift: add a `BETA` compilation condition** to the
  Development, Beta and Nightly configurations, with a test that it agrees
  with the C macro.
- **What the helpers do at the edges, and in general:** in release, what
  C does in practice (wrap, truncate, hardware shift masking, the
  processor's float conversion per architecture); in Development, Beta,
  Nightly and tests, assert aggressively. This replaces "clamps in
  release" for all helpers.
- **Stage two:** decided by the code database (no Objective-C refers to
  any type the file defines), recorded by a marker
  `// SWIFT-MIGRATION-STAGE: 2` that the gate verifies.
- The last item (ported code is held to a stricter standard than existing
  Swift) was information, not a question.
- **Added:** 2026-11-19.
- **Beta and Nightly builds compile Swift file by file.** Only the
  Deployment configuration sets whole-module compilation. In Beta and
  Nightly a helper defined in one file cannot be inlined into another, so
  `it_add` on `Int` becomes a call to an unspecialized generic function
  through witness tables, where Deployment gets one add and a branch. It is
  not a correctness problem, but ported hot code would run much slower in
  nightly builds than in release, and nightly timing would not predict
  release timing. Switch Beta and Nightly to whole-module compilation, or
  accept it?
- **How Swift learns the build type.** Swift cannot see the `BETA` macro.
  The helper library reads a constant, `iTermBetaAssertionsCrash`, defined
  in `DebugLogging.m` under `#if BETA`. The alternative is a Swift
  compilation condition in the Development, Beta and Nightly
  configurations, which would let `it_conservativeBetaAssert` compile to
  nothing in release, as [assertions.md](assertions.md) asks; today it is a
  load and a branch. Keep the constant, or add the build setting?
- **`it_shiftLeft`.** It reports a shift that loses set bits for unsigned
  types too, where C defines the result (code that relies on that uses
  `&<<`), and a negative count is reported and then shifts right, where C
  leaves it undefined. Confirm both, or say what they should do.
- **Float to integer.** Out-of-range values clamp, NaN gives 0, rounding
  is toward zero, and each is a beta assertion. The documents said only
  "defined result". Confirm.
- **Stage two and Swift concurrency.** The lints ban `async`, `await`,
  `Task` and `@MainActor` in migration Swift, as stage one requires.
  Nothing tells the lints that a file has reached stage two, where those
  become legitimate. How should a file be marked as stage two: a marker
  comment, a commit kind, or a list?
- **Ported code is held to a stricter standard than existing Swift.** A
  survey of the 981 Swift files in scope found 920 force unwraps, 158
  `as!`, 67 `try!`, 79 `fatalError` or `assert`, 384 unsafe pointer uses
  without a marker and 2,691 uses of Swift concurrency. This is as
  designed; it is recorded here so the gap is known.
- **Meanwhile:** the constant is used, the helpers behave as described, and
  every migration file is treated as stage one.
- **Answer:**

### Q16. Side effects on vm1 from collecting the stored-state corpus
- **Added:** 2026-11-19.
- **What happened:** an agent ran iTerm2 3.4.0, 3.5.0, 3.6.0 and 3.7.8 on
  vm1 to collect stored state. Old releases have no `-suite`, so they used
  the VM's real iTerm2 preferences. The agent moved the VM's existing
  iTerm2 state aside and restored it afterwards, removed everything it
  downloaded, and left vm1 running. Four things could not be fully undone:
  - `~/.zsh_history` on vm1: the agent's shells appended to it before it
    was backed up. zsh's 1,000-line limit dropped some of the oldest
    entries, and a few fake commands remain at the end.
  - `~/.config/iterm2` on vm1: a glob error deleted it before it was moved
    aside. The agent recreated its contents (three symlinks and an empty
    sockets directory) with new timestamps.
  - macOS asked repeatedly whether iTerm may control the Mac, and the agent
    pressed Deny. If macOS records that per bundle identifier, it applies
    to your own iTerm builds on vm1. Worth a look in System Settings.
  - The VM's clipboard held text that was not the agent's. It was replaced
    and then cleared.
- **Needed:** nothing, unless any of these matters to you. Say so if vm1
  should be restored from a snapshot.
- **The corpus** is at `tmp/stored-state-corpus/` (about 40 MB, not
  committed), with a README and a manifest per set. It contains the VM's
  account name, home path and host name, and nothing else real. Before any
  of it is committed it must be sanitized, and
  `tools/sanitize_iterm2_plist.py` does not yet cover the SQLite stores,
  the paste history archive, snippets, profile JSON or the export archive,
  and it fails on plists containing a control character (the hot key's
  character). Extending it is a later item.
- **For next time:** `tools/vm/qa.sh` and `docs/vm-qa.md` assume builds
  launched with `-suite qa`. They have no way to launch a release build,
  no general cleanup, and no way to copy files back, and `launch` turns
  window restoration off. If you want, the migration can extend them
  through the usual loop.
- **Answer:** (2026-11-20) "you can do whatever you want with the virtual
  machine. I don't care." Nothing to restore. The VM tooling
  (`tools/vm/qa.sh`, `docs/vm-qa.md`) may be extended to launch release
  builds, clean up and copy files back; queued with the next corpus
  collection run.

### Q15. Small questions from widening the inventory's scope
- **Added:** 2026-11-19, from the review of the inventory's scope change.
- **Stale files, delete?**
  - `SignedArchive/SignedArchive/resign/main.c` is compiled by no target of
    any project; `resign/main.m` replaced it.
  - The top-level `SearchableComboListView/SearchableComboListView.h` and
    six top-level `.swift` files there duplicate the copies in
    `SearchableComboListView/SearchableComboView/` and are in no project.
- **Files that only other targets compile.** The leaf ordering defers every
  file that a target other than the app's two main static targets compiles
  (frameworks, libraries, helper programs), so none of the 52 newly
  in-scope implementation files is offered. For the 16 `SIG*.m` files the
  other target is a static library that only the standalone sign, verify,
  extract and resign tools link. Should such a target defer a file at all,
  and is there a rule for porting code that lives in a framework or a
  helper (`ColorPicker`, `pidinfo`, the sandboxed worker)?
- **The Companion app.** `Companion/CompanionCore/Sources/CNoise/shim/cnoise_stubs.c`
  and `Companion/PushService/PushService-Bridging-Header.h` are the owner's
  C, compiled into the iOS Companion app. README section 2 says "the app or
  its helper programs", which the tools read as the Mac app. Is the
  Companion's small amount of C in scope?
- **Meanwhile:** the stale files are counted and deferred, never offered;
  the new directories' files stay deferred; the Companion's C is outside
  the scope.
- **Answer:** (2026-11-20)
  - Stale files: delete them.
  - Code in frameworks and helper programs: decide per target when the
    migration gets there. They stay deferred until then.
  - The Companion app's C: out of scope.

### Q12. Moving PSMTabBarControl under `sources/`: the freeze is lifted
- **Added:** 2026-11-19.
- **UNBLOCKED 2026-11-23:** the tab bar change was pushed to master and
  the owner said “The tabbar freeze is lifted.” The directory may be
  edited, and the move below may be done (“When it is safe”). The six
  nullability baseline entries in it can now be triaged and fixed.
- **Decided:** the owner agreed that `ThirdParty/PSMTabBarControl` may move
  to `sources/PSMTabBarControl`, since it is no longer third-party code in
  practice. That would reduce the scope rule to "everything under
  `sources/`, nothing under `ThirdParty/`".
- **Blocked:** a very large change to the tab bar is in progress in another
  checkout, and a directory move would conflict with it. Do not move it
  until the owner says it is safe.
- **When it is safe:** move it in a commit of its own, keeping the LICENSE
  file with the code; build and run the full suite; then, in a second
  commit, simplify the scope rule in `inventory.py`, `entry_points.py`,
  `codedb.py`, their tests and the process files, with a `decisions.md`
  entry; then recapture the compile commands and extract again.
- **Meanwhile:** the tools keep the exception for
  `ThirdParty/PSMTabBarControl`. Units in PSMTabBarControl are not started
  until the other change has landed, since ports there would conflict too.
- **Answer (2026-11-20):** not done yet. The work is in the checkout
  `~/git/iterm2-alt11` (on that date: `master`, one commit ahead of
  `origin/master`, "Add rich tab content", with 37 uncommitted changes).
  The signal that it is safe is that checkout pushing: its commits appear
  on `origin/master` and it has nothing left ahead or uncommitted in
  `ThirdParty/PSMTabBarControl`. The orchestrator checks by reading that
  checkout's state (never writing to it) and asks the owner to confirm
  before moving anything.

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

### R8. Two additions to the trivial conditions and one to translation-rules.md §4 (2026-12-08)

- **Added:** 2026-12-08, by the orchestrator, from the author of the
  `NSString(CommonAdditions)` port.
- **Evidence:** `NSString(CommonAdditions)` printed trivial, but its `.m`
  was compiled in two targets, one of them (`pidinfo`) with no bridging
  header, so the Swift had to be `public` for `pidinfo-Swift.h` to list it
  and two shared callers needed a conditional import of the generated
  header. Its header was also re-exported through `NSStringITerm.h`, which
  is in the bridging header, to a caller under the reserved
  `sources/Settings/` (`iTermColorPresets.m`), which needed an added import
  (allowed by reserved.md as forced by the port). The author stopped,
  reported, and finished on the orchestrator's choice; it cost about 45
  extra minutes. Separately, the author observed that NSString
  `-hasPrefix:` compares literally for a string made by Foundation but by
  canonical equivalence for a native Swift string bridged to NSString
  (U+2329 against U+3008), so a Swift body keeps both behaviors only by
  calling the method on the receiver as NSString.
- **Proposed:** (1) `qualify_unit.py` reports, as a MANUAL or a note on the
  trivial path, a unit whose `.m` is compiled in more than one target or in
  a target with no bridging header; (2) it reports a unit whose header is
  imported, directly or through another header, by a file under a reserved
  prefix; (3) translation-rules.md §4, “Categories on `NSString`”, gains
  the sentence about `-hasPrefix:` and `-hasSuffix:` above.
- **Answered 2026-12-08:** yes to all three. Part 3 is in
  translation-rules.md §4. Parts 1 and 2 are done: `qualify_unit.py`
  reports them as the trivial conditions T9 (one target, with a Swift
  bridging header) and T10 (no file under a reserved prefix reads the
  unit's header and uses what it declares), each of which keeps a unit
  off the trivial path with its reason shown (lifecycle.md §3). T10 counts
  a reserved file only when it uses a declaration of the header, because
  reading it alone was true of 392 of 680 units on the code database of
  2026-11-30 (large headers that the preferences files import reach most
  headers), and a file that only reads it needs at most an import line
  removed, which reserved.md allows. Against the tree before the port, both name
  `NSString(CommonAdditions)`: T9 the target `pidinfo`, and T10
  `iTermColorPresets.m`.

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
     removed, the decision is in bugs.md, and Q35 item 12 notes it.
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
     `bugs/2-wrong-behavior-edit-session-use-selected-profile-keeps-old-overrides.md`;
     also Q34 item 4). May they be fixed now? **Answer:** “Still reserved.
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
