# A glyph that reaches into an empty cursor cell is drawn over the block cursor by the GPU renderer and hidden under it by the legacy renderer

**Where:** `sources/Drawing/iTermCursor.m`, `-[iTermBoxCursor drawWithRect:...]` (the `if (screenChar.code)` test near line 340 on master); `sources/Drawing/iTermTextDrawingHelper.m`, `-cursorDrawCharacterAt:...` (near line 4921), which draws the cursor's whole line clipped to the cursor's cell; `sources/MetalRenderer/Shaders/iTermText.metal`, `iTermTextIsUnderCursor` (near line 67) and the fragment shaders that recolor text inside the cursor box (near lines 381 and 516).

**What happens:** a character whose glyph is wider than its cell, such as an italic W, reaches into the next cell. When the cursor is a filled block on that next cell and the cell is empty (the usual place for the cursor after typed text):
- the GPU renderer draws the part of the W inside the cursor box over the cursor, in the cursor's text color, at every alpha;
- the legacy renderer on master covers that part with the cursor, at every alpha, so the cursor looks like a plain block;
- with the cursor fade work that is pending, the legacy renderer draws the fill over the W at the fade alpha, so the reaching part fades out as the cursor becomes opaque and is gone when the cursor is steady.

When the cursor's cell holds a character, both renderers already draw a neighbor's reaching part over the cursor in the cursor's text color, so only the empty cell differs.

**Why:** the GPU renderer draws a block cursor before the text and recolors every text fragment inside the cursor's box, whichever cell's glyph it belongs to. The legacy renderer draws the block after the text and then draws the line again, clipped to the cell, in the cursor's text color through `-cursorDrawCharacterAt:`, but `iTermBoxCursor` calls that only when the cell's character code is not zero. For an empty cell nothing is drawn over the fill.

**How to see it:** seen in a hands-on check on 2026-12-03 of the pending cursor series, on a test VM with a 2x display, with both renderers: block cursor, Smooth Blink on, `printf '\e[2J\e[3;1H\e[3mW\e[m'`. At full opacity the GPU renderer shows the W's tip in the cursor's text color over the cursor, and the legacy renderer shows none of it. The baseline legacy renderer (master) hid it at every alpha.

**Suggested fix:** in the legacy renderer, redraw the clipped line over the fill for an empty cell too (drop the `screenChar.code` test for the line redraw, keeping the empty-cell checks that decide anything else), so that a neighbor's reaching part is drawn in the cursor's text color as the GPU renderer and the legacy renderer's own non-empty case do. With the pending fade work, the fading cursor would then leave the empty cell out and redraw it as it does a non-empty one.

**Found:** 2026-12-03, in the hands-on check of the pending cursor series named above; the cause found by reading both renderers on master.

**Checked against the tree:** 2026-12-03, on master: `-[iTermBoxCursor drawWithRect:...]`, `-cursorDrawCharacterAt:...` and the text shaders. The pending cursor series keeps the `screenChar.code` test (near line 372 of `iTermCursor.m` there) and does not leave an empty cell out of the text pass.
