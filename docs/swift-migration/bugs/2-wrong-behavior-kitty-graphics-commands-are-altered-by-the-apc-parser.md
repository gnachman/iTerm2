# Kitty graphics commands are altered by the APC parser before the image code sees them

**Where:** `sources/VT100/VT100XtermParser.m`: `+parseNextCharsInStringFromContext:...` (the `ESC ]` case, near line 172) and the finished state that builds the token's string (near line 464). `sources/VT100/VT100Terminal.m`, `-executeAPC:` (near line 5844).

**What happens:** two kinds of bytes inside an APC string change what reaches the kitty graphics code.
- A byte sequence that is not valid UTF-8 drops the whole command. The parser builds the string with `-initWithData:encoding:` using the terminal's encoding, which is usually UTF-8; for invalid UTF-8 that returns nil, `-executeAPC:` then sees no `G` prefix, and the command is ignored without a reply. kitty keeps the bytes, decodes the payload up to the first byte that is not base64 and carries the command out.
- `ESC ]` inside an APC string is deleted without a trace, so the bytes on either side are joined. A payload of `QUJD`, `ESC ]`, `QUJD` decodes to six bytes here and to three in kitty, which keeps the escape byte in the string (only `ESC \` or BEL ends it) and stops decoding there.

**Why:** the string parser is shared with OSC, where `ESC ]` inside the string is deliberately ignored, and every string is converted to text before it is dispatched, although a kitty graphics command is bytes.

**How to see it:** Seen by reading the code (iTerm2's parser and kitty's `kitty/vt-parser.c`, `find_st_terminator`, at tag v0.51.1); not run.

**Suggested fix:** for an APC string, keep `ESC ]` as data, and build the string so that invalid UTF-8 does not discard it (for a kitty graphics command, the bytes could be passed through as they are).

**Found:** 2026-12-01, in the review of the change that matched kitty's replies to kitty graphics commands.

**Checked against the tree:** 2026-12-01, by reading the functions named above.
