# With the GPU renderer, the smart cursor color reads its neighbors from the wrong rows while the view is scrolled back

**Where:** `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m`, `-cursorNeighbors` (near line 2864), and `-loadCursorInfoWithDrawingHelper:textView:` (near line 395), which sets `_cursorInfo.coord`.

**What happens:** with “Smart cursor color” on and a block cursor, the cursor's color is chosen to contrast with the backgrounds of the cells above, below, left and right of it. When the view is scrolled back so that the cursor is still visible but no longer at its usual place relative to the bottom of the view, the GPU renderer judges the cursor against cells on other rows (or against no cells, when the computed rows fall outside the visible rows). The cursor can then be drawn in a color that does not stand out from its real neighbors, and its color can change as the view scrolls by a line. The legacy renderer reads the right rows.

**Why:** `_cursorInfo.coord.y` is a row of the visible area: `-loadCursorInfoWithDrawingHelper:textView:` subtracts `_visibleRange.start.y - _numberOfScrollbackLines` from the cursor's screen row, so it indexes `_rows` directly. `-cursorNeighbors` passes that row (plus or minus one) to the line source, and the line source treats its argument as a screen row: it adds `_numberOfScrollbackLines` and subtracts `_visibleRange.start.y` again. The offset is applied twice. When the view is at the bottom the offset is zero and the result is right; scrolled back by N lines, every neighbor row is off by N.

**How to see it:** seen by reading the code; not run. With smart cursor color on and the GPU renderer, put text with different background colors on the rows around the cursor, scroll back a few lines while the cursor stays in view, and compare the cursor's color with the GPU renderer on and off.

**Suggested fix:** in the line source, use the row as an index into `_rows` without converting it again (or pass the screen row, `_cursorInfo.coord.y + _visibleRange.start.y - _numberOfScrollbackLines`, to `+neighborsForCursorAtCoord:gridSize:lineSource:`), and bound it by `_rows.count`. A test can render with smart cursor color at a scroll position other than the bottom and compare the cursor color with the legacy renderer's.

**Found:** 2026-12-03, by a reviewer reading the cursor code during the day's cursor fixes.

**Checked against the tree:** 2026-12-03, by reading `-cursorNeighbors` and `-loadCursorInfoWithDrawingHelper:textView:` in `iTermMetalPerFrameState.m` and the legacy `-[iTermTextDrawingHelper cursorNeighbors]` (near line 5195), which passes a screen row to `-lineAtScreenIndex:`.
