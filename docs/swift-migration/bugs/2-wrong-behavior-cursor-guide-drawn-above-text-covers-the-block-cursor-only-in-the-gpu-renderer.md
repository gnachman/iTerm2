# When the cursor guide is drawn above the text, the GPU renderer draws it over the block cursor and the legacy renderer under it

**Where:** `sources/MetalRenderer/iTermMetalDriver.m`, the drawing order after the text (the cursor guide near line 1207, after the images over the text, the marks and the block characters) and `-drawCursorBeforeTextWithFrameData:` (near line 2484, called near line 2606); `sources/Drawing/iTermTextDrawingHelper.m`, `-drawRanges:...`, which draws the guide above the text (near line 579) and then the block cursor (near line 590).

**What happens:** the cursor guide (Highlight Cursor Line) is normally drawn under the text. With native Powerline glyphs on and a guide color whose alpha is at or below `iTermCursorGuideAlphaThreshold`, both renderers draw it above the text instead. In that case, in the cursor's cell:
- the GPU renderer draws the guide's tint over the filled block cursor and its character;
- the legacy renderer draws the block cursor and its character over the guide.

So the cursor's cell has a different tint in the two renderers. Underline and bar cursors are drawn before the text in both, so they are under the guide in both, and the hollow box of a window that is not key is drawn after the guide in both.

**Why:** the GPU renderer draws a filled block cursor before the text (it recolors the character instead of drawing it again), so a guide drawn after the text lands on top of it. The legacy renderer draws a block cursor after the text and after the guide.

**How to see it:** turn on native Powerline glyphs and Highlight Cursor Line with a translucent guide color below the threshold, use a block cursor, and compare the cursor's cell with the GPU renderer on and off. Seen by reading the code; not run.

**Suggested fix:** decide which order is meant. To match the legacy renderer, the GPU renderer would draw the guide above the text but before the block cursor's cell, for example by clipping the guide out of the cursor's cell or drawing the cursor's cell again after it; to match the GPU renderer, the legacy renderer would draw the guide after the block cursor.

**Found:** 2026-12-02, in the reviews of the cursor layering work for kitty graphics images, which extends the same order to images redrawn over the block cursor.

**Checked against the tree:** 2026-12-03, on master: both drawing orders and the conditions for drawing the guide above the text (`shouldDrawCursorGuideBelowText` in both renderers). The cursor layering work, pending, moves these lines and keeps the order.
