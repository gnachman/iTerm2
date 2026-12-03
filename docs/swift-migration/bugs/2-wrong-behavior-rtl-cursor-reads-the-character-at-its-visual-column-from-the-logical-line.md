# On a line with right-to-left text, the cursor is drawn with the character of another cell

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`, `-cursorInfoForCoord:` (near line 4076 on master; in the pending cursor fade work it becomes `-cursorInfoWithoutUpdatingFindCursorForCoord:`), called from `-reallyDrawCursor:...` (near line 4270) with the visual coordinate; the same read in the GPU renderer's per-frame state, `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m` (near line 469, `line[_cursorInfo.coord.x]`).

**What happens:** on a line where bidirectional text reorders the cells, the character the cursor code believes is under the cursor is the character stored at the cursor's visual column, which is a different character. That character decides:
- whether a block cursor draws a character at all, and whether the cell is double width (so the box can be one cell wide over a double-width character, or two cells wide over a narrow one);
- the smart cursor color, which is chosen to contrast with that character's colors;
- in the GPU renderer, the cell background used for the cursor.

**Why:** `-reallyDrawCursor:` turns the cursor's logical coordinate into the visual one with `-coordinateByTransformingScreenCoordinateForRTL:`, so that the box is drawn where the cell is displayed, and then passes that visual coordinate to `-cursorInfoForCoord:`, which indexes the line, stored in logical order, with it. The GPU renderer does the same with `_cursorInfo.coord`, which is also the transformed coordinate.

**How to see it:** Seen by reading the code; not run. Print a line that mixes Hebrew and a double-width character, with the smart cursor color on, and move the cursor across it.

**Suggested fix:** read the character at the logical column (the cursor's own column, or the inverse of the bidi lookup table for a visual column) and keep the visual column only for the rectangle.

**Found:** 2026-12-02, in the reviews of the legacy renderer's Smooth Blink fade, by reading. The GPU read was found on 2026-12-03 while checking it.

**Checked against the tree:** 2026-12-03, on master: `-reallyDrawCursor:`, `-cursorInfoForCoord:` and the per-frame state's cursor setup. The pending cursor fade work renames and moves the legacy function and keeps the read; for the fading character's color and whether the cell is empty, it already uses the character the screen cell shows.
