# A block cursor fading over a kitty image hides the cursor guide and the badge in its cell

**Waiting on the owner:** fix only the cursor guide (both renderers, small), take the clip-based option under the suggested fix (keeps the guide, the badge and a background image, with no extra layer), or leave it as it is?

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`, `-cursorRefillRect:fillColor:virtualOffset:` (near line 5210); `sources/MetalRenderer/Renderers/iTermCursorRenderer.m`, `-applyFadeOfTransientState:toDescription:` (near line 442), with `fadeBackground` set in `-drawBlockCursorWithKittyImagesWithFrameData:` in `sources/MetalRenderer/iTermMetalDriver.m` (near line 2528).

**What happens:** with Smooth Blink on and a block cursor in a cell that a kitty image reaches (an image under the text, one over the text, or a Unicode placeholder image), both renderers fill the cursor's cell opaquely while the cursor fades: in the cursor's color mixed over the cell's own background color by the fade alpha. A cursor guide (Highlight Cursor Line) or a badge drawn in that cell earlier is painted over, so the guide line has a notch at the cursor and the badge loses a cell-sized piece, through the whole fade. Without an image at the cursor, the same fading cursor is drawn over the guide and the badge, which show through it. The two renderers agree with each other; the behavior just depends on whether an image is at the cursor.

**Why:** to draw the image once over a translucent cursor, both renderers turn the fading cursor into an opaque fill and draw the image over it. The color under the fill is taken from the cell's background color alone, not from what was drawn in the cell before the cursor (the background image, the badge, the cursor guide).

**How to see it:** Seen by reading the code; not run. Turn on Highlight Cursor Line and Smooth Blink, show a kitty image with `a=T,z=-1` and move the cursor into it; watch the guide in the cursor's cell during a fade.

**Suggested fix:** three options. (1) The guide alone is cheap: mix the cursor's color over the guide's tint (the guide's color over the cell's background) when the cursor's row has the guide, in both renderers. (2) Keeping the badge and a background image with the opaque refill is not possible, because their pixels vary inside the cell; drawing the fill with source-over at the fade alpha and the image's pixels once over it through a mask would need per-pixel compositing in the legacy renderer, which collides with the owner's rule against extra layers for cursor drawing. (3) An option that needs no layer and keeps the guide, the badge and a background image: clip the cursor's cell out of the image pass, as the text pass already leaves the cell out; draw the fill at the fade alpha with source-over over whatever is in the cell; then draw the image once, clipped to the cell, over the fill. On the GPU the clip is a scissor rect for the image draws in the cursor's cell. Each image pixel in the cell is then drawn once, and nothing under the cursor is replaced.

**Found:** 2026-12-02, in the reviews of the cursor layering work for kitty graphics images.

**Checked against the tree:** 2026-12-03, on master, where the cursor layering work for kitty graphics images has landed: the functions named above, by reading.
