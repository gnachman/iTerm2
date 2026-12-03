# A kitty graphics animation frame sent in chunks is refused differently from kitty in several edge cases

**Where:** `sources/InlineImages/KittyImageController.swift`: `executeLoadAnimationFrame` (near line 2865), `executeComposeAnimationFrame` (near line 2987), `continueChunkedTransmission` (near line 1319), and `execute(command:)`, which routes a command that arrives while a frame is pending.

**What happens:** iTerm2 has no animation. It refuses a frame (`a=f`) with `EINVAL:Animation is not supported`, once, after the frame's last chunk, and discards the chunks. kitty loads the frame. A program that only waits for the reply falls back correctly, but in these cases the two terminals answer differently or treat the following commands differently:
- A direct `a=T` or `a=q` that interrupts a chunked frame abandons the frame. kitty adds its data to the frame.
- An explicit `a=t` chunk during a pending frame is treated like a chunk with no `a` key. kitty replies with the first chunk's keys.
- A non-direct `a=f` (a file, a temporary file or shared memory) during a pending frame is handled under its own keys.
- An image removed between chunks other than by `a=d` still gets the refusal.
- An `a=f` with `m=1` that arrives during an ordinary chunked upload diverts that upload's following chunks.
- Errors that kitty raises on the first or a middle chunk (a zero or oversized `s=` or `v=`, too much data) are sent by kitty at once and end its load. Here the refusal comes at `m=0`. (For an indexed color image or frame the refusal is already sent at the first chunk, as in kitty.)
- A command with no `a` key that reads a file, a temporary file or shared memory abandons the frame in both, but kitty then loads it as a new frame of that image, while here it is a transmission.
- `a=a` during a pending frame acts on the image being loaded in kitty, so `a=a,i=9,r=3` gets no reply there and `ENOENT` here.

**Why:** the refusal was added as the smallest change that stops a waiting program from stalling. It keeps one pending-frame state and answers at the last chunk; it does not model kitty's rule that a pending frame captures the commands that follow it.

**How to see it:** Seen by reading the code and kitty's `kitty/graphics.c` at tag v0.51.1 when the refusal was written; kitty's side of several cases was seen by running kitty 0.51.1 without a window. Not run in iTerm2.

**Suggested fix:** follow what kitty does, one case at a time, each with a test that pins kitty's reply bytes taken from a run of kitty: refuse at the chunk where kitty raises its error; keep the pending frame across `a=T`, `a=q` and `a=t` chunks as kitty does, refusing the whole frame once; leave an ordinary upload's chunks alone when an `a=f` arrives. Cases where kitty's behavior only makes sense with stored frames (the new frame of an image, `a=a` on an image being loaded) may be left with a comment that says why.

**Found:** 2026-12-02, while writing the refusal; listed then as known departures from kitty.

**Checked against the tree:** 2026-12-02: taken from the list written with the refusal that day and from the indexed color change made later that day; the functions were not read again when this file was written.
