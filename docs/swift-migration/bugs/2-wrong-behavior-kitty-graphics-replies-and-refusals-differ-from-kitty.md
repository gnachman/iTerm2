# A few kitty graphics commands are still answered or refused differently from kitty

**Waiting on the owner:** what should `a=f` and `a=c` reply when they name an image that exists, given that iTerm2 does not implement animation: nothing (as now), `OK` (as kitty does), or an error (owner-queue.md Q35)?

**Where:** `sources/InlineImages/KittyImageController.swift`: `executeLoadAnimationFrame` and `executeComposeAnimationFrame` (near line 2575), `continueChunkedTransmission` (near line 1242), `responseTransmission(for:)` (near line 1160), `handle(command:data:query:)` (near line 1473), `pngStructureError` (near line 1530), `inflatePayload` (near line 1399), and `readFileMedium`, `readTemporaryFileMedium` and `readSharedMemoryMedium` (near lines 1856 to 2070).

**What happens:** each item was read in kitty's `kitty/graphics.c` and `kitty/png-reader.c` at tag v0.51.1 and in iTerm2's code; none was run in iTerm2 after the kitty graphics rework of 2026-12-02.
- `a=f` and `a=c` naming an image that exists do nothing and send no reply. kitty loads or composes the frame and replies `OK` (seen in kitty: `i=4501,r=2;OK` and `i=4501;OK`). A program waiting for the reply waits until its own timeout.
- A nonzero `q=` on a middle chunk of a chunked upload is forgotten: only the final chunk's `q=` can replace the first chunk's. kitty keeps it for the rest of the upload, so a middle chunk with `q=2` silences kitty's final reply and not iTerm2's.
- A query (`a=q`) that arrives during a chunked upload is always taken as the upload's next chunk. kitty answers a feature query (one with `e=`) without touching the upload, and when an ordinary query supplies the last bytes of a valid image, kitty marks the image loaded and carries out the first chunk's action; iTerm2 stores nothing and the upload is lost.
- After a query with `m=1` interrupts an upload begun by a transmission, the chunk that follows it gets no reply here; kitty answers that chunk with `EILSEQ:More payload loading refers to non-existent image`.
- Raw pixels (`f=24` or `f=32`) sent directly with more bytes than `s` times `v` times the bytes per pixel, plus a small allowance, are refused by kitty with `EFBIG:Too much data`. iTerm2 accepts them and ignores the excess.
- A PNG cut short inside a later chunk of its first run of image data (IDAT) chunks loads in kitty, whose libpng stops reading where the compressed stream ends, and is refused here with `EBADPNG:PNG data is truncated: ...`, because the check reads every IDAT chunk of the run whole.
- A PNG whose decoded width or height exceeds 10000 is accepted here and refused by kitty (`PNG image is too large`).
- Some error texts differ: a PNG with an `S=` over the storage limit is refused by kitty (`EINVAL:PNG data size too large`) and not checked here; a PNG that passes the structure check but cannot be decoded is answered `EBADPNG:Invalid PNG data`, while libpng names the problem it met.
- A zlib-compressed PNG (`o=z`, `f=100`) is inflated here to whatever size it has. kitty inflates it into a buffer of exactly `S` bytes (102400 when `S` is absent), so in kitty it loads only when `S` is its inflated size.
- The name in a file, temporary file or shared memory transmission is decoded from base64 strictly, and a name that is not valid base64 fails to read. kitty decodes it as it decodes every payload, up to the first character outside base64.

**Why:** the first item needs a decision. The others were left out of the rework that brought the rest of the replies in line with kitty; the comment in `continueChunkedTransmission` lists the query and `q=` items as known differences.

**How to see it:** Seen by reading the code; not run.

**Suggested fix:** for `a=f` and `a=c`, reply with an error such as `EINVAL:Animation is not supported`, so that a waiting program learns not to rely on animation. Keep a middle chunk's nonzero `q=`. Decode file names as payloads are decoded. Refuse direct raw data longer than the image needs. The others can wait until a program is seen to depend on them.

**Found:** 2026-12-01, while matching iTerm2's replies to kitty's, and in the reviews and QA of the kitty graphics rework of 2026-12-01 and 2026-12-02.

**Checked against the tree:** 2026-12-02, by reading the functions named above.
