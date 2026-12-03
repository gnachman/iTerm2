# The GPU renderer draws a wide bar cursor's shadow inside the bar instead of beside it

**Where:** `sources/MetalRenderer/Renderers/iTermCursorRenderer.m`, `-[iTermVerticalShadowCursorRenderer cursorDescriptionWithTransientState:]` (near line 538); compare `-[iTermHorizontalShadowCursorRenderer cursorDescriptionWithTransientState:]` (near line 485) and the legacy `-[iTermVerticalCursor drawWithRect:...]` in `sources/Drawing/iTermCursor.m` (near line 211).

**What happens:** with Cursor Shadow on and the advanced setting “Width of vertical bar cursor” above 1, the legacy renderer draws the one-point shadow just right of the bar. The GPU renderer draws it one point from the bar's left edge, so it lies on top of the bar and leaves a translucent stripe inside it. With the default width of 1 the two renderers agree.

**Why:** the shadow renderer is a subclass of the bar renderer that overrides `barCursorWidth` to return 1, so that the shadow is one point wide. It then offsets the shadow by `[self barCursorWidth]`, which is that 1, instead of by the bar's width. The underline shadow does it right: it offsets by `[super underlineCursorHeight]`, the real underline height. The legacy renderer offsets by the bar rectangle's width.

**How to see it:** set the bar width to 4, turn Cursor Shadow on, use a vertical bar cursor, and compare with the GPU renderer on and off. Seen by reading the code; not run.

**Suggested fix:** offset the shadow by `[super barCursorWidth]` (the configured bar width) times the scale.

**Found:** 2026-12-02, listed as a known difference during the cursor layering work for kitty graphics images and confirmed by its reviews.

**Checked against the tree:** 2026-12-03, on master: the two shadow renderers and the legacy bar cursor. The cursor layering work, pending, moves these lines (to near line 619) and leaves the behavior as it is.
