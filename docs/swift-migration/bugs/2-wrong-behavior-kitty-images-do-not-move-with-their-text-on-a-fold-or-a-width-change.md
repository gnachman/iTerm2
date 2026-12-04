# kitty images stay at their old lines when a width change moves their text

**Where:** `sources/VT100Screen/VT100ScreenMutableState+Resizing.m`, which reflows the text when the window's width changes and makes no call to the kitty image stores; and, for the limits of folds and portholes at the end, `-keepKittyPlacementsWithMark:` and `-releaseKittyPlacementsOfPermanentlyRemovedMark:` in `sources/VT100Screen/VT100ScreenMutableState.m`.

**What happens:** a kitty placement is kept at an absolute line number. Making the window narrower or wider rewraps the scrollback and the screen, which changes the absolute line of every wrapped line after the first change. Placements stay at their old lines, so an image drifts away from the text it was placed with. kitty 0.51.1 does not track width changes well either (its `grman_resize` adjusts placements only for a height change with the same width), so this matches kitty, but iTerm2 keeps far more scrollback through a reflow. The interval tree's marks and annotations are moved by the reflow; only the kitty placements are left behind.

Smaller limits of how folds and portholes keep images:
- The placements of folded lines are kept with the fold in memory only, so a fold restored with a saved arrangement or session comes back without its images.
- A fold inside another fold's lines keeps its images only while the same fold object is put back; a fold whose saved content was loaded again from storage has none.
- A fold or porthole mark that leaves the interval tree by a path that does not call `-releaseKittyPlacementsOfPermanentlyRemovedMark:` releases its held images only when the mark is deallocated and a later path frees images without placements.

**Why:** the resizing code rebuilds the line buffer but does not tell `iTermKittyImageController`.

**How to see it:** show an image with `a=T` below some long wrapped lines, then make the window narrower: the image no longer lines up with the text it was placed after. Seen by reading the code; not run.

**Suggested fix:** on a width change, map each placement's line through the reflow as the interval tree's objects are mapped.

**Found:** 2026-12-02, during the kitty graphics screen-state audit.

**Checked against the tree:** 2026-12-04, after delete commands were made to reach held placements, the hidden store's recorded screen top was made to move with folds, placements put on a fold line were kept on unfolding, nested folds and carried portholes were made to release their images with the fold, held placements were dropped when their image leaves the store, and placements relative to a held placement were kept until it comes back (those items are removed from this file): no kitty call in `VT100ScreenMutableState+Resizing.m`.
