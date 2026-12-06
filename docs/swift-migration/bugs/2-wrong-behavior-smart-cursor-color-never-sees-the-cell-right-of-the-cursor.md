# The smart cursor color never takes the cell to the right of the cursor into account

**Where:** `sources/Drawing/iTermSmartCursorColor.m`, `+neighborsForCursorAtCoord:gridSize:lineSource:` (near lines 16 to 56). Both renderers call it.

**What happens:** with “Smart cursor color” on and a block cursor, the cursor's color is meant to contrast with the backgrounds of the four cells around it: above, left, right and below. The cell to the right is never read, so a cursor can be given a color close to that cell's background. For example, on a line whose text has a light background starting just right of the cursor, the cursor may be drawn in a light color that blends into it. Both renderers do this.

**Why:** the loop visits the neighbors in the order above, left, right, below. Inside the loop `theLine` is declared and set to nil on every pass, and the line is fetched only when the row differs from the previous pass's row (`if (y != prevY)`). Left and right are on the cursor's own row, so on the pass for the right-hand neighbor the row is unchanged, nothing is fetched, `theLine` stays nil, and the neighbor is left marked invalid. The `prevY` check was meant to reuse the line fetched on the previous pass, but the line does not survive from one pass to the next.

**How to see it:** seen by reading the code; not run. With smart cursor color on, print `printf 'ab\e[47m   \e[m\e[4D'` on a dark profile so that the cursor sits just left of the white cells, and compare the cursor's color with the color it gets when the white cells are to its left instead.

**Suggested fix:** declare `theLine` before the loop so the line fetched for the left neighbor is reused for the right one, or fetch the line on every pass. A unit test of `+neighborsForCursorAtCoord:gridSize:lineSource:` with a small grid can check that all four neighbors are valid for a cursor away from the edges.

**Found:** 2026-12-03, by a reviewer reading the cursor code during the day's cursor fixes.

**Checked against the tree:** 2026-12-03, by reading the method and its two callers, `-[iTermTextDrawingHelper cursorNeighbors]` and `-[iTermMetalPerFrameState cursorNeighbors]`, and `-backgroundColorForCharacter:`, which reads only the neighbors marked valid.
