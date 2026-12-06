# An OSC string longer than 1 MiB is cut off, carried out, and the rest is printed as text

**Waiting on the owner:** the behavior the owner chose (skip like xterm) needs new parser work before it can be fixed: should that work be queued? The parser must be able to consume input in the middle of a string, through a new discarding state that keeps no bytes and only watches for the terminator (linear time, constant memory), with the tokenizer routing the following bytes back to that state. Today the string states can only finish, fail, or wait (`VT100_WAIT`), and waiting keeps every byte from `ESC ]` in the input stream until the terminator arrives. The parser itself resumes from saved state, so parse time is not quadratic; but the input stream grows by a fixed step once it is large (at most 500 times 100,000 bytes per step, `VT100ByteStreamAppend` in `sources/VT100/VT100ByteStream.h`) and silently drops appended bytes once it would reach `INT_MAX`. The same mechanism would also bound the two unbounded cases described below, and the APC path would want it too (owner-queue.md Q35).

**Decided by the owner:** 2026-11-28, “Skip like xterm”: past the limit hold no data, only skip, and ignore the whole string at its terminator. This needs the parser to consume input in the middle of a string, which it cannot express today (see the question above), so it is not done for OSC. For APC strings see the last paragraph.

**Where:** `sources/VT100/VT100XtermParser.m`, `+parseNextCharsInStringFromContext:...` (near line 164; the OSC truncation near line 290), the failing state in `+decodeFromContext:...` (near line 465), which reads a malformed OSC with no buffer, and the limit `kXtermParserMaxStringLength` (near line 30).

**What happens:** the parser stops collecting an OSC string at 1,048,576 bytes and ends the sequence there, so the command is carried out with its data cut short. The bytes that follow, up to and including the string terminator, are then parsed as ordinary output and appear on screen as a wall of base64 or other text. Any program that sends one long OSC is affected, for example a large OSC 52 clipboard write. iTerm2's own `OSC 1337 ; File=` images are not affected, because they are parsed as a header followed by separate parts.

**Why:**

```objc
[data appendBytes:&c length:1];
if (mode != kAPCMode && data.length >= kXtermParserMaxStringLength) {
    DLog(@"Truncate very long OSC");
    nextState = kXtermParserFinishedState;
}
```

The limit is reasonable; ending the sequence instead of discarding the rest of it is the problem.

**How to see it:** `printf '\e]52;c;%s\a' "$(head -c 900000 /dev/zero | base64)"` should print the tail of the base64 text into the session. Seen by reading the code; not run.

**Suggested fix:** once the limit is reached, keep consuming bytes without storing them until the string terminator, and then drop the sequence.

**Found:** 2026-11-21, hardening of the kitty graphics protocol, and its review.

**Checked against the tree:** 2026-12-03: the truncation, the failing state, the `0x7f000000` guard (near line 426), the saved-state resume in `+decodeFromContext:...` (near line 394) and `VT100ByteStreamAppend` read again; unchanged since 2026-12-02, so a malformed OSC and the body of an `OSC 1337 ; File=` image are still never capped, as described below. 2026-12-02: The OSC limit and the transition to the finished state are unchanged. An APC string, which carries kitty graphics commands, is now handled differently: one that would pass the limit is dropped, never carried out, and holds at most 1,048,576 bytes (an `ESC ]` kept inside it counts against the limit), while the byte that would pass the limit and everything after it are still parsed as ordinary output. (When the bytes at the limit are an `ESC ]` inside the APC, that pair begins an OSC and the rest of the APC is swallowed as the malformed OSC described below.) kitty 0.51.1 does the same past its own, smaller limit of 256 KiB, which it applies only while the string's terminator has not yet arrived (`accumulate_st_terminated_esc_code` in `kitty/vt-parser.c`): it ignores the escape code and the rest of the payload is printed (seen in kitty headless on a test VM on 2026-12-01). Whether APC should still be skipped to its terminator as the owner decided on 2026-11-28, or keep kitty's behavior, is asked in owner-queue.md Q35.

**What the review of the first fix found (2026-11-28, read from the code, not run):** the fix skipped the bytes past the limit until the terminator. But while a string is unfinished the parser consumes nothing from its input stream, so the stream keeps every byte from `ESC ]` to the terminator. Before the fix a well-formed string held about 1 MiB; with it, a string held all of its bytes, and one that never ends (`printf '\e]0;'; yes`) printed nothing, grew to about 2.1 GB, and then lost all further output until the terminal was reset. The guard meant to stop this, the `0x7f000000` check in `+decodeFromContext:...`, can never fire: `VT100ByteStreamAppend` (`sources/VT100/VT100ByteStream.h`) stops growing at 2,101,200,000 bytes, below that value, and then drops appended bytes. What ends such a string: BEL, ST, CAN, SUB, or an ESC followed by something other than `]` or a backslash; a newline does not.

**The same stall exists today, without any fix (checked 2026-12-02):** a malformed OSC whose mode is not a number (`printf '\e]x'; yes`) is never capped. `+parseModeFromContext:mode:` returns the failing state, which reads the string with `data` nil, so the limit check (on `data.length`) never fires and nothing is kept; but until the terminator arrives the parser consumes nothing from its input stream, which grows with every byte. The body of an `OSC 1337 ; File=` image is the same: it is handed on in pieces as it arrives and its buffer is emptied each time, so the limit is never reached, while the input stream keeps every byte until the terminator. Both are bounded only by `VT100ByteStreamAppend`'s limit of about 2.1 GB, after which further output is lost.

**What xterm does (charproc.c, read 2026-11-28):** past its limit (20,000 or 600,000 bytes depending on the build) it frees the string, only counts further bytes, and at the terminator ignores the whole string. It never gives up waiting for the terminator, but it holds no data while it waits.

The first fix, its tests and the reviewer's smaller findings are kept outside the tree by the migration's orchestrator (ref `refs/ports/fix-osc-1` in the main checkout).
