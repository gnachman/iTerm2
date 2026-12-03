# kitty images in the scrollback are not drawn, or drawn from the wrong store, across the alternate screen

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-kittyImageDraws` (near line 9732), and the placeholder lookup in `sources/Drawing/iTermTextDrawingHelper.m`, `-drawKittyImageInPlaceholderWithCoord:...` (near line 3590), and `sources/MetalRenderer/Renderers/KittyImageRenderer.swift`, `KittyPlaceholderDrawIndex`.

**What happens:** each screen has its own store of kitty images and placements, as in kitty. The scrollback, though, is shared: iTerm2 shows it above whichever screen is in use, and with “Save lines to scrollback in alternate screen mode” on, lines of the alternate screen go into it too. Two cases come out wrong:
- An image placed on the alternate screen that scrolled into the scrollback is drawn while the alternate screen is shown, but not after the program leaves the alternate screen: its placement stays in the alternate screen's store, which is not drawn while the main screen is shown, so the scrollback shows the image's text rows with no image. The alternate store's placements in the scrollback are also not pruned while that screen is hidden.
- While the alternate screen is shown, Unicode placeholder cells of the main screen that are in the scrollback look up their image id in the alternate screen's store. They draw nothing, or draw the alternate screen's image that happens to have the same id.

Direct placements of the main screen in the scrollback are drawn correctly above the alternate screen: `-kittyImageDraws` adds the main store's placements above the screen's top.

**Why:** a placeholder cell names only an image id and a placement id, not a screen, and the draws come from the store of the screen in use, plus the main store's direct placements in the scrollback when the alternate screen is shown. Nothing draws the alternate store's placements once that screen is hidden. The comment in `-kittyImageDraws` lists both cases as not drawn.

**How to see it:** turn on “Save lines to scrollback in alternate screen mode”, enter the alternate screen (`printf '\e[?1049h'`), show a kitty image, print enough lines to scroll it into the scrollback, leave (`printf '\e[?1049l'`) and scroll back: the image is missing. Seen by reading the code; not run.

**Suggested fix:** keep, per scrollback line range, which store its placements belong to, and when building the draws for the shown screen add the other store's placements that lie in the scrollback, as is already done for the main store. For placeholder cells, record in the line (or look up by line) which store's image ids they name.

**Found:** 2026-12-01, while giving each screen its own kitty image store (the comment in `-kittyImageDraws`).

**Checked against the tree:** 2026-12-02: `-kittyImageDraws`, `-[iTermKittyImageController drawsAbove:]`, `KittyPlaceholderDrawIndex`, and the placeholder path of the legacy renderer.
