# kitty Unicode placeholder images of the hidden screen in the scrollback are drawn from the wrong store

**Where:** the placeholder lookup in `sources/Drawing/iTermTextDrawingHelper.m`, `-drawKittyImageInPlaceholderWithCoord:...`, and `sources/MetalRenderer/Renderers/KittyImageRenderer.swift`, `KittyPlaceholderDrawIndex`.

**What happens:** each screen has its own store of kitty images and placements, as in kitty. The scrollback, though, is shared: iTerm2 shows it above whichever screen is in use, and with “Save lines to scrollback in alternate screen mode” on, lines of the alternate screen go into it too. Direct placements of either screen in the scrollback are drawn above the other screen. Unicode placeholder cells are not: while one screen is shown, placeholder cells of the other screen that are in the scrollback look up their image id in the shown screen's store. They draw nothing, or draw the shown screen's image that happens to have the same id.

**Why:** a placeholder cell names only an image id and a placement id, not a screen, and the placeholder draws are looked up in the store of the screen in use.

**How to see it:** show an image with Unicode placeholders on the main screen, scroll it into the scrollback, enter the alternate screen (`printf '\e[?1049h'`) and scroll back: the placeholder cells show no image. Seen by reading the code; not run.

**Suggested fix:** record in the line (or look up by line) which store's image ids its placeholder cells name, and look the image up in that store.

**Found:** 2026-12-01, while giving each screen its own kitty image store (the comment in `-kittyImageDraws`).

**Checked against the tree:** 2026-12-03, after the alternate screen's direct placements in the scrollback were made to draw above the main screen and to survive entering the alternate screen again and a reset (that item is removed from this file).
