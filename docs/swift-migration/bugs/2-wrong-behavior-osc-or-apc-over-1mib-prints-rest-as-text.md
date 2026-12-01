# An OSC or APC string longer than 1 MiB is cut off and the rest is printed as text

**Decided by the owner:** 2026-11-28, “Skip like xterm”: past the limit hold no data, only skip, and ignore the whole string at its terminator. This needs the parser to consume input in the middle of a string, which it cannot express today. Whether an over-long string is then dropped (as xterm does) follows from this choice: it is dropped. Not yet done.

**Where:** `sources/VT100/VT100XtermParser.m`, `+parseNextCharsInStringFromContext:...` (near line 256).

**What happens:** the parser stops collecting an OSC or APC string at 1,048,576 bytes and ends the sequence there. The bytes that follow, up to and including the string terminator, are then parsed as ordinary output and appear on screen as a wall of base64 or other text. Any program that sends one long string is affected: for example a kitty graphics command sent without chunking (the protocol asks remote clients to chunk at 4096 bytes, so well-behaved clients do not hit this), or a large OSC 52 clipboard write. Since kitty graphics payloads are now decoded up to the first character that is not base64, as kitty does, a single unchunked kitty transmission over 1 MiB that is cut off may now display a cut-off PNG where it used to fail to decode. iTerm2's own `OSC 1337 ; File=` images are not affected, because they are parsed as a header followed by separate parts.

**Why:**

```objc
const NSUInteger maxLength = 1048576;
if (data.length >= maxLength) {
    DLog(@"Truncate very long OSC");
    nextState = kXtermParserFinishedState;
}
```

The limit is reasonable; ending the sequence instead of discarding the rest of it is the problem.

**How to see it:** `printf '\e]52;c;%s\a' "$(head -c 900000 /dev/zero | base64)"` should print the tail of the base64 text into the session. Seen by reading the code; not run.

**Suggested fix:** once the limit is reached, keep consuming bytes without storing them until the string terminator, and then drop the sequence (or deliver it truncated, as now, but without printing the rest).

**Found:** 2026-11-21, hardening of the kitty graphics protocol, and its review.

**Checked against the tree:** 2026-11-27. The limit and the transition to the finished state are unchanged.

**What the review of the first fix found (2026-11-28, read from the code, not run):** the fix skipped the bytes past the limit until the terminator. But while a string is unfinished the parser consumes nothing from its input stream, so the stream keeps every byte from `ESC ]` to the terminator. Before the fix a well-formed string held about 1 MiB; with it, a string held all of its bytes, and one that never ends (`printf '\e]0;'; yes`) printed nothing, grew to about 2.1 GB, and then lost all further output until the terminal was reset. The guard meant to stop this, the `0x7f000000` check in `+decodeFromContext:...`, can never fire: `VT100ByteStreamAppend` (`sources/VT100/VT100ByteStream.h`) stops growing at 2,101,200,000 bytes, below that value, and then drops appended bytes. This stall already exists today, without any fix, for a malformed unterminated OSC (`printf '\e]x'; yes`), which is never capped, and for the body of an `OSC 1337 ; File=` image. What ends such a string: BEL, ST, CAN, SUB, or an ESC followed by something other than `]` or a backslash; a newline does not.

**What xterm does (charproc.c, read 2026-11-28):** past its limit (20,000 or 600,000 bytes depending on the build) it frees the string, only counts further bytes, and at the terminator ignores the whole string. It never gives up waiting for the terminator, but it holds no data while it waits.

The first fix, its tests and the reviewer's smaller findings are kept outside the tree by the migration's orchestrator (ref `refs/ports/fix-osc-1` in the main checkout).
