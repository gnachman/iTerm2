# Hot paths

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

Units deferred until everything else is done, under
[performance.md §2](performance.md), each with the reason. A unit that turns
out to be a hot path by the test below while being worked on is added here
by the orchestrator (an author's or reviewer's finding is a recommendation
with its evidence), its claim is dropped, and work moves on. A unit listed
here needs the owner before it is started ([workflow.md §3](workflow.md)).

## What counts as a hot path

The owner answered the question on 2026-12-12 (decisions.md, 2026-12-12):
“Once per visible line would definitely be a hot path. Once per refresh,
less so, but still toasty. We want to hit 120 hz which gives us a time
budget of ~8ms per refresh, including drawing which can easily use up most
of that budget. Don't sweat 10 microseconds, but 1 millisecond of added
work would be a huge problem.”

On 2026-12-14, after a night that deferred two simple units because they
are reached once per line, and ended hours early, he said: “Why did so
little work get done? We need to debug this process. You could have run
until hitting 28% quota but stopped around 15%, and apparently hours were
spend doing nothing at all.” and “iTermBijection and
iTermAnimatedImageInfo may be in a hot path but they are both quite
simple. Why give up on them?” So the test is read by its purpose, the
refresh's time budget, and not by where code is reached from.

- **Hot, and deferred:** code that runs once per character, per cell or
  per token, and code that does real work once per visible or changed
  line of a refresh (a loop over the line's cells, a search, building or
  copying a collection, drawing), so that its port could plausibly add
  real time per refresh under the budget below. Such a unit is listed
  here and goes to the owner.
- **Reached once per line, but simple:** a unit reached once per visible
  or changed line whose work per call is a lookup, a getter or a small
  loop over a few items is not deferred. It is ported on its ordinary
  path (its threads still decide which, [lifecycle.md §3](lifecycle.md)),
  and its commit message gives a before-and-after timing of the per-line
  call: the time per call over many calls, the Objective-C against the
  Swift. A screen of a hundred lines whose call each costs a tenth of a
  microsecond more adds about 10 microseconds per refresh, which the
  owner said not to worry about; when the timing, times the lines of a
  large screen, is well above that, the unit goes to the owner before it
  lands.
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
| `DVREncoder` | Real work per call from per-frame code, by the test above: `-[PTYTextView updateDirtyRects:haveScrolled:]`, run by every `-refresh`, sends `-[VT100Screen saveToDvr:]` (PTYTextView.m 2992), which sends `-[DVR appendFrame:...]` and so `-[DVREncoder appendFrame:...]`, diffing each screen line against the previous frame. Found by the orchestrator of the nightly run while choosing units. | 2026-12-16 |

No longer listed, by the test above (2026-12-12): `MovingAverage`, listed
on 2026-11-28 because the Metal driver sends `addValue:` to two
instances once per frame each (`iTermMetalDriver.m`: `_fpsMovingAverage`
in `-reallyDrawInMTKView:startToStartTime:` and `_currentDrawableTime` in
`-acquireScarceResources:view:`). That is once per refresh, and `-addValue:` is a few floating-point
operations and a counter increment, so it may be ported on the ordinary
path. It is used from the Metal driver's
private queue and from the main thread (by `PTYSession` for the bell
rate, on another instance), which its qualification still has to weigh.
On the night of 2026-12-14 that weighing put it on the full path, since
the Metal driver's instance lives on a serial queue; the same day its
author's reading of every owner found each instance confined to one
serial context, which puts it on the light path (decisions.md,
2026-12-14; claims.md).

No longer listed, by the test above (2026-12-14, the owner's answer to
Q51): `iTermBijection` (`objectForRight:` is a dictionary lookup, reached
on a glyph-key cache miss, at most once per changed line) and
`iTermAnimatedImageInfo` (`-frameForTimestamp:`, a small loop over a
GIF's frame delays, once or twice per image run). Both are simple, so
both are ported; where each stands is in claims.md.

No longer listed (2026-12-19, the owner's answer): `iTermLRUDictionary`,
listed on 2026-12-14 as the Metal renderer's static cache of lines built
from attributed strings (`iTermMetalPerFrameState.m`). Its Objective-C
class is a 44-line wrapper that forwards every call to the Swift
`iTermUntypedLRUDictionary`, so the lookup and the recency work already
run in Swift. The wrapper is deleted and its one user calls the Swift
class directly, with a before-and-after timing of the per-line call in
the commit message (decisions.md, 2026-12-19; claims.md).

No longer listed (2026-12-30, the owner's answer): `iTermDoublyLinkedList`
and `iTermDoublyLinkedListEntry`, listed on 2026-12-16 as the recency list
of `iTermCache`, which the timestamp drawing, the search and the Metal
renderer use. Each cache access unlinks and relinks one entry: a few
pointer stores with no loop, I/O or allocation, the “Reached once per
line, but simple” case. The unit is ported on the light path with a
before-and-after timing of `iTermCache`'s per-access cost (a hit, and a
set that evicts) in the commit message (decisions.md, 2026-12-30;
claims.md).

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
