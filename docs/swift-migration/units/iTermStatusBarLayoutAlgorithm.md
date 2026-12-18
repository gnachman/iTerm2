# iTermStatusBarLayoutAlgorithm (full path)

Files: sources/StatusBar/Core/iTermStatusBarLayoutAlgorithm.h (42 lines), .m (66), ARC, iTerm2SharedARC; checked
2026-12-17 at 2ca9112bf. The abstract root of the status bar layout algorithms: `mandatoryView` (nullable, readonly, strong),
`removeEmptyComponents` (readwrite BOOL), a factory picking a Swift subclass by a setting, a designated initializer, an
abstract `-visibleContainerViews`, and `+alloc` asserting for the root class. The header also declares NS_ENUM
`iTermStatusBarLayoutAlgorithmSetting` (Stable 0, TightlyPacked 1) and `extern const CGFloat
iTermStatusBarViewControllerMargin` (10, in the .m). Evidence: main checkout tmp/iTermStatusBarLayoutAlgorithm-evidence/.

## Qualify and census
- `qualify_unit.py`: `Path: full (not trivial: T2)`; FAIL T2 (the two ivars, real), 2; MANUAL 5c; else PASS.
- 2, FAIL stands, 8 files. App: iTermStatusBarViewController.m 95 (factory), iTermStatusBarBaseLayoutAlgorithm.swift 30
  (`super.init`), iTermStatusBarStableLayoutAlgorithm.swift 90 (`mandatoryView`). Tests: StatusBarNullabilityTests.m 47,
  and iTermStatusBarBaseLayoutAlgorithmTests.swift 96, ...WidthTests.swift 15, iTermStatusBarStableLayoutAlgorithmTests
  .swift 112, which call the factory as Swift imports it, the convenience initializer `init(containerViews:mandatoryView:
  statusBarWidth:setting:removeEmptyComponents:)`; iTermStatusBarTightlyPackedLayoutAlgorithmTests.swift 234.
- 5c, settled: main thread; the one app entry, the view controller's `-layoutAlgorithm`, is called from `-viewWillLayout`.
- Census (`entry_points.py class`, complete; a later `method` query was INCOMPLETE for files outside StatusBar):
  factory objc 1; init objc 2 (the factory's two sends), swift 3 (Base's `super.init`, two inherited initializers);
  `-mandatoryView` swift 2 (Base.swift:59, Stable.swift:90), objc 1 the view controller's own method (its .m 96);
  `-removeEmptyComponents` swift 1, Base.swift:49 in `unhiddenContainerViews()`, its only app reader; its objc 4 and
  the setter's objc 3 are sends to iTermStatusBarAdvancedConfiguration (no caller sets this class's flag);
  `-visibleContainerViews` objc 1. By name, tests only: TightlyPacked tests 26-32, 83-88 send the factory selector
  through an `@objc` protocol, and StatusBarNullabilityTests.m sends it to the class it looks up by name through its own;
  Base ObjC tests 15-19, 40-44 send the initializer's; Base tests 125 hold it as a string.
  No KVC, registry, xib, sdef or plist hit; the five open registry sites cannot name these selectors. Subclasses: Swift
  only (Base; Stable, TightlyPacked); no Objective-C subclass or category (`git grep`). It adopts no protocol; the only
  protocols naming its selectors are the test protocols above (iTermStatusBarBaseLayoutAlgorithmTestInterface,
  TightlyPackedLayoutSelectors, StatusBarNullabilityTestsLayoutAlgorithmFactory, StatusBarNullabilityTestsLayoutAlgorithm).

## Behavior rows (T tested today, N new test planned, - not tested)
1. Factory: setting 0 makes `iTermStatusBarStableLayoutAlgorithm`, 1 `...TightlyPacked...`, by `[[X alloc]
   initWithContainerViews:...]` with the four arguments unchanged (T: Stable and TightlyPacked tests check the class).
2. Factory, any other raw value (a profile's `"algorithm"` by `unsignedIntegerValue`, iTermStatusBarLayout.m 47, or
   `decodeIntegerForKey:` at 62) returns nil; the view controller sends `visibleContainerViews` to nil, shows nothing,
   and its nonnull `-visibleComponents` (.m 80) returns nil; only a hand-edited profile reaches this (T).
3. Init stores `mandatoryView` (same pointer) and `removeEmptyComponents`; ignores `containerViews` and the width, which
   Base keeps (T: direct reads; also Base and Stable tests, and a nil mandatory view in StatusBarNullabilityTests).
4. The setter changes the getter's answer (T; no app caller). 5. Root `-visibleContainerViews` fails `assert(NO)` in
   every build (no configuration defines NDEBUG); Base overrides it (-). 6. `+alloc` on the root class fails `assert(NO)`
   (-). 7. `-init`, `+new` NS_UNAVAILABLE, no caller (-). 8. The margin is 10 (T: Base tests' right margin of 10).

## Nullability, threads, ownership, hot path
- The factory's nonnull return was false (row 2); the `annotate` step made it and the private
  `-[iTermStatusBarViewController layoutAlgorithm]` return `nullable`.
  `containerViews` nonnull is harmless either way: a nil NSArray bridged into a nonnull Swift `[T]` parameter becomes an
  empty array, which Base's Swift initializer already receives today. Messaging nil: only the view controller's.
- Threads: main only (5c); no lock, queue or timer; state set before hand-out; no thread assertion (no body depends on
  it; the orchestrator agreed). Holds `mandatoryView` strongly, nothing else. Hot path: no, once per layout (6 PASS).

## Checks that found nothing
- Strict-set warnings: 0 by `warning_survey.py file` (no strict run compiled the file); no implicit conversion by
  reading. Stored state: none (7, 3c); the enum's raw values are stored under the profile key `algorithm` and by
  iTermStatusBarSetupElement.m 92, 104 (key `layoutAlgorithm`), and keep their declaration.
- Arithmetic table, conversions, unsafe constructs kept, unannotated dependencies, reflective sites, xibs, First
  Responder actions, KVC/KVO, sdef: none (3a to 3f, census, reading). Runtime check beyond tests: none; the one app
  path, -[iTermStatusBarViewController viewWillLayout], calls the factory the tests call, and only the crash-only rows
  5 to 7 are untested.

## Runtime snapshot (runtime_snapshot.sh, Development arm64 ASan), before.txt
`language objc`, superclass NSObject; ivars `_mandatoryView` (strong) and `_removeEmptyComponents` (`B`); `+alloc`
`@16@0:8`; the factory `@52@0:8@16@24d32Q40B48`; `-.cxx_destruct`; the initializer `@44@0:8@16@24d32B40`;
`-mandatoryView` `@16@0:8`; `-removeEmptyComponents` `B16@0:8`; `-setRemoveEmptyComponents:` `v20@0:8B16`;
`-visibleContainerViews` `@16@0:8`; properties `T@"iTermStatusBarContainerView",R,N,V_mandatoryView` and
`TB,N,V_removeEmptyComponents`. After the port: `language swift`, ivars without `_`, the attributes as Swift writes
them (`T@"iTermStatusBarContainerView",N,R,VmandatoryView`, `TB,N,VremoveEmptyComponents`), the same selectors and
encodings, the factory's result `iTermStatusBarLayoutAlgorithm?` instead of `instancetype` (nothing sends it to a
subclass; the encoding stays `@`), `+alloc` gone (Swift refuses `override class func alloc()` and `@objc(alloc)`:
probe.swift), and a trapping `-init` stub (traps.md, “`-init` marked
`NS_UNAVAILABLE`”; Base has none today); the port's message names each change.

## Plan
1. `extract` (landed): the NS_ENUM and the `extern const` are in sources/StatusBar/Core/iTermStatusBarLayoutAlgorithmSetting.h,
   imported by the old header and the bridging header; the margin's definition is in iTermStatusBarViewController.m.
2. `annotate` (landed): the factory and the view controller's `-layoutAlgorithm` are `nullable`; the factory's Swift name
   is `makeLayoutAlgorithm(containerViews:mandatoryView:statusBarWidth:setting:removeEmptyComponents:)`.
3. `test`: the tests below; StatusBarNullabilityTests.m imports the setting header, not the unit's, and sends the
   factory through local protocols to `NSClassFromString(@"iTermStatusBarLayoutAlgorithm")` (a local `@interface`
   would clash with the real one, which iTermStatusBarTextComponent.h imports until the port).
4. `port`: iTermStatusBarLayoutAlgorithm.swift; .h and .m deleted with `pbxproj_swap.py`. iTermStatusBarComponent.h,
   iTermStatusBarLayout.h, iTermStatusBarViewController.h import the setting header instead; the view controller's .m
   drops its import (it already imports the generated header, which forward-declares bridged enums).
5. Declaration: `@objc(iTermStatusBarLayoutAlgorithm) class iTermStatusBarLayoutAlgorithm: NSObject` (not final);
   `@objc let mandatoryView: iTermStatusBarContainerView?`; `@objc var removeEmptyComponents: Bool`; the factory as
   `class func makeLayoutAlgorithm(containerViews:mandatoryView:statusBarWidth:setting:removeEmptyComponents:) ->
   iTermStatusBarLayoutAlgorithm?`, the annotate step's Swift name, with its selector in `@objc(...)`, switching with
   `@unknown default: return nil` (row 2; translation-rules.md section 5); the designated `init`, `@objc(...)` with its
   selector, assigning both properties, `super.init()`, then `it_assert(type(of: self) !=
   iTermStatusBarLayoutAlgorithm.self)` for `+alloc`'s check (row 6: the crash moves to the initializer);
   `@objc func visibleContainerViews()` calling `it_fatalError` (row 5). Base and every test compile unchanged.

## Tests (ModernTests/iTermStatusBarLayoutAlgorithmTests.swift; deterministic, main thread)
- Unknown setting, raw 2 and `UInt.max`, gives nil (row 2); a mandatory view is the identical object, and none given
  gives none, for both settings; the flag reads back as given, and the setter changes it (rows 3, 4).
- Mutations, one build, switch `TEST_RUNNER_LAS_MUT` (log: main checkout tmp/las-test-evidence/): `unknownStable` (an
  unknown setting makes Stable), `stableNil` (Stable gives nil: StatusBarNullabilityTests), `dropMandatory`,
  `firstAsMandatory`, `firstIfNone`, `invertFlag`, `setterNoop`; each failed its own test, the switch off passed
  (81 tests, `-nullability`, Verdict: PASS). Margin: Base tests; raw values: their header, which the port keeps.
