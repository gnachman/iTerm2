# Objective-C to Swift migration

These files define how iTerm2's Objective-C and C code is moved to Swift. They
are the source of truth for every agent and person doing migration work.

**Every agent reads this file in full before any migration work**, then reads
the topic files its task needs, as listed in section 1, before starting the
task.

A unit takes one of three paths ([lifecycle.md §3](lifecycle.md)), which
`qualify_unit.py` prints: the trivial path for very small code (no
dossier, one commit holding tests and port, one review), the light path (a
short dossier, one commit holding tests and port, one review), or the full path
of [lifecycle.md §1](lifecycle.md). Every unit's tests run with the
nullability sanitizer and its gate runs the lints on the change; a light
unit's commit and a full unit's `port` commit also pass the whole suite,
with the nullability sanitizer (§5, step 3). The other sanitizer
suites (one combined run, which also has the address sanitizer and is one
more whole suite, and the thread run), the `x86_64` build and the lints
over every port commit run once per session, over everything that landed
([lifecycle.md §5](lifecycle.md)). The owner allowed further units after
the two pilot units on 2026-11-22.

If a rule turns out to be wrong, the rule is changed here first, with the
owner's agreement, and the reason is recorded in `decisions.md`. Factual
errors and out-of-date descriptions in these files may be corrected without
asking the owner; a change to a rule still needs the owner and a
`decisions.md` entry.

The work will take months and many thousands of commits, carried out by many
agents with no shared memory. The process is designed around that: every step
is small, mechanical where possible, checked by a tool where possible, and
leaves the app working.

A reference of the form `[nullability.md §5](nullability.md)` points at a
numbered section of another file. A plain "section 5" means a section of the
file it appears in.

## 1. Where to find things

| File | What it covers | Read it when |
|---|---|---|
| [workflow.md](workflow.md) | How work runs unattended: the author and reviewer loop, parking, the owner queue, the nightly schedule and usage budget, and the morning review | Before orchestrating anything; before acting as an author or a reviewer |
| [orchestration.md](orchestration.md) | The orchestrator's runbook: what to do from a cold start with no memory, how to choose work, how to brief the author and the reviewer, how to commit and stop, and the Phase 0 checklist | The orchestrator, at the start of every session |
| [lifecycle.md](lifecycle.md) | The eight steps of the full path, the dossier and its length, runtime verification, crash reports, porting a large file a few methods at a time, the trivial and light paths, and the closing checks run once per session | Before any unit. The orchestrator knows it thoroughly |
| [translation-rules.md](translation-rules.md) | How each Objective-C construct is written in Swift: integers, nil, things that trap, Foundation types, control flow, the shape of a stage-one class, unsafe pointers, safe Swift in place of C arrays and the C library, and the type arguments of lightweight generic classes (§10) | Every `port` commit and every review of one |
| [assertions.md](assertions.md) | Which assertion to use, what to assert, what not to | Every `port` commit |
| [nullability.md](nullability.md) | How header annotations are made and proven, and other claims a header makes to Swift | An `annotate` commit, or a port that touches unannotated API |
| [arc.md](arc.md) | Moving a file from manual reference counting to ARC | An `arc` commit |
| [objc-state.md](objc-state.md) | What Objective-C state Swift can and cannot see, the remedies, the per-ivar decision, and the `ivar_` naming scheme | Any incremental port, and any port that needs state from a class still in Objective-C |
| [hidden-callers.md](hidden-callers.md) | Selectors built at runtime, the runtime API, macros, and xib files | Building a dossier; any `undynamic` commit; any unit with xib ties, macros, or reflective code |
| [concurrency.md](concurrency.md) | Locks, atomics, queues, closure capture, actor isolation, the existing thread model, and detection | Any unit that takes a lock, dispatches a block, or is used from more than one thread |
| [stored-state.md](stored-state.md) | Reading and writing data saved by other versions | Any unit that encodes or decodes anything |
| [lifetimes.md](lifetimes.md) | Ownership, cycles, and objects dying sooner or later than before | An `arc` commit, and any unit with delegates, stored blocks, timers or observers |
| [interop.md](interop.md) | What each language can see of the other, and the ordering constraints that follow | Choosing what to port next; any unit with subclasses, categories, or shared enums and structs |
| [large-code.md](large-code.md) | Emptying the giant classes, and functions too large to test or port as they are | Any work on `PTYSession`, `PseudoTerminal`, `PTYTab`, `PTYTextView`, or a function over about 150 lines |
| [objcxx.md](objcxx.md) | Objective-C++ files and headers that include C++ | A unit with a `.mm` file or a header that includes C++ |
| [performance.md](performance.md) | Rules that keep ported code fast, measurement, and the hot paths that are deferred | Any unit the dossier marks as warm or hot |
| [phase0.md](phase0.md) | The tools the process depends on | Building or using any of them |
| [warnings.md](warnings.md) | The warning survey, the strict set, and turning warnings on one file at a time | An `explicit` commit; Phase 0 |
| [test-speed.md](test-speed.md) | Where test time goes, the fast tier, and the rules about slow tests | Phase 0; adding tests; changing what the gate runs |
| [stage-two.md](stage-two.md) | Improvements that become possible once no Objective-C uses a type | An `improve` commit |
| [plan.md](plan.md) | The order of work, and what the pilot must validate | Choosing what to do next |
| [baseline.md](baseline.md) | Measurements of the codebase taken when the process was written | Background |
| `decisions.md` | The dated record of decisions and their reasons | Before proposing to change a rule |
| `bugs/` | Bugs in the app that still exist, one file per bug, named by severity (section 7, “Bugs in the app”) | The orchestrator, before choosing work; anyone who finds a bug in the app |
| [owner-queue.md](owner-queue.md) | Items that need the owner's attention | The orchestrator, at the start of each night; the owner, each morning |

## 2. Goals and scope

Goals, in the owner's words:

1. Reduce unsafe code (out-of-bounds reads and writes, use-after-free, etc.).
2. Enable refactoring of classes that have grown too large to change safely.
3. Eliminate manual reference counting.
4. Preserve performance. Some C and Objective-C may stay in hot paths.
5. Improve test coverage as a side effect of porting.
6. Fix bugs.
7. Make it possible to widen 32-bit integers (line numbers, pixel offsets) to
   appropriate types, and 32-bit floats to doubles where appropriate.

In scope: the owner's own Objective-C, C and C++ that is compiled into the
app or its helper programs, wherever it lives in the repository. Most of it
is under `sources/`. The rest is in `SignedArchive/`, `pidinfo/`,
`iTerm2SandboxedWorker/`, `ShellLauncher/`, `ColorPicker/`,
`SearchableComboListView/` and `BetterFontPicker/`. The owner confirmed all
of them on 2026-11-19.

Out of scope:

- Everything under `submodules/`.
- Generated code (`sources/proto/*.pbobjc.*`, Core Data generated files).
- Third-party code under `ThirdParty/`, with the exception below.
- Hot paths, until everything else is done ([performance.md §2](performance.md)).

In scope although it lives under `ThirdParty/`:

- `ThirdParty/PSMTabBarControl`. It is now predominantly the owner's code. It
  has 18 Objective-C implementation files (about 14,500 lines, of which
  `PSMTabBarControl.m` is 5,700 and `PSMTabDragAssistant.m` is 3,700), one
  Swift file, and about 96 explicit retain/release sites in 4 files. It is
  migrated by the same process as `sources/`. Its drag and drop logic is
  covered by deterministic tests that drive the drag calculations directly,
  not by manual testing; characterization tests for those units follow that
  pattern.

Other directories under `ThirdParty/` come into scope only if the owner says
so, and are then added to this list.

**Measuring progress.** The measure is the number of lines of Objective-C, C
and C++ remaining in scope, from the inventory script. The goal is zero. That
is almost certainly not reachable: some code is expected to remain (hot paths
that stay in C, atomics, structs that must keep a C layout). Each such piece
is listed with its reason in `hot-paths.md` or `decisions.md` and is then not
counted as unfinished.

Intermediate measures, also from the inventory script and never stored:

- Files compiled without ARC. This reaches zero first.
- `null_unspecified` annotations remaining.
- Files that import `iTermStrictWarnings.h`.
- Counts of `SWIFT-MIGRATION-SHIM`, `SWIFT-MIGRATION-UNSAFE`,
  `SWIFT-MIGRATION-FROZEN-REFERENCE`, `SWIFT-MIGRATION-IUO`, and `ivar_`
  uses.

**Final checklist.** The migration is finished when all of these hold:

- No Objective-C, C or C++ remains in scope except the pieces listed with
  reasons as above.
- A search of the whole repository for `SWIFT-MIGRATION-FROZEN-REFERENCE`
  returns nothing ([large-code.md §2.3](large-code.md)).
- A search for `SWIFT-MIGRATION-SHIM` returns nothing ([objc-state.md §1](objc-state.md)).
- A search for `ivar_` accessors returns nothing ([objc-state.md §2](objc-state.md)).
- A search for `SWIFT-MIGRATION-GENERIC` and `iTermSwiftErasedGeneric`
  returns nothing ([translation-rules.md §10](translation-rules.md)).
- Every remaining `SWIFT-MIGRATION-UNSAFE(hot)` marker names the measurement
  that justifies it, and every remaining `SWIFT-MIGRATION-UNSAFE(system)`
  marker names the system or C API that forces it
  ([translation-rules.md §8](translation-rules.md)).
- No file is compiled without ARC.
- `claims.md` and `units/` are empty, and `bugs/` and `bugs.md` hold only
  entries the owner has chosen to leave.

## 3. Decisions already made

Made by the owner on 2026-11-18. Do not relitigate these. `decisions.md` holds
the dated record with reasons; this section states the rules that follow.

**Process**

- AI-written documents are allowed in `docs/swift-migration/` as an exception
  to the rule in `CLAUDE.md`. Nowhere else.
- Migration commits go directly onto master with linear history, not through
  pull requests (section 5).
- The work runs mostly unattended. Each change is made by an Opus subagent
  and reviewed by another, always a fresh one, until a review finds nothing
  meaningful. The agents start at midnight, stop at a usage budget tied to
  the day of the week, commit locally, and never push; the owner reviews and
  pushes in the morning ([workflow.md](workflow.md)).
- What needs the owner, and what does not, is in section 7.
- The pilot started on 2026-11-21 with some Phase 0 items unfinished; they
  continue alongside it ([plan.md §1](plan.md)). No unit after the two
  pilot units starts without the owner's word ([lifecycle.md §3](lifecycle.md)).
- A unit gets a dossier in proportion to its code: none on the trivial
  path, a short one on the light path, and on the full path one within a
  cap tied to its size ([lifecycle.md §3 and §4](lifecycle.md); the owner,
  2026-11-24).
- Bugs found while building tools or porting are recorded and not fixed in
  the work that found them, unless one blocks a port (changed 2026-11-21):
  a bug in the app in its own file in `bugs/`, anything else in `bugs.md`
  (section 7). The bugs in `bugs/` are then fixed by the procedure in
  section 5, several at once when their fixes will not touch the same
  code: by the scheduled night session before any unit, and by day when
  the owner says so (the owner, 2026-11-27 and 2026-12-13).
- Large files are ported a few methods at a time, not in one commit
  ([lifecycle.md §2](lifecycle.md)).
- Hot paths are left until last. They need individual attention and must not
  block the bulk of the work ([performance.md §2](performance.md)).
- A port does not wait in nightly builds before its dependents are ported
  (changed 2026-11-19). Crash reports and beta assertion failures are acted
  on when they arrive and attributed to ports by line
  ([lifecycle.md §1](lifecycle.md), step 7).
- Rollbacks should be rare and are handled case by case.
- The measurable goal is zero Objective-C, accepting that it is almost
  certainly not reachable (section 2).

**Correctness**

- An out-of-bounds array access is a bug that at least sometimes crashes in
  Objective-C. It may crash in Swift too. Do not add code to tolerate it.
- Where a port uses an arithmetic helper or a conversion helper, in
  release builds it does what the C it replaces does in practice: add,
  subtract, multiply and negate wrap, narrowing keeps the low bits, a left
  shift drops the bits shifted out and masks its count as the hardware
  does. A float converted to an integer is
  the exception, because C has no fixed result for it: it clamps to the
  type's range and NaN gives 0. In Development, beta and nightly builds
  and in tests each such event is a beta assertion, so that it is found
  ([translation-rules.md §1](translation-rules.md); changed 2026-11-20,
  replacing the rule that overflow clamps in release).
- Helper calls are written only where overflow is plausible, above all on
  values from outside the program; everywhere else the plain operator is
  written, and always in tests
  ([translation-rules.md §1](translation-rules.md); the owner,
  2026-12-09). The helper calls are scaffolding. Each is replaced with
  ordinary Swift in stage two, and the inventory counts the calls that
  remain. Code whose C relies on wrapping (a hash, a checksum, bit
  packing) uses Swift's wrapping operators instead, with a comment.
- Messaging nil and getting zero is very often the intended behavior
  (`int count = [myArray count];`). Port it as such and do not assert on it. Assert
  on real assumptions: a value in a range, an object belonging to a
  collection, a state ([assertions.md](assertions.md)).
- Assertions are added liberally, through a Swift equivalent of
  `ITBetaAssert`. They must not cost performance or add crashes in release
  builds ([assertions.md](assertions.md)).
- A nil lock passed to `@synchronized` locks nothing. Every port asserts that
  it is not happening ([concurrency.md §2](concurrency.md)).
- Unsafe pointers are used sparingly, for three reasons only: a measured
  performance need in a hot path, a temporary need at an unported
  Objective-C boundary that is removed later, or a system or C API with no
  Swift equivalent ([translation-rules.md §8](translation-rules.md)).
- A pointer or a C array is accepted only where something forces it: an
  unported Objective-C interface (a shim marker), a system or C API with
  no Swift equivalent, or the app's own C that a decision keeps in C
  (`SWIFT-MIGRATION-UNSAFE(system)`; the owner, 2026-12-12), or a
  measured
  hot path under the
  bullet above (`SWIFT-MIGRATION-UNSAFE(hot)`, which this rule does not
  change). At a boundary it is converted once to a Swift value, and
  neither stored nor returned unless an unported Objective-C caller
  requires it. The C library's string, memory and number-parsing
  functions are not used where Swift can do the job, outside a measured
  hot path. Each marker's reason names what forces it
  ([translation-rules.md §9](translation-rules.md); the owner,
  2026-12-11).
- Callers hidden from the compiler are hunted down explicitly: selector
  strings (including ones assembled from pieces), `NSStringFromSelector`, the
  Objective-C runtime API, macros, and xib files ([hidden-callers.md](hidden-callers.md)).
- Where tests cannot reach the changed code, runtime behavior is verified by
  the lightest check that does: a temporary change to the app, or hands-on QA
  on VM2 when the orchestrator has a genuine concern that the tests do not
  cover what the user would see ([lifecycle.md §1](lifecycle.md); the owner,
  2026-12-10).

**Warnings and builds**

- More compiler warnings are turned on to find dangerous patterns, one file
  at a time so that nobody faces thousands of hits at once ([warnings.md](warnings.md)).
- A `switch` over an enum in Objective-C has no `default:`. Every case is
  listed so that the compiler warns when a value is added. `-Wswitch-default`
  is not used.
- The app is built for Intel as well as Apple silicon once over each
  session's commits, among the closing checks ([lifecycle.md §5](lifecycle.md);
  changed 2026-11-24 from the close of each unit).
- Release builds keep Swift's safety checks ([performance.md §1](performance.md)).

**Size**

- There is no hard limit on the size of a function in a port commit, because
  there are always extenuating circumstances. A port of a function over about
  150 lines is very concerning and requires extra review ([large-code.md §2](large-code.md)).
- A temporary copy of a function may be kept in the test target only, marked
  with a distinctive comment so that all of them can be found and proven gone
  at the end ([large-code.md §2.3](large-code.md)).

**Tests**

- Tests are run locally on every commit. Fixing the disabled Xcode CI job is
  optional and not a prerequisite.
- The test suite must get faster. About 20 minutes for a full serial run is
  too long for this project ([test-speed.md](test-speed.md)).
- The fast tier runs without the address sanitizer.
- No single test should take anywhere near 114 seconds. The slowest tests are
  fixed, not merely moved to a slow tier ([test-speed.md §2](test-speed.md)).
- The thread sanitizer is fine for tests, almost none of which touch Metal.
  It is not usable when running the app ([concurrency.md §10](concurrency.md)).

**Objective-C state**

- Swift's access to Objective-C state is limited: ivars are invisible, and so
  are properties of some types. Expect to move ivars into class extensions
  with properties, sometimes into headers, and expect that in some cases even
  that is not enough ([objc-state.md §1](objc-state.md)).
- How Swift reaches each ivar is decided case by case; a property can be too
  slow for some code. Raw ivar accessors use one naming scheme, `ivar_foo`
  for the ivar `_foo`, because the natural name is often taken by an accessor
  that does something else ([objc-state.md §2](objc-state.md)).

## 4. Principles

**Translate or improve, never both.** A commit that moves code to Swift
reproduces what the Objective-C did, including its bugs. A bug found while
porting is written down (section 7) and fixed later, in its own `fix`
commit with a failing test first (section 5, “Fixing a bug in the app”). Mixing the two makes a
regression impossible to attribute. The one allowed addition, a thread
assertion, is in [concurrency.md §9](concurrency.md).

**Prefer canonical Swift idioms where there is no loss of correctness.** A
port keeps the Objective-C's behavior, not its spelling. Inside a method,
write what a Swift programmer would write (`==`, optional binding, `guard`,
`for ... in`, string interpolation, Swift collections' own methods) wherever
it gives the same result for every input the code can see. Keep an
Objective-C API, a cast to a Foundation class, or an awkward construction
only where a rule in [translation-rules.md](translation-rules.md) or
[traps.md](traps.md) names a real difference in behavior that the code can
reach, and say which in a comment. The interface stays as stage one
requires (below): this is about bodies, not about selectors, class names
or types seen from Objective-C. The owner, 2026-11-25: “We should update
the rules to prefer canonical swift idioms where there's no loss of
correctness”.

**Make risky semantic changes in Objective-C, before the port.** Nullability,
the move to ARC, and replacing dynamic dispatch with direct calls each change
behavior on their own. Doing them in Objective-C gives a small diff against
unchanged surrounding code. The port that follows is then closer to a
transliteration.

**Two stages.** Stage one produces Swift that still looks like Objective-C from
outside: an `NSObject` subclass with `@objc` members, the same selectors, the
same class name, the same Foundation types and generics in what
Objective-C sees, the same integer widths. Inside, where no caller can
reach a difference, it already uses Swift's own collections and generic
types ([translation-rules.md §4 and §10](translation-rules.md); the
owner, 2026-12-31). Moving a class ported before 2026-12-31 to these
forms is an `improve` commit made while Objective-C still uses it
(decisions.md, 2026-12-31). Stage two makes it idiomatic (value types, generics,
wider integers, Swift-native Foundation types). Stage two only becomes
possible for a type when no Objective-C code uses it any more.

**Never make a claim you do not need.** Every annotation, type narrowing, or
assumption is a chance to be wrong. Make one only when a port in progress needs
it, and leave everything else in its current state.

**Enumerate with tools, not by reading.** Anything of the form "check every
parameter" or "find every caller" is done by a script whose output is complete
by construction, then reviewed. Careful reading does not scale to a header with
hundreds of methods and is not repeatable across agents.

**The safe direction is the default.** Where a claim can be wrong in a harmless
way or a harmful way, unproven cases get the harmless one.

**One implementation of each method at a time.** A method's Objective-C
version is deleted in the same commit that adds its Swift version. The app
never contains two versions of a method with a switch between them. A small
file moves in one commit. A large file moves a few methods at a time, with the
class living partly in each language until the last piece goes ([lifecycle.md §2](lifecycle.md)).

**Every commit builds, passes its unit's tests (and the whole suite
where gate step 3 says), and can be reverted alone; a commit landed from
a batch was gated as part of its batch's final tree, not alone
([orchestration.md §3](orchestration.md), “Gating reviewed units in
batches”). A unit is done only
when the closing checks have passed over it, as their ledger shows
([lifecycle.md §5](lifecycle.md)); until then it is landed, closing checks
pending.**

## 5. Commit kinds and the gate

Every migration commit is exactly one of these kinds, except the session's
document commit below. The commit message ends with a trailer naming the
unit and the kind, for example `Swift-Port: iTermFooController kind=port`.
A commit that ports more than one unit has one trailer line for each.

| Kind | What it may change | Behavior change allowed |
|---|---|---|
| `tool` | Scripts, lints, test infrastructure | None in the app |
| `dossier` | A unit's files under `units/`: added when the dossier is written, deleted when the unit closes (in the unit's last commit when there is one to carry it, such as the port). Later changes to it ride in the unit's other commits | None |
| `test` | Adds characterization tests against existing code | None |
| `annotate` | Nullability and other header claims, plus the Swift call sites the compiler then flags | None intended; see [nullability.md](nullability.md) |
| `arc` | Moves one file from manual reference counting to ARC | None intended; see [arc.md](arc.md) |
| `undynamic` | Replaces a dynamic dispatch with a direct call, in Objective-C | None |
| `extract` | Moves a block of an oversized function into its own method, verbatim, or adds a seam for one dependency ([large-code.md §2](large-code.md)); or moves a declaration that Objective-C headers still need, verbatim, out of a header that a port will delete ([interop.md](interop.md)) | None |
| `decxx` | Replaces C++ in an Objective-C++ file with C or Foundation and renames it to `.m` ([objcxx.md](objcxx.md)) | None |
| `explicit` | Makes implicit conversions in Objective-C explicit and fixes strict-warning hits that do not change behavior ([warnings.md](warnings.md)) | None; generated code should be identical |
| `port` | Adds Swift and deletes the Objective-C it replaces, in the same commit: a whole small file, or a few methods of a large one ([lifecycle.md §2](lifecycle.md)) | None |
| `fix` | Fixes one bug from `bugs/`, test first (below, “Fixing a bug in the app”) | Yes, the fix |
| `improve` | Stage two change to already-ported Swift | Only as stated in the message |

The gate runs on every commit, alone, or once over a batch of reviewed
units that were waiting together, whose commits then land one after
another (the owner, 2026-12-11; [orchestration.md §3](orchestration.md),
“Gating reviewed units in batches”):

1. `tools/build.sh` succeeds with no new warning, and none from a file the
   commit touches. Warnings are errors.
2. The targeted tests for the unit pass with the nullability sanitizer,
   `tools/run_tests.expect -nullability <tests>`, run without `-parallel`
   so failures are readable; the run ends with `Verdict: PASS` (no report
   outside `nullability-baseline.tsv`) and the test result (`CLAUDE.md`;
   the owner, 2026-12-15, decisions.md).
3. The whole suite passes, run by `tools/swift_migration/whole_suite.sh`,
   which is the whole suite with the nullability sanitizer
   (`sanitizer_tests.sh nullability --parallel`, as `tools/run_tests.expect
   -parallel -nullability` runs it), failing on a report outside the
   baseline as the closing checks do and sharing its build with the
   targeted `-nullability` runs; it has no address sanitizer, which the
   closing checks' combined run keeps. It runs under the whole-suite lock (a stall is exit 124;
   [orchestration.md §3](orchestration.md)): on a full-path unit's `port`
   commits, on the light path's commit, and on `tool`, `fix` and
   `improve` commits that change app or test code (a commit that changes
   only scripts or documents is gated by its own tests: the migration's
   reading, 2026-11-24); never on the trivial path (the owner,
   2026-11-24: “Bring it back for light and full”), and never on a
   full-path step commit (`dossier`, `test`, `annotate`, `arc`,
   `undynamic`, `extract`, `decxx`, `explicit`), whose gate is steps 1,
   2 and 4 (the owner, 2026-12-17, decisions.md): a step that breaks a
   test outside its unit is caught by the next whole suite of any gate
   or the closing checks' combined run. When a gate's whole suite fails on a
   test the commit under gate does not cause (it fails on the tree
   without that commit, and the starting baseline passed it), the step
   commit that broke it, of whichever unit, is fixed by a new commit of
   its unit, gated with the whole suite, as for a closing check failure
   ([lifecycle.md §5](lifecycle.md)), and the gate is run again. Whole suites serialize through the lock, so each
   such commit waits its turn.
4. The lints pass on the Swift the commit adds or changes:
   `tools/swift_migration/gate_lints.py --message <message>` (one
   `--message` per unit of a batch), run after step 2 in the same
   checkout, runs `swift_lints.py --staged` and `swift_ast_lints.py
   --staged`, the latter with the lane's own nullability build for its
   header maps and Swift modules. When that build is not of the tree being
   linted (it records the tree it compiled, by content), the type-aware
   lint does not run and the tool ends `Gate lints: ERROR`, since a build
   of another tree gives false findings (the night of 2026-12-28): run
   step 2 again, then the lints. Only a last line that is exactly
   `Gate lints: PASS` is a pass; findings fail the gate (`Gate lints:
   FAIL (findings)`). The command is refused without `--message`
   (`--not-a-port` for a change that is no unit's), since without it a
   port's new files are not linted as migration files. A file the
   type-aware lint still cannot compile is not a pass: the tool names it
   with the reason (`not checked: ...`) and ends `Gate lints: NOT
   CHECKED (N file(s)), no findings` (exit 3); the gate goes on, and
   the commit message says which files were not checked and why; the
   closing checks lint them after the next database refresh (the owner,
   2026-12-15: gates catch what the closing checks catch).
5. The thread sanitizer runs only in the closing checks, never per
   commit. The integer reports of step 3 are information, as in the
   closing checks. A test a fix or improve commit adds whose fault only
   the thread sanitizer can detect is run alone, once, by the
   orchestrator in that mode, to see it fail with the fix undone and
   pass with it, as its failing evidence, never a suite (below, “Fixing
   a bug in the app”, Steps 1 and 3; decisions.md, 2026-12-13); a
   nullability fault is seen in step 2's mode. The gate's build,
   targeted tests and whole suite each run in the build queue, as
   authors' builds do ([orchestration.md §3](orchestration.md), "Heavy
   jobs and the machine").
6. A commit that adds or changes a dossier passes
   `tools/swift_migration/dossier_cap.py` ([lifecycle.md §4](lifecycle.md)).
7. New files are `git add`ed; renames use `git mv`. A port's project-file
   change is made with `tools/swift_migration/pbxproj_swap.py`
   ([lifecycle.md §3](lifecycle.md)), never `tools/add_file_to_xcodeproj.rb`.

No unit runs the thread sanitizer or the `x86_64` build; authors run a
plain build, the unit's tests with `-nullability`, and
`gate_lints.py` ([orchestration.md §4](orchestration.md)). The thread
run, the `x86_64` build, the lints over every port commit after a
database refresh and the combined run once more over everything are the
closing checks, run once at the end of each session over everything
that landed ([lifecycle.md §5](lifecycle.md)), and nothing is pushed
before they pass (the owner, 2026-11-24, for the sanitizer suites, the
`x86_64` build and the lints; the whole suite once more is the
migration's, covering trivial units). Since 2026-11-26 the plain whole
suite, the nullability suite and the integer suite are one combined
run, the test plan's address sanitizer with both checks compiled in
(the owner: “Yes, please do”), and the thread suite is the other; since
2026-12-15 the gate's whole suite and its targeted tests run with the
nullability sanitizer (one build, without the address sanitizer, which
stays in the combined run) and the gate runs the lints, because
the closing checks of 2026-12-15 failed on nullability reports and lint
findings from ports whose gates ran neither (the owner approved). The `x86_64` build matters because several
hazards differ between the Intel and Apple silicon slices
([warnings.md](warnings.md)) and the native build alone lets an
Intel-only error through. Rosetta is not available on the build machine,
so nothing runs for `x86_64`: build with `ARCHS=x86_64
ONLY_ACTIVE_ARCH=NO` into a separate directory and read the ported
classes' type encodings with `otool -ov`. The build starts from nothing
each time (its products and intermediates in a directory removed first),
because `xcodebuild` prints a warning only for a file it compiles. The
encodings are read for a person: `closing_checks.py` keeps the `otool -ov`
blocks of the classes the port commits it covered name in its result
file, and nothing compares them automatically.

**Where commits go.**

- Migration commits are made directly on master. They do not go through pull
  requests: the project squashes pull requests, which would merge commits of
  different kinds into one, lose their `Swift-Port:` trailers, and break the
  rule that every commit can be reverted alone.
- History stays linear. Before pushing, fetch and rebase onto
  `origin/master`; never create a merge commit. Other checkouts push to
  master too, so fetch first and expect to rebase.
- Each commit keeps its own trailer through the rebase. If the rebase brought
  in changes to a unit's files or their dependencies, the next closing
  checks cover it.
- Agents commit locally and never push. The owner reviews each night's work
  in the morning and pushes ([workflow.md §5](workflow.md)).
- The session's document commit holds only changes that belong to no unit:
  to the documents under `docs/swift-migration/`, to the agent definitions,
  and small fixes to existing tools. It has no `Swift-Port` trailer and is
  amended while unpushed; nothing is folded into a pushed commit. A new
  tool or a Phase 0 item is its own `tool` commit, reviewed and gated. A
  unit's dossier rides in the unit's own commits (decisions.md, 2026-11-21).

Live harnesses named in `CLAUDE.md` (AI chat, attachments, Python runtime)
still apply when a unit touches those areas.

**Fixing a bug in the app.** The owner, 2026-11-27: “After that is built,
I want you to also fix bugs. Pick them in order by number. The process:
1. Write a failing test, verify it fails 2. Fix the bug 3. Verify test
passes 4. Have a subagent review the fix for correctness 5. If there are
nontrivial findings, go to step 1”; and “Normally bug fixing should be
part of the nightly job. Do bugs first, then ports.” Around his five
steps, the migration's existing rules add only this:

- **Order and parallel fixes.** Bugs are chosen from the files of
  `bugs/` in file-name order, which is by severity number and then name,
  and fixed in parallel (the owner, 2026-12-13: “You should definitely
  fix bugs in parallel. Try to pick bugs that will not touch the same
  code.”): as many authors at once as units may have (the
  orchestrator's reading: at night up to four, by day one), each in its
  own lane, on bugs whose fixes will not touch the same code. A bug
  whose fix would touch code that a fix in flight touches waits until
  that fix lands, and the next bug in order is taken meanwhile. Fixes
  that share only `docs/notes-3.7.txt` may be authored in parallel but
  are collected one after another, because `lane_clone.py collect
  --to-index` refuses a fix whose change to that file conflicts with
  another staged fix's. Each fix is still its own commit with its own
  review and gate, and reviewed fixes
  waiting together are gated as one batch, as units are
  ([orchestration.md §3](orchestration.md), “Gating reviewed units in
  batches”). The scheduled night
  session fixes the bugs in `bugs/` first and ports units
  only after them, unless `bugs/` is empty or every remaining bug is
  waiting on the owner ([orchestration.md §2](orchestration.md)). By day
  a session does what the owner asks and fixes bugs when he says so (the
  owner, 2026-11-27, asked whether the order applies by day: “Night
  only”). A bug whose fix would change a file under a reserved prefix
  ([reserved.md](reserved.md); none has been reserved since 2026-12-12), or
  that was parked
  ([workflow.md §2](workflow.md)), gets a `**Waiting on the owner:**`
  line saying why, and the next bug is taken.
- **One commit per bug**, kind `fix`, with the trailer
  `Swift-Port: <the bug file's name without .md> kind=fix`. It holds the
  test, the fix, the deletion of the bug's file, the `bugs.md` line that
  pointed to the file changed to say it was fixed (if there is one), and a
  release note when `docs/release-notes-guidelines.md` calls for one: a
  bug a user could notice in a feature that already shipped; never a
  latent bug, a Development-only crash, or a feature new in this release.
  `CLAUDE.md` requires release notes after a bug fix and reading the
  guidelines first; the Companion app's notes go in
  `Companion/docs/notes.txt`.
- **Settings.** A fix that changes what a setting does or how it is
  edited is made in both the classic settings and the new Settings
  window, which share little code, and its message says how each was
  covered (the owner, 2026-12-12: “if you change behavior it must now be
  done in both the classic settings and new settings, which share little
  code.”; [reserved.md](reserved.md) says which code belongs to which).
- **Steps 1 and 3.** The test is written first and seen failing, for the
  bug's own reason, against the unfixed code, then seen passing after the
  fix, unchanged. This holds for every test the fix adds, guard tests
  included: one the unfixed code cannot make fail is seen failing under a
  named mutation of the code it guards, or is changed or removed (the
  owner, 2026-12-13: “you should always have a failing test that is fixed
  by the change.”). When only a sanitizer can detect the fault a test
  guards, the test's comment says that only that check detects the
  fault, and its failing and passing runs are made in that mode: for a
  nil crossing a nonnull parameter, the author's own targeted run with
  `-nullability` (gate step 2), with the fix undone and then with it;
  for a data race, one targeted run of that test in the thread mode,
  which the author asks of the orchestrator, and which at night the
  orchestrator grants itself, through the build queue (the one
  exception in step 5 of the gate above). It follows the project's
  rules for tests: deterministic, nothing that depends on timing or on
  the machine. When the bug exists
  only on an architecture the session cannot run (x86_64, since Rosetta
  is not available), the owner accepted, for the fn key bug on
  2026-11-27 (“Accept the compiled code”), the compiled code of the
  faulty expression before and after the fix as the failing evidence,
  with a test that passes on both architectures and would fail on the
  affected one; any other substitute for a failing test is put to him
  first.
- **Step 4.** The reviewer is a fresh `migration-reviewer`, never the
  author, given the bug's file, the test, the diff and the logs of the
  failing and then passing runs. It checks that every test the fix adds
  was seen failing for its own reason (a test that was not is a blocking
  finding), that the fix is correct and complete for every input the
  bug's file describes and for neighbours of the same shape in the same
  function, and that nothing else changed. A neighbour counts only if a
  user could plausibly reach it with the advanced settings at their
  defaults (section 7, “Bugs in the app”).
- **Step 5.** A nontrivial finding sends the bug back to step 1, a failing
  test for what was missed, with the same author and then a new reviewer.
  Trivial findings (wording, a comment) are fixed without another round.
  The round cap and parking of [workflow.md §2](workflow.md) apply.
- **The gate** is the one a `fix` commit has (above, steps 1 to 4):
  the build with no new warning, the bug's tests with `-nullability`,
  the whole suite with `-nullability` and the lints. The thread suite and the Intel
  build stay with the closing checks.
- **A fix that changes behavior someone may rely on** (a default, an
  escape sequence's documented behavior, a saved format) is put to the
  owner first through [owner-queue.md](owner-queue.md) and not landed on
  the orchestrator's judgment (`CLAUDE.md`: “Don't change defaults
  silently”). The bug stays in `bugs/` with a line beginning
  `**Waiting on the owner:**` that says what is asked, and the next bug is
  taken.
- **A bug that is not one**, or is already fixed, has its file deleted in
  a commit that gives the reason in its message.
- **Translate or improve, never both** (section 4): a fix is never mixed
  into a port commit, and a port never fixes a bug it finds; it files it.

A commit that cannot pass the gate is not committed. Do not disable a test,
loosen a lint, or weaken an assertion to get through. Ask the owner,
unless a lint, comparison or other gate tool (not the build, not a test)
is defective ([workflow.md §2](workflow.md)). The one exception for a
failing test is a test that is flaky by the definition in
[test-speed.md §3](test-speed.md): it is disabled, recorded in `bugs.md`,
and reported to the owner.

## 6. The work at a glance

**Order.** Phase 0 builds the tooling. A pilot of
five to ten varied units then exercises the process end to end. After that:
the roughly 450 files with low fan-in; files with higher fan-in and subclass
trees, leaf-first; the widely imported foundations; the giant classes, by
extraction, in parallel once the pilot has proven the method; and hot paths
last. Details are in [plan.md](plan.md).

**A unit** is one implementation file with its header, or a small cluster
that cannot be separated. A unit on the full path goes through these steps,
described in [lifecycle.md](lifecycle.md); the light and trivial paths keep
a few of them ([lifecycle.md §3](lifecycle.md)):

1. **Claim.** The orchestrator records the unit as in progress.
2. **Dossier.** Everything about the unit that a port could break.
3. **Characterization tests** against the Objective-C, written so the same
   tests run against the port. Oversized functions go through
   [large-code.md](large-code.md) first.
4. **Objective-C preparation**, one commit per change: annotate
   ([nullability.md](nullability.md)), move to ARC ([arc.md](arc.md)),
   remove dynamic dispatch ([hidden-callers.md](hidden-callers.md)), remove
   C++ ([objcxx.md](objcxx.md)), make conversions explicit
   ([warnings.md](warnings.md)).
5. **Port**, following [translation-rules.md](translation-rules.md): a small
   file whole, a large file a few methods at a time. Runtime behavior that
   tests cannot reach is verified before the commit.
6. **Independent review**: the author and reviewer loop, with a fresh
   reviewer every round ([workflow.md](workflow.md)).
7. **Crash reports** and beta assertion failures from nightly and beta
   builds, attributed to ports when they arrive. Nothing waits for them.
8. **Close.** New traps and bugs are recorded and the claim is released.

## 7. Roles, records, and memory across agents

No agent remembers what another did. The repository is the memory.

**Derived, never stored:**

- Which files are still Objective-C, which are ARC, which are ported: from the
  tree.
- What happened to a unit and when: from commit trailers
  (`git log --grep 'Swift-Port: <unit>'`).
- What is next: from the inventory script's ordering.
- Remaining nullability debt: `grep -c null_unspecified`.

**Roles.**

- One orchestrating agent picks units, assigns lifecycle steps to subagents,
  runs the gate, and commits. Agents do not work on the migration
  independently of it, and subagents do not commit.
- Each change is made by an Opus subagent acting as author and reviewed by a
  different Opus subagent. A reviewer is never reused: every review is done
  by a fresh subagent that has seen neither the author's reasoning nor any
  earlier round ([workflow.md §1](workflow.md)).

**Recurring tasks** for the orchestrator, at a frequency the owner sets:

- Check for new crash reports from nightly and beta builds and attribute
  any that have arrived to ports as described in
  [lifecycle.md §1](lifecycle.md), step 7.
- Check beta assertion failures from those builds the same way.
- The closing checks, run by `closing_checks.py` after every night
  session and when a day session asks for them ([lifecycle.md §5](lifecycle.md)),
  which include the full suite under the thread sanitizer
  ([concurrency.md §10](concurrency.md)); their results are kept in the
  ledger, `closing_ledger.py`, outside every checkout.

**Stored in `docs/swift-migration/`, because it cannot be derived:**

- `README.md` and the topic files it lists: the process.
- `decisions.md`: dated decisions and their reasons, including every change to
  this process.
- `traps.md`: the trap catalogue. One entry per pattern: what the Objective-C
  does, what a naive port does, what to write. [translation-rules.md](translation-rules.md) is its seed. Every
  unit that finds a new trap adds it before closing.
- `bugs.md`: the migration's own ledger: defects in its tools, flaky, slow
  and disabled tests, notes about the machine and the test hosts,
  unconfirmed suspicions, findings the owner chose to leave, and code with
  no users, each with where, what, how to reproduce, and what is done
  meanwhile. An entry whose bug is in the app and has a file in `bugs/`
  keeps its heading and points to the file.
- `bugs/`: one file per bug in the app that still exists, under the rule
  below, “Bugs in the app”.
- [orchestration.md](orchestration.md) §9: the Phase 0 checklist, since the
  state of Phase 0 cannot be derived from the tree.
- `claims.md`: units in progress, with the date and a one-line state, kept by
  the orchestrator. Its purpose is to let a new orchestrator resume, not to
  arbitrate between agents. An entry with no matching commits for several
  days is stale.
- [owner-queue.md](owner-queue.md): the items that need the owner's
  attention, so that the orchestrator never waits
  ([workflow.md §3](workflow.md)).
- `hot-paths.md`: units deferred under [performance.md §2](performance.md), with the reason.
- [reserved.md](reserved.md): path prefixes whose files are not ported on
  any path, with the owner's reason and when the reservation ends;
  `qualify_unit.py` reads it.
- `reflective-sites.md`: the registry from [hidden-callers.md §2](hidden-callers.md).
- `units/<name>.md`: the dossier for a unit in progress (none on the
  trivial path). Its changes ride
  in the unit's commits; the unit's last commit deletes it, or a closing
  commit when no other commit is left to carry the deletion. The history keeps it. On the light path
  the dossier is written for the reviewer and never committed: the unit's
  one commit leaves it out.

**Bugs in the app.** The owner, 2026-11-27, on being shown that
`bugs.md` had grown to 1,600 lines of which about a dozen entries
mattered: “I want you to make a folder for bugs, and in it create one file
per bug. Don't include items that are not worth my attention. Keep it
always up to date.” The rule:

- **What goes in `bugs/`.** A real bug in the app that still exists in the
  tree and is worth the owner's attention: a crash; a memory-safety
  problem; or wrong behavior a user can see, under the next two rules (a
  latent hazard is no longer filed, by the first of them). The source is read to
  confirm the bug before its file is written.
- **What does not** (it goes to `bugs.md`, or nowhere): defects in the
  migration's own tools; flaky, slow or disabled tests; notes about the
  machine or the test hosts; suspicions nobody has shown to be real;
  anything the owner has declined to change, as `decisions.md` and
  `bugs.md` record (the app's waits with no deadline: “I wouldn't change
  it”; thread parking while the screen is locked: “leave it”); dead code
  and unused declarations; and differences from another terminal that are
  arguably intended. A difference from xterm goes in the folder once the
  owner has said it is a bug; before that, the other terminal's source is
  read, not recalled (the owner, 2026-11-27, of DCH and ECH with a wrap pending:
  “Check xterm's code”, then “File and fix to match xterm”).
- **Only what a user could plausibly hit** (the owner, 2026-12-05,
  decisions.md). A bug outside the change at hand, whether an author, a
  reviewer or the orchestrator finds it, is reported, filed or fixed only
  if a real user could plausibly hit it, and its report or file states
  that user's scenario. Latent hazards with no reachable trigger,
  hardening-only findings and bugs that need a contrived combination of
  settings or input are left out. Small real errors are still wanted:
  the port is a chance to find them, so long as it keeps moving.
- **Advanced settings are taken at their defaults** (the owner,
  2026-12-05, decisions.md). A bug or code path that needs an advanced
  setting at a value other than its default is out of scope, unless the
  app itself sets that setting: answering Yes to the scroll wheel's
  arrow key offer turns on the arrow keys setting, so a bug behind that
  setting counts. A port still carries such code over faithfully; only
  the hunt for its bugs is skipped.
- **What the retrospective log may hold.** `RLog` writes to an always-on
  log that users send to the developer, so private text in it is a bug.
  Private: file contents, commands, URLs, credentials, terminal text,
  hosts, profile names and dictionaries and other text the user typed
  (decisions.md, 2026-12-05, 2026-12-09 and 2026-12-13). Not private:
  file and folder paths, the
  user's own user name and trigger regular expressions (the owner,
  2026-12-09); an error's full text, even when it names a file or URL
  (the owner, 2026-12-05: “Keep full error text”); the descriptions of
  the objects listed in decisions.md on 2026-12-05; workgroup and role
  names. Beyond those lists,
  privacy is judged by what the logged text is, not by where the code
  lives: a setting's value is not private merely because it is a
  setting, while a setting that holds a command or other user text is
  (the owner, 2026-12-13: “Not all settings are confidential. Use
  judgment when it comes to deciding what can be logged.”). A call site
  that the source scan in `ModernTests/RetrospectiveLogPrivacyTests.swift`
  flags but that logs text judged not private carries a
  `// Not private:` comment just above it giving the reason, and the
  scan skips it.
- **The file.** Named `<severity>-<short-kebab-description>.md`, the
  severity being `1-crash`, `2-wrong-behavior` or `3-latent`, so that the
  folder sorts by severity; the names are the index, and the folder has no
  README. At most about 40 lines of plain, complete sentences that a reader
  who knows the app but not the migration can follow, with no process
  terms and no commit hashes. A bug real only on Intel, or only in
  Development builds, says so in its first lines. Sections, in this order:
  a `#` title, one sentence saying what goes wrong; `**Where:**` (file and
  function, line numbers only as “near line N”); `**What happens:**`;
  `**Why:**`; `**How to see it:**` (or “Seen by reading the code; not
  run.”); `**Suggested fix:**`; `**Found:**` (the date and how);
  `**Checked against the tree:**` (the date and what was looked at). A bug
  that waits on the owner (section 5, “Fixing a bug in the app”) has a
  line beginning `**Waiting on the owner:**`, saying what is asked or why,
  directly under the title.
- **Who records it, and when.** Whoever finds it, in the same commit as
  the work that found it: an author writes the file and stages it; a
  reviewer names the bug in its report, and the orchestrator has the
  author write the file into the same change.
- **When it goes.** The file is deleted in the commit that fixes the bug
  (section 5, “Fixing a bug in the app”), or by the orchestrator, in the
  session's document commit, as soon as a fix is seen upstream; a
  `bugs.md` entry that pointed to it then says, in one line, that the bug
  was fixed.
- **Kept current.** At the session's end, before its report, since this
  depends on the source and not on the closing checks' verdicts (which
  arrive after a night session; [lifecycle.md §5](lifecycle.md)), the
  orchestrator takes every file in
  `bugs/` whose named source file changed since the file's “Checked
  against the tree” date (`git log --since=<date> -- <source file>`),
  reads the code again, and updates the file (its location, its
  description, the date) or deletes it; the changes go in the session's
  document commit.

**The project skill** `.claude/skills/swift-migration-unit/SKILL.md`
encodes the unit lifecycle so that each orchestrator follows the same
steps and hands each subagent the same documents. It is tracked:
`.gitignore` ignores `.claude/` except `agents/` and `skills/`.

**What needs the owner.** The orchestrator does not need permission to move
to the next unit or class, or to work on the giant classes. The owner looks
at: any change to the rules in these files, anything in a hot path that
`hot-paths.md` defers,
the end of Phase 0, the move from one tier to the next, and the few other
items listed in [workflow.md §3](workflow.md). The owner also helps with
units that are parked after too many review rounds. All of these go through
[owner-queue.md](owner-queue.md). The orchestrator parks and continues; it
never blocks on the owner.

**Rules are read for their purpose.** The owner, 2026-12-12: “Read the
rules with common sense and wisdom not as a textual literalist.” Every
rule in these files is read for its evident purpose and its stated
reason, not word by word. Where a literal reading defeats the rule's
purpose or leads somewhere no one intended (a rule about framework
ancestors read as forbidding every deletion, because every class
descends from `NSObject`), the orchestrator takes the sensible reading,
acts on it and records it in `decisions.md`; it does not park a unit or
queue a question over it. A reviewer does not block on a literal reading
that the rule's reason does not support, and an author who meets one
says which reading it took in its hand-back. A question still goes to
the owner when the sensible reading is genuinely uncertain, or when its
consequence would be hard to undo (a default, a saved format, behavior
that users may rely on).
