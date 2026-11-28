# An explicit count of 0 for Insert, Delete or Erase Character does nothing

**Decided by the owner:** 2026-11-28, file and fix to match xterm. Not yet done.

**Where:** `sources/VT100/VT100CSIParser.m`, the cases for `@`, `P` and `X`, which use `iTermParserSetCSIParameterIfDefault`; that replaces only a missing (negative) value. The handlers then do nothing for 0.

**What happens:** `CSI 0 P`, `CSI 0 @` and `CSI 0 X` do nothing. xterm treats 0 as 1 for these (`one_if_default` and `use_default_value` in charproc.c turn any value of 0 or less into the default). Other sequences with a count may have the same difference; they were not checked.

**Why:** an explicit 0 is kept as 0, and `insertChar` returns for a count below 1, `deleteChars` with 0 deletes nothing, and `-eraseCharactersAfterCursor:` returns for a count of 0 or less.

**How to see it:** seen by reading the code and xterm's source on 2026-11-27; not run. In a test: print `abc`, `CSI 1;1H`, `CSI 0 P`; xterm shows `bc`, iTerm2 shows `abc`.

**Suggested fix:** treat an explicit 0 as 1 for these three, and check the other counted sequences against xterm in the same change.

**Found:** 2026-11-27, review of the fix for DCH, ICH and ECH with a wrap pending.

**Checked against the tree:** 2026-11-28, the three parser cases.
