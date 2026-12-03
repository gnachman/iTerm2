# kitty images stay at their old lines when a width change moves their text

**Where:** `sources/VT100Screen/VT100ScreenMutableState+Resizing.m`, which reflows the text when the window's width changes and makes no call to the kitty image stores; and, for the limits of folds and portholes at the end, `-keepKittyPlacementsWithMark:` in `sources/VT100Screen/VT100ScreenMutableState.m` and `linesWereReplaced(from:to:lineCount:)` in `sources/InlineImages/KittyImageController.swift`.

**What happens:** a kitty placement is kept at an absolute line number. Making the window narrower or wider rewraps the scrollback and the screen, which changes the absolute line of every wrapped line after the first change. Placements stay at their old lines, so an image drifts away from the text it was placed with. kitty 0.51.1 does not track width changes well either (its `grman_resize` adjusts placements only for a height change with the same width), so this matches kitty, but iTerm2 keeps far more scrollback through a reflow. The interval tree's marks and annotations are moved by the reflow; only the kitty placements are left behind.

Smaller limits of how folds and portholes keep images:
- The placements of folded lines are kept with the fold in memory only, so a fold restored with a saved arrangement or session comes back without its images.
- A fold inside another fold's lines keeps its images only while the same fold object is put back.
- A placement positioned relative to a placement on folded lines (`P=`/`Q=`) cannot be resolved while its parent is held, so it is removed the next time the draws are built, as kitty removes a placement whose parent is gone, and it does not come back on unfolding.
- `linesWereReplaced(from:to:lineCount:)` never moves `hiddenScreenTop`, unlike `linesWereRemoved(from:to:)`. After a fold or unfold next to the hidden store's images in the scrollback, the next `catchUp(screenTop:)` shifts those placements a second time, so they are drawn N-1 lines too low for a fold of N lines. The same happens with the screens swapped when folding from the text view while the alternate screen is shown. At fold time, a hidden placement that starts above the stale top and ends at or below it moves twice.
- Unfolding runs `linesWereReplaced` over the one fold line, so a placement put on the fold line while the output is folded is dropped when it is unfolded.
- Delete commands do not reach held placements. `a=d,d=i` deletes only stored placements, so a held placement of that image is drawn again after unfolding. `d=I`, `d=N`, `d=R`, `d=n` and `d=r` on an image whose only placements are held find no stored match and leave the image. A delete that selects by image should also drop the held placements.
- A fold nested in a fold that is removed for good, a porthole carried by a fold, and a few other removal paths release held images only when the mark is deallocated and a later path frees unplaced images, because the release hook does not recurse into the saved objects.
- A held placement keeps its image's bitmap in memory, outside the store's budget, after the image has left the store (a retransmission under the same id, a reset), until the output is unfolded or the mark is released.

**Why:** the resizing code rebuilds the line buffer but does not tell `iTermKittyImageController`.

**How to see it:** show an image with `a=T` below some long wrapped lines, then make the window narrower: the image no longer lines up with the text it was placed after. Seen by reading the code; not run.

**Suggested fix:** on a width change, map each placement's line through the reflow as the interval tree's objects are mapped.

**Found:** 2026-12-02, during the kitty graphics screen-state audit.

**Checked against the tree:** 2026-12-03, after folds and portholes were made to move the placements and keep those of the lines they replace (that item is removed from this file): no kitty call in `VT100ScreenMutableState+Resizing.m`.
