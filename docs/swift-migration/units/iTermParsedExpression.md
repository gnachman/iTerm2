# iTermParsedExpression (full path)

Files: sources/Language/iTermParsedExpression.h (101), .m (444, 364 body lines),
iTermParsedExpression+Tests.h (22, a class extension); iTerm2SharedARC (ARC); both
headers in the bridging header (lines 101 and 381). Classes:
iTermExpressionParserArrayDereferencePlaceholder, iTermExpressionParserVariableReferencePlaceholder
(both conform to the header's protocol iTermExpressionParserPlaceholder) and
iTermParsedExpression, all NSObject subclasses. The header also holds the NS_ENUM
iTermParsedExpressionType (13 values, 0 to 12), which most users switch over.
Read against the tree at b0d2246c29 on 2026-12-16.

## Qualify (2026-12-16; database at b0d2246c29)
`qualify_unit.py iTermParsedExpression`: Path full (not trivial: T1 364 body lines;
T2 ivars `_object`, `_expressionType`, `_indirectValue` (a synthesized ivar no code
writes), `_optional`, `_fallbackError`, `_path`, `_indexExpression`; T8 MANUAL, the
hot-path read below). Light FAILs: 2 (23 files outside the unit), 3f (census hits on
shared selectors), 4g (`+Tests.h:12`, the readwrite redeclaration of `optional`, whose
synthesized setter the tool counts as an outside ivar access; it is the unit's own
extension). MANUAL 3e, 5c, 6: settled below. The two placeholder classes qualify light
on their own (MANUAL 3e, 3f, 5c; one user each, iTermExpressionParser.m:518 and :521)
but share the files, so the unit is the file. Tonight's rerun for
iTermExpressionParserVariableReferencePlaceholder printed light, no FAIL, but exit 16:
the main checkout's uncommitted, unrelated staged units (bridging header,
iTermSocketAddress.h) make the database refuse; its rows for this file are current.

## API, runtime and census
iTermParsedExpression: readonly properties `expressionType`, `arrayOfExpressions`,
`arrayOfValues`, `string`, `subexpression`, `indirectValue`, `error`, `functionCall`,
`functionCalls`, `interpolatedStringParts`, `placeholder`, `object`; `optional`,
readonly in the header and readwrite in +Tests.h. All typed getters but
`expressionType`, `optional`, `object` and `indirectValue` are hand-written over
`_object` and `assert` its class (asserts are on in release builds), so a getter of the
wrong kind crashes. `indirectValue` is synthesized over an ivar never written: always
nil, while `initWithIndirectValue:` stores into `_object` (a getter that cannot return
what its initializer stored; see bugs, below). Private (in no header): `-number`,
`-reference`, `_fallbackError`. Initializers: initWithString: (nullable),
initWithFunctionCall:, initWithFunctionCalls:, initWithErrorCode:reason:,
initWithObject:errorReason:, initWithIndirectValue:, initWithOptionalObject:,
initWithSubexpression:, initWithError:, initWithInterpolatedStringParts:,
initWithArrayOfExpressions:, initWithArrayOfValues:, initWithPlaceholder:optional:,
initWithReference:, and in +Tests.h initWithExpressionType:object:optional:; the .m
adds initWithExpressionType:object:optional:fallbackError:, +parsedString:. Others:
-description, -isEqual: (no -hash), -containsAnyFunctionCall, -optionalized,
-deoptionalized, -asSubexpression.
Placeholders: `path` (copy, from the protocol, `@synthesize path = _path`),
-expressionType (ArrayLookup 11, VariableReference 10), -initWithPath:indexExpression:
with `indexExpression`, and -initWithPath:.
Census (`entry_points.py --runtime-methods tmp/runtime-methods.txt file
sources/Language/iTermParsedExpression.m`, exit 3, INCOMPLETE only for the other
units staged in the main checkout): ordinary sends and Swift references only; kvc,
selref (but -description's 2, NSObject's), byname, registry, ib and scripting are 0
for every method. No caller found: +parsedString:, -initWithOptionalObject:,
-arrayOfValues, -setOptional:, and in effect -initWithIndirectValue: (below); stage
one keeps them all. Text hits on -string,
-error, -object, -number, -path, -placeholder, -optional, -reference are other
classes' selectors (each listed with its other classes by the qualify output) or
Python. No xib, storyboard, sdef, plist, archive, registry entry, subclass, category,
First Responder action, NSCoding, KVO, user default or file.
Runtime snapshot: see "Snapshot" at the end.

## Users
Objective-C: iTermExpressionParser.m (builds every kind; imports +Tests.h), .h and
+Private.h (types), iTermExpressionEvaluator.m (switches on the type, reads the typed
getters), iTermScriptFunctionCall.m (switch; a static NSHashTable holds outstanding
expressions by identity), iTermAPIHelper.m:170 (visible_when validation),
iTermApplescriptPythonCommands.m:96, iTermOpenQuicklyModel.m:950 and :975,
PTYSession.m:19550 (badge format from an escape sequence),
iTermSemanticHistoryController.m:973, iTermInitialDirectory.m:120,
iTermFunctionCallTextFieldDelegate.m:83 (type only). Swift: Subexpression.swift:787
(`iTermParsedExpression(functionCall:)`), and tests (iTermExpressionParserTests,
ExpressionLanguageNullabilityTests, FunctionCallSuggesterLegacyCasesTests,
SubexpressionTests, IndirectValueTests, ScriptCallOutstandingCallsTests). Swift
spellings in use: `init(string:)`, `init(functionCall:)`, `init(object:errorReason:)`,
`init(interpolatedStringParts:)`, `expressionType`, `functionCall`,
`arrayOfExpressions`, `subexpression`, `optional`, `containsAnyFunctionCall`.
The enum is used by every file above; iTermFunctionCallTextFieldDelegate.m and
iTermInitialDirectory.m do not import iTerm2SharedARC-Swift.h and need only `@class`.

## Threads (concurrency.md section 10)
No lock, queue, thread API, timer, static or block that escapes. Every instance is
built in an initializer and never changed afterwards (no caller of setOptional:), so
by the light condition's own words the threads that read it do not matter. Who
creates and reads them, by the call sites: the parser, from iTermExpressionEvaluator's
initializers and iTermExpressionParser's class methods; evaluation asserts
`[iTermGCD assertMainQueueSafe:]` (iTermExpressionEvaluator.m:127). Callers: titles
and status bar components through iTermSwiftyString (main); triggers
(Trigger.m:441 asserts the main thread before evaluating); the badge escape sequence
(a paused side effect, run on main: VT100ScreenMutableState+TerminalDelegate.m:2335);
the scripting API (iTermAPIServer.m dispatches requests to the main queue near line
718); AppleScript, Open Quickly, semantic history, key actions, initial directory
(all main). The parser singletons (`+expressionParser`, `+callParser`) keep per-parse
state in ivars (`_scope`, `_error`), which a second thread would already corrupt, so
nothing parses off the main queue today. Every evaluator's evaluation passes
`[iTermGCD assertMainQueueSafe:]` (iTermExpressionEvaluator.m:127, reached from
-evaluateWithTimeout:...), and the trigger code that may run off the main queue uses
only the parser's string helper (Trigger.m:466,
`interpolatedStringByRemovingNoFunctionCallsMarker:`), a substring check that parses
nothing. Table: every method, main or main-queue-safe
(known from the callers, not asserted). No assertion is planned: the class's bodies
touch no thread-confined state, and its instances are immutable values.

## Hot path (hot-paths.md): not hot
Nothing in sources/VT100, VT100Screen, LineBuffer, MetalRenderer, Drawing,
CharacterSets, ScreenChar or PTYTextView* parses or evaluates expressions (git grep
for the evaluator, the parser and iTermSwiftyString finds none). The tool's T8 and 6
hits are PTYSession.m:19551 (once per badge-format escape sequence, a rare control
sequence, not per token) and two sources/VT100 Swift files that use PTYSession for
other things. Parsing happens when an expression's inputs change (a variable a title
or status bar format names), when a trigger with an interpolated parameter fires, and
on user or API actions: never per frame, per line of a refresh, per cell or per token.
The unit's own work per parse is a few allocations and stores per node; CoreParse,
which stays Objective-C, does the parsing. No timing is owed.

## Ownership
iTermParsedExpression holds `_object` (a string, array, subexpression, function call,
error, reference, indirect value or placeholder) and `_fallbackError` strongly; a
placeholder holds `_path` (copied) and `_indexExpression`. Held by
iTermExpressionEvaluator (`_parsedExpression`), iTermScriptFunctionCall
(`_argToExpression` values; the static outstanding table until the call finishes),
iTermExpressionParser+Private's `expression`, and parent expressions' arrays. A tree:
no back pointer, delegate, block or observer, so no cycle.

## Behavior a port must keep
- `object` returns the Foundation object it was given, unbridged: iTermExpressionEvaluator.m:290
  returns it as the result, iTermExpressionParser.m:893 prints its class name in a user-visible
  error, and :468 sends it conformsToProtocol:; initializers take `id`/`Any`, not String or [Any].
- initWithObject:errorReason: stores `_fallbackError` before `[super init]`, then
  delegates by class: NSString to initWithString:, NSNumber to initWithSubexpression:
  (a number subexpression), NSArray to initWithArrayOfValues:, nil to a Nil
  expression, anything else to error code 7 with the reason. The fallback error
  survives on every result, but only a Nil expression ever reads it. A Swift
  convenience initializer cannot store before delegating, so every path must pass the
  reason to the designated initializer. Test the class checks with an NSString
  subclass, an NSMutableArray and an NSDictionary.
- initWithOptionalObject: (no caller): nil gives Nil with `optional` YES and no fallback
  error; otherwise initWithObject: with the reason "Invalid type: <class>" (localized,
  key ParsedExpression.InvalidType), then `optional` YES on whatever resulted.
- initWithErrorCode:reason: makes NSError domain com.iterm2.parser with the reason as
  its localized description, or "Unknown error" (ParsedExpression.UnknownError) for nil.
- deoptionalized: a Nil with a fallback error and not optional becomes error 7 with
  that reason; otherwise a copy that keeps `optional` only for Nil, and keeps
  `_object` and the fallback error. optionalized: a copy with `optional` YES.
- asSubexpression: Subexpression as is; FunctionCall, String, IndirectValue wrapped;
  Nil gives the null value unless it has a fallback error and is not optional (then
  nil); every other type nil.
- containsAnyFunctionCall: recursive through arrays of expressions and interpolated
  parts; an out-of-range type reaches `assert(false)`.
- description: `<Expr V>` with `?` appended when optional, where V is the joined
  parts (no separator), the call or calls (`"; "`), `nil`, the error's description,
  the subexpression's, the reference's path, the string, or `[ a b ]` for both array
  kinds (built from `_object` directly, never through the asserting getters).
  IndirectValue, ArrayLookup (`path[index]`) and VariableReference (`path`) return
  without the wrapper or `?`. Array elements are described as Objective-C objects:
  an NSNumber YES is `1`. A Swift `String(describing:)` of a bridged `Bool` is `true`,
  so the port must keep the elements as objects (NSArray, `NSObject.description`).
  V is never nil for an expression the code can build, so `<Expr (null)>` is unreachable.
- isEqual: an iTermParsedExpression (isKindOfClass) with equal `object` by
  `+[NSObject object:isEqualToObject:]` (identical or `isEqual:`; nil equals only nil),
  equal type and equal `optional`. No -hash: equal expressions hash differently. Keep
  both as they are (no -hash in the port; translate, not improve).
- The placeholders copy `path` (a mutable string passed in is not shared).
- `-init` is inherited and gives a Nil expression; nothing calls it, but a Swift class
  that declares other designated initializers turns it into a trapping stub. The
  port keeps a working `override init()` for iTermParsedExpression, or states the
  trap in its message; the placeholders likewise (nothing calls their `-init`).

## Assumptions that would make good assertions
- -description's ArrayLookup case (.m:101) assumes the placeholder is an
  iTermExpressionParserArrayDereferencePlaceholder (it reads `indexExpression`); the port
  asserts that class with `it_assert` before the cast.
- The VariableReference case (.m:105) types the placeholder as a VariableReference
  placeholder but reads only `path`, so it works for any placeholder; the port reads
  `path` through the protocol, never `as!` to that class, which would trap where the
  Objective-C works.
- initWithPlaceholder:optional: takes the type from the placeholder (.m:272), which is
  what keeps both assumptions true; the parser is its only caller (iTermExpressionParser.m:297).
- Each typed getter's class check (`assert`, .m:303 to 356) becomes `it_assert`, as does
  containsAnyFunctionCall's unreachable `assert(false)` (`it_fatalError` after the switch).

## Messaging nil
- containsAnyFunctionCall's IndirectValue case (.m:375-376) sends to the always-nil
  `indirectValue` and gets NO: the port writes `indirectValue?.containsAnyFunctionCall ??
  false`. Likewise -description's IndirectValue case (nil, above) and asSubexpression's
  (a subexpression over nil), all unreachable.
- `[value stringByAppendingString:@"?"]`, `localizedDescription ?: ...`,
  `placeholder.expressionType` (a nil placeholder gives Nil, 0) and `[_fallbackError copy]`
  are tolerant of nil; only the last two are reachable with nil, and both are harmless.

## Nil, nullability, and the header's claims
NS_ASSUME_NONNULL covers everything. Wrong or loose claims the port needs settled:
`object` is nil for Nil expressions (a nonnull outward claim that is false; Swift
must see `Any?`); initWithOptionalObject:'s argument and initWithErrorCode:reason:'s
reason are handled when nil (I1); `indirectValue` is always nil (above). The typed
getters (`string`, `error`, `functionCall`, and the rest) never return nil: they
crash first. Dependencies: iTermSubexpression and iTermIndirectValue are Swift; the
reference's `path` is nonnull in iTermVariables.h's protocol; iTermScriptFunctionCall.h
has no annotations, but the unit only sends it `description` (NSObject's) and tests its
class, so no claim on it is needed.

## Strict set, integers, unsafe
`warning_survey.py run --mode strict --file` (main checkout, 2026-12-16): 18
`-Wobjc-messaging-id` (lines 64, 93, 191, 194, 197, 213, 303 to 356: `description`,
`isKindOfClass:`, `class` sent to `id`) and one `-Wswitch-enum` (416, asSubexpression's
`default:`). The run also printed an error from the main checkout's generated header
(another staged unit), not from this file. No implicit conversion: `int code` widens
to NSInteger. No arithmetic table. No pointer, C array or C library call: nothing
unsafe remains.

## Selectors a port must not publish
`-number` returns NSNumber here, while GPBEnumValue, GPBField and ITMListSessionsResponse_Window
declare `number` as an integer. The .m keeps it out of every header today; a Swift
`@objc func number()` that is not private would put it in iTerm2SharedARC-Swift.h and
break `id` sends of `number` in files importing it (traps.md, "Bridging a header can
break `id` sends"). The port makes `number` and `reference` `@objc private` (the
runtime keeps the selectors; the generated header does not list them). The other
selectors have no other declaration with a different return kind, so publishing breaks
no `id` send.

## Bugs and stale comments
- `indirectValue` always returns nil, so iTermExpressionEvaluator's IndirectValue case
  (:271), `asSubexpression` and -description (which then returns nil) would pass nil
  on. Nothing builds an IndirectValue expression: initWithIndirectValue: on this class
  has no caller anywhere, tests included (the census's 1 send and 77 test hits are
  iTermSubexpression's selector), and the parser wraps indirect values with
  initWithObject:. No user can reach it: not filed in bugs/; the port keeps it, with
  `indirectValue` optional (annotate, below) and -description giving "" where the
  Objective-C gives nil, a difference no caller can see; its message says so.
- The enum's comment names a Python iterm2_encode() that no longer exists. Left.

## Planned commits, in order
1. dossier (this).
2. test: ModernTests/iTermParsedExpressionTests.swift, through the `@objc` interface
   only: every initializer's type, object and optional; initWithObject: per class and
   nil; initWithOptionalObject: (nil, string, dictionary with its error text);
   error domain, code and both descriptions; optionalized and deoptionalized for Nil
   with and without fallback and optional, and for a non-Nil optional; asSubexpression
   per type including the three Nil cases; containsAnyFunctionCall per type, nested;
   description per type, the `?`, the three unwrapped kinds, `[ 1 2 ]` for
   `@[@YES, @2]`; isEqual: (nil objects, type, optional, another class, a subclass
   of the right class); placeholders' copied path and types; the enum's raw values;
   `-init`; `indirectValue` nil after initWithIndirectValue:. Not pinned: wrong-kind
   getters (crash).
3. annotate: `object` nullable (O-default: nil for Nil); `indirectValue` nullable
   (O-default: its ivar is never written); initWithOptionalObject: `object` nullable
   (I1); initWithErrorCode:reason: `reason` nullable (I1). No Swift caller reads
   `object` or `indirectValue`; the two initializers have no Swift caller.
4. extract: move the enum and the iTermExpressionParserPlaceholder protocol verbatim
   into a new sources/Language/iTermParsedExpressionType.h, imported by
   iTermParsedExpression.h and the bridging header, so they stay Objective-C.
5. explicit: the 19 strict-set hits are sends to `id` whose casts would change no
   code, in a file the next commit deletes; recommend the orchestrator skip it on
   that reading, or the author adds `(NSObject *)` casts.
6. port: iTermParsedExpression.swift with the three classes (`@objc(Name)`), every
   selector and encoding kept, `optional` readwrite (+Tests.h made it so: the setter
   stays), read-only typed getters over a stored `object: Any?` with `it_assert` for
   the class checks, `@objc private` number and reference, and the `+Tests.h` members
   (`parsedString:`, `initWithExpressionType:object:optional:`) as ordinary members.
   `+parsedString:` is `[[self alloc] initWithString:]` returning instancetype (.m:125),
   so it stays general: `class func parsedString(_:) -> Self` over a `required
   init(string:)` (traps.md, "`self.class` is the receiver's class").
   Deletes the .h, .m and +Tests.h; iTermExpressionParser.h imports the new enum header
   and declares `@class iTermParsedExpression`; iTermExpressionParser.m drops the
   +Tests.h import; iTermApplescriptPythonCommands.m swaps its import; the bridging
   header loses both lines; the project file through pbxproj_swap.py.
No arc, undynamic or decxx commit: ARC already, no dynamic dispatch, no C++.

## Verification
Everything is reachable from the test host (the parser and the evaluator run there);
no runtime change to the app or QA is planned.

## Snapshot
`runtime_snapshot.sh` (2026-12-16, arm64, Development, ASan, through the build queue;
the file is tmp/dossier-pe/snapshot-before.txt in lane-3, not committed). All three
`objc`, NSObject, ARC. Placeholders: ivars `_path` (strong), `_indexExpression`
(strong); methods -expressionType (`Q16@0:8`), -path, -indexExpression,
-initWithPath:indexExpression: (`@32@0:8@16@24`), -initWithPath: (`@24@0:8@16`);
`path` is `T@"NSString",R,C,N,V_path`, `indexExpression` `R,N`. iTermParsedExpression:
ivars `_expressionType` Q, `_fallbackError`, `_indirectValue`, `_object` (all strong),
`_optional` B; 39 methods plus .cxx_destruct, among them +parsedString:, -number,
-reference, -setOptional: (`v20@0:8B16`), -initWithErrorCode:reason: (`@28@0:8i16@20`,
an `int` the Swift must keep as Int32), the two initWithExpressionType: forms
(`Q16@24B32`); -description and -isEqual: also NSObject's. Properties: `optional`
`TB,N,V_optional` (readwrite: the Swift keeps a setter), `expressionType` `TQ,R,N`,
`object` `T@,R,N`, `placeholder` `T@"<iTermExpressionParserPlaceholder>",R,N`, the typed
getters `R,N` with no ivar. Expected after the port, for checking against the source:
ivars under Swift names (the private `number`/`reference` selectors stay), no
`_indirectValue` ivar if the port computes nil, Swift's `-init` per class (above).
