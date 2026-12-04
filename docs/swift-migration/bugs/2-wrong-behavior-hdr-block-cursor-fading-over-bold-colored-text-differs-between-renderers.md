# While an HDR block cursor fades, the GPU renderer colors its letter from the bold color and jumps at the end of the fade

**Where:** `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m`: the bold copy of the cursor's row (`hdrBoldCursorOnRow` near line 2003 and `ScreenCharLineCopyWithBoldCursorCell` near line 2083) and `-applyBoxCursorTextColorTweakForRow:width:attributes:` (near line 2225), which mixes from the color in that copy; compare `sources/Drawing/iTermTextDrawingHelper.m`, `-displayedTextColorOfCursorCell` (near line 5367), which takes the color from the unbolded line.

**What happens:** with the profile's HDR cursor on (an EDR display and a dark background), a block cursor, Smooth Blink, and either a custom Bold color or “Brighten bold text”, the letter under the cursor changes color during each fade. On the GPU renderer it is mixed between the cursor's text color and the letter's bold color (the custom Bold color for default-colored text, or the bright variant of an ANSI color); on the legacy renderer it is mixed between the cursor's text color and the letter's own, unbolded color, which is what the text shows once the cursor is gone. So the two renderers show different colors mid-fade, and when the GPU renderer's fade ends and the cursor is no longer drawn, the letter jumps from the bold color to its own color in one frame.

**Why:** for an HDR block cursor both renderers draw the cursor's character bold. The GPU renderer does it by building the cursor's row from a copy of the line in which the cursor's cell has the bold attribute, and the text colors of that row are computed from the copy, so the cell's color is already the bold color. `-applyBoxCursorTextColorTweakForRow:...` then mixes from that color toward the cursor's text color by the fade alpha. The copy is made only while the cursor is visible, so the frame after the fade is built from the real line. The legacy renderer bolds only the glyph and takes the color to mix from the line without the bold attribute.

**How to see it:** seen by reading the code; not run. Needs an EDR display: turn on the HDR cursor, Smooth Blink and a custom Bold color that differs clearly from the foreground, put the cursor on a letter, and watch the letter through a fade with the GPU renderer on and off.

**Suggested fix:** in the GPU renderer, record the cursor cell's text color from the unbolded line (or compute it with bold off) and mix from that, keeping the bold copy only for choosing the glyph.

**Found:** 2026-12-03, by a reviewer of the day's fix that bolds the HDR cursor's own character on right-to-left lines.

**Checked against the tree:** 2026-12-03, by reading the code named above.
