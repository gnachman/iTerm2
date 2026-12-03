# A few kitty graphics uploads are still answered differently from kitty

**Where:** `sources/InlineImages/KittyImageController.swift`: `pngStructureError` (near line 1790), `handle(command:data:query:)` and `inflatePayload`.

**What happens:** each item was read in kitty's `kitty/graphics.c` and `kitty/png-reader.c` at tag v0.51.1 and in iTerm2's code; none was run in iTerm2.
- A PNG cut short inside a later chunk of its first run of image data (IDAT) chunks loads in kitty, whose libpng stops reading where the compressed stream ends, and is refused here with `EBADPNG:PNG data is truncated: ...`, because the check reads every IDAT chunk of the run whole.
- A PNG that passes the structure check but cannot be decoded is answered `EBADPNG:Invalid PNG data`, while libpng names the problem it met.
- A zlib-compressed PNG (`o=z`, `f=100`) is inflated here to whatever size it has. kitty inflates it into a buffer of exactly `S` bytes (102400 when `S` is absent), so in kitty it loads only when `S` is its inflated size.
- When an ordinary query (`a=q`) supplies the last bytes of an upload that a transmission began, kitty keeps the image and places it for an `a=T` first chunk but keeps no pixels for it, so nothing is drawn; iTerm2 keeps the pixels and draws the image, because its store has no image record without pixels.
- A file, temporary file or shared memory name whose bytes are not UTF-8 gets the read failure here; kitty opens the raw bytes.
- An image header with a width over 1000000, or of 0, gets libpng's own `EBADPNG` text in kitty; here the first gets `ENOMEM:PNG image is too large` and the second is left to ImageIO.

**Why:** these were left out when the rest of the replies were brought in line with kitty; matching them needs a zlib stream reader for the first item and libpng's messages for the second and last. The third would refuse compressed PNGs that load in iTerm2 today, and the fourth would draw nothing where iTerm2 now draws the image.

**How to see it:** Seen by reading the code; not run.

**Suggested fix:** Find the end of the compressed stream when checking for truncation. Leave the others until a program is seen to depend on them; the third and fourth change what a user sees and need the owner's decision.

**Found:** 2026-12-01, while matching iTerm2's replies to kitty's, and in the reviews and QA of the kitty graphics rework of 2026-12-01 and 2026-12-02.

**Checked against the tree:** 2026-12-03, after the middle-chunk quiet level, queries during an upload, raw data longer than the image, PNG size limits, animation control during an upload, file names and names over 2048 bytes were made to match kitty, and the parser was confirmed to drop unknown `o=` letters as kitty's does (those items are removed from this file).
