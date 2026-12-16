# Advanced Copy: copying commands and output without prompts

Research notes, December 2026. Nothing has been built yet. Line numbers refer to the tree at the time of writing and will drift.

## Motivation

Users select a range that spans several commands and their output, then choose Edit > Copy. The copied text includes their shell prompts, which are often elaborate (oh-my-posh, right prompts). They want this:

```
prompt> command0                <rprompt
output0
prompt> command1                <rprompt
output1
```

to copy as this:

```
$ command0
output0
$ command1
output1
```

People use it to paste into AI chats in a browser and to save command transcripts as notes. Today they paste into an editor and remove the prompts by hand. At least two users on iterm2-discuss have asked for it. It fits into a more general "Advanced Copy" feature.

## Summary

Shell integration already records almost everything this needs, including right prompts. The missing piece is a copy path that uses marks: selection extraction runs on a snapshot that contains no marks.

The MVP is a "Copy Commands and Output" action. It works in three steps:

1. Read mark geometry on the main thread.
2. Split the selection into prompt, command and output segments.
3. Extract each segment with the existing extractor and render the result through a template.

## How copying works today

### Entry points (sources/TerminalView/PTYTextView.m)

- `copy:` (4203) checks, in order:
  1. a porthole selection;
  2. a selected command mark (Cmd-click "Command Selection") with no text selection;
  3. otherwise, `copySelection:` (4217).
- `copyWithStyles:` (4266) and `copyWithControlSequences:` (4317) each have a matching `copySelection*:` method.
- `copySelectionAccordingToUserPreferences` (4192) chooses between plain and styled copy using the `copyWithStylesByDefault` advanced setting.
- `copyString:` (4235) writes to the pasteboard and to PasteboardHistory.
- Relevant Edit menu items (sources/MainMenu/Base.lproj/MainMenu.xib):
  - Copy (581), with Copy with Styles (587) and Copy with Control Sequences (594) as alternates;
  - Copy Mode (601);
  - Paste Special and Advanced Paste… (613/617);
  - Select Output of Last Command (795);
  - Select Current Command (801).

### Text extraction

- `selectedText`, `selectedTextInSelection:` and `selectedTextCappedAtSize:inSelection:` are at PTYTextView.m:3948-3970.
- They all go through `selectedTextWithStyle:cappedAtSize:minimumLineNumber:timestamps:selection:` (PTYTextView+ARC.m:1408), which builds a promise from a style-specific extractor (1312-1365).
- Selections over 1000 lines (`selectionIsBig:`, 1273) are extracted asynchronously with `iTermAsyncSelectionProvider`.
- `commonSelectionOptions` (1278) maps the "copy last newline" preference and the `trimWhitespaceOnCopy` advanced setting (default YES) into `iTermSelectionExtractorOptions`.
- `SelectionExtractor` (sources/Selection/SelectionExtraction.swift:102):
  - copies the `iTermSelection`;
  - iterates `enumerateSelectedAbsoluteRanges`;
  - runs an `iTermTextExtractor` against a `TerminalContentSnapshot` through `content(in:)` (255-273). That is where soft wraps are joined, the null policy is applied, and trailing whitespace is trimmed.
- Its subclasses are String (284), SGR (296), Attributed (380) and Located (397). An `addTimestamps` flag already exists.

### Snapshots have no marks

`TerminalContentSnapshot` (sources/TerminalView/TerminalContentSnapshot.swift:11) copies the line buffer and the grid, and its `commandMark(at:...)` returns nil (line 74). Any prompt-aware extraction has to read mark geometry on the main thread and pass it to the background extractor.

### Selection model

- Modes are character, word, line, smart, box and whole line (sources/Selection/iTermSelection.h:17-22).
- Subselections are absolute windowed ranges. A `connected` flag suppresses the newline between them.
- `iTermSubSelection+ExcludedSubranges.swift` already converts "a range minus its excluded ranges" into connected subselections. Select Current Command uses it (PTYSession.m:15965).

### Command-aware copy features that already exist

- Select Output of Last Command (PTYTextView.m:3908) and Select Current Command (3895).
- The per-command copy button menu (`popCommandCopyMenuAt:`, PTYTextView.m:7130) offers:
  - Copy Command, using `mark.fullCommand`;
  - Copy Output, using `promisedOutputForMark:`.
- Copying a Cmd-click-selected command copies the command and its output (PTYTextView.swift:918-942).
- CommandInfoViewController.swift has Copy Command (326) and Copy Output (406).
- Copy mode can jump to the previous or next mark (iTermCopyModeState.swift:216-220).

### UI precedent

Advanced Paste is the model to follow:
- `iTermPasteSpecialViewController` (sources/Pasting/);
- the flags in PasteEvent.h:26-49;
- JSON `stringEncodedSettings`;
- a `KEY_ACTION_PASTE_SPECIAL` key binding whose parameter is JSON (iTermKeyBindingAction.h:81).

## What shell integration records

### Parsing

VT100Terminal.m:5280-5400 handles:
- OSC 133 A, N and P (prompt start);
- B (command start);
- C (output start);
- D (exit code).

It also parses `k=` (i, s, c or r; line 5255) and `aid=`.

### Mark fields (sources/Marks/VT100ScreenMark.h)

- `promptRange` and `promptText`.
- `commandRange` and `outputStart`.
- `fullCommand`: the command with PS2 prefixes and the right prompt removed, captured at C.
- `excludedSubranges`: PS2 and right-prompt cells inside the command area.
- `code` and `hasCode`; `startDate` and `endDate`.
- `aid`, `parentAid` and `ancestorAids`, for nesting such as ssh.
- `promptDetectedByTrigger` and `lineStyle`.

### How the ranges are recorded (VT100ScreenMutableState.m)

- **At A:** the prompt starts.
- **At B:** the prompt ends and the command starts at the cursor (`promptEndedAndCommandStartedAt:`, 5590).
  - `promptRange` is capped to the last 4 rows (5598-5603), so prompts taller than 4 rows lose their top rows from `promptRange`.
  - The mark's interval covers only the first line of the prompt (VT100ScreenState.m:1113-1115).
- **At C:** `commandDidEndWithRange:` (3950) runs. It:
  - drops stale exclusions;
  - extracts the command minus `excludedSubranges`;
  - sets the output start to the cursor, or to the next line if the cursor isn't at column 0 (3976-3981).
- **Auto-composer commands:** these go through `setCommand:startingAt:inMark:` (5738), which computes `commandRange` from the string's length.

### Right prompts

- Non-initial prompts (`k=s`, `k=c`, `k=r`) don't create marks. Their A..B cells become an excluded subrange on the active mark (VT100ScreenMutableState+TerminalDelegate.m:2789-2830; `recordPendingExcludedSubrangeForNonInitialB` at 2862).
- Two shells need special handling:
  - **reedline** draws the right prompt and then restores the cursor, so the exclusion runs to the end of the row (2882-2891);
  - **fish** redraws the right prompt on every keystroke, so overlapping exclusions replace each other (2930-2950).
- If an excluded range's text changes later (for example, a transient prompt erased the right prompt), the exclusion is dropped (`dropStaleExcludedSubrangesOfMark:`, VT100ScreenMutableState.m:4351).
- Which scripts tag right prompts:
  - zsh wraps RPROMPT and RPS2 in `133;P;k=r` (Resources/shell_integration/iterm2_shell_integration.zsh:135-141, 235-255);
  - fish does the same for `fish_right_prompt` (iterm2_shell_integration.fish:231-250);
  - bash has no native right prompt.

### Mapping a selection onto commands

1. Query `marksInRange:max:ofClass:` (VT100ScreenState.m:782; not yet forwarded by VT100Screen) for `VT100ScreenMark`s with `isPrompt` over the lines the selection spans.
2. For each mark, compute three regions:
   - **prompt:** from the start of the mark's interval to `commandRange.start`. Use the interval rather than `promptRange` to avoid the 4-row cap.
   - **command:** `commandRange` minus `excludedSubranges`, or `fullCommand` directly.
   - **output:** `rangeOfOutputForCommandMark:` (VT100ScreenState.m:1128), which runs from `outputStart` to the start of the next prompt that isn't a descendant.
3. Treat any text before the first mark as leading output.
4. Intersect every region with the selection.

## Edge cases

- **Selection starts in the middle of output:** emit the partial output with no header. If it starts inside a prompt or command, treat it as covering the whole command; this could be configurable.
- **No shell integration:**
  - There are no prompt marks unless the "Prompt Detected" trigger is set up (sources/Triggers/iTermShellPromptTrigger.swift). Its match becomes the prompt, and the end of the command is inferred when the user presses Return (`didInferEndOfCommand`, VT100ScreenMutableState.m:5810).
  - Right prompts are unknown in that case.
  - Plain `1337;SetMark` marks are not prompts.
- **tmux:**
  - With tmux integration, the escape codes are passed through; plain tmux discards them (zsh script lines 18-26).
  - Unverified: history fetched when attaching is probably plain text, so scrollback from before the attach probably has no marks.
- **ssh:**
  - With integration on the remote host, the nested `aid` model handles it.
  - Without it, the whole ssh session is the output of one local `ssh` command.
  - Unverified: whether it2ssh installs integration on the remote automatically.
- **Alternate screen:** no prompt marks are recorded there, so fall back to a plain copy.
- **Wrapped lines:** the extractor already joins soft wraps, and ranges are adjusted on resize.
- **Trailing whitespace from right prompts:** a right prompt without `k=r` leaves its text plus a run of padding spaces. This happens when oh-my-posh or p10k emit their own OSC 133, or with an older integration script. The padding is interior whitespace, so `trimWhitespaceOnCopy` doesn't remove it.
- **Transient prompts** (p10k, oh-my-posh `transient_prompt`):
  - The prompt is redrawn between B and C, so `commandRange` and `promptText` may describe cells that no longer match.
  - The stale-exclusion pass handles an erased right prompt.
  - Unverified: what happens when the redrawn left prompt is shorter.
- **Duplicate markers:** oh-my-posh's `shell_integration` option emits its own FTCS markers. With iTerm2's integration also installed, markers may be duplicated.
- **Other selection shapes:** box selections, bidi pieces (`precedesSameLineBidiPiece`), folds and portholes need either a fallback or a decision. Box selections should fall back to plain copy.
- **Running commands:** the output runs to the cursor (VT100ScreenState.m:1147-1152).
- **Empty prompts** (Ctrl-C at the prompt) have no `fullCommand`.

## Proposed feature

### Transformations

- **Prompts:** keep them, strip them, or replace each one with a template. The default template is `$ `, and it could use interpolated-string variables such as `\(cwd)` or `\(exitStatus)`.
- **Right prompts:** remove them.
- **What to include:** commands only, output only, or both. Optionally skip empty prompts and commands with no output.
- **Format:**
  - Plain text.
  - Markdown: either one fenced `console` block for the whole transcript, or a fenced block per command with the command shown as a heading or inline code.
  - Styled RTF, reusing the Attributed and SGR extractors for each segment.
- **Metadata:** exit status (only when it's nonzero), working directory, timestamps.
- **Cleanup:** trim trailing whitespace, collapse runs of blank lines, and truncate long output with a note like "… N lines omitted" (useful for AI chats).
- **Deferred:**
  - Regex substitution, reusing the Advanced Paste UI.
  - Secret redaction. Nothing in the codebase redacts secrets today, and a heuristic redactor gives false confidence, so if it is added, label it "best effort".

### UX

1. An **Edit > Copy Special** submenu next to Paste Special, with:
   - Copy Commands and Output (prompts replaced);
   - Copy as Markdown;
   - Copy Commands Only;
   - Copy Output Only;
   - Advanced Copy…, a panel with a live preview and saved presets, modeled on Advanced Paste.
2. A **key-binding action**, `KEY_ACTION_COPY_SPECIAL`, whose parameter is a preset's JSON, like Paste Special.
3. The same items in the **selection's context menu** and in the **command copy button's menu** (`popCommandCopyMenuAt:`).
4. An opt-in setting, **"Copy (⌘C) uses preset: …"**, off by default so that plain Copy doesn't change silently.
5. **Per-profile settings:** possibly a prompt-replacement string and a fallback prompt regex. Only the regex really needs to be per profile.
6. **Python API**, later. The API already exposes prompt, command and output ranges and excluded subranges (proto/api.proto:1236-1270; `async_list_prompts` in api/library/python/iterm2/iterm2/prompt.py), so power users could prototype this as a script today. Later, add an RPC that runs a preset and a hook for custom renderers.

### Without shell integration

- The Advanced Copy panel's preview shows a banner saying that no command boundaries were found. The banner links to Install Shell Integration and to setting up a "Prompt Detected" trigger.
- The copy still proceeds, with only the text cleanup and an optional per-profile prompt regex. Matches of that regex at the start of a line are replaced with the template.
- Menu items stay enabled, and their tooltips say that prompts weren't recognized.

## Other terminals

None of these strips or rewrites prompts inside an arbitrary selection spanning several commands.

- **Warp:** each block has Copy Command, Copy Output, or both; no prompt-rewriting option is documented. [Block actions](https://docs.warp.dev/terminal/blocks/block-actions), [blocks](https://docs.warp.dev/terminal/blocks)
- **kitty:** `mouse_select_command_output` and a pager for the last command's output; copying it to the clipboard is a user recipe using `@last_cmd_output`. [Shell integration](https://sw.kovidgoyal.net/kitty/shell-integration/)
- **WezTerm:** a `SemanticZone` selection mode (Prompt, Input and Output zones from OSC 133) and navigation between zones in copy mode. [SelectTextAtMouseCursor](https://wezterm.org/config/lua/keyassignment/SelectTextAtMouseCursor.html), [MoveBackwardSemanticZoneOfType](https://wezterm.org/config/lua/keyassignment/CopyMode/MoveBackwardSemanticZoneOfType.html)
- **VS Code:** the command decoration menu has Copy Output and Copy Output as HTML. [Shell integration](https://code.visualstudio.com/docs/terminal/shell-integration)
- **Windows Terminal:** Select Command and Select Output in the context menu. [Shell integration](https://learn.microsoft.com/en-us/windows/terminal/tutorials/shell-integration)
- **Zellij:** `CopyLastCommandOutput`. [Shell integration](https://zellij.dev/documentation/shell-integration.html)
- **Ghostty:** triple-click selects a command's output using OSC 133; no copy-output action was found. [Keybind reference](https://ghostty.org/docs/config/keybind/reference)
- **oh-my-posh:** its `shell_integration` option emits FTCS markers. [General config](https://ohmyposh.dev/docs/configuration/general), [transient prompt](https://ohmyposh.dev/docs/configuration/transient)

## Plan

### MVP: Copy Commands and Output, and Copy as Markdown (about 1.5 to 2.5 weeks)

Plain text only. New Swift files:

- **sources/Selection/CommandTranscript.swift**
  - A `TranscriptCommand` value type holding the prompt start, command range, excluded absolute ranges, `fullCommand`, output range, exit code, working directory and dates.
  - A `Codable` `AdvancedCopyOptions` struct.
  - Plain and Markdown renderers.
- **VT100Screen+CommandTranscript.swift**
  - A main-thread builder that captures the `TranscriptCommand`s intersecting an absolute line range.
  - It wraps `marksInRange:max:ofClass:` (which needs a VT100Screen forwarder), `rangeOfOutputForCommandMark:` and `workingDirectoryOnLine:`.
  - It calls `dropStaleExcludedSubrangesOfLastPromptMark` first.
- **sources/Selection/TranscriptSelectionExtractor.swift**
  - A `SelectionExtractor` subclass or sibling that splits each selected range at segment boundaries.
  - It extracts each piece with the existing `content(in:)`, so wrap joining and bidi handling stay identical, and feeds the renderer.
  - It runs through `iTermSelectionPromise` so the asynchronous path for selections over 1000 lines works.
- **PTYTextView+AdvancedCopy.swift**
  - `@objc` actions (`copyCommandsAndOutput:`, `copyAsMarkdown:`) and menu validation.
  - It uses the selected command mark when there is no text selection.
  - Menu validation needs a small hook in PTYTextView.m's `validateMenuItem` (around 545).

Other MVP work:
- Add the Copy Special submenu to MainMenu.xib.
- Run `make extract-strings` and add translations.
- Release notes.
- Unit tests in ModernTests that feed synthetic OSC 133 streams through VT100Screen. Cover zsh with `k=r`, reedline, a multi-line prompt taller than 4 rows, a selection that starts mid-output, a running command, and no marks.

### Phase 2 (about 2 weeks)

- The Advanced Copy… panel with live preview and saved presets.
  - Presets are configuration, so store them under a synced user-defaults key.
  - Presets can hold regexes and templates, so add a redaction rule to tools/sanitize_iterm2_plist.py.
- `KEY_ACTION_COPY_SPECIAL` with a JSON parameter, in iTermKeyBindingAction.h and the key action editor.
- Context-menu entries and command copy button entries.
- Options for exit status, working directory and timestamps.
- The opt-in "⌘C uses preset" setting, also added to `PreferenceKey` in api/library/python/iterm2/iterm2/preferences.py.

### Phase 3 (1 to 2 weeks)

- Styled and SGR variants for each segment.
- A per-profile fallback prompt regex for sessions without shell integration.
- A Python API RPC that copies, or returns, a transcript for a selection with given options.
- Possibly best-effort secret redaction and output truncation.

## Risks

1. **Unverified mark accuracy** with transient prompts, with oh-my-posh or p10k emitting their own OSC 133 without `k=r`, with duplicate markers, and with prompts taller than 4 rows.
2. **Threading.** Marks must be captured on the main thread and the snapshot taken at the same moment. Output that arrives in between makes the geometry and the snapshot disagree.
3. **Selection shapes:** box selections, bidi pieces, folds and portholes.
4. **Intersection rules.** Getting the segment and selection intersections right so a partial selection never silently drops text.
5. **Discoverability**, balanced against not changing what plain Copy does.

## Open questions to test by hand

- Whether tmux history fetched when attaching carries marks.
- Whether it2ssh installs shell integration on the remote host automatically.
- How transient prompts change `commandRange`.
- Whether oh-my-posh's own FTCS output includes `k=r`.

The `debugShowPromptMarkRangesInLegacyRenderer` advanced setting (iTermAdvancedSettingsModel.m:488) outlines prompt, command and excluded ranges on screen, which makes these quick to check.
