# Replies to kitty graphics display commands vary in whether they name placement 0

**Decided by the owner:** 2026-11-28, file and fix to match kitty: a command that gives neither an image id (`i=`) nor an image number (`I=`) gets no reply. Not yet done. The other differences below still wait for a decision.

**Where:** `sources/InlineImages/KittyImageController.swift`: `respondToTransmit(_:display:error:)` and `respondToDisplay(error:identifier:imageNumber:placement:q:)`.

**What happens:** whether a zero placement id is written in the reply to a transmit-and-display depends on the path. A transmit-and-display (`a=T`) sent in one chunk is answered by `respondToDisplay`, which leaves out `p=0` (`i=5;OK`). The same command sent in chunks is answered by `respondToTransmit`, which writes it (`i=5,p=0;OK`). A program that matches the reply text exactly can fail to recognize one of the forms.

**Why:** `respondToTransmit` appends `p=` whenever there is a display command, even when its placement id is 0.

**How to see it:** in a test, `a=T,f=100,t=d,i=5,m=1` then `a=T,i=5,m=0` replies `i=5,p=0;OK`, while a single-chunk `a=T,f=100,t=d,i=5` replies `i=5;OK` (seen in a test run on 2026-11-27).

**Suggested fix:** match kitty's reply. Its reply function (`finish_command_response_with_keys` in kitty's `graphics.c`, read on 2026-11-28) writes `i=` if the image id is nonzero, then `,I=` if the image number is nonzero, then `,p=` if the placement id is nonzero, then `;` and the message. `respondToDisplay` already writes its keys in that order and leaves out any that are 0; `respondToTransmit` should leave out `p=` when it is 0.

**Found:** 2026-11-27, while fixing the reply to a chunked transmission, and split out from the bug about a chunked transmit-and-display being shown twice. On 2026-11-28 the fix for kitty images named by number made `respondToDisplay` write its keys in a fixed order and write `I=`, which were this bug's other two parts.

**Checked against the tree:** 2026-11-28, by reading both functions.

**More differences from kitty, read in kitty's graphics.c on 2026-11-28 (the whole file):**
- A command with neither `i=` nor `I=` gets a reply here (`i=0;OK` from `respondToTransmit`; a bare `OK` or a bare error from `respondToDisplay`). kitty sends none: `finish_command_response_with_keys` returns nothing unless the id or the number is set. A script that prints an image with no id sees the reply arrive as shell input. The owner has decided this one is to be fixed.
- `a=p,i=5,I=7` (both given): kitty replies `EINVAL:Must not specify both image id and image number`; here the image is displayed by id.
- An unknown number: kitty replies `,I=9;ENOENT:Put command refers to non-existent image with id: 0 and number: 9` (with a leading comma); here `I=9;ENOENT:Put command refers to non-existent image`.
- A retransmission by id clears the image's number here; kitty keeps it. A query (`a=q`) with a number stores an image that a later `a=p,I=N` can display; kitty rejects a query without an id.
