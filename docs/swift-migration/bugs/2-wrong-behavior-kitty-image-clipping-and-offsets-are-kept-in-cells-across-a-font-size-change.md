# A clipped kitty image shows a different part of itself after a font size change, and its offsets come back

**Where:** `sources/InlineImages/KittyImageController.swift`: `Placement.visibleRows` and `rowsClippedAtRegionTop` (near line 146), `scroll(regionTop:regionBottom:by:clips:)` (near line 719), `clipped(_:to:cellSize:)` (near line 890), `Placement.cellOffset(cellSize:)` (near line 166) and `cellSizeDidChange()` (near line 802).

**What happens:** three small differences from kitty 0.51.1 in how a placement is kept when it is clipped or when the cell size changes (a font size change or a move to a display with another scale):
- When scrolling inside a scroll region clips a placement at the region's top or bottom, iTerm2 records which of the placement's rows stay visible. kitty instead shrinks the part of the image the placement shows, in the image's own pixels. After a font size change kitty still shows the same part of the image, scaled to the new cells; iTerm2 shows the same number of rows of the redrawn image, which is a different part of it. A placement without `c` or `r`, which keeps its pixel size, clipped by one row at a 17-pixel cell height and redrawn at 34 pixels loses 34 pixels of its image in iTerm2 and 17 in kitty.
- The decision to remove a placement that scrolls out of a region is made on the rows it covers. kitty removes a placement clipped at the top only when the clip would leave no source pixels, and one clipped at the bottom only when no visible height is left, which can differ by a row when the image ends partway through its last row.
- kitty limits a placement's X and Y cell offsets to the cell size when the cell size changes and keeps the limited values, so making the font smaller and then larger again leaves the image at the smaller offset. iTerm2 keeps the offsets given at the put and limits them each time it uses them, so the larger offset comes back.

**Why:** the clip is stored as a range of rows (`visibleRows`) and applied to the drawn rectangle when the draws are built, and the offsets are stored unclamped after the put. kitty's `scroll_filter_margins_func` changes `src_y` and `src_height` and its `grman_rescale` writes the clamped offsets back (`kitty/graphics.c` at tag v0.51.1).

**How to see it:** set a scroll region (`printf '\e[3;8r'`), place an image inside it so that a line feed at the region's bottom pushes its top row out, then change the font size: compare which part of the image shows with kitty. Seen by reading the code; not run.

**Suggested fix:** store the clip as a source rectangle in the image's pixels, as kitty does, and derive the visible rows from it at the current cell size; write the clamped offsets back in `cellSizeDidChange()`.

**Found:** 2026-12-01, in the reviews of the kitty graphics screen-state and geometry fixes.

**Checked against the tree:** 2026-12-02: the functions named above and kitty's `scroll_filter_margins_func` and `grman_rescale`.
