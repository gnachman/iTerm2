# kitty Unicode placeholder images are stacked, anchored and decoded slightly differently from kitty

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`: `iTermKittyPlaceholderScannerAddCell` and the placeholder drawing during the text pass. `sources/Categories/NSStringITerm.m`: `iTermKittyDiacriticIndex` and `-parseKittyUnicodePlaceholder:imageMSB:`. `sources/MetalRenderer/Renderers/KittyImageRenderer.swift`: `KittyPlaceholderAnchors` and `enumerateOperations(layer:closure:)`.

**What happens:** compared with kitty 0.51.1, these differences remain:
- **Stacking.** kitty draws placeholder images at z -1, sorted with direct placements by z, then by when the image was sent, then by when the placement was made. iTerm2 draws them above every direct placement with a negative z: the GPU renderer draws them after the other draws of its under-text layer, and the legacy renderer draws them with the text. A direct image at z -1 that was sent after the placeholder image is above it in kitty and below it here.
- **Anchors scrolled out of view.** A placement relative to a virtual placement is positioned from the topmost and leftmost placeholder cells showing that virtual placement. Only the lines being drawn are scanned, so when the top of a block of placeholders scrolls out of view the relative placement moves down to the topmost placeholder row still visible; kitty remembers placeholder cells that scrolled away and keeps it where it was.
- **Extra diacritics.** kitty's generated table (`kitty/rowcolumn-diacritics.c`) maps the code point after the end of each run of consecutive diacritics too, so it also reads, for example, U+0306 as 1 (the value of U+030D) and U+1D245 as 297. iTerm2 reads only the 297 diacritics of the protocol's list. This looks like a mistake in kitty's generator and would be odd to copy without the owner's word.
- **Performance.** Finding placeholder runs builds a string and a dictionary key for every placeholder cell scanned (`ScreenCharToKittyPlaceholder`, then a lookup per combining character), on every frame that has placeholders, in both renderers.

**Why:** the anchor and stacking work was cut from the 2026-12-02 fixes (the comment above `KittyPlaceholderAnchors` records the anchor difference).

**How to see it:** Seen by reading the code; not run.

**Suggested fix:** draw placeholder runs inside the z-ordered draws at z -1 in both renderers; keep the topmost placeholder line of each virtual placement as lines scroll; and decode the placeholder from the cell's code points without building a string.

**Found:** 2026-12-02, in the review of the kitty placeholder fixes and their QA; the extra diacritics on 2026-12-03, while reading kitty's table.

**Checked against the tree:** 2026-12-03, after diacritics were made to be read by position and the 14 diacritics outside the Basic Multilingual Plane, which were written as two characters each and never matched, were fixed (those items are removed from this file).
