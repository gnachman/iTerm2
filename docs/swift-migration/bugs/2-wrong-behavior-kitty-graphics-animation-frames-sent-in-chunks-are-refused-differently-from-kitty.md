# A kitty graphics animation frame sent in chunks is refused differently from kitty in a few edge cases

**Where:** `sources/InlineImages/KittyImageController.swift`: `executeLoadAnimationFrame`, `continueRefusedFrameLoad`, and `execute(command:)`, which routes a command that arrives while a frame is pending.

**What happens:** iTerm2 has no animation. It refuses a frame (`a=f`) with `EINVAL:Animation is not supported`, once, after the frame's last chunk, and discards the chunks. kitty loads the frame. A program that only waits for the reply falls back correctly, but in these cases the two terminals answer differently or treat the following commands differently:
- A direct `a=T` or `a=q` that interrupts a chunked frame abandons the frame. kitty adds its data to the frame's load.
- An explicit `a=t` chunk during a pending frame is treated like a chunk with no `a` key. kitty replies with the first chunk's keys.
- A non-direct `a=f` (a file, a temporary file or shared memory) during a pending frame is handled under its own keys.
- A command with no `a` key that reads a file, a temporary file or shared memory abandons the frame in both, but kitty then loads it as a new frame of that image, while here it is a transmission. When the frame's image is gone, kitty instead refuses it as naming an image that does not exist (with the command's own keys) and keeps the frame in progress, while here it is still a transmission.
- An `a=f` with `m=0` (or not sending its data directly) that arrives during an ordinary chunked upload is refused under its own keys and the upload goes on. kitty completes the upload's data through its frame loader, which refuses it (for a new image, with `Frame width ... larger than image width: 0`), and the upload is lost.

**Why:** the refusal was added as the smallest change that stops a waiting program from stalling. It keeps one pending-frame state and answers at the last chunk; it does not model kitty's rule that a pending frame captures the commands that follow it. In the first two cases kitty adds the data to the frame and then loads it as the image's own pixels, replacing them; in the third and fifth it loads a new frame of the pending frame's image from the file; in the last it decodes the upload's data as a frame. Each needs the frame's data kept, or frames stored, which iTerm2 does not do; the parser also does not record whether an `a` key was given, which the second case needs.

**How to see it:** Seen by reading the code and kitty's `kitty/graphics.c` at tag v0.51.1. Not run in iTerm2.

**Suggested fix:** follow what kitty does, one case at a time, each with a test that pins kitty's reply bytes taken from a run of kitty. Cases where kitty's behavior only makes sense with stored frames (the new frame of an image, an `a=T` that completes a frame as the image's data) may be left with a comment that says why.

**Found:** 2026-12-02, while writing the refusal; listed then as known departures from kitty.

**Checked against the tree:** 2026-12-04, after the chunks of a frame whose image was freed between chunks were made to be refused as naming no image, and an explicit `a=t` chunk of such a frame to end it with `EILSEQ`, as in kitty (that item is removed from this file). 2026-12-03, after the errors kitty raises on a frame's first or middle chunk, an `a=f` chunk with `m=1` during an upload, and animation control during a pending frame were made to match kitty (those items are removed from this file).
