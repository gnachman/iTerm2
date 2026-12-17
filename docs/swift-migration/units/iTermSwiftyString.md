# iTermSwiftyString (full path)
Files: sources/Language/iTermSwiftyString.h (66 lines) and .m (98), ARC, iTerm2SharedARC; checked 2026-12-16 at b0d2246c2.
Five classes, all subclasses of iTermGenericEvaluator (Objective-C, sources/Language/iTermGenericEvaluator.{h,m}, not in
the unit). Evidence (qualify, census, warnings, snapshot, a swiftc probe): lane-4 `tmp/swiftystring/` (not committed).
## Qualify and census
qualify_unit.py: iTermSwiftyString full (light 2 FAILs with 14 user files; T2, the placeholder's `_string`; MANUAL 5c,
6); iTermAnnotatingSwiftyString, iTermStrictSwiftyString, iTermSwiftyStringPlaceholder light (5c; the placeholder's 3f
names only Swift files mentioning initWithString/swiftyString in two stale modules); iTermExpressionObserver light (5c, 6).
The database is INCOMPLETE only through the staged ScriptTrigger port; users below checked with `git grep`. Census
(`entry_points.py file`, runtime list macOS 27.0): 0 selref, by-name, KVC, registry, IB, scripting hits for all selectors.
- iTermSwiftyString: `-swiftyString` (PTYSession.m 7298, 7377, 7444, 7780, 7787; PTYTab.m 8448; status bar
  SwiftyString component .m 60, 64; Swift: AIMenuBarStatusController 113, SwiftyStringWithBackreferencesEvaluator 28,
  60), `-setSwiftyString:` (PTYSession.m 7322, PTYTab.m 8442, status bar Action component .m 68), `-evaluatedString`
  (status bar SwiftyString .m 123, TabContentEvaluator.swift 99, AIMenuBarStatusController 135, a test),
  `-evaluateSynchronously:sideEffectsAllowed:withScope:completion:` (iTermGenericEvaluator.m 201, CodeReviewPrompt.swift
  352, SwiftyStringWithBackreferencesEvaluator.swift 35, 66), `-expressionEvaluatorUsingScope:` (iTermGenericEvaluator.m
  308 only). Made with the inherited initializers at PTYSession.m 1104, 7307, 7384, 7802, PTYTab.m 630,
  PseudoTerminal.m 995, the Action component .m 73 and five Swift files; iTermSwiftyStringGraph.m 36 reads `refs`.
- Subclasses: only the unit's own three. Annotating: one maker (status bar SwiftyString .m 117); Strict: one
  (AIMenuBarStatusController 122); Placeholder: one (status bar SwiftyString .m 114, in the setup UI only);
  ExpressionObserver: PTYSession.m 7247 and AutomaticProfileSwitchingSession.swift 55, plus a test.
## API and runtime (runtime_snapshot.sh, Development arm64 ASan; iTermGenericEvaluator included for reference)
- All five `objc`, iTerm2.debug.dylib, no protocols; Annotating, Strict, Placeholder under iTermSwiftyString, the
  others under iTermGenericEvaluator. No ivars except the placeholder's `_string @"NSString"` strong (with `.cxx_destruct`).
- iTermSwiftyString: `-evaluateSynchronously:sideEffectsAllowed:withScope:completion: v40@0:8B16B20@24@?32`,
  `-evaluatedString @16@0:8`, `-expressionEvaluatorUsingScope: @24@0:8@16`, `-setSwiftyString: v24@0:8@16`,
  `-swiftyString @16@0:8`; properties `evaluatedString T@"NSString",R,N` and `swiftyString T@"NSString",C,N`.
- Annotating, Strict, ExpressionObserver: only `-expressionEvaluatorUsingScope: @24@0:8@16`. Placeholder:
  `-initWithString: @24@0:8@16`, `-swiftyString @16@0:8`, `.cxx_destruct`; no property entry.
## xibs, First Responder actions, reflective sites, categories, protocols: none (qualify 3a, 3b, 3d, 3e; census);
no class is a responder, menu target, KVO subject or forwarding target, so the unregistered dynamic sites cannot reach it.
## Strict-set warnings: none (`warning_survey.py run --mode strict --file` on arm64 and x86_64, then `file`: 0).
## Stored state: none (qualify 3c, 7). Unsafe constructs kept: none (T6; no C library call). Hot path: no:
nothing runs per character, cell, token or frame. Makers run on profile, setting or layout changes, evaluation on a
variable change (main-queue joiner); qualify 6's hits are PTYSession's own per-token users, not sends to this unit.
## Threads and locks (concurrency table)
No lock, queue, atomic, static or thread API in the unit (5a, 5b, T2 shows only `_string`). The superclass keeps
unsynchronized instance state and reevaluates on `dispatch_get_main_queue()` (iTermGenericEvaluator.m 51, 74).
| Method | Thread | How known |
|---|---|---|
| makers (inherited inits, placeholder init) | main | PTYSession, PTYTab, PseudoTerminal (UI and profile paths); status bar components (layout); AIMenuBar, TabContentEvaluator, iTermSwiftyStringTextField (UI); APS session (its main-queue reload joiner); CodeReviewPrompt (overlay UI); SwiftyStringWithBackreferences (Trigger.m 447 inside -performBlockWithScope:, which runs on main: VT100ScreenMutableState.m 8963 asserts it; ContextMenuActionPrefsController, UI) |
| every other method | main | the call sites above; the superclass's init, setter and main-queue joiner |
Every entry found is on main and the superclass's state requires it: the port adds `it_betaAssert(Thread.isMainThread)`
to the setter, evaluate...withScope: and expressionEvaluator(using:), not the getters, which only read. Tests run on main.
## Ownership: makers hold instances; the superclass holds the scope, refs and observer; the unit holds only the placeholder's `_string`, and the placeholder's observer block captures nothing.
## nil and init order
- **Placeholder init order (the port's main trap).** `-[iTermGenericEvaluator initWithString:...]` calls
  `-reevaluateIfNeeded` (.m 56), which builds evaluators through `-expressionEvaluatorUsingScope:` and so reads the
  placeholder's `-swiftyString` while `_string` is still nil. Both evaluations during init therefore parse nil, which
  becomes the Nil expression (iTermExpressionParser.m near 497): evaluationResult and evaluatedString stay nil, nothing is
  logged, no function runs. Swift sets stored properties before `super.init`, so a naive port evaluates the real string
  with a nil scope during init: a result that is no longer nil, and for `\(f())` an error line in the script console
  (iTermGenericEvaluator.m 222-235). The port keeps `string: String?` nil until after `super.init` and passes it through
  an internal non-`@objc` hook, `interpolatedStringForEvaluation: String?` (base: `swiftyString`; placeholder:
  `string == nil ? nil : swiftyString`), to `initWithInterpolatedString:scope:`, whose parameter is nullable. The
  placeholder's `swiftyString` getter returns `string ?? ""`. Today the nil crosses that getter's nonnull return (.m 95,
  reported by the nullability run), so the two placeholder tests land with the port (orchestrator, 2026-12-16).
- Once a placeholder's swiftyString is set, the queued reevaluation evaluates the original `_string` with a nil scope,
  so its result is no longer nil, contrary to the header's "always empty". Ported as is; not filed (no visible effect).
- `stringToEvaluate` is never nil from a real caller: every maker passes a non-nil string (checked at each site
  above; the inherited source-path init and -sourceDidChange use `?: @""`), so reading it as Swift `String` is exact.
- `[NSString castFrom:self.evaluationResult]`: results are an NSString or nil for every interpolated string (literal
  parts give a string expression, interpolations are joined, iTermExpressionEvaluator.m 377, 398); `as? String`.
- The completion's `missing` is nil for literals, nil strings and errors (iTermExpressionEvaluator.m 290-299), though
  iTermGenericEvaluator.h declares it nonnull; through a Swift override nil would arrive as an empty set (harmless,
  but a change). Commit (a) annotates it.
## Integers: none (no arithmetic table). Assertions: main thread. Unannotated dependencies: none. Runtime: tests reach all.
## Commit order
(a) `annotate`. iTermGenericEvaluator.h: the evaluate completion's `missing` becomes `_Nullable` (what
-missingValues and the subclass header already say). iTermSwiftyString.h: the redeclared evaluate's `result` becomes
`id _Nullable`, its superclass's type, because a Swift override must take the superclass's closure type exactly (probe:
`(String?, Error?, Set<String>?)` over `(Any?, Error?, Set<String>)` fails with “does not override”, and a
differently named method with the selector fails as a selector conflict). Flagged Swift sites take `value as? String`:
CodeReviewPrompt.swift 355, SwiftyStringWithBackreferencesEvaluator.swift 37-43, 66-74; the test LateReadEvaluator
(SwiftyStringTextFieldRenameTests.swift 186) takes `Set<String>?`; the .m's block type becomes `id` (clang warns). No behavior change.
(b) `test`, ModernTests/iTermSwiftyStringTests.swift (13 tests), Swift against the `@objc` interface; the evaluate
completion is passed as `(Any?, Error?, Set<String>?)`, so it compiles before and after (a) and against the port.
- swiftyString get and set route through stringToEvaluate; a set format reevaluates (subtitle path) (M1: empty setter).
- The base evaluates `a\(x)b` synchronously at init and reevaluates after x changes, telling the observer (badge, title,
  tab content and other per-variable-change paths) (M3: evaluatedString returns stringToEvaluate); an undefined `\(bogus)`
  gives "" with the advanced setting at its default (M2: the base calls the strict initializer).
- evaluate...withScope: of a literal completes synchronously with "abc", nil error, nil missing (M8: drop the call to
  super); it uses the given scope, as Trigger.m's per-match path does through SwiftyStringWithBackreferencesEvaluator,
  which has its own test (M8: no call to super; M9: the base passes a nil scope). Source-path init (auto name) writes and follows (M9).
- Annotating renders `[undef: bogus]` (M4: annotate NO); Strict: nil result, error to the observer (M5: base initializer),
  `\(bogus?)` gives "" (M6: expression initializer); ExpressionObserver: `x` is the NSNumber (M7: interpolated).
  The port adds the placeholder tests: swiftyString as given, stringToEvaluate "", nil result after init (M10: getter
  `_string ?: @"x"`); its setter changes only stringToEvaluate (M11). Evidence: the main checkout's tmp/swiftystring-tests/.
(c) `port`, sources/Language/iTermSwiftyString.swift, one file, five `@objc(Name)` classes; delete the .h and .m with
pbxproj_swap.py; drop bridging header line 201. Replace `#import "iTermSwiftyString.h"` with iTerm2SharedARC-Swift.h in
Trigger.m 11 (already imports it at 20: delete), PTYSession.m, PTYTab.m, PseudoTerminal.m (all three already import it:
delete), iTermStatusBarActionComponent.m, iTermSwiftyStringGraph.m and iTermStatusBarSwiftyStringComponent.m; delete it
from iTermStatusBarSwiftyStringComponent.h (it names no unit type) and iTermStatusBarSnippetComponent.m (unused). Where
the generated header then needs iTermGenericEvaluator's interface, the build says so; import iTermGenericEvaluator.h there.
- The four plain subclasses declare no stored property or initializer, so they inherit both designated initializers.
  iTermSwiftyString overrides evaluate with the superclass's type and calls super (keeps it in its method list).
- Declared in the message: `-init` on all five becomes a trapping stub (header NS_UNAVAILABLE; no caller; traps.md);
  the placeholder's two inherited initializers (NS_UNAVAILABLE in its header; no caller) become trapping stubs; the
  placeholder gains a forwarding `-setSwiftyString:` and a read-write property entry (traps.md, getter-only override).
- Expected snapshot changes: those three, and Swift's ivar and property-attribute differences for `_string`.
