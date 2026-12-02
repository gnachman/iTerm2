# The GPU and legacy renderers draw the cursor differently over kitty images

**Where:** `sources/MetalRenderer/iTermMetalDriver.m`, `-drawCursorBeforeTextWithFrameData:` (near line 2484) and the kitty image layer drawn after the text (near line 1186); `sources/Drawing/iTermTextDrawingHelper.m`, the drawing order in the method that calls `-drawKittyImagesInLayer:` (near lines 498 to 594) and `-cursorDrawCharacterAt:...` (near line 4921).

**What happens:** seen on a test VM on 2026-12-02, with the cursor in a cell covered by a kitty image:
- With a direct placement at z 0 or more, which both renderers now draw over the text as kitty does, the GPU renderer draws a block cursor under the image, so the cursor disappears, and the legacy renderer draws it over the image.
- With a Unicode placeholder image, the legacy renderer hides the cursor under the image.

So whether the cursor is visible over an image depends on whether the GPU renderer is in use. kitty's `kitty/graphics.c` (v0.51.1) gives placeholder images z -1 with the comment “The cursor will be drawn on top of the image”, so for placeholders the legacy renderer is the wrong one; for direct placements at z 0 or more kitty was not checked.

**Why:** the GPU renderer draws a block cursor before the text (it recolors the character under it instead of drawing the character again), and the images in the over-text layer come after the text. The legacy renderer draws the over-text images and then the block cursor, so the cursor is on top; and when it draws a block cursor it draws the cell's character again over it, which for a placeholder cell is the image, so the image covers the cursor.

**How to see it:** show an image with `a=T` and default z, move the cursor into it (`printf '\e[2;2H'`), and compare with the GPU renderer on and off. The same with a placeholder image (`a=T,U=1` and placeholder characters).

**Suggested fix:** decide which is right (kitty's behavior is the reference, and should be checked on a real Mac, since kitty cannot open a window on the test VM), then make both renderers draw the cursor at the same point relative to the image layers, and keep the legacy renderer's redraw of the cursor's cell from drawing a placeholder image over the cursor.

**Found:** 2026-12-02, in hands-on QA of the kitty graphics rework on a test VM.

**Checked against the tree:** 2026-12-02: the drawing order in both renderers and `-cursorDrawCharacterAt:...`.
