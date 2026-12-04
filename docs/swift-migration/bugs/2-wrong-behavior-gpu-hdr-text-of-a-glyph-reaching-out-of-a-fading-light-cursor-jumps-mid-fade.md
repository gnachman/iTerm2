# With HDR text, the part of a glyph that reaches out of a fading light block cursor jumps to HDR in the middle of the fade on the GPU renderer

**Where:** `sources/MetalRenderer/iTermMetalDriver.m`, `-populateCursorRendererTransientStateWithFrameData:` (near line 1541), where the cursor's column's background in the glyph attributes is mixed toward the cursor's color (near line 1580); it runs before `-populateTextAndBackgroundRenderersTransientStateWithFrameData:` (see `-populateTransientStatesWithFrameData:range:`, near line 970). `sources/MetalRenderer/Renderers/iTermTextRendererTransientState.mm`, `iTermPIUHDREligible` (near line 455), which reads that background.

**What happens:** with HDR Text on, Smooth Blink, a block cursor whose color is light, and a glyph in the cursor's column that reaches outside the cursor's box (the second half of a ligature, an italic overhang, a wide Nerd Font icon), the part of the glyph outside the box is drawn as ordinary text for part of the fade and as HDR text for the rest, switching in one frame partway through. It is drawn over the cell's own dark background the whole time, so it should be boosted (or not) the same way throughout, as the legacy renderer draws it, smoothly.

**Why:** to antialias the glyph under the cursor against the right color, the driver mixes the cursor column's background in the glyph attributes toward the cursor's color by the fade alpha. That runs before the text renderer's per-instance data is built, and the text renderer decides whether a glyph may be boosted from that same background (`SIMDPerceivedBrightness(background) < 0.5`). With a dark cell and a light cursor, the mixed background crosses 0.5 at some alpha, and the decision for the whole glyph flips there, including the pixels that lie outside the box and are drawn over the unmixed background.

**How to see it:** seen by reading the code; not run. Needs an EDR display: turn on HDR Text and Smooth Blink, use a white block cursor on a dark profile, put the cursor on the first cell of a two-cell ligature or on an italic letter that overhangs its cell, and watch the part outside the box through a fade.

**Suggested fix:** decide `hdrEligible` for the cursor's column from the cell's own background (`cursorInfo.backgroundColor`, kept before the mix) rather than the mixed one, as the legacy renderer decides it for the fading cursor's character (`-hdrTextGainForFadingCursorCharacterWithTextGain:` in `iTermTextDrawingHelper.m`).

**Found:** 2026-12-03, by a reviewer of the day's fix that brightens HDR text under a fading cursor without a jump mid-fade.

**Checked against the tree:** 2026-12-03, by reading the order of `-populateTransientStatesWithFrameData:range:`, the attribute mix in `-populateCursorRendererTransientStateWithFrameData:`, and `iTermPIUHDREligible` and its callers.
