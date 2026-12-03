# The advanced setting that outlines underline and bar cursors works only in the legacy renderer

**Where:** `sources/Settings/iTermAdvancedSettingsModel.m`, `drawOutlineAroundCursor` (near line 657); `sources/Drawing/iTermTextDrawingHelper.m`, `-drawRanges:...`, where it is read (near line 585); `sources/MetalRenderer/iTermMetalDriver.m`, which never reads it.

**What happens:** the advanced setting “Draw outline around underline and vertical bar cursors using background color” draws a thin outline in the background color around an underline or bar cursor in the legacy renderer. With the GPU renderer in use the setting does nothing: no outline is drawn, and the setting does not make the app fall back to the legacy renderer.

**Why:** the only reader of `+[iTermAdvancedSettingsModel drawOutlineAroundCursor]` is the legacy drawing helper, which calls `-drawCursor:YES ...` after the text when it is on (before the kitty images drawn over the text, when such an image reaches the cursor). The GPU renderer has no renderer for the outline and does not consult the setting.

**How to see it:** turn the setting on, use a vertical bar cursor, and compare the cursor with the GPU renderer on and off. Seen by reading the code; not run.

**Suggested fix:** draw the outline in the GPU renderer too (a frame of half a point in the default background color around the underline or bar quad, after the text, as the legacy renderer does), or disable the GPU renderer while the setting is on, as other settings it cannot honor do.

**Found:** 2026-12-02, listed as a known difference during the cursor layering work for kitty graphics images and confirmed by its reviews.

**Checked against the tree:** 2026-12-03, on master: every use of `drawOutlineAroundCursor` in `sources`. The cursor layering work, pending, moves the legacy lines and leaves the behavior as it is.
