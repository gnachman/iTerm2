# With thin strokes for dark backgrounds only, the GPU renderer draws the character under a light block cursor with thin strokes

**Where:** `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m`, `-useThinStrokesWithAttributes:` (near line 2262), called while the row's glyph keys are built (near lines 1912 and 1928), before `-applyBoxCursorTextColorTweakForRow:width:attributes:` (near line 2201) changes the cursor cell's colors; compare `sources/Drawing/iTermTextDrawingHelper.m`, `-useThinStrokesAgainstBackgroundColor:foregroundColor:` (near line 3183) and `-cursorDrawCharacterAt:...` (near line 4921), which passes the cursor's color as the background.

**What happens:** with Thin Strokes set to “Dark backgrounds only” or “Retina, dark backgrounds only”, a dark cell, and a light block cursor with dark cursor text (white and black, say):
- the legacy renderer draws the character under a steady cursor with normal strokes, because it is dark text on a light background;
- the GPU renderer draws it with thin strokes at every alpha, including under a fully opaque white cursor, because it judged the cell as light text on a dark background before the cursor was applied.

With Smooth Blink and the cursor fade work that is pending, the legacy renderer judges against the cell's background mixed toward the cursor's color by the fade alpha, so it changes from thin to normal strokes once, partway through each fade; the GPU renderer never changes.

**Why:** the GPU renderer decides thin strokes once per glyph, when it builds the row's glyph keys, from the cell's own background and foreground colors (`attributes->backgroundColor` and `foregroundColor`). The cursor changes the cell's text color afterwards (in the per-frame state) and its background afterwards (in the driver, near line 1575 of `iTermMetalDriver.m`), and the glyph keys, which carry the thin-strokes flag, are not rebuilt. The legacy renderer draws the cursor's character with the cursor's color as the background and the cursor's text color as the foreground, and decides from those.

**How to see it:** seen in a hands-on check on 2026-12-03 of the pending cursor series, on a test VM with a 2x display, with both renderers: a dark profile with a white cursor and black cursor text, Thin Strokes “Dark backgrounds only”, Smooth Blink on, a block cursor on an “i”; the edge coverage of the stem stayed at its thin-stroke value under the GPU renderer at every alpha and changed once mid-fade under the legacy renderer. Master's GPU renderer was not run; it has the same code as the series here.

**Suggested fix:** in the GPU renderer, decide thin strokes for the cells under a filled block cursor from the colors the cursor gives them (the crossfaded background and text colors), and rebuild those cells' glyph keys when they differ from the row's, so that a steady light cursor gets normal strokes as in the legacy renderer.

**Found:** 2026-12-03, in the hands-on check of the pending cursor series named above; the cause found by reading both renderers on master.

**Checked against the tree:** 2026-12-03, on master: the functions named above. The pending cursor series does not change the GPU side, and moves the legacy lines.
