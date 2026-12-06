# In a transparent window, the GPU renderer draws a block cursor fading over a kitty image opaque

**Waiting on the owner:** should this be fixed? The fix needs a new blending mode and a second pipeline for the block cursor (described under the suggested fix); it costs nothing when no image is at the cursor.

**Where:** `sources/MetalRenderer/Renderers/iTermCursorRenderer.m`, `-applyFadeOfTransientState:toDescription:` (near line 442), which sets the color's alpha to 1; `-drawBlockCursorWithKittyImagesWithFrameData:` in `sources/MetalRenderer/iTermMetalDriver.m` (near line 2528), which builds `fadeBackground`; compare the legacy `-cursorRefillRect:fillColor:virtualOffset:` in `sources/Drawing/iTermTextDrawingHelper.m` (near line 5210).

**What happens:** with Smooth Blink on, a window with transparency, and a block cursor in a cell that a kitty image reaches, the GPU renderer fills the cursor's cell with an opaque color for the whole fade, so the desktop does not show through that cell even when the cursor has almost faded away, and then shows again in one step when the cursor stops being drawn. The legacy renderer keeps the mixed color's alpha, so the cell stays as transparent as its neighbors in proportion to the fade.

**Why:** the GPU renderer mixes the cursor's color over the cell's background painted over the default background and then writes the result with alpha 1. The legacy renderer mixes over the cell's background color as drawn, which is clear or translucent in a transparent window, and fills with the copy operation, which keeps that alpha.

**How to see it:** Seen by reading the code; not run. Set the profile's transparency to 50 percent, turn on Smooth Blink, show a kitty image with `a=T,z=-1` that covers the cursor's cell, and watch the cell during a fade with the GPU renderer on and off.

**Suggested fix:** keep the alpha of the mixed color in the GPU renderer as the legacy renderer does (fill alpha a plus background alpha times one minus a), writing premultiplied color that replaces the cell's pixels. The block cursor's pipeline blends with source-over, which would let the image under the cursor show through a translucent fill, so the block cursor needs a second pipeline state with blending off (or a copy blend), used only for the refill over an image; `iTermMetalBlending` has no such mode today. The `fadeBackground` built in `-drawBlockCursorWithKittyImagesWithFrameData:` would also have to keep the default background's alpha instead of painting it opaque. A reviewer noted that a background image is hidden in the same way on the GPU; how the legacy renderer treats a background image there was not checked.

**Found:** 2026-12-02, listed as a known difference in the cursor layering work and confirmed by its reviews.

**Checked against the tree:** 2026-12-03, on master, where the cursor layering work for kitty graphics images has landed: the functions named above, by reading.
