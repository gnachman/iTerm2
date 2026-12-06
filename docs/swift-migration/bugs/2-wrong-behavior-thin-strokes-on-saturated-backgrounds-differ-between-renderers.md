# The two renderers decide thin strokes differently on saturated backgrounds

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`, `-useThinStrokesAgainstBackgroundColor:foregroundColor:` (near line 3283); `sources/MetalRenderer/Glue/BoxCursorThinStrokes.swift`, `useThinStrokes(setting:isRetina:background:foreground:)` (near line 18), called by `-useThinStrokesWithAttributes:` in `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m` (near line 2286) for every glyph and by `applyToGlyphKeys:...` for the cells under a block cursor.

**What happens:** with the profile's thin strokes setting at “Dark backgrounds only” or “Retina, dark backgrounds only”, the same text on the same background can be drawn with thin strokes by one renderer and without them by the other. The difference shows on saturated backgrounds. Example: white text on a pure blue background (`\e[48;2;0;0;255m`). The legacy renderer draws it with normal strokes; the GPU renderer draws it with thin strokes, so the text looks lighter when the GPU renderer is in use. The same happens for the character under a block cursor whose color is saturated.

**Why:** both compare the brightness of the background with the perceived brightness of the text, but they measure the background differently. The legacy renderer uses `-[NSColor brightnessComponent]`, the B of HSB, which is the largest of the three components: 1.0 for pure blue. The GPU renderer uses `SIMDPerceivedBrightness`, a weighted sum in which blue counts for little, about 0.11 for pure blue. White text has a perceived brightness of 1.0, so the legacy test (1.0 < 1.0) says no and the GPU test (0.11 < 1.0) says yes. For grays the two measures agree, which is why the difference shows only on colored backgrounds.

**How to see it:** seen by reading the code; not run. Set thin strokes to “Dark backgrounds only”, run `printf '\e[48;2;0;0;255;38;2;255;255;255mthin strokes?\e[m\n'`, and compare the weight of the text with the GPU renderer on and off.

**Suggested fix:** use one measure in both renderers. Perceived brightness for the background is probably what was meant, since the text side already uses it; changing the legacy renderer would change how some existing text looks there, so the owner may prefer to change the GPU side instead. A test can check the decision for a few saturated backgrounds in both renderers.

**Found:** 2026-12-03, by the reviewer of the day's fix that decides thin strokes under a GPU block cursor from the cursor's colors.

**Checked against the tree:** 2026-12-03, by reading both functions and the GPU's two callers.
