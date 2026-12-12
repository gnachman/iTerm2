# ScriptTrigger (full path)

**Do not brief the port until the checks owed below have a database
answer.** sources/Triggers/ScriptTrigger.h (19 lines), .m (83, 45 body);
.m in iTerm2SharedARC, .h in the Headers of iTerm2 and
iTerm2ForApplescriptTesting. Model: InjectTrigger.swift.

## Qualify: no answer (tmp/scripttrigger/qualify.txt)
qualify_unit.py --db-base exited 16: the database was refused for the
unit (non-port commits since the stamp; ScriptTrigger.m stale after a
bridging header change), so it gave no answer. The path (full: the
dispatch_once pool, the override's two pointers, a then-reserved user, the
registry), the users and the MANUAL rows here come from reading the
tree. **Owed after the next refresh and before the port:**
qualify_unit.py ScriptTrigger with a current database, and a complete
entry_points.py census; +commandRunnerPool and -runCommand:session:
become private only if that census shows no selector reference (a
git grep today finds none outside ScriptTrigger.m).

## Users
- sources/Settings/TriggerController.m: imports the header and lists
  `[ScriptTrigger class]`; it already imports iTerm2SharedARC-Swift.h,
  so the port deletes only the import line. (The directory has not been
  reserved since 2026-12-12.)
- sources/Triggers/CoprocessTrigger.h imports the header only for
  Trigger.h: becomes `#import "Trigger.h"`.
- No Swift names the class. Python: RunCommandTrigger._name() is
  "ScriptTrigger". No subclass, category, or protocol beyond Trigger's.
- Run with the port's targeted tests (they load it by its stored
  name): BindingTests (BindingTestTables.swift:144),
  TriggerReloadIdentityTests, PTYTriggerEvaluatorEventTriggerExclusion-
  Tests, VT100ScreenEventTriggerNilDelegateTests.

## Stored state and hidden callers
The runtime name is the trigger's `action` in profiles, Dynamic
Profiles, the Python API and import files: written by -[Trigger
dictionaryValue], read by +[Trigger triggerFromUntrustedDict:]
(NSClassFromString) and -[TriggerController indexOfAction:]. Registry:
line 504, entries 1207 (CLOSED), 1231, 1521 (OPEN-EXTERNAL); unchanged
by a port keeping `@objc(ScriptTrigger)`. No xib, sdef, plist, KVC,
AppleScript or NSCoding (read; census incomplete). Defaults: only
maximumNumberOfTriggerCommands, through iTermAdvancedSettingsModel.

## Planned Swift
- `override class var title: String`; `override var description:
  String`; `override func takesParameter() -> Bool`; `override func
  triggerOptionalParameterPlaceholder(withInterpolation interpolation:
  Bool) -> String?`; `override var allowedMatchTypes: Set<NSNumber>`
  (the NSMutableSet is only read by its two callers).
- `override func performAction(withCapturedStrings strings: [String],
  capturedRanges: UnsafePointer<NSRange>, in session:
  iTermTriggerSession, onString s: iTermStringLine, atAbsoluteLineNumber
  lineNumber: Int64, useInterpolation: Bool, stop:
  UnsafeMutablePointer<ObjCBool>) -> Bool`: returns true, never sets stop.
- `private static let commandRunnerPool`, `private func runCommand`
  (subject to the census above). Localization strings stay identical.

## Threads (concurrency.md section 10)
| Method | Thread | Evidence |
|---|---|---|
| title, placeholder, takesParameter, allowedMatchTypes | main (settings UI) | callers |
| description | any: DLog on the mutation queue, UI on main | PTYTriggerEvaluator, UI |
| performAction | mutation queue (tryString), main (event triggers) | PTYTriggerEvaluator; VT100Screen fireEventTrigger asserts main |
| runCommand | mutation queue (VT100ScreenMutableState's scheduler) or main (VT100Screen's runs inline) | call sites |
The `then` block runs where the promise settles (inline, or main after
a scope request). Shared state: the pool, made on first use (dispatch_once;
a `static let` is alike). No lock. No thread assertion: each method is
reached from two threads and touches no thread-confined state. No
ivars. Both blocks capture self, aSession (and scheduler, command)
strongly; Swift alike.

## nil, types, comparisons
description: nil prints "(null)", an NSNumber its value, another object
its -description: `let shown = param.map { "\($0)" } ?? "(null)"` in
`String(localized:defaultValue: "Run Command “\(shown)”")` gives all
three (not `?? ""`, not String(describing:), not NSNull, which prints
"<null>"). A nil param runs an empty command; a rejected promise none.
No comparison or ordering in the unit (TriggerController sorts titles).

## Integers, unsafe constructs, logging, preparation
No arithmetic, no helper rows; capacity is int (Int32) both sides.
capturedRanges and stop are forced by Trigger.h (unported):
`SWIFT-MIGRATION-SHIM`, neither read nor kept. No C library call; the
unused sys/types.h, pwd.h, RegexKitLite and runner imports go. The RLog
must log the command's UTF-16 length, never the command:
`\(redacted: command, or: command.utf16.count)` (pinned by a test).
annotate: not needed (header deleted; Trigger.h, iTermCommandRunnerPool.h,
iTermPromise.h annotated; the setting is an int): nothing force-
unwrapped. arc: ARC already. undynamic: none. explicit: warning_survey
finds 0 strict-set diagnostics. decxx: no C++. Not hot: once per match.

## Tests (ModernTests/ScriptTriggerTests.swift, 13)
On TriggerActionTestSupport.swift (which now records the runner pool);
each behavior above is pinned. Untested: PTYSession's side effect,
outside the unit; no app change or QA planned. Snapshot (this tree):
objc, 2 class and 6 instance methods; performAction's encoding is
matched exactly by Swift iTermInjectTrigger's. After the port, as that
class shows: +commandRunnerPool and -runCommand:session: gone; -init,
`class-property title`, instance properties allowedMatchTypes and
description added.
