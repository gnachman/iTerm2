# The advanced setting that outlines underline and bar cursors works only in the legacy renderer

**Waiting on the owner:** draw the outline in the GPU renderer (a new cursor renderer, described under the suggested fix, which costs nothing per frame while the setting is off), or make the app fall back to the legacy renderer while the setting is on, which users can see?

**Where:** `sources/Settings/iTermAdvancedSettingsModel.m`, `drawOutlineAroundCursor` (near line 657); `sources/Drawing/iTermTextDrawingHelper.m`, `-drawRanges:...`, where it is read (near line 610) and the outline drawn (near line 620 when a kitty image reaches the cursor, near line 652 otherwise); `sources/MetalRenderer/iTermMetalDriver.m`, which never reads it.

**What happens:** the advanced setting “Draw outline around underline and vertical bar cursors using background color” draws a thin outline in the background color around an underline or bar cursor in the legacy renderer. With the GPU renderer in use the setting does nothing: no outline is drawn, and the setting does not make the app fall back to the legacy renderer.

**Why:** the only reader of `+[iTermAdvancedSettingsModel drawOutlineAroundCursor]` is the legacy drawing helper, which calls `-drawCursor:YES ...` after the text when it is on (before the kitty images drawn over the text, when such an image reaches the cursor). The GPU renderer has no renderer for the outline and does not consult the setting.

**How to see it:** turn the setting on, use a vertical bar cursor, and compare the cursor with the GPU renderer on and off. Seen by reading the code; not run.

**Suggested fix:** either disable the GPU renderer while the setting is on, as other settings it cannot honor do, or draw the outline there too. The legacy renderer draws it with `-[iTermCursor drawOutlineOfRect:withColor:virtualOffset:]`: a frame 0.5 point wide in the default background color at alpha 0.75, just outside the underline or bar rectangle, after the text, at the cursor's fade alpha, and before kitty images with z of 0 or more when one reaches it. No existing GPU cursor renderer can draw that, so it needs a new `iTermCursorRenderer` subclass shaped like `iTermFrameCursorRenderer`, drawing a texture rasterized by AppKit with the same frame call (a plain quad cannot draw a half-point line at 1x the same way), sized to the underline or bar rect plus one point; the driver would draw it in `-drawCursorAfterTextWithFrameData:partsDrawnUnderImages:` only when the setting is on and the cursor is an underline or bar, and in `-drawCursorPartsUnderKittyImagesOverTextWithFrameData:` when an image reaches it. Tests on both sides would measure the frame's position and color.

**Found:** 2026-12-02, listed as a known difference during the cursor layering work for kitty graphics images and confirmed by its reviews.

**Checked against the tree:** 2026-12-03, on master, after the cursor layering work for kitty graphics images landed: every use of `drawOutlineAroundCursor` in `sources`. The layering work moved the legacy lines and left the behavior as it is.
