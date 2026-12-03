# kitty images stay at their old lines when a fold, a porthole or a width change moves their text

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-reallyReplaceRange:...` (near line 6240), used by folding and unfolding command output and by portholes; `sources/VT100Screen/VT100ScreenMutableState+Resizing.m`, which reflows the text when the window's width changes and makes no call to the kitty image stores.

**What happens:** a kitty placement is kept at an absolute line number. Three operations move text to other absolute lines without moving the placements:
- **Folding.** Folding a command's output replaces its lines with one line, so every line below moves up; unfolding moves them down again. A placement in or below the folded output stays at its old line, so it is drawn over unrelated text (or, inside the fold, over whatever now occupies its line) until it scrolls away. Portholes, which also replace a range of lines, do the same.
- **Width changes.** Making the window narrower or wider rewraps the scrollback and the screen, which changes the absolute line of every wrapped line after the first change. Placements stay at their old lines, so an image drifts away from the text it was placed with. kitty 0.51.1 does not track width changes well either (its `grman_resize` adjusts placements only for a height change with the same width), so this part matches kitty, but iTerm2 keeps far more scrollback through a reflow.
- The interval tree's marks and annotations are moved by both operations; only the kitty placements are left behind.

**Why:** `-reallyReplaceRange:` moves the interval tree objects after the replaced range and the resizing code rebuilds the line buffer, but neither tells `iTermKittyImageController`, which has `linesWereRemoved(from:to:)` and `shiftPlacements(endingAtOrBelow:by:)` for exactly this kind of change.

**How to see it:** with shell integration, run a command that prints a few lines and then shows an image with `a=T`, run another command, then fold the first command's output: the image stays at its old place over the second command's output. Seen by reading the code; not run.

**Suggested fix:** in `-reallyReplaceRange:`, remove the placements whose rows are in the replaced range (or keep them with the saved lines of the fold) and shift those below by the change in line count; on a width change, map each placement's line through the reflow as the interval tree's objects are mapped.

**Found:** 2026-12-01 and 2026-12-02, during the kitty graphics screen-state work (folds and portholes) and its audit (width changes).

**Checked against the tree:** 2026-12-02: no kitty call in `-reallyReplaceRange:` or in `VT100ScreenMutableState+Resizing.m`.
