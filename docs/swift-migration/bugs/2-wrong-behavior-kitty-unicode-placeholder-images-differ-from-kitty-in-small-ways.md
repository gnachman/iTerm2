# kitty Unicode placeholder images are stacked, anchored and decoded slightly differently from kitty

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`: `iTermKittyPlaceholderScannerAddCell` (near line 3095) and the placeholder drawing during the text pass (near line 2329). `sources/Categories/NSStringITerm.m`: `-parseKittyUnicodePlaceholder:imageMSB:` (near line 3062). `sources/MetalRenderer/Renderers/KittyImageRenderer.swift`: `KittyPlaceholderAnchors` (near line 49) and `enumerateOperations(layer:closure:)` (near line 444).

**What happens:** compared with kitty 0.51.1, four smaller differences remain after the placeholder fixes of 2026-12-02:
- **Stacking.** kitty draws placeholder images at z -1, sorted with direct placements by z, then by when the image was sent, then by when the placement was made. iTerm2 draws them above every direct placement with a negative z: the GPU renderer draws them after the other draws of its under-text layer, and the legacy renderer draws them with the text. A direct image at z -1 that was sent after the placeholder image is above it in kitty and below it here.
- **Anchors scrolled out of view.** A placement relative to a virtual placement is positioned from the topmost and leftmost placeholder cells showing that virtual placement. Only the lines being drawn are scanned, so when the top of a block of placeholders scrolls out of view the relative placement moves down to the topmost placeholder row still visible; kitty remembers placeholder cells that scrolled away and keeps it where it was.
- **Diacritics by position.** kitty reads the first combining character after U+10EEEE as the row, the second as the column and the third as the image id's high byte, and a combining character that is not one of its diacritics counts as “not given” in its position. iTerm2 skips combining characters that are not diacritics and assigns the next diacritics found, so `U+10EEEE U+0301 U+030D U+0305` is row 1, column 0 here (U+030D, the second entry of the diacritic list, is the first diacritic found and gives row 1; U+0305, the first entry, gives column 0), and in kitty, where U+0301 in the row's position counts as not given, row 0 (the default for a cell that starts a run) and column 1 (U+030D in the column's position).
- **Performance.** Finding placeholder runs builds a string and a dictionary key for every placeholder cell scanned (`ScreenCharToKittyPlaceholder`, then a lookup per combining character), on every frame that has placeholders, in both renderers.

**Why:** the placeholder scanner was written to kitty's run rules but not its positional reading, and the anchor and stacking work was cut from the 2026-12-02 fixes (the comment above `KittyPlaceholderAnchors` records the anchor difference).

**How to see it:** for the diacritics, print `printf '\e[38;5;42m\U10EEEE\U0301\U030D\U0305'` after a virtual placement of image 42 with `c` and `r` at least 2, and compare which cell of the image is drawn with kitty. Seen by reading the code; not run.

**Suggested fix:** read diacritics by position as kitty does; draw placeholder runs inside the z-ordered draws at z -1 in both renderers; keep the topmost placeholder line of each virtual placement as lines scroll; and decode the placeholder from the cell's code points without building a string.

**Found:** 2026-12-02, in the review of the kitty placeholder fixes and their QA.

**Checked against the tree:** 2026-12-02: the functions named above, against kitty's `screen.c` (the placeholder loop in `screen_render_line_graphics`) and `graphics.c`. A suspected reordering of diacritics by Unicode normalization was checked and is not possible: all 297 of kitty's diacritics have combining class 230 and none has a decomposition, so NFC and NFD keep their order.
