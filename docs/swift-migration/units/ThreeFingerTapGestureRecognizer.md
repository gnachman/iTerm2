# ThreeFingerTapGestureRecognizer

Path: full (a light author found `target_` unretained and cleared by hand, which light
condition 9 sends to the full path). Files: `sources/MousePointer/ThreeFingerTapGestureRecognizer.h`
and `.m` (148 implementation lines, 106 body lines), compiled without ARC in `iTerm2Shared`.

## What it is
An NSObject that turns trackpad touch events into a "three-finger tap" and reports it by
`performSelector:withObject:` to a target view, passing the event of the last lift. Its owner
forwards its own touch and mouse events to it. A tap is: the touch count rises from 0 to exactly 3
without ever exceeding 3 and without falling and rising again, no touch moves, and every finger
lifts less than 1 second (wall clock, `+[NSDate timeIntervalSinceReferenceDate]`) after the first
landed. After a tap the next mouse up or right mouse up returns YES once (and clears the flag), so
the owner can swallow the synthetic click the trackpad also sends; mouse down and right mouse down
return the flag without clearing it. Any mouse down, mouse up, drag or scroll cancels a gesture in
progress (only the first-touch time is cleared).

## Qualifying output
`qualify_unit.py --db-base fa843208ec1f ThreeFingerTapGestureRecognizer` (exit 16): the database was
refused for this unit (34 commits behind, not all ports); its path line, for the record, was
`Path: light (not trivial: T1, T2, T8); requires: 3d, 9.` with MANUAL 2, 3d, 3e, 3f, 4g, 5c, 6, 9.
Settled by reading (the tree at 720693d53):
- 2: users are PTYTextView.m (creates, forwards touches, disconnects), PTYMouseHandler.m/.h
  (holds it, forwards mouse events), EventMonitorView.swift, iTermBrowserWebView.swift, and
  tests EventMonitorViewTests.swift and PTYMouseHandlerScrollWheelDispositionTests.m. The
  tool's `sources/Settings/EventMonitorView.m` is stale: that class is Swift now. 4 app files.
- 3d: one reflective site, `.m:78` `performSelector:withObject:` on `selector_`, registry CLOSED
  (reflective-sites.md): every caller passes `threeFingerTap:`. Requirement: `@objc(Name)` and a
  test through the door, which `testInitTargetAndSelectorReceiveTheLastLiftEvent` is.
- 3e: no key-value coding or observing of the class (no properties). 4g: no ivar is reached from
  outside the unit's code. Port plan: ModernTests/EventMonitorViewTests.swift (near line 475)
  looks up the ivar `target_` with XCTUnwrap; the port must make it accept `target` too, as
  this unit's `setFirstTouchTime` accepts `firstTouchTime`.
- 3f: `-cancel` has selector references, all of other classes' `cancel`; this class sends it only
  to self. The mouse selectors share names with NSResponder's but this is no responder, and its
  versions return BOOL. No caller reaches `cancel` or `getAndResetFired` from outside.
- 5c: main thread only. Every caller is an NSView event method (`touchesBeganWithEvent:`,
  `mouseDown:` ...) or PTYMouseHandler code called from them, or a view's init and dealloc/deinit.
- 6: not hot. PTYTextView.m:330 creates it once per text view; the rest run once per touch or
  mouse event, not per cell, line or frame.
- 9: see Ownership; the unretained `target_` is why this is the full path.

## API (header) and selectors
`-initWithTarget:selector:` (designated; target NSView, not retained), `-disconnectTarget`,
`-touchesBeganWithEvent:`, `-touchesEndedWithEvent:`, `-touchesMovedWithEvent:`,
`-touchesCancelledWithEvent:`, `-rightMouseDown:`, `-rightMouseUp:`, `-mouseDown:`, `-mouseUp:`
(each returns BOOL: YES means the caller should drop the event), `-mouseDragged`, `-scrollWheel`.
Private: `-cancel`, `-getAndResetFired`. Header has no nullability annotations; every parameter
is implicitly unwrapped in Swift. Swift callers use the imported names (`touchesBegan(with:)`,
`mouseUp(_:)`, `mouseDragged()`), so a port keeps those selectors with `@objc`.

## Runtime snapshot
Not taken in this commit (it needs its own build of the snapshot configuration); owed before the
first commit that changes the .m (arc or port). Expected: NSObject subclass, no protocols, no properties,
7 ivars (`numTouches_` i, `firstTouchTime_` d, `threeTouchTime_` d, `target_` @, `selector_` :,
`fired_` c, `_moved` c), 14 instance methods (12 public, `cancel`, `getAndResetFired`).

No xib or storyboard names the class (3a PASS); no NSCoding, defaults, arrangement or file (7,
3c PASS); no subclass, category or protocol (8 PASS; text search); not a lightweight generic.

## Ownership graph (condition 9)
- The recognizer holds nothing strongly. `target_` is an `NSView *` written without a retain and
  never released; the class has no `-dealloc`. `selector_` is a SEL. There is no block.
- PTYTextView (non-ARC): creates it in `-initWithFrame:` (retained by alloc), passes it to its
  PTYMouseHandler, and in `-dealloc` sends `disconnectTarget` then `release`. PTYMouseHandler
  (ARC) keeps it in a strong ivar, so the recognizer can outlive the text view; after the text
  view's dealloc its target is nil and nothing is sent to the freed view.
- EventMonitorView.swift: a strong optional, created in `awakeFromNib`, `disconnectTarget()` in
  `deinit`. iTermBrowserWebView.swift: a strong IUO, created in `init`, `disconnectTarget()` in
  `deinit`. PTYMouseHandlerScrollWheelDispositionTests.m disconnects in `tearDown`.
- The target holds the recognizer strongly; the recognizer's pointer back is unretained, so
  there is no cycle. A retaining `target_` (what a plain move to ARC would make of it) would be
  a cycle that leaks every terminal view, since owners disconnect only in their own dealloc.
  `testInitDoesNotRetainTheTarget` frees the view without `disconnectTarget` while the recognizer
  still points at it and checks the view is gone; a strong target fails it (`init_retain`).
- If the target were freed without `disconnectTarget`, `target_` would dangle: the next touch
  event would pass a freed view to `-touchesMatchingPhase:inView:` and a tap would message it.
  Every creator disconnects in its dealloc or deinit, so no user reaches this today.
- Retain, release, autorelease in the file: none. Inner pointers kept: none.
- Plan: the ARC step or port makes `target_` zeroing weak (`weak var target: NSView?` in Swift,
  `__weak` in Objective-C). Callers keep `disconnectTarget`, which still sets it to nil. The only
  difference is the dangling case above, which a weak pointer turns from a use of a freed object
  into a nil target; no caller reaches it. During the target's own dealloc a weak pointer already
  reads nil, and nothing sends to the recognizer then except `disconnectTarget`.

## Messaging nil
After `disconnectTarget`, `target_` is nil: the touch counts are asked `inView:nil` (all touches
of the event rather than those in the view; for a trackpad, whose touches are not in a view, the
same), and the tap's `performSelector:withObject:` goes to nil, so nothing is reported, but
`fired_` is still set and the next mouse up still returns YES
(`testDisconnectTargetStopsReportsToTheTarget` pins all three).

## Conversions
Strict-set warnings: 0 by `warning_survey.py file` (no strict run compiled the file); by reading,
the two NSUInteger-to-int count conversions below.
- `const int touches = [... count]` and `numTouches_ = [... count]`: NSUInteger to int; a count
  of fingers on a trackpad never nears 2^31. The port keeps `Int32` or widens to Int; no helper.
- `firstTouchTime_ && ...`: doubles used as booleans (nonzero). The port writes `!= 0`.
- DLog only: `(int)firstTouchTime_`, `(int)threeTouchTime_` (seconds since 2001, about 8.5e8,
  fits in Int32 until 2069) and `(int)(now - firstTouchTime_)`.
- Arithmetic table: no site needs an arithmetic helper or a wrapping operator.

Concurrency: no lock, queue, timer or thread API; every method runs on the main thread (5c).
Hot path: no (6 above). Unannotated dependencies the port needs: none (NSEvent, NSDate are SDK).

Assertions worth making: `numTouches_ >= 0` (it is a count). Unsafe constructs the port keeps:
none; `performSelector:withObject:` becomes `target?.perform(selector, with: event)`.

## Verifying runtime behavior
AppKit cannot build a touch event, so the tests answer the recognizer's one question of an event
(`touchesMatchingPhase:inView:`) from an NSEvent subclass, as EventMonitorViewTests does. What no
test reaches is a real trackpad: AppKit's own phase reporting. EventMonitorViewTests and
PTYMouseHandlerScrollWheelDispositionTests cover the owners' forwarding. Hands-on QA on a VM only
if the orchestrator has a concern.

## Tests
`ModernTests/ThreeFingerTapGestureRecognizerTests.swift`, 29 tests against the `@objc` interface;
no window is shown and no test waits on time. The 1 second limit is read as a value: the test
moves the recognizer's first-touch time back by 1.5 s or 0.5 s through the Objective-C runtime
(ivar `firstTouchTime_`, or `firstTouchTime` in a Swift class) before the last lift.
Each test and the mutation of the `.m` it was seen failing under (switch `TFTGR_MUTATION`, one
build, `mutation_run.py`, `Mutation run: PASS`; `began_three_count` reads the finger count 3
as 2 in all three landing checks):
- init: TargetAndSelectorReceiveTheLastLiftEvent (`init_nil_target`), DoesNotRetainTheTarget
  (`init_retain`).
- touchesBegan: CountsBeganAndStationaryTouchesInTheTargetView, FingersLandingOneAtATimeMakeATap
  (`began_phase`), TwoFingersAreNotATap (`began_three_count`), MoreThanThreeFingersCancelTheTap
  (`began_too_many`), CountFallingAndRisingCancelsTheTap (`began_concave`), ClearsTheFiredFlag
  (`began_fired`), FirstLandingForgetsAnEarlierMove (`began_moved`).
- touchesMoved: PreventsTheTap (`moved`).
- touchesEnded: CountsStationaryTouchesInTheTargetView (`ended_phase`),
  ReportsOnlyWhenTheLastFingerLifts (`ended_last`), TapSetsTheFiredFlag (`ended_fire_flag`),
  GestureOfOneSecondOrMoreIsNotATap (`ended_threshold_long`), GestureUnderOneSecondIsATap
  (`ended_threshold_short`), LiftBeforeThreeFingersForgetsTheStart (`ended_reset`),
  LastLiftLetsTheNextGestureTap (`ended_reset_all`).
- touchesCancelled: ForgetsTheGesture (`cancelled`).
- mouseDown, rightMouseDown: ReportsTheFiredFlagWithoutClearingIt and CancelsATapInProgress
  (`mouse_down`, `right_mouse_down`).
- mouseUp, rightMouseUp: ReportsAndClearsTheFiredFlag (`mouse_up`, `right_mouse_up`,
  `get_and_reset_fired`) and CancelsATapInProgress (`mouse_up`, `right_mouse_up`).
- mouseDragged, scrollWheel: CancelsATapInProgress (`mouse_dragged`, `scroll_wheel`); every
  CancelsATapInProgress test also under `cancel`.
- disconnectTarget: StopsReportsToTheTarget (`disconnect`).

Open questions: none blocking. The runtime snapshot is owed before the first commit that changes
the .m (arc or port).
