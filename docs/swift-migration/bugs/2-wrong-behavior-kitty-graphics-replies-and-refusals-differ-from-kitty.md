# A few kitty graphics commands are still answered or carried out differently from kitty

**Waiting on the owner:** two choices. (1) Should a chunk whose `i=` differs from the chunked transmission in progress keep abandoning that transmission, as iTerm2 does to recover from an interrupted program, or be appended to it, as kitty does? (2) What should `a=f` and `a=c` reply when they name an image that exists, given that iTerm2 does not implement animation: nothing (as now), `OK` (as kitty does, though no frame was loaded), or an error?

**Where:** `sources/InlineImages/KittyImageController.swift`: `reallyExecuteTransmit` (the `idsMatch` check, near line 524), `responseTransmission(for:)` (near line 487), `executeLoadAnimationFrame` and `executeComposeAnimationFrame` (near line 1537), `parentLookup` (near line 1325) and `addingFormsCycle` (near line 1473). `sources/InlineImages/KittyImageCommand.swift`: `init?(_:)` and the key parsers (near line 366).

**What happens:** each item was read in kitty's `kitty/graphics.c` and `kitty/parse-graphics-command.h` at tag v0.51.1 and in iTerm2's code; none was run.
- While a chunked transmission is in progress, kitty treats every direct transmission as its next chunk, whatever its `i=`. iTerm2 abandons the transmission when a chunk names a different nonzero id. Following kitty would mean that a program interrupted in the middle of a chunked transmission (for example by Ctrl-C) leaves a load that swallows the next program's image.
- When that happens and the new chunk has `m=1`, iTerm2 drops the new chunk with an error and starts nothing, so the new image's later chunks become a transmission with no id and the image is never shown: with a transmission in progress for `i=5`, `a=T,i=9,m=1;...` loses image 9. Starting a new transmission with that chunk would fix it.
- `a=f` and `a=c` naming an image that exists do nothing and send no reply. kitty loads or composes the frame and replies `OK` or an error.
- A `q=` on a middle chunk is forgotten: only the first and the final chunk's `q=` count. kitty keeps it for the rest of the load, so `a=t,f=100,i=5,m=1;A`, then `m=1,q=2;B`, then `m=0;C`, where the three chunks carry the parts of a valid image, gets no reply from kitty and `i=5;OK` here.
- Malformed keys are accepted. kitty ignores the whole command when a key is unknown or a number does not parse; iTerm2 ignores an unknown key and reads a number that does not parse as 0 (only a bad `q=`, `f=`, `t=`, `o=` or `m=` on a transmission makes the command invalid), so `a=p,i=5,q=x` is carried out. A number with a leading `+` is accepted here; kitty reads only digits and ignores the command.
- A chunked transmission whose first chunk says `a=t` and whose final chunk says `a=T` is displayed here; kitty takes the action from the first chunk and does not display it.
- A placement whose parent's ancestor was evicted from the cache is accepted; kitty refuses it with `ENOENT:One of the ancestors of this ref with image id: … not found`.
- kitty refuses a chain of more than 8 parent references with `ETOODEEP:Too many levels of parent references`; iTerm2 has no limit (see the separate file about chains of relative placements).
- A placement of an image relative to another placement of the same image, both without a placement id (`p=0`), is refused here with `ECYCLE`, because iTerm2 finds a parent by image id and placement id. kitty accepts it.
- kitty refuses raw data (`f=24` or `f=32`) longer than `s` times `v` times the bytes per pixel, plus a small allowance, with `EFBIG:Too much data`. iTerm2 drops the excess and displays the image: `a=T,f=24,s=1,v=1,i=5;` followed by the base64 of 16 bytes is displayed here.
- kitty checks the size and format on a chunked transmission's first chunk and replies at once, even while `m=1`: `a=t,f=32,i=5,m=1;AAAA` gets `EINVAL:Zero width/height not allowed` immediately. iTerm2 says nothing until the final chunk.
- In kitty, `a=f` and `a=a` sent while a transmission is loading act on the image being loaded, whatever their `i=` or `I=`. iTerm2 looks the image up by its keys.
- A placement made with `P=` alone, when the parent image's newest placement has no placement id, stores placement id 0 and is positioned at draw time relative to whichever placement of the parent image with no placement id is newest then, so displaying the parent image again moves its children. kitty anchors the child to one particular placement.
- A chunked query whose later chunks repeat `a=q,i=<id>` gets `EILSEQ:More payload loading refers to non-existent image` from kitty and no reply here.
- The name in a file, temporary file or shared memory transmission is decoded from base64 strictly, and a name that is not valid base64 is read as empty. kitty decodes it up to the first character outside base64, as it does every payload.
- An image that cannot be decoded is answered `invalid payload`; kitty's reply names the reason, such as `EBADPNG:…` or `ENODATA:Insufficient image data: …`. A PNG cut short is accepted here (a test that sent only the first half of a PNG saw `OK` and an image), while kitty decodes PNGs with libpng, which is expected to report a truncated file as an error (not checked).

**Why:** the first three need a decision. The others were left out of the change that brought the rest of the replies in line with kitty.

**How to see it:** Seen by reading the code; not run.

**Suggested fix:** keep iTerm2's recovery, but start a new transmission with a mismatched first chunk. For `a=f` and `a=c`, reply with an error such as `EINVAL:Animation is not supported`, so that a program waiting for a reply learns not to rely on animation. Keep a middle chunk's `q=`. The others can wait until a program is seen to depend on them.

**Found:** 2026-12-01, while matching iTerm2's replies to kitty's, and in the reviews of that change.

**Checked against the tree:** 2026-12-01, by reading the functions named above.
