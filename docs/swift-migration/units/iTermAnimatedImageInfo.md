# Dossier: iTermAnimatedImageInfo (full path)

Gathered 2026-12-14 in lane 5 at current master. Commands and outputs are kept in the lane's `tmp/aii/` for the reviewer (not committed); the database answers are INCOMPLETE only for the usual reasons (475 stale units, mostly through the `iTermBijection.h` deletion and edits to `iTermAdvancedSettingsModel.h` and `VT100Token.h`, so every sender found was also checked with `git grep`; 8 registry gaps, none in reach, below) and agree with `git grep`.

## Unit

`sources/InlineImages/iTermAnimatedImageInfo.{h,m}`: one `NSObject` subclass, 68 lines, target `iTerm2SharedARC`, ARC. It answers which frame of an animated GIF to show at a given time. `iTermImage.delays` holds cumulative end times (`iTerm2SandboxedWorker/iTermImage+ImageWithData.m` near line 155 appends the running sum of frame durations), one per frame; `images` holds the frames, same count (`-[iTermImage initWithCoder:]` rejects a mismatch when `delays` is non-empty).

| Member | Behavior |
|---|---|
| `-initWithImage:` | nil for a nil image or `delays.count == 0`; else keeps the image, `_maxDelay = delays.lastObject` (the last, not the largest), `_creationTime = +[NSDate timeIntervalSinceReferenceDate]` |
| `-frameForTimestamp:` | paused: `_lastFrameNumber`. Else `delay = fmod(timestamp - _creationTime, _maxDelay)`; first `i` with `delays[i] >= delay`, stored in `_lastFrameNumber`; none (NaN from a zero `_maxDelay` or a NaN or infinite timestamp): stores and returns 0. Reads `_image.delays` live on every call |
| `paused` / `-setPaused:` | plain `BOOL` property; the custom setter only assigns |
| `-currentFrame` | paused: `_lastFrameNumber`; else `frameForTimestamp:` of now |
| `-currentImage`, `-imageForFrame:` | `_image.images[self.currentFrame]`, `_image.images[frame]` (`int` to `NSUInteger`; out of range raises) |

## Census, snapshot, reflective reach, resources

| Check | Result |
|---|---|
| Users | one file: `sources/InlineImages/iTermImageInfo.m` (`initWithImage:` at :131 and :215; `setPaused:` :254; `frameForTimestamp:` :300 and :335; `imageForFrame:` :346 and :374). No Swift user, no test. `currentFrame`, `currentImage`, `paused` (getter), `-init`: no sender (census `class`: the nonzero counts for `currentImage`, `paused`, `setPaused:` are `iTermBackgroundImageRotationManager`, `PTYTask`, `iTermImageInfo`, `iTermMetalView`; `git grep -w`) |
| Runtime snapshot (`runtime_snapshot.sh`, arm64, Development, ASan) | ivars `_creationTime d`, `_image @"iTermImage"` strong, `_lastFrameNumber i`, `_maxDelay d`, `_paused B`; methods `-currentFrame i16@0:8`, `-currentImage @16@0:8`, `-frameForTimestamp: i24@0:8d16`, `-imageForFrame: @20@0:8i16`, `-initWithImage: @24@0:8@16`, `-paused B16@0:8`, `-setPaused: v20@0:8B16`, `.cxx_destruct`; properties `currentFrame` `Ti,R,N`, `currentImage` `T@"NSImage",R,N`, `paused` `TB,N,V_paused`. No protocols |
| Superclass, subclasses, categories, protocols | `NSObject`; none in either language; none; none adopted or implemented undeclared |
| xib, storyboard, sdef, plist, First Responder actions | none (qualify 3a, 3b; the class is no responder) |
| Reflective sites in the unit; sites elsewhere that reach it | none; none: census by-name, selector-reference, KVC and registry columns are 0 for every selector. The 8 unregistered dynamic sites (menu actions, responders, forwarding adapters, KVO on defaults) cannot reach an object that is never a menu target, responder, forwarding target or observed object |
| Stored state (`NSCoding`, defaults, arrangements, files) | none (qualify 3c, 7; the owner archives `iTermImage`, never this class) |
| Strict-set warnings (`warning_survey.py file`) | 4: `-Wsign-compare` :43 (`int i` vs `count`); `-Wsign-conversion` :44, :61, :65 (`int` index to `NSUInteger`). No `explicit` commit: the port writes the conversions out (below) |
| Unannotated dependencies | `iTermImage.h` (no nullability): `delays` and `images` import as `NSMutableArray!`. No `annotate` commit: annotating `iTermImage.h` would add only `null_unspecified` (nullability.md section 3), which changes nothing Swift sees, and the Swift choice for each member used is stated below |

## Concurrency (concurrency.md section 10)

The unit has no lock, queue, atomic or block. Every read or write of its mutable state (`_paused`, `_lastFrameNumber`) happens inside `@synchronized` on the owning `iTermImageInfo` (`self` there, never nil; recursive). One `iTermImageInfo` owns each instance in its private `animatedImage` (a class-extension property, reached only in `iTermImageInfo.m`); `iTermImageInfo` objects are shared between the main thread and the Metal driver's queue through the image registry.

| Method | Thread | Lock held | How known |
|---|---|---|---|
| `-initWithImage:` | main (lazy decode, `dispatch_sync` to main, :131); any thread under `ImageRegistry.mutex` (`setImageFromImage:data:`, :215) | owner's | reading; all ivars written before the object is published |
| `-setPaused:` | main (context menu, `PTYTextView+ARC.m` near 2232, through `-[iTermImageInfo setPaused:]`) | owner's | reading |
| `-frameForTimestamp:` | Metal driver queue (`iTermImageRenderer.m` :143 `keyForRun:` and :152, through `iTermImageInfo` :300 and :335); main (`iTermTextDrawingHelper.m` near 4294, `PTYTextView.m` near 5190, through :335) | owner's | reading |
| `-imageForFrame:` | as `frameForTimestamp:` (:346, under the lock); `-[iTermImageInfo firstFrame]` (:374, no lock, no caller found) | owner's, or none | reads only `_image` (set once) and `images` (never changed after decoding) |
| `currentFrame`, `currentImage`, `paused` | no caller | n/a | census |

The port takes no lock and adds no thread assertion: two threads call it by design, so there is no affinity to assert, and Swift cannot check that another object's `@synchronized` is held. The class's doc comment states the contract: not thread-safe; callers serialize every call (the owner does it with its lock). Swift exclusivity checks see only instantaneous reads and writes of `paused` and `lastFrameNumber`, never an overlapping access, so they cannot fire. Review checks that nothing in `iTermImageInfo.m` moves a call outside its lock.

## Ownership, nil, numbers, assumptions, hot path

- **Ownership.** Held strongly only by its `iTermImageInfo` (`_animatedImage`, replaced on reload). Holds its `iTermImage` strongly. No delegate, back-pointer, block, timer or observer.
- **Nil.** `image` nil and `delays` nil both give nil (count 0); nil `delays` needs a decoded image whose archive lacked the key, which the worker never writes, but the port keeps it. `images` is never nil (`-[iTermImage init]` and `-initWithCoder:` both set it), so its implicit unwrap is safe. The caller passes a possibly nil image (:131, `imageWithCompressedData:` fails to nil), so the Swift parameter is `iTermImage?`. `-[iTermImageInfo setPaused:]` messages a nil `_animatedImage` for a still image: the caller's code, unchanged.
- **Numbers.** `int` frame and loop index (`Int32` in Swift; frame counts are bounded by memory far below 2^31, so `Int32(i)` and `Int(frame)` are plain conversions). Doubles: `timestamp - _creationTime` (exact when the two are within a factor of two) and `fmod`, which Swift's `truncatingRemainder(dividingBy:)` matches exactly, NaN and negative results included; `remainder(dividingBy:)` and a floor modulo do not. No arithmetic helper or wrapping operator: the arithmetic table is empty.
- **Assumptions.** Delays are NSNumbers (secure decoding allows only `NSMutableArray` and `NSNumber`), cumulative, and as many as the frames, and nothing mutates `delays` after an `iTermImage` is built (written only by the worker's decoder, `-init` and `-initWithCoder:`). A beta assertion at init, `images.count == delays.count`, is cheap and fits (assertions.md); not in `frameForTimestamp:`, which is per line.
- **Unsafe constructs kept.** None: no pointer, C array or C library call (`fmod` becomes `truncatingRemainder`).
- **Hot path.** `-frameForTimestamp:` runs once or twice per image run per visible line on each refresh, on both threads; the owner cleared the port on 2026-12-14 (“iTermBijection and iTermAnimatedImageInfo may be in a hot path but they are both quite simple. Why give up on them?”). Today each call sends `delays`, `count`, `objectAtIndexedSubscript:` and `doubleValue` per frame visited. The port copies the delays into a `[Double]` once at init and loops over it, so its per-call cost should fall; the port commit carries the measured before and after (below).

## Plan

**Step 3, `test`.** `ModernTests/iTermAnimatedImageInfoTests.m`, Objective-C, declaring the class locally under `NS_ASSUME_NONNULL` (`-(nullable instancetype)initWithImage:(nullable iTermImage *)`, since the nil tests pass and expect nil; `frameForTimestamp:`, `imageForFrame:`, `currentFrame`, `currentImage`, `paused`) and importing `iTermImage.h` and `iTermImageInfo.h`, never the unit's header. Objective-C, not Swift, because Swift tests would need the unit's header in the bridging header first (traps.md, “Bridging a header can break `id` sends”), and these tests then run unchanged against the port. Fixtures: `[[iTermImage alloc] init]` with NSNumber delays and as many distinct 1x1 `NSImage`s added to its mutable arrays before the object is created, never after. Delays are hundreds of seconds and every probe is at least 250 s from a boundary, bracketed by `t0`/`t1` read just before and after `initWithImage:`, so nothing depends on speed. Exact boundaries use the creation time found exactly: with delays (1000, 2000), bisect over doubles between `t0 + 1500` (frame 1) and `t1 + 2500` (frame 0) to the first timestamp giving frame 0, which is exactly `c + 2000`. Each test is seen failing under its named mutation of the Objective-C body:

| Test | Asserts | Mutation that must fail it |
|---|---|---|
| nil image, and still image (empty delays), give nil | `XCTAssertNil` both | the `return nil;` guard made `if (NO)` |
| one-frame delays (1000) gives an object | non-nil | `count == 0` made `count <= 1` |
| frames inside each interval and after wrapping, delays (1000, 2000, 3000) | offsets 500, 1500, 2500, 3500, 4500 give 0, 1, 2, 0, 1 | `>=` made `<=`; `fmod(...)` made `offset`; `fmod` made `remainder` (2500 gives 0) |
| the period is the last delay, not the largest, delays (1000, 3000, 2000) | offset 2500 gives 0 | `_maxDelay` from `@max.doubleValue` |
| a timestamp before creation | offset -500 (delays 1000, 2000) gives 0 | `fmod` made a floor modulo (gives 1) |
| exact boundaries, from the bisected `c` | `c` gives 0; `c + 1000` gives 0; its next double up gives 1; `c + 2000` gives 0 | `>=` made `>` |
| zero total delay, delays (0, 0) | offsets 0.5 and 1000 give 0 | the final `return 0;` made `return 1;` |
| NaN and infinite timestamps | both give 0 | the same |
| the fall-through resets the remembered frame | offset 1500 gives 1, NaN gives 0, pause, offset 1500 gives 0 | `_lastFrameNumber = 0;` deleted |
| paused before any query | pause, offset 1500 gives 0 | the paused early return made `if (NO)` |
| paused holds the last frame | offset 1500 gives 1, pause: offset 500 gives 1, `currentFrame` 1, `currentImage` is `images[1]` (`===`); unpause: offset 500 gives 0 | `_lastFrameNumber = i;` deleted; `setPaused:` body made `_paused = NO;` |
| `paused` reads back | NO, then YES after setting | `setPaused:` body made `_paused = NO;` |
| `currentFrame` uses the current time | delays (0, 1000); spin until `timeIntervalSinceReferenceDate > t1` (the clock only; no sleep); `currentFrame` is 1 | `currentFrame` made `frameForTimestamp:0` |
| `imageForFrame:` | each `i` gives `images[i]` (`===`) | body made `images[0]` |
| through the owner: `iTermImageInfo initWithCode:`, `setImageFromImage:data:nil` with delays (1000, 2000) | `animated` YES; `frameForTimestamp:` offset 1500 gives 1; `paused = YES` then offset 500 gives 1 and `animated` NO | `setPaused:` body made `_paused = NO;` |

**Step 4.** Nothing: no `annotate` (the census table says why), no `arc`, `undynamic`, `decxx`, and no `explicit` (the strict hits are the `int`/`NSUInteger` mixing the Swift types settle).

**Step 5, `port`.** Delete the `.h` and `.m`; `iTermImageInfo.m` drops its import of the unit's header (it already imports `iTerm2SharedARC-Swift.h`, line 12); project file by `pbxproj_swap.py`. Shape: `@objc(iTermAnimatedImageInfo) final class iTermAnimatedImageInfo: NSObject` with `private let image: iTermImage`, `private let delays: [Double]` (copied once from `image.delays` with `-doubleValue` of each `NSNumber`, never by bridging to `[Double]`, which fails for an `NSNumber` that is not exactly a `Double`), `private let creationTime`, `private let maxDelay` (`delays.last`), `private var lastFrameNumber: Int32 = 0`, `@objc var paused = false`; `@objc(initWithImage:) init?(image: iTermImage?)` (returns nil when `image` or its `delays` is nil or empty); `@objc(frameForTimestamp:) func frame(forTimestamp: TimeInterval) -> Int32` with `truncatingRemainder` and `firstIndex(where: { $0 >= delay })`, storing the result or 0 in `lastFrameNumber`; `@objc var currentFrame: Int32`; `@objc var currentImage: NSImage`; `@objc(imageForFrame:) func imageForFrame(_: Int32) -> NSImage`, reading `image.images` live (it is only read once per cache miss). The snapshot after must match in meaning: same selectors and encodings; ivars vanish and `paused` becomes `TB,N,Vpaused` (classified); `-init` becomes a trapping stub (no sender; the commit message says so, traps.md “`-init` marked `NS_UNAVAILABLE`”). **Timing:** a throwaway test, never staged, times 1,000,000 calls of `frameForTimestamp:` landing in the last frame for 10-frame and 100-frame images, once against the Objective-C before deleting it and once against the Swift, in the same Development build kind; the message gives ns per call for each.

**Runtime verification.** The tests reach every method and the owner's paths; drawing adds nothing the owner test does not. No app change or VM check is planned.

## Open questions

- None blocking. `-[iTermImageInfo setPaused:]` before the lazy load, or a `setImageFromImage:data:` after a pause, would leave the new instance unpaused while the owner says paused; the menu item appears only for a loaded animated image and the registry decodes before display, so no user reaches it. Not filed.
