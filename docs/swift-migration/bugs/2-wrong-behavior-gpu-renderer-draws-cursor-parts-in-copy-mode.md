# In copy mode the GPU renderer still draws the cursor's shadow, the hollow box and the password key, which the legacy renderer hides

**Where:** `sources/MetalRenderer/iTermMetalDriver.m`, `-drawCursorAfterTextWithFrameData:` (near line 2516) and `-drawCursorBeforeTextWithFrameData:` (near line 2484); `sources/MetalRenderer/Glue/iTermMetalPerFrameState.m`, where `_cursorInfo.cursorVisible` is decided (near line 453); `sources/Drawing/iTermTextDrawingHelper.m`, `-shouldDrawCursorConsideringBlink:` (near line 4614).

**What happens:** in copy mode the legacy renderer draws only the copy mode cursor: the regular cursor and everything that belongs to it are hidden. The GPU renderer hides only the cursor itself (the underline, the bar or the filled block) and still draws:
- the one-point shadow of an underline or bar cursor when Cursor Shadow is on, so a lone gray line sits under or beside the cell with no cursor;
- the hollow box that stands for a block cursor in a window that is not key;
- the key drawn in place of the cursor at a password prompt.

So what copy mode looks like depends on whether the GPU renderer is in use.

**Why:** the per-frame state sets `cursorVisible` without looking at copy mode. `-drawCursorBeforeTextWithFrameData:` checks `!cursorInfo.copyMode` before drawing the underline, bar and block, but `-drawCursorAfterTextWithFrameData:`, which draws the shadows, the hollow box and the password key, checks only `cursorVisible`. The legacy renderer's `-shouldDrawCursorConsideringBlink:` requires `!copyMode`, so it draws none of these, and `[cursor drawShadow]` is sent to nil.

**How to see it:** GPU renderer on, an underline cursor, Cursor Shadow on (Advanced settings), then enter copy mode: a gray line stays at the old cursor position. The same with a block cursor in a window that is not key shows the hollow box. Seen by reading the code; not run.

**Suggested fix:** decide in the per-frame state that the regular cursor is not visible in copy mode (or check `copyMode` at the top of the regular-cursor part of `-drawCursorAfterTextWithFrameData:`), so that only the copy mode cursor is drawn, as in the legacy renderer. A reordering of the copy mode cursor against these parts was tried during the cursor layering work and reverted as out of scope; it does not fix this.

**Found:** 2026-12-02, in the reviews of the cursor layering work for kitty graphics images.

**Checked against the tree:** 2026-12-03, on master: the three functions named above. The cursor layering work, pending, moves these lines and adds a comment noting this difference, but leaves the behavior as it is.
