# Hot paths

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

Units deferred until everything else is done, under
[performance.md §2](performance.md), each with the reason. A unit that turns
out to be a hot path while being worked on is added here, its claim is
dropped, and work moves on. Anything in a hot path needs the owner before it
is started ([workflow.md §3](workflow.md)).

## What counts as a hot path

The owner answered the question on 2026-12-12 (decisions.md, 2026-12-12):
“Once per visible line would definitely be a hot path. Once per refresh,
less so, but still toasty. We want to hit 120 hz which gives us a time
budget of ~8ms per refresh, including drawing which can easily use up most
of that budget. Don't sweat 10 microseconds, but 1 millisecond of added
work would be a huge problem.”

- **Hot:** code that runs once per character, per cell, per token, or once
  per visible line of a refresh (including once per changed or dirty line).
  Such a unit is listed here and deferred.
- **Not hot by itself, but on a budget:** code that runs once per screen
  refresh (once per frame). A refresh at 120 Hz has about 8 ms, and drawing
  can use most of that. About 10 microseconds of added work per refresh
  does not matter; about 1 millisecond is a huge problem. A unit whose
  added work per refresh is at most about 10 microseconds (a getter, a
  comparison, a small dictionary built from a few values) is ported on the
  ordinary path and is not listed here. One whose added work could be more
  than that is measured, and if the measurement is well above 10
  microseconds it goes to the owner before it is ported.
- **How an author shows it.** For trivial work, reasoning from the code in
  the dossier (or, on the trivial path, the hand-back): what runs per
  refresh, and why it costs at most about 10 microseconds (no loop over lines,
  cells or a collection that grows with the screen or the scrollback, no
  I/O, no lock that another thread holds for long). When in doubt, a
  measurement: the per-call time of the ported method over many calls, in
  a test or with the perf harness ([performance.md §3](performance.md)),
  against the Objective-C. Work whose cost the port does not change (a
  call into code that stays in Objective-C) is not counted against the
  port. A once-per-refresh unit is warm under
  [performance.md §1](performance.md) and runs the perf harness when its
  dossier marks it so.

## Units listed

The inventory script defers whole directories that
[performance.md §2](performance.md) names; `inventory.py leaf` prints them
with the reason. This file lists the units found to be hot paths in addition
to those.

| Unit | Reason | Added |
|---|---|---|
| `iTermImageCache` | Its one user, `+[iTermBoxDrawingBezierCurveFactory imageForPDFNamed:cellSize:antialiased:color:]`, looks it up for every Powerline or custom box-drawing cell drawn: per cell and per frame from `iTermTextDrawingHelper` on the main thread, and from the Metal renderer's glyph rasterization (`iTermRegularCharacterSource`) on the Metal driver's private queue, so one shared instance is used from two threads | 2026-11-27 |
| `iTermMutableOrderedSet` | Per visible line, so hot by the test above (with `iTermOrderedSet`, in the same files): `-[PTYTextView updateDirtyRects:haveScrolled:]`, run by every `-refresh` (the display timer, 60 times a second by default), sends `removeSearchResultsInRange:` to `iTermFindOnPageHelper` for each dirty line. While a search has results, each send does one or two binary searches in this set, with a comparator call per step, on the main thread | 2026-12-10 |
| `iTermFindOnPageHelper` | Per visible line, so hot by the test above: the same loop in `-[PTYTextView updateDirtyRects:haveScrolled:]` sends it `removeHighlightsInRange:` and `removeSearchResultsInRange:` once for each dirty line of every refresh (and once for the whole range when everything is dirty) | 2026-12-12 |
| `iTermBijection` | Possibly per changed line: `-[NSFont it_fontWithMetalID:]` sends it `objectForRight:` from the Metal renderer's glyph code on a glyph-key cache miss for a run whose font CoreText substituted, which can happen once per changed line of a refresh; its callers are also on two threads (the main thread and the Metal queue, serialized by the caller's `gMetalFontLock`). Found by its light-path author on 2026-12-14; the finished port is saved and waits on the owner (owner-queue.md Q51) | 2026-12-14 |
| `iTermAnimatedImageInfo` | Per visible line: `-frameForTimestamp:` is reached through `iTermImageInfo` once or twice per image run, and image runs are per visible line on every refresh, from `iTermImageRenderer`'s `keyForRun:` on the Metal driver's private queue and from `iTermTextDrawingHelper` on the main thread; each call loops over the GIF's frame delays. Its state (`_lastFrameNumber`, `_paused`) is also written from both threads under its owner's lock, so a port would take the full path. A port should copy `delays` into a Swift array once at init rather than bridging `image.delays` per call. Found by its light-path author on 2026-12-14 | 2026-12-14 |

No longer listed, by the test above (2026-12-12): `MovingAverage`, listed
on 2026-11-28 because the Metal driver sends `addValue:` to two
instances once per frame each (`iTermMetalDriver.m`: `_fpsMovingAverage`
in `-reallyDrawInMTKView:startToStartTime:` and `_currentDrawableTime` in
`-acquireScarceResources:view:`). That is once per refresh, and `-addValue:` is a few floating-point
operations and a counter increment, so it may be ported on the ordinary
path. It is used from the Metal driver's
private queue and from the main thread (by `PTYSession` for the bell
rate, on another instance), which its qualification still has to weigh.
On 2026-12-14 that weighing put it on the full path: the Metal driver's
instance lives on a serial queue (claims.md).

Not hot, by the same test (2026-12-12), and so ported on the ordinary
path, each with its per-refresh cost shown in its dossier:
`iTermCopyModeState` (two plain property reads, `selecting` and `coord`,
once per frame);
`iTermRawKeyMapper` (`-keyMapperDictionaryValue`, an empty dictionary,
read once per refresh while raw key mode is on, when
`-[iTermKeyboardHandler dictionaryValue]` is compared with the last one);
and the other key mappers read the same way, `iTermStandardKeyMapper`,
`iTermTermkeyKeyMapper`, `iTermModifyOtherKeysMapper` and
`iTermModifyOtherKeysMapper1`, whose `-keyMapperDictionaryValue` builds a
dictionary of a few configuration values and calls the delegate's
will-map method. That delegate method is in `PTYSession`, which stays in
Objective-C, so its cost is not added by a port.
