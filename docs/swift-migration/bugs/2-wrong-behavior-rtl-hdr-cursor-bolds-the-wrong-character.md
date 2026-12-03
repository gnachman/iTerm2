# On a line with right-to-left text, an HDR block cursor bolds a different character from the one under it

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`, `-cursorDrawCharacterAt:...` (near line 4954 on master), which calls `ScreenCharLineCopyWithBoldCursorCell(source, count, coord.x, ...)`; `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m`, the HDR bold cursor cell (near lines 1992 and 2061), which calls it with `_cursorInfo.coord.x`.

**What happens:** with the profile's HDR cursor on and in effect (an EDR display and a dark background), both renderers draw the character under a block cursor bold, so that it stays legible over the bright white block. On a line where bidirectional text reorders the cells, both bold the character stored at the cursor's visual column instead of the one at its logical column. The character under the cursor is then drawn at normal weight, and another character on the line, outside the cursor, is drawn bold (in the legacy renderer it is drawn only inside the cursor's clip, so the visible effect there is that the cursor's character is not bold).

**Why:** the coordinate both renderers have for the cursor is the visual one, from `-coordinateByTransformingScreenCoordinateForRTL:`, and the line copied and changed is in logical order.

**How to see it:** Seen by reading the code; not run. With an HDR cursor on an XDR display, print Hebrew text, move the cursor to a letter whose logical and visual columns differ, and check whether that letter is bold.

**Suggested fix:** set the bold bit at the cursor's logical column (the column in the screen's own coordinates, before the bidi transform) in both renderers.

**Found:** 2026-12-02, in the reviews of the legacy renderer's Smooth Blink fade, by reading.

**Checked against the tree:** 2026-12-03, on master: both calls of `ScreenCharLineCopyWithBoldCursorCell` and where each renderer gets its cursor coordinate. The pending cursor fade work moves the legacy call (to near line 5461) and keeps the visual column.
