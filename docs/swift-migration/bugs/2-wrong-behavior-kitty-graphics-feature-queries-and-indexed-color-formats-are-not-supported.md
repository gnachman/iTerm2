# kitty graphics feature queries (e=) and the indexed color formats (f=8, f=16) are not supported

**Waiting on the owner:** a truthful answer to a feature query needs a list, for each action, of the keys and values iTerm2 supports, and iTerm2 has no single place that says so. Should such a table be added beside the key parser in `KittyImageCommand.swift`, with tests that keep it in step with the controller, and should the indexed formats be implemented at the same time (owner-queue.md Q35)?

**Where:** `sources/InlineImages/KittyImageCommand.swift`: `KittyGraphicsKeys.setFlag` (near line 77), which reads and validates `e`, and `ImageTransmission.init?(_:)` (near line 335), which drops a command with `f=8` or `f=16`. `sources/InlineImages/KittyImageController.swift`: `execute(command:)` (near line 422) and `executeTransmit` (near line 1047), where nothing reads `e`.

**What happens:** kitty 0.50 added two things that iTerm2 does not have.
- **Feature queries.** A program asks which features the terminal supports by sending a query with `e=<action>`, for example `a=q,i=31,e=T,U=1,C=1`. kitty transmits nothing and replies `i=31,e=T,C=1,U=1;OK`, echoing each key it supports for that action; an action letter it does not know is answered `OK` with no `e=`. The specification tells programs to detect Unicode placeholders this way. iTerm2 parses `e` and requires a letter, but then handles the command as an ordinary query of its payload, which is usually empty, so the program gets an error about the image data (with no `f=` and no `s=`, `EINVAL:Zero width/height not allowed`) and concludes that iTerm2 has no placeholders, no `C=1` and no relative placements, although it has all three.
- **Indexed color formats.** `f=8` sends one byte per pixel, an index into the terminal's color palette, and `f=16` two bytes, an index and an alpha. kitty loads them (`a=q,i=…,f=8,s=2,v=2` with 4 bytes replies `OK`). iTerm2 drops such a command without a reply, so a program waiting for one waits until its own timeout.

**Why:** neither is implemented. In kitty's `kitty/graphics.c` at tag v0.51.1, `grman_handle_command` answers a query whose `report_supported` field is set with `finish_command_response_with_keys` and the keys from `supported_keys_for_query`, before it loads any data and without touching a chunked upload in progress. The query needs an image id like any other query, and `q=1` or more suppresses the reply.

**How to see it:** Seen by reading the code (kitty's graphics.c v0.51.1 and iTerm2's command parser and controller); the kitty replies above were seen by running kitty 0.51.1 headless on a test VM on 2026-12-01; iTerm2 was not run.

**Suggested fix:** for a query with `e=`, reply as `supported_keys_for_query` does, echoing only the keys iTerm2 really supports for that action, and leave the upload in progress alone. Today iTerm2 would leave out the actions `f`, `a` and `c` (no animation), the formats 8 and 16 unless they are added, the key `N` (parsed but never used) and the delete values `f` and `F`. For `f=8` and `f=16`, either implement them by mapping each index through the session's palette when the image is loaded, or answer `EINVAL:Unknown image format` so that a program falls back.

**Found:** 2026-12-01, while matching iTerm2's replies to kitty's (feature queries), and in the audit of the kitty graphics protocol (indexed formats).

**Checked against the tree:** 2026-12-02: `e` is parsed and validated and never read; `f=8` and `f=16` make the transmission's initializer return nil.
