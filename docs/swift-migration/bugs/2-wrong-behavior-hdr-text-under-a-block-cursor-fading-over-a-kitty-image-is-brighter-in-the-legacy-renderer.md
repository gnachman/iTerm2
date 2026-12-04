# With HDR text, the character under a block cursor fading over a kitty image is brighter mid-fade in the legacy renderer

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`: `-cursorRefillRect:fillColor:virtualOffset:` (near line 5210), `-cursorDrawContentBetweenFillAndCharacterAt:doubleWidth:inRect:fillColor:virtualOffset:` (near line 5237), which draws an opaque copy of the character through `-drawCharacterInItsDisplayedColorsAt:doubleWidth:virtualOffset:`, and `-drawCharacterAt:...` (near line 5450) with `-hdrTextGainForFadingCursorCharacterWithTextGain:` (near line 5562); on the GPU side, the cursor column's text color mix in `-applyBoxCursorTextColorTweakForRow:width:attributes:` in `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m` (near line 2225).

**What happens:** with HDR Text on, Smooth Blink, and a block cursor in a cell that a kitty image reaches, the character under the cursor is brighter in the legacy renderer than in the GPU renderer during the middle of each fade, by up to about 1.5 times in linear light. Both renderers are continuous through the fade and agree at its two ends, so this shows only as a difference in brightness mid-fade between the two renderers. Severity is low.

**Why:** the GPU renderer draws the character once, in its displayed color mixed toward the cursor's text color by the fade alpha, and boosts that mixed color by an HDR gain that grows as the cursor fades out. Over a kitty image the legacy renderer instead draws an opaque copy of the character in its displayed colors with the full HDR boost (the copy is drawn as ordinary text), and then draws the cursor's character over it at the fade alpha with the growing gain. The two mixes of a boosted and an unboosted color are not the same function of the alpha, and the legacy one keeps more of the full boost in the middle.

**How to see it:** seen by reading the code; not run, and the factor of about 1.5 is the reviewer's estimate from the formulas, not a measurement. Needs an EDR display: turn on HDR Text and Smooth Blink, show a kitty image with `a=T,z=-1` that covers a cell with a letter, put a block cursor there, and compare the letter's brightness mid-fade with the GPU renderer on and off.

**Suggested fix:** in the legacy renderer, draw the opaque copy without the HDR boost, or with the gain the GPU would apply to the mixed color, so that the composite matches the GPU's single boosted draw. A test can compare the legacy pixel at alpha 0.5 with the GPU formula.

**Found:** 2026-12-03, by a reviewer of the day's fix that brightens HDR text under a fading cursor without a jump mid-fade.

**Checked against the tree:** 2026-12-03, by reading the legacy methods named above (the copy is drawn with `cursorStyle:NO`, so `_hdrTextGain` is left at the frame's value) and the GPU mix.
