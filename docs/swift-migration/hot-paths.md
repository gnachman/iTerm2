# Hot paths

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

Units deferred until everything else is done, under
[performance.md §2](performance.md), each with the reason. A unit that turns
out to be a hot path while being worked on is added here, its claim is
dropped, and work moves on. Anything in a hot path needs the owner before it
is started ([workflow.md §3](workflow.md)).

The inventory script defers whole directories that
[performance.md §2](performance.md) names; `inventory.py leaf` prints them
with the reason. This file lists the units found to be hot paths in addition
to those.

| Unit | Reason | Added |
|---|---|---|
| `iTermImageCache` | Its one user, `+[iTermBoxDrawingBezierCurveFactory imageForPDFNamed:cellSize:antialiased:color:]`, looks it up for every Powerline or custom box-drawing cell drawn: per cell and per frame from `iTermTextDrawingHelper` on the main thread, and from the Metal renderer's glyph rasterization (`iTermRegularCharacterSource`) on the Metal driver's private queue, so one shared instance is used from two threads | 2026-11-27 |
| `MovingAverage` | `-[iTermMetalDriver reallyDrawInMTKView:startToStartTime:]` sends `addValue:` to `_fpsMovingAverage` once per frame, in the block it hands to `dispatchToPrivateQueue:forPreparation:` (the Metal driver's private queue, `ENABLE_PRIVATE_QUEUE` being 1), and `-acquireScarceResources:view:` sends it to `_currentDrawableTime` once per frame; `PTYSession` uses another instance on the main thread for the bell rate | 2026-11-28 |
| `iTermMutableOrderedSet` (with `iTermOrderedSet`) | `-[PTYTextView updateDirtyRects:haveScrolled:]`, run by every `-refresh` (the display timer, 60 times a second by default), sends `removeSearchResultsInRange:` to `iTermFindOnPageHelper` for each dirty line. While a search has results, each send does one or two binary searches in this set, with a comparator call per step, on the main thread. Whether that makes it hot or only warm is asked in owner-queue.md Q38 | 2026-12-10 |
