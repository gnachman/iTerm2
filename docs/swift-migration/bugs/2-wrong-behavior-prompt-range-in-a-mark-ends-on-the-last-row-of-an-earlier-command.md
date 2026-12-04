# The prompt range kept in a prompt mark can end on the last row of an earlier command

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-commandRangeDidChange` (near line 4320), the branch that sets `mark.promptRange` when `hadCommand` is NO.

**What happens:** when the command being typed goes from empty to not empty, the prompt mark's prompt range is set to end at `(current.start.x, mark.commandRange.end.y)`: the column where the command starts, but the last row of the command range the mark had before this change. When that earlier command wrapped onto several rows, the prompt range ends on that earlier command's last row instead of on the row where the command starts. Readers of `mark.promptRange`, such as the Python API's prompt information (`-[PTYSession getPromptResponseForMark:]`), then get a prompt that reaches into the command.

**How to see it:** in a unit test: a 5-column screen with the prompt “$ ” on row 3 and the command “echo hello” wrapped onto rows 4 and 5; Clear to Start of Selection from row 4 puts the line back, which changes the command range, and the mark's prompt range becomes (0, 3) to (2, 5) instead of (0, 3) to (2, 3). By reading, the same should happen when a wrapped command is deleted and something is typed again at the same prompt. Not run in the app.

**Suggested fix:** end the prompt range at `current.start` (the start of the command range in absolute coordinates), not at the old command range's last row; test with a wrapped command that is deleted and typed again.

**Found:** 2026-12-04, by the author of the fix for Clear to Start of Selection inside the cursor's wrapped line.

**Checked against the tree:** 2026-12-04, by reading `-commandRangeDidChange` and in `ClearToEndCommandCoordinatesTests`.
