# Terminal compatibility with kitty

This harness compares iTerm2's terminal emulation with kitty's, case by case:
bytes in, screen and cursor out.

- `ModernTests/Resources/TerminalCompat/cases/<name>.case`: the cases. Both
  sides read them.
- `ModernTests/Resources/TerminalCompat/kitty/<name>.kitty`: kitty's result
  for each case, recorded by `record_kitty.py`. Do not edit these by hand.
- `ModernTests/Resources/TerminalCompat/TerminalCompatKnownDifferences.txt`:
  the cases where iTerm2 differs from kitty, with a reason and a status.
- `ModernTests/Resources/TerminalCompat/iterm2/<name>.iterm2`: iTerm2's
  expected rendering of each listed case, written by
  `report.sh --regenerate-iterm2`. Do not edit these by hand.
- `ModernTests/TerminalCompatTests.swift`: runs every case through iTerm2's
  real parser and screen (no app, nothing on screen) and compares.
- `record_kitty.py`: records the kitty goldens.
- `report.sh`: runs the test and prints a report of every case.

The test reads the cases, goldens, expectations and list from the source tree,
through the path of its own source file (`#filePath`), not from the test
bundle. Xcode still copies every file under `ModernTests` into the bundle,
flattened into one directory, and two files with the same name there would
fail the build. That is why the files have extensions of their own (`.case`,
`.kitty`, `.iterm2`) and the list has a long name: case names are unique, so
the file names are too.

## Writing a case

A case file is a list of `key: value` lines. Lines starting with `#` are
comments and blank lines are ignored. Exactly one space after the colon is
dropped; everything after it is the value.

```
# What this case shows, in as many comment lines as it needs.
description: EL 0 (CSI K) with a wrap pending at the end of row 2, then a probe.
size: 20x6
send: \e[2;1H01234567890123456789
send: \e[K
send: X
```

- `description` (required): one line, shown in reports and failures. Say what
  is sent, not what a terminal should do.
- `size` (optional): columns x rows, both positive, in ASCII digits. The
  default, 20x6, keeps results small.
- `send`: bytes to send, in order. Escapes: `\e` (ESC), `\r`, `\n`, `\t`,
  `\b`, `\a` (BEL), `\\`, and `\xNN` (exactly two hex digits) for any byte.
  Write a trailing space as `\x20`, since editors drop trailing blanks. A `#`
  in a send line is sent.
- `repeat N`: like `send`, but sends the value N times, as in
  `repeat 1000: A`.

The file must be UTF-8 without a byte order mark, with line feeds only; both
parsers reject a carriage return or a byte order mark.

Text in `send` and `repeat` lines must be printable ASCII; both parsers reject
anything else. Wide and combining characters are rendered differently by the
two sides (iTerm2 marks the right half of a wide character with a special cell
and a wide character that does not fit with a special line end, while kitty's
text pads by code point), so comparing them would show artifacts rather than
behavior. Other bytes can still be sent with `\xNN`, but keep what reaches the
screen ASCII.

Each case starts from a freshly made terminal of its size, with the cursor at
the top left. A line feed moves down without returning to the first column,
exactly as a program's output does (kitty's side writes in raw mode).

A pending wrap is invisible, so make state visible: print a probe character
after the sequence under test. For example, after printing to the last column,
`X` lands in the last column if the wrap was cleared and on the next row if it
was kept.

Do not change tab stops: kitty's get-text reports a tab as one tab character,
which the recorder expands using the default stops every 8 columns. Do not
send anything that makes the terminal reply (DSR, DA, DECRQCRA and so on):
replies are not compared, and the kitty runner uses Primary Device Attributes
to know when kitty has finished.

After adding or editing a case, rerecord it with `record_kitty.py <name>`.
Each golden holds a hash of its case's size and bytes, and the test fails with
“Rerecord it” when the case no longer matches its golden.

## Recording kitty's results

```
tests/terminal-compat/record_kitty.py            # every case
tests/terminal-compat/record_kitty.py wrap-el0   # some cases
```

This needs kitty (`brew install --cask kitty`). Recording every case takes
about half a minute. It starts one private kitty instance, hidden and in the
background (`open -g -j -n`, `--start-as=hidden`, `--config NONE` with
explicit settings, a remote control socket in a new temporary directory), runs
each case in a new window of that instance, reads the screen with
`kitty @ get-text`, and quits the instance through its own socket at the end.
It never talks to any other kitty. It waits for kitty by asking for Primary
Device Attributes after the case's bytes, never for a fixed time, and running
it twice gives identical files.

The goldens are normalized to plain grids: rows are split at kitty's line ends
(a soft-wrapped line becomes two rows, the first marked `wrapped`), padded to
the width with spaces (so an empty cell and a space look the same), tabs are
expanded, and the cursor is `cursor row R col C`, 1-based. A column one past
the width means that a wrap is pending.

The first comment line of each golden names the kitty version. Rerecord all
cases when kitty is upgraded, and look at what changed.

What is not compared, because the two sides cannot report it the same way:

- wide characters and combining marks (see above);
- whether the last screen row is marked `wrapped`: kitty's get-text has no
  line-end marker after the last row, so the recorder always writes it as not
  wrapped;
- colors and other attributes, the scrollback, the title, and replies.

## Running the comparison

```
tests/terminal-compat/report.sh
```

This runs `tools/run_tests.expect ModernTests/TerminalCompatTests` and prints
the report, which the test also writes to `tmp/terminal-compat/report.txt`.
The report lists the cases that differ, the cases with no kitty reference, and
the cases that are the same, and shows both renderings side by side for each
difference, with the lines that differ marked `*`. Writing the report is best
effort: if it cannot be written, the test says so and carries on.

## The list of known differences

Each line of `TerminalCompatKnownDifferences.txt` is `name | status | reason`,
where the status is one of:

- `undecided`: iTerm2 differs from kitty and nobody has decided which is right.
- `decided: keep iTerm2's behavior`.
- `kitty does not implement`: kitty ignores the sequence, so its result is no
  reference. Never change iTerm2 to match a case with this status. Such a case
  may also match kitty (when iTerm2 does nothing either); that is not a
  failure. The report lists these under “No kitty reference”.

For every listed case, `iterm2/<name>.iterm2` holds iTerm2's expected
rendering, so a listed case is also a regression test of iTerm2's own
behavior. After a deliberate change in iTerm2's behavior, or after adding a
case to the list or removing one, regenerate those files with one command and
review the diff:

```
tests/terminal-compat/report.sh --regenerate-iterm2
```

## What a failure means

The test passes when every case either matches kitty or is listed, every
listed case still renders as its `.iterm2` file says, and every listed case
with the first two statuses still differs from kitty. It fails, naming the
case and showing both renderings, when:

- a case differs from kitty and is not listed. Either iTerm2's behavior
  changed (fix it, or list it with a reason if the change is wanted), or the
  case is new and its difference needs a line in the list;
- iTerm2's rendering of a listed case changed. Review the change; if it is
  wanted, regenerate the expectations and update the reason if needed;
- a listed case (`undecided` or `decided`) now matches kitty. Remove its line
  and its `.iterm2` file;
- a golden is missing, has the wrong shape, or was recorded from an older
  version of its case. Rerecord it with `record_kitty.py <name>`;
- a golden or a `.iterm2` file has no case, the list names a case that does
  not exist, or a case file does not parse.
