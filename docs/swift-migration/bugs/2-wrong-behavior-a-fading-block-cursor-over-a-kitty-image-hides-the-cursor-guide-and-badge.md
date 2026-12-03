# A block cursor fading over a kitty image hides the cursor guide and the badge in its cell

**Where:** in the cursor layering work for kitty graphics images, which is pending and not yet on master: `sources/Drawing/iTermTextDrawingHelper.m`, `-cursorRefillRect:fillColor:virtualOffset:` (near line 5192 there); `sources/MetalRenderer/Renderers/iTermCursorRenderer.m`, `-applyFadeOfTransientState:toDescription:` (near line 444 there), with `fadeBackground` set in `-drawBlockCursorWithKittyImagesWithFrameData:` in `sources/MetalRenderer/iTermMetalDriver.m` (near line 2518 there).

**What happens:** with Smooth Blink on and a block cursor in a cell that a kitty image reaches (an image under the text, one over the text, or a Unicode placeholder image), both renderers fill the cursor's cell opaquely while the cursor fades: in the cursor's color mixed over the cell's own background color by the fade alpha. A cursor guide (Highlight Cursor Line) or a badge drawn in that cell earlier is painted over, so the guide line has a notch at the cursor and the badge loses a cell-sized piece, through the whole fade. Without an image at the cursor, the same fading cursor is drawn over the guide and the badge, which show through it. The two renderers agree with each other; the behavior just depends on whether an image is at the cursor.

**Why:** to draw the image once over a translucent cursor, both renderers turn the fading cursor into an opaque fill and draw the image over it. The color under the fill is taken from the cell's background color alone, not from what was drawn in the cell before the cursor (the background image, the badge, the cursor guide).

**How to see it:** Seen by reading the code; not run. Turn on Highlight Cursor Line and Smooth Blink, show a kitty image with `a=T,z=-1` and move the cursor into it; watch the guide in the cursor's cell during a fade.

**Suggested fix:** mix the cursor's color over the guide's tint too when the cursor's row has the guide (the guide's color over the cell's background), and leave the badge's pixels in place, for example by drawing the fill with source-over at the fade alpha and drawing the image's pixels in the cell once over it with a mask, instead of the opaque refill.

**Found:** 2026-12-02, in the reviews of the cursor layering work for kitty graphics images.

**Checked against the tree:** 2026-12-03: not reachable on master, where the legacy renderer replaces the cell's pixels under any fading cursor. Read in the pending cursor layering work (the four cursor commits that are not yet on master), in the functions named above.
