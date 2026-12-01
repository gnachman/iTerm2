# The Report Directory trigger writes the full directory path into the always-on log

**Where:** `sources/Triggers/SetDirectoryTrigger.swift`, `performAction(withCapturedStrings:...)`, the `RLog` call in the promise's block (near line 46).

**What happens:** each time the trigger fires, it logs “SetDirectoryTrigger completed substitution with <path>” with the full directory path. When debug logging is off, `RLog` keeps the message in the in-memory retrospective log, so the paths of the directories a user works in accumulate there, and they are written out with everything else when the user chooses Save Retrospective Debug Logs (`-[iTermApplicationDelegate saveRetrospectiveDebugLogs:]`), typically to send to the developer.

**Why:** the message interpolates the path in full. `sources/Logging/DebugLogging.h`, above `RLogRedact`, says the redacted form exists so that a value can be “complete in the opt-in log but redacted in the ring (which must not accumulate private data)”, and the project counts a path as private (`CLAUDE.md` lists paths among the user-defaults values that need a redaction rule).

**How to see it:** seen by reading the code; not run. With debug logging off, a Report Directory trigger that fires once, then Save Retrospective Debug Logs, should show the path in the saved file.

**Suggested fix:** use the redacting form of the Swift `RLog` for the path, `RLog("SetDirectoryTrigger completed substitution with \(redacted: currentDirectory)")`, which logs the path only when debug logging is on.

**Found:** 2026-11-30, while porting SetDirectoryTrigger to Swift, by reading. The Objective-C had the same line.

**Checked against the tree:** 2026-11-30: `SetDirectoryTrigger.swift` (as ported), the `RLog` and `RLogRedact` comments in `DebugLogging.h`, `RLogMessage` in `SwiftDebugLogging.swift`, and `-saveRetrospectiveDebugLogs:`.
