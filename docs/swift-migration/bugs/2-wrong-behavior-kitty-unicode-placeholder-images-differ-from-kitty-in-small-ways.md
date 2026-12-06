# kitty Unicode placeholder images are anchored and decoded slightly differently from kitty

**Where:** `sources/MetalRenderer/Renderers/KittyImageRenderer.swift`: `KittyPlaceholderAnchors`. `sources/Drawing/iTermTextDrawingHelper.m`: `iTermKittyPlaceholderScannerAddCell` and `-drawKittyPlaceholderImagesOnLine:y:columns:virtualOffset:`. `sources/Categories/NSStringITerm.m`: `iTermKittyDiacriticIndex` and `-parseKittyUnicodePlaceholder:imageMSB:`. `sources/MetalRenderer/iTermMetalDriver.m`: the offscreen command line.

**What happens:** compared with kitty 0.51.1, these differences remain:
- **Anchors scrolled out of view.** A placement relative to a virtual placement is positioned from the topmost and leftmost placeholder cells showing that virtual placement. Only the lines being drawn are scanned, so when the top of a block of placeholders scrolls out of view the relative placement moves down to the topmost placeholder row still visible; kitty remembers placeholder cells that scrolled away and keeps it where it was.
- **Extra diacritics.** kitty's generated table (`kitty/rowcolumn-diacritics.c`) maps the code point after the end of each run of consecutive diacritics too, so it also reads, for example, U+0306 as 1 (the value of U+030D) and U+1D245 as 297. iTerm2 reads only the 297 diacritics of the protocol's list. This looks like a mistake in kitty's generator and would be odd to copy without the owner's word.
- **Performance.** Finding placeholder runs builds a string and a dictionary key for every placeholder cell scanned (`ScreenCharToKittyPlaceholder`, then a lookup per combining character), on every frame that has kitty images, in both renderers.
- **Offscreen command line.** When the command line is shown at the top of the view while scrolled back, both renderers draw the images of its placeholder cells in the first row with the other images under the text, a few points above the command line's text, and then draw the command line's half-transparent box over them, instead of drawing the images with that text. The GPU renderer blends the box over the image, so the image shows dimmed through it. The legacy renderer fills the box with `iTermRectFill`, which calls `NSRectFill`, and `NSRectFill` copies the color instead of blending it, so there the box replaces the image and the image is hidden.

**Why:** the anchor work was cut from the 2026-12-02 fixes (the comment above `KittyPlaceholderAnchors` records the anchor difference). The offscreen command line is drawn after everything else, while placeholder images are drawn with the images under the text.

**How to see it:** Seen by reading the code; not run. The offscreen command line case is pinned by `KittyLegacyPlaceholderLayeringTests.testOffscreenCommandLinePlaceholderImageIsUnderItsBox`.

**Suggested fix:** keep the topmost placeholder line of each virtual placement as lines scroll; decode the placeholder from the cell's code points without building a string; and draw the command line's placeholder images with its text, at its offset, in both renderers.

**Found:** 2026-12-02, in the review of the kitty placeholder fixes and their QA; the extra diacritics on 2026-12-03, while reading kitty's table; the offscreen command line on 2026-12-05, while moving the legacy renderer's placeholder images under the text.

**Checked against the tree:** 2026-12-05, after the legacy renderer began drawing placeholder images with the images under the text, as the GPU renderer does. The stacking difference that remains, placeholder images above every other image under the text where kitty sorts them at z -1, was accepted by the owner and is recorded in decisions.md.
