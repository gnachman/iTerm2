# The GPU renderer takes the cursor cell's background from the light-mode color of a dual-mode background, even in dark mode

**Where:** `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m`, `-backgroundColorForCharacter:selected:findMatch:` (near line 361), called near line 503 to set `_cursorInfo.backgroundColor`.

**What happens:** a program can give a cell a background with separate light-mode and dark-mode colors (a dual-mode background, kept in the cell's external attributes). The GPU renderer draws the cell's background in the right variant, but the color it computes for the cell under the cursor is always the light-mode variant. In dark mode, that wrong color is used for:
- the background a glyph under a block cursor is antialiased against while the cursor fades;
- the choice between the dark and light key images of the password cursor (`backgroundIsDark`);
- whether the cursor's character may be drawn as HDR text.
So, for example, the password key can be drawn in the variant meant for a light background over a dark cell, and the character under a fading block cursor can get fringes in the light color.

**Why:** the cell itself stores a snapshot of the light variant, with the color mode set to external, and the real pair is in `ea.dualModeBackground`. The background run code (`iTermBackgroundColorRun.m`, near line 51) and the per-row background loop in the same file (near line 1549) resolve the pair for the current appearance before looking the color up. `-backgroundColorForCharacter:selected:findMatch:` builds its key from the cell's own bytes and never reads the external attribute, so the lookup falls back to the stored light variant (`ColorModeExternal` near line 2480).

**How to see it:** seen by reading the code; not run. In dark mode, with the GPU renderer, write text with a dual-mode background whose dark variant is dark and light variant is light, start a password prompt (`sudo -k; sudo true`) with the cursor in such a cell, and see which key image is drawn.

**Suggested fix:** pass the cell's external attribute to `-backgroundColorForCharacter:selected:findMatch:` and resolve `dualModeBackground` for the current appearance as the row loop does.

**Found:** 2026-12-03, by a reviewer of the day's cursor fixes.

**Checked against the tree:** 2026-12-03, by reading `-backgroundColorForCharacter:selected:findMatch:`, its caller in `-loadCursorInfoWithDrawingHelper:textView:`, the dual-mode handling in the row loop and in `iTermBackgroundColorRun.m`, and the uses of `cursorInfo.backgroundColor` in `-populateCursorRendererTransientStateWithFrameData:` in `iTermMetalDriver.m`.
