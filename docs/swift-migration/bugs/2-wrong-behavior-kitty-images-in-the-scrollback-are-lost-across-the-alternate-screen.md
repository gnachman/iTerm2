# kitty placeholder images of the hidden screen in the scrollback: a few limits remain

**Where:** `sources/InlineImages/KittyImageController.swift`, `ScrollbackLineRecord` and the alternate screen's store, and `-kittyImageDraws` and `-kittyPlaceholderLinesOfHiddenScreen` in `sources/VT100Screen/VT100ScreenMutableState.m`.

**What happens:** each screen has its own store of kitty images and placements, as in kitty, while the scrollback is shared: with “Save lines to scrollback in alternate screen mode” on, lines of the alternate screen go into it too. The alternate screen's store records which scrollback lines it wrote, so Unicode placeholder cells on a scrollback line are looked up in the store of the screen that wrote the line. These limits remain:
- A reflow for a new width renumbers the scrollback lines but does not move the record, so after a width change the recorded ranges are off by the number of lines the reflow added or removed above them, and placeholder cells anywhere after the first rewrapped line can be looked up in the wrong store (the placements themselves drift too; see the bug about width changes). While the alternate screen is shown, the resize closes the range still growing at the old screen top and starts a new one at the new top, so after narrowing most of the current visit's own lines are attributed to the main screen.
- A fold or porthole that crosses a boundary between the two screens' lines gives all its lines one owner. Made while the main screen is shown, its lines (and, when restored, every restored line) belong to the screen that wrote its first line. Made while the alternate screen is shown and crossing into the lines that screen is still writing, every line, the main screen's first line included, is given to the alternate screen.
- With the main screen shown, making the window taller pulls the last scrollback lines onto the main screen. Right after leaving the alternate screen those are the alternate screen's lines, and since the line set stops at the screen's top, their placeholder cells are looked up in the main screen's store until they scroll back into the scrollback.
- The offscreen command line (the command shown at the top when its prompt has scrolled away) is looked up as the line it is drawn on, not the line it came from.
- A placement positioned relative to a virtual placement of the screen not shown is not drawn above the other screen.

**Why:** a placeholder cell names only an image id and a placement id, not a screen, so which store answers is decided by the line, from a record kept by the operations that move lines. Reflow, fold restoration and the offscreen command line do not tell the record which screen each line came from, and refIds are unique only within one store, so a relative placement of the hidden store cannot be anchored by the renderers.

**How to see it:** for the first, enter the alternate screen with the setting on, show placeholder images there, scroll them into the scrollback, leave, and make the window narrower. Seen by reading the code; not run.

**Suggested fix:** map the record through the reflow with the placements; keep each saved line's owner in a fold's or porthole's saved state; look up the offscreen command line by its source line; tag anchors with their store.

**Found:** 2026-12-01, while giving each screen its own kitty image store.

**Checked against the tree:** 2026-12-04, after the hidden screen's Unicode placeholder images in the scrollback were made to be looked up in the store of the screen that wrote the line, including across a resize while the alternate screen is shown and a session restored with it in use (those items are removed from this file).
