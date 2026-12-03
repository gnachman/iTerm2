# An inline or sixel image shown as a command's first output is pushed into the scrollback when the command then moves the cursor up

**Where:** `sources/InlineImages/VT100InlineImageHelper.m`, the loop that writes image cells with `-[VT100Grid setCharsFrom:to:toChar:externalAttributes:]` (near line 563); `sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`, `-saveScreenToScrollbackIfCursorMovedAboveCommandOutput` (near line 499).

**What happens:** with shell integration, a running command that has not drawn anything yet and moves the cursor above the start of its output has the screen moved into the scrollback first (the advanced setting “Save the screen to scrollback when an app moves the cursor above the prompt”, on by default). Whether the command has drawn anything is the flag `appendedTextSinceCommandExecuted`. Printed text sets it and so does showing a kitty image, but an image shown with `OSC 1337 ; File=` (imgcat) or as sixel does not. A command whose first output is such an image and that then positions the cursor above it, for example to draw a caption over the top of the image or to redraw a status line, has its own image pushed into the scrollback and the screen erased.

**Why:** the image helper writes the image's cells straight into the grid with `setCharsFrom:` and moves the cursor with line feeds, never through `-appendScreenCharArrayAtCursor:...`, which is where the flag is set for text. Kitty images were given the same treatment as text on 2026-12-02 in `-terminalDidReceiveKittyImageCommand:`.

**How to see it:** with shell integration, run a script that shows an image with `imgcat` (or prints a sixel) as its very first output and then sends `CSI 1;1H` while the image is still on screen below the prompt: the screen, image included, moves into the scrollback. Seen by reading the code; not run.

**Suggested fix:** set `appendedTextSinceCommandExecuted` when an inline image or a sixel image is written to the grid (for example in the inline image helper's delegate method that announces the write, `-inlineImageWillWriteImageWithCode:`), as is done for kitty images.

**Found:** 2026-12-02, while fixing kitty images in that save.

**Checked against the tree:** 2026-12-02: `VT100InlineImageHelper`'s write loop, the `VT100InlineImageHelperDelegate` methods in `VT100ScreenMutableState.m` (none sets the flag), and every place that sets `appendedTextSinceCommandExecuted`.
