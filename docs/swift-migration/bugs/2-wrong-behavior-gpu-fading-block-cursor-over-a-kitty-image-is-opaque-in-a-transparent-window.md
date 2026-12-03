# In a transparent window, the GPU renderer draws a block cursor fading over a kitty image opaque

**Where:** in the cursor layering work for kitty graphics images, which is pending and not yet on master: `sources/MetalRenderer/Renderers/iTermCursorRenderer.m`, `-applyFadeOfTransientState:toDescription:` (near line 444 there), which sets the color's alpha to 1; `-drawBlockCursorWithKittyImagesWithFrameData:` in `sources/MetalRenderer/iTermMetalDriver.m` (near line 2518 there), which builds `fadeBackground`; compare the legacy `-cursorRefillRect:fillColor:virtualOffset:` in `sources/Drawing/iTermTextDrawingHelper.m` (near line 5192 there).

**What happens:** with Smooth Blink on, a window with transparency, and a block cursor in a cell that a kitty image reaches, the GPU renderer fills the cursor's cell with an opaque color for the whole fade, so the desktop does not show through that cell even when the cursor has almost faded away, and then shows again in one step when the cursor stops being drawn. The legacy renderer keeps the mixed color's alpha, so the cell stays as transparent as its neighbors in proportion to the fade.

**Why:** the GPU renderer mixes the cursor's color over the cell's background painted over the default background and then writes the result with alpha 1. The legacy renderer mixes over the cell's background color as drawn, which is clear or translucent in a transparent window, and fills with the copy operation, which keeps that alpha.

**How to see it:** Seen by reading the code; not run. Set the profile's transparency to 50 percent, turn on Smooth Blink, show a kitty image with `a=T,z=-1` that covers the cursor's cell, and watch the cell during a fade with the GPU renderer on and off.

**Suggested fix:** keep the alpha of the mixed color in the GPU renderer as the legacy renderer does (fill alpha a plus background alpha times one minus a), writing premultiplied color with a blend that replaces the cell's pixels. A reviewer noted that a background image is hidden in the same way on the GPU; how the legacy renderer treats a background image there was not checked.

**Found:** 2026-12-02, listed as a known difference in the cursor layering work and confirmed by its reviews.

**Checked against the tree:** 2026-12-03: not reachable on master, where the GPU renderer draws the fading cursor over the image with source-over. Read in the pending cursor layering work (the four cursor commits that are not yet on master), in the functions named above.
