# iTermWeakBox (full path)

Over the cap: by 10 lines, for detail two review rounds asked for (the expected snapshot differences, the decxx
step's project edits and trailer, the mutation map, and the tests that already reach the unit).

Files: sources/Infrastructure/iTermWeakBox.h (27 lines) and .m (45), ARC, iTerm2SharedARC only; checked 2026-12-17 at
2ca9112bf. The class `iTermWeakBox<T>`, an NSObject subclass with a lightweight generic `T` holding one object weakly
(`+boxFor:`, readonly weak nonatomic `object`, `-init` NS_UNAVAILABLE, private `-initWithObject:` in the .m), and the
category `NSMutableArray(WeakBox)`: `-removeWeakBoxedObject:`, `-pruneEmptyWeakBoxes`. Evidence: main checkout
tmp/iTermWeakBox-evidence/ (before.txt, census-*.txt) and tmp/qualify-iTermWeakBox.txt.

## Qualify and census
- qualify_unit.py (database current at 2ca9112bf): `Path: full (not trivial: T2, T6, T8)`; FAIL 2 (5 files, stands);
  MANUAL 3f, 5c, 6, settled below. T2: ivar `_object`. T6: the block's `BOOL *` stop at .m:31, which the port drops.
- Census (entry_points.py): `+boxFor:` 2 sends (iTermEventTap.m 199, legacy .mm 91); the
  category methods 1 each (iTermEventTap.m 205, 453); no Swift, selector, KVC, registry, xib, scripting or test hit for
  any. 3f, settled (evidence "-object: text 96 (the selector is also a method of IntervalTreeEntry, ...)"): 7 `-object`
  sends are typed iTermWeakBox (the users below and the .m); the 23 `"object"` literals are archive, userInfo and JSON
  keys (NSData+iTerm.m 294, iTermNotificationCenter.m 68, TmuxGateway.m 32, FoldMark.swift 116, ...), none a box's KVC.
- Users (Swift's `WeakBox<T>` is another class): iTermEventTap.h 2 (import), 80 (`weakObservers`, generic);
  iTermEventTap.m 10 (import), 137 (ivar), 199, 205, 446 (`box.object`), 453; iTermBaseHotKey.m 158 (block parameter,
  `box.object`); NSArray+iTerm.m 13, 684 `castFrom:` in `-arrayByStrongifyingWeakBoxes`, which nothing calls; the legacy
  .mm 13 (import in `extern "C"`), 19, 59, 74, 91; LineBlock+Private.h 14 `@class iTermWeakBox<T>;` (bridged) and
  LineBlock.mm 23 (import), both unused. No Swift user: iTermEventTap.h is imported only by `.m` files. No `alloc`,
  `init` or `-initWithObject:` outside the .m.

## Blocker, found by a probe: an Objective-C++ user
iTermLegacyAtomicMutableArrayOfWeakObjects.mm uses the class. Probe (reverted): importing iTerm2SharedARC-Swift.h there
fails the build (C++ keywords in bridged headers: `operator`, `template`, `namespace`; `SCStreamDelegate` not found).
No `.mm` imports it today. The class exists for Objective-C++ (LineBlock.mm, a deferred hot path) and stays; its only
C++ is a `std::atomic<int>` sanity counter and `extern "C"`, so its `decxx` (a C11 `_Atomic int`, same sequentially
consistent operations) comes first (Plan 1). Its `@catch` rethrows, so ARC's exception safety does not matter.

## Behavior rows (each is a test below unless marked)
1. `+boxFor:x`: a new box each call, `object` is `x` itself, not retained. 2. After `x` dies `object` is nil.
3. `+boxFor:nil` (nonnull in the header; no caller) gives a nil `object`. 4. `-removeWeakBoxedObject:x` removes only
   the first box whose `object == x` (identity, not `-isEqual:`), order kept; no match, no change. 5. With nil, removes
   the first dead box (no caller can pass nil: `-[iTermEventTap removeObserver:]`'s callers pass self; tested in
   the port, whose Swift takes an optional; the test's declaration then turns nullable). 6. `-pruneEmptyWeakBoxes`
   removes every dead box, live ones kept in order.
7. A non-box element: Objective-C sends it `-object`, raising unless it answers (an NSNotification works); the port's
   `as!` traps for every non-box. No caller adds one (every add is `boxFor:`): the implicit assumption, a good
   assertion, is that every element is a box. Not tested.
8. `-init` and `+new` give an empty box at run time (NSObject's); no caller; after the port they trap (traps.md).
9. `castFrom:` in `-arrayByStrongifyingWeakBoxes` recognizes a box; a non-box maps to nil, which `mapWithBlock:` drops.

## Threads and ownership (concurrency table)
- The box: `_object` written once before publication, then only read; a weak load is atomic against the referent's
  deallocation on another thread, in Swift too (same runtime calls, or a side table). No lock, queue or thread API.
- Event tap boxes (referents iTermBaseHotKey): every use (iTermEventTap.m 199, 205, 306, 446, 453; BaseHotKey.m 158) is
  on the main thread: registration and main-thread notifications; the filter thread hops to main by
  `CFRunLoopPerformBlock` (iTermEventTap.m 100 to 114, 352 to 387). `_weakObservers` has no lock.
- Legacy array boxes (referents LineBlock): made and read on whatever thread copies or mutates a LineBlock (the mutation
  queue or main), and pruned there or in `-[LineBlock deinitializeClients]` (LineBlock.mm 455 to 472), which runs
  `[owner.clients prune]` in a `dispatch_async` to the main queue under gLineBlockMutex; always under the legacy class's
  process-wide `@synchronized` lock. 5c settled: not one thread, so no thread assertion for the class.
- The category takes none either: its methods are generic operations on the caller's array and touch no
  main-thread state.
- Ownership: holds nothing strongly; no delegate, block, timer or observer; held by the arrays named above.

## Nullability, nil, conversions
- `+boxFor:` and `-removeWeakBoxedObject:` take nonnull arguments; every caller's is non-nil (a hot key's `self`; a
  fresh `cowCopy` result or a `strongObjects` element, LineBlock.mm 2970, 2995). Rows 3 and 5 show the Objective-C
  tolerates nil, so the port declares both optional (safe). Messaging nil: none in the unit.
- `.m:31` stores an NSUInteger index in `const NSInteger i`, `.m:34` passes it back: an index or NSNotFound
  (NSIntegerMax), no change of value. The port uses `Int?` with no conversion. Arithmetic table: no row.
- Unannotated dependency NSArray+iTerm.h (`it_removeObjectsPassingTest:`, which collects indexes then removes them):
  the port does the same with `indexesOfObjects(passingTest:)` and `removeObjects(at:)`.

## Checks that found nothing
- Strict-set warnings: 0 by `warning_survey.py file` (no strict run compiled the file); by reading, the index above.
- Superclass NSObject; no subclass, protocol, stored state, archive, default, xib or responder action; nothing unsafe.
- Hot path (6, settled; evidence "LineBlock.mm:166 sends count"): no. That `count` is a BETA-only check reading no box.
  Boxes are made per hot key registration and one per LineBlock copied (`cowCopy`, iTermLineBlockArray.m 894, 916), each
  beside a far costlier `copyDeep:NO`; read per copy-on-write mutation; nothing per character, cell or line.

## Runtime snapshot (runtime_snapshot.sh), main checkout tmp/iTermWeakBox-evidence/before.txt
iTermWeakBox: `language objc`, NSObject; ivar `_object` `@` weak; `+boxFor:` `@24@0:8@16`; `-.cxx_destruct`,
`-initWithObject:` `@24@0:8@16`, `-object` `@16@0:8`; property `T@,R,W,N,V_object`. NSMutableArray lists
`-pruneEmptyWeakBoxes` `v16@0:8`, `-removeWeakBoxedObject:` `v24@0:8@16` (iTerm2.debug.dylib), unchanged by the port.
Expected differences: `language swift`; `-initWithObject:` gone (private, no caller); `-init` a trap; and, by a probe
compiled with Swift 6.4 in Swift 5 mode, property `T@,N,R,Vobject` (no `W`), ivar `object` encoded `?`, no weak ivar
layout. No Swift form keeps `T@,R,W,N,V_object`: `weak var` keeps `W` but adds a setter (traps.md). Harmless: the
reference is still weak, and nothing reads these attributes (census: KVC, selector references and registry 0; no
archive).

## Plan and planned declaration
1. `decxx` of the legacy file, `Swift-Port: iTermWeakBox kind=decxx` (as 0e50973a0), before the port: `git mv` the `.mm`
   to `.m` and edit project.pbxproj by hand (pbxproj_swap.py does not rename): file reference near 6725 (path, comment,
   `sourcecode.cpp.objcpp` to `sourcecode.c.objc`), build file near 1709, group 11280 and Sources 19840 comments. Gated
   by ModernTests/LineBlockTests.swift (drives `cowCopy` and clients). No `annotate`, `arc`, `undynamic`, `explicit`.
2. `test`: ModernTests/iTermWeakBoxTests.m, Objective-C, declaring `@interface iTermWeakBox : NSObject` (non-generic,
   `id object`, `+boxFor:(nullable id)`) and the category locally, so it compiles against both and can pass nil.
3. `port`: iTermWeakBox.swift, .h and .m deleted with pbxproj_swap.py. Users drop `<id<...>>` (an `@objc` class is not
   generic): iTermEventTap.h (`@class iTermWeakBox;`), .m 137, 446 (and drops its import at 10), BaseHotKey.m 158.
   NSArray+iTerm.m (non-ARC iTerm2Shared) and the legacy `.m` import the generated header (traps.md: `id`-send and
   non-ARC bridging traps). LineBlock.mm drops its import, LineBlock+Private.h its generic `@class`, which would clash
   with the generated one.
4. `@objc(iTermWeakBox) final class iTermWeakBox: NSObject`; `@objc weak let object: AnyObject?` (loses `W` and the weak
   layout, see the snapshot); `private init(object: AnyObject?)`; `@objc(boxFor:) static func box(for: AnyObject?) ->
   iTermWeakBox`. `AnyObject`, not `Any`, so the referent is not bridged and identity holds. `extension NSMutableArray`:
   `@objc(removeWeakBoxedObject:) func removeWeakBoxedObject(_: AnyObject?)` (first index whose box's `object ===`
   the argument, `removeObject(at:)`), `@objc(pruneEmptyWeakBoxes) func pruneEmptyWeakBoxes()`; `as!` asserts row 7.

## Tests (ModernTests/iTermWeakBoxTests.m; deterministic, no threads; referents released in `@autoreleasepool`)
Rows 1 to 4, 6, 9 (also: class name; an equal distinct string stays; empty prune; strongify [box(a), dead, @"x"] is
[a]). Mutations, `TEST_RUNNER_` switch, two builds (five, then two): `boxFor:` stores nil; `object` is a sentinel when
nil; remove uses `isEqual:`, the last match, or drops the last box on no match; prune removes nothing, or adds a box to
an empty array. Also reaching the unit: iTermEventTapModeTests.m 50 to 60 (`-pruneEmptyWeakBoxes` via `-desiredMode`),
LineBlockTests.swift (`+boxFor:` via `cowCopy`). The new tests reach every line the port keeps.
