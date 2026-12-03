# With HDR Text and Smooth Blink, the character under a fading block cursor is brightened differently by the two renderers

**Where:** `sources/MetalRenderer/Shaders/iTermText.metal`, the fragment shaders that recolor text under the cursor (`iTermTextFragmentShaderMonochrome` near line 381, and the one near line 516); `sources/MetalRenderer/iTermMetalDriver.m`, `-configureCursorTextForTextState:frameData:drawOffscreenCommandLine:` (near line 1681); `sources/Drawing/iTermTextDrawingHelper.m`, `-cursorDrawCharacterAt:...` (near line 4921).

**What happens:** this shows only with the profile's HDR Text on, an EDR display, a dark cell background and Smooth Blink on. While a block cursor fades out, the GPU renderer draws the character in its cell without the HDR boost for the whole fade, at any alpha, and the character brightens in one step when the cursor stops being drawn near alpha 0. The legacy renderer brings the boost back gradually:
- on master it draws the cursor's character without the boost, at the fade alpha, over the text pass's boosted glyph, so the boost shows through by about one minus the alpha;
- with the cursor fade work that is pending, it draws the character once with a gain that goes from 1 at alpha 1 to the full HDR gain near alpha 0.

So near the end of each fade the character is HDR-bright in the legacy renderer and not in the GPU renderer, and only the GPU renderer jumps.

**Why:** in the text shaders, a fragment inside the cursor box takes `cursorInfo->color` (the mix of the cell's text color and the cursor's text color by the fade alpha) and skips `iTermHDRBoostTextColor`; only fragments outside the box are boosted. Nothing scales the boost by the fade alpha.

**How to see it:** Seen by reading the code; not run. On an XDR display with HDR Text and Smooth Blink on, put a block cursor on a letter over the default dark background and compare the letter's brightness late in a fade-out with the GPU renderer on and off.

**Suggested fix:** in the shaders, boost the recolored text inside the box by a gain scaled by one minus the fade alpha (from 1 when the cursor is opaque to the full gain when it has faded), with the cell's HDR eligibility decided against the background mixed toward the cursor color, which is what the pending legacy change does. The fade alpha would have to be passed in `iTermTextCursorInfo`.

**Found:** 2026-12-02, in the reviews of the legacy renderer's Smooth Blink fade (first noted as a small difference); the GPU side was pinned down by reading the shaders on 2026-12-03.

**Checked against the tree:** 2026-12-03: the shaders and the driver on master, and the legacy drawing on master and in the pending fade work, which moves the legacy lines.
