# Widths of spacing combining marks

Programs and terminals disagree about how many cells `का` occupies. iTerm2 says
2, and so do most terminals. This document records a display bug that came from
the disagreement, what common width APIs and other terminals do, and why iTerm2
should keep its current behavior. The survey was done on 2026-12-09.

## Background

`का` is U+0915 (a letter) followed by U+093E, a vowel sign. U+093E is a spacing
combining mark (general category Mc): it combines with the letter before it, but
takes up horizontal space. Nonspacing marks (Mn), such as U+0941 in `कु`, do not,
and nearly everything agrees that `कु` is 1 cell.

iTerm2 gives each spacing mark its own cell when the advanced setting
`aggressiveBaseCharacterDetection` is on, which is the default. See
`iTermIsCodePointWithOwnCell` in `sources/CharacterSets/iTermCharacterSets.h`.

## The bug that prompted this

After ^L in Claude Code, its "Synthesizing…" status line appeared twice, on
adjacent rows. A recording of the output, from a window of 97 rows by 309
columns, shows why:

1. Claude Code cleared the screen and repainted from the top. It padded each line
   of the user's message with spaces to exactly 309 columns.
2. One of those lines contained `का`. Claude Code counted it as 1 cell. In iTerm2
   it takes 2, so the line was 310 cells wide and its last space wrapped.
3. Claude Code moved between lines with relative motion (`\r`, then `ESC[1B`), so
   everything after the wrap landed one row too low. The status line went to row
   91 instead of row 90.
4. Later updates to the status line started from the home position (`ESC[H`, then
   `ESC[89B`), so they went to row 90 and built up a second copy there.

Simulating the repaint confirms this. With `का` as 1 cell nothing wraps and the
status line lands on row 90. With 2 cells, that one line wraps and it lands on
row 91. The bug has not been reproduced live.

Claude Code's count matches `Bun.stringWidth`. That may be where it comes from,
but this is not confirmed.

To try to reproduce it, send Claude Code a message containing `का`, then press ^L
while the spinner is running.

## Width APIs

Results are for `का`. `हो` gave the same result wherever it was tested.
"Summed" means adding the widths of the individual code points.

| API | Width |
|---|---|
| macOS `wcwidth` and `wcswidth` | 1 |
| glibc `wcwidth`, summed (read from its width table) | 2 |
| musl `wcwidth`, summed | 2 |
| utf8proc 2.12.0 `utf8proc_charwidth`, summed | 1 |
| Python `wcwidth` 0.9.6, `wcswidth()` | 2 |
| Python `wcwidth` 0.9.6, `wcwidth()` summed | 1 |
| Python `rich` 15.0.0 | 1 |
| `Bun.stringWidth` 1.4.5 | 1 |
| npm `string-width` 4.2.3 | 2 |
| npm `string-width` 7.2.0 | 1 |
| npm `string-width` 9.0.0 | 2 |
| npm `fast-string-width` 3.0.2 | 1 |
| npm `wcwidth` 1.0.1 | 2 |
| Rust `unicode-width` 0.1.10 and 0.2.3 | 2 |
| Go `go-runewidth` 0.0.32 | 2 |
| Go `uniseg` 0.4.7 | 2 |
| Go `charmbracelet/x/ansi` 0.12.0, `StringWidth` | 1 |
| Go `charmbracelet/x/ansi` 0.12.0, `StringWidthWc` | 2 |
| Ruby `reline` 0.7.0 | 2 |
| Vim `strwidth()` | 2 |
| Emacs 31.1 `string-width` | 2 |

The APIs that answer 2 count the spacing mark as a cell. Some that answer 1 give
every combining mark a width of 0, as macOS and utf8proc do here. Others appear
to measure a whole grapheme cluster by its base character.

The answer can change between versions of one library, as `string-width` shows.

## Terminals

"Source" means the result was read from the code and not observed in the running
terminal.

| Terminal | Width | Basis |
|---|---|---|
| iTerm2 | 2 | Source, and the recording |
| Alacritty | 2 | Source, and ran its width library |
| Ghostty | 2 | Source |
| VTE (GNOME Terminal and others) | 2 | Ran its width function |
| Konsole | 2 | Source |
| foot | 2 with glibc and default settings | Source |
| xterm | 2 with its built-in table | Source |
| Windows Terminal | 2 | Source |
| Contour | 2 | Source; a libunicode test checks `का` |
| xterm.js (VS Code and others) | 2 | Ran it; 1 with the graphemes addon |
| kitty 0.51.1 | 1 | Ran it |
| kitty 1.0.0 (unreleased) | 2 | Changelog and spec |
| WezTerm | 1 | Source |
| tmux 3.8 on macOS | 1 | Ran it |

Apple's Terminal, Warp, and mintty's default configuration were not determined.

Some results depend on the platform:

- tmux uses utf8proc if it was compiled in, and otherwise the system `wcwidth`.
  Both give 1 on macOS. A glibc build without utf8proc should give 2.
- foot always uses the system `wcwidth`. xterm can use it instead of its own
  table.

### kitty's change

kitty 1.0.0 will make spacing marks widen the cell they combine into. Its
changelog says this matches "the widths computed by shells, readline and tmux".
See the "Spacing marks" section of `docs/text-sizing-protocol.rst` in the kitty
repository, and kitty issue 8533.

The total for `का` will match iTerm2, but the models differ. kitty widens the
base character's cell, while iTerm2 gives the mark its own cell. They may also
disagree about two-part vowels such as U+0BCA (Tamil `ொ`): kitty counts it as two
extra cells, while iTerm2 should give it one, like any other spacing mark.
iTerm2's behavior for that case was not tested.

## Conclusions

**iTerm2 should keep giving spacing marks their own cell.** That agrees with most
terminals, glibc, and musl, and kitty is moving to the same total width.

**Programs should not depend on the width being exactly right.** Switching from 1
to 2 everywhere would fix most terminals and break WezTerm, released kitty, and
tmux on macOS. These approaches hold up better:

- Position each row absolutely (`ESC[row;colH`), so a width error stays on its
  own row.
- Do not pad to the last column with spaces. Set the background color and erase
  to the end of the line (`ESC[K`) instead.
- Measure the terminal: print `का` at startup and request the cursor position
  with `ESC[6n`.

**As a workaround,** turning off `aggressiveBaseCharacterDetection` should make
`का` 1 cell in iTerm2. It affects other text too, and would cause the opposite
error in programs that count 2. This was not tested.

## Source revisions

Terminal sources were read at these commits:

| Repository | Commit |
|---|---|
| kitty | 2ea358e |
| ghostty | b295cbf |
| wezterm | b3ad8bf |
| alacritty | 966f93a |
| vte | f9e261a |
| microsoft/terminal | 44c28f8 |
| contour | 6adc571 |
| libunicode | 8f7e2e8 |
| xterm-snapshots | fe8ad11 |
| tmux | 266b951 |
| konsole | 9f2abbe |
| foot | 9666f1a |

Ghostty's width data comes from the uucode package. The latest uucode was read,
not the exact revision Ghostty pins.
