# Paths and other private text are written unredacted to the always-on retrospective log

**Where** (each still logs the value unredacted on master; line numbers are approximate):
- `sources/OpenSavePanels/iTermModernSavePanel.swift`, `makePanel` (near line 371): the panel's initial directory.
- `sources/SSH/SSHFilePanel.swift`, `dataSourceDidChange` (near line 243): the initial directory; also `selectEndpoint` (near line 289, the initial path), the navigation failure (near line 369) and `Navigate to` (near line 1688), which log remote paths.
- `sources/BuriedSessions/iTermUndoCloseArchives.swift` (near lines 96 and 101): the path of an undo-close archive.
- `sources/Settings/Profiles/iTermDynamicProfileManager.m` (near lines 110, 289 and 323): the dynamic profile files and folders being watched and the file being reloaded.
- `sources/Settings/ImportExport.swift` (near lines 56 and 1176): the path settings are exported to, and the path of a script being imported (`importScript(from:autolaunch:)`).
- `sources/Triggers/iTermExpect.m`, `-cancelExpectation:` (near line 226): the expectation's description, which includes its regular expression.

**What happens:** `RLog` writes to an in-memory ring even when debug logging is off, and the last 10 MB of the ring is included in any debug log the user later creates and sends. These messages put home-directory paths (which contain the user's name), folder and file names, remote host paths, and in one case typed text, into that ring. The `iTermExpect` case matters most: when a bracketed paste is found to have been echoed back unbracketed, `-[PTYSession didFindPasteBracketingOopsie]` (`PTYSession+ARC.m`, near line 226) cancels an expectation whose regular expression was built from the first four characters of the pasted text (`-watchForPasteBracketingOopsieWithPrefix:andWrite:`, near line 176), so those characters of what the user pasted, which may be part of a password, go into the ring.

**Why:** these call sites predate the redaction helpers: Swift's `\(redacted: value, or: placeholder)` interpolation and Objective-C's `RLogRedact(full, redacted)` (`DebugLogging.h`, near line 129), which give the full value only when debug logging is on.

**How to see it:** seen by reading the code; not run.

**Suggested fix:** wrap each value in `\(redacted:)` or `RLogRedact`, with a placeholder such as the path's length or last component where it helps debugging. For `-cancelExpectation:`, log the expectation's address and state without its regular expression (or redact the description). Tests in the style of the existing `RetrospectiveLogPrivacyTests` can check that the ring does not receive the values.

**Found:** 2026-12-03, by the reviewer of the day's fix that keeps directories, hosts and users out of the retrospective log; the `iTermExpect` case by a reviewer the same day.

**Checked against the tree:** 2026-12-03, by reading every `RLog` in the six files named above. The notification text in `iTermEventTriggerEvaluator.swift` (near line 610), named by the same review, is already redacted on master, so it is not listed. Whether other expectations cancelled through `-cancelExpectation:` hold user text in their regular expressions was not checked.
