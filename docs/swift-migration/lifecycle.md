# The lifecycle of a unit

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

## 1. The steps

A unit is one implementation file with its header, or a small cluster that
cannot be separated (a class with its private categories, or a subclass tree
small enough to move together).

A unit takes the trivial or the light path where §3 allows it, and
otherwise the full path below.

One orchestrating agent runs this lifecycle. It picks units, assigns steps to
subagents, runs the gate, and commits. Subagents do not commit on their own
([README.md §7](README.md)).

**Step 1. Claim.** The orchestrator records the unit as in progress in
`claims.md` ([README.md §7](README.md)). The record is what lets a new orchestrator pick up
where the previous one stopped.

**Step 2. Dossier.** Produce the unit's dossier. It is the input to every later
step and to the reviewer. On the full path it covers everything below
however small the unit looks, within the cap of §4 (the light path's is in
§3; the trivial path has none). A section with nothing in it is one line
saying so, and how that was established. It lists:

- Public and private API, with the census output for every selector.
- The runtime snapshot of each class in the unit ([phase0.md §9](phase0.md)).
- Every xib that names a class in the unit, as a custom class or as File's
  Owner, with its outlets, actions, bindings and runtime attributes; and every
  First Responder action the unit implements ([hidden-callers.md §4](hidden-callers.md)).
- Every reflective site in the unit, and every reflective site elsewhere that
  can reach the unit ([hidden-callers.md §2](hidden-callers.md)).
- The strict-set warning report for the unit's files ([warnings.md](warnings.md)).
- Superclass, subclasses (Objective-C and Swift), categories, protocols,
  including protocols whose methods the class implements without declaring
  conformance.
- Every stored-state surface: `NSCoding`, arrangement dictionaries, user
  defaults keys, files.
- Threads and queues each method runs on, and every lock: the concurrency
  table described in [concurrency.md §10](concurrency.md).
- The ownership graph: what holds this object strongly, what it holds strongly,
  every delegate and back-pointer, every block that captures `self`.
- Every place the code depends on messaging `nil`, with what the zero result
  then causes.
- Every implicit integer or floating-point conversion, and whether overflow or
  truncation can occur with real inputs.
- The arithmetic table from [translation-rules.md §1](translation-rules.md): one row per site that uses an
  arithmetic helper or a wrapping operator, with the reason. Sites written with the plain operator are not
  listed.
- Every implicit assumption that would make a good assertion.
- Each unsafe construct the port keeps (a pointer, a C array, a C library
  call), with what forces it (a boundary or a measurement)
  ([translation-rules.md §9](translation-rules.md)).
- Hot-path status, by the test in [hot-paths.md](hot-paths.md), “What
  counts as a hot path”: is any method called per character, per cell or
  per token, or does it do real work once per visible or changed line of
  a refresh? If yes, say so with the evidence; the orchestrator decides
  whether the unit is deferred. A simple method reached once per line (a
  lookup, a getter, a small loop) is not hot: the commit message gives a
  before-and-after timing of the per-line call. A method called once per
  refresh (per frame) is not hot by itself; the dossier then shows that
  the port's added cost per refresh is at most about 10 microseconds, by
  reasoning from the code for trivial work or by a measurement when in
  doubt.
- Dependencies that are not yet annotated (the on-demand list for [nullability.md](nullability.md)).
- For a class declared as a lightweight generic, every use of it with type
  arguments, in Objective-C and Swift, and whether each Swift use's
  instance crosses to or from Objective-C. Under
  [translation-rules.md §10](translation-rules.md) the port keeps each
  Objective-C use's arguments with the macro, a Swift use of the `@objc`
  wrapper with the marker, and a Swift use of the core with its real type
  arguments, which need no marker.
- How runtime behavior will be verified where tests cannot reach it (see
  "Verifying runtime behavior" below).

**Step 3. Characterization tests** (`test` commits). If a function in the
unit is too large or too entangled to test or to port as it stands, follow
[large-code.md §2](large-code.md) before continuing. Written in Swift against
the `@objc` interface, so the same tests run unchanged against the port. An
Objective-C test declares the class locally with its own `@interface` and
never imports the unit's header: the port deletes the header, and
`ModernTests` cannot import `iTerm2SharedARC-Swift.h`. Cover
normal behavior, the nil-argument cases found in the dossier, boundary integer
values, and round trips of stored state. Tests must be deterministic and must
not depend on timing. Each test is seen failing under a mutation of the
code it covers, with all of the unit's mutations in one build behind a
switch read at run time, run by `tools/swift_migration/mutation_run.py`
(§3, the light path's mutation bullet).

**Step 4. Objective-C preparation**, each in its own commit and each passing
the gate, which for these step commits, as for `test`, has no whole suite
([README.md §5](README.md), step 3):

- `annotate`: nullability for the unit's own header and for the members of
  other headers that the unit uses ([nullability.md](nullability.md)).
- `arc`: move to ARC if the file is in the non-ARC target ([arc.md](arc.md)).
- `undynamic`: replace `performSelector` and friends with direct calls where
  the target is statically known ([hidden-callers.md](hidden-callers.md)).
- `explicit`: resolve the strict-set warnings for the unit's files, making
  every implicit conversion explicit ([warnings.md](warnings.md)).
- Convert plain C enums to `NS_ENUM` or `NS_OPTIONS`, and function-like macros
  the port will need into `static inline` functions or leave them in a C header
  with a Swift-callable wrapper.

**Step 5. Port** (`port` commits). Follow [translation-rules.md](translation-rules.md). A small file is ported
whole: the Swift class keeps the Objective-C name with `@objc(Name)`, the
Objective-C `.h` and `.m` are deleted in the same commit, and Objective-C
files that imported the header now import `iTerm2SharedARC-Swift.h` in their
`.m` and use `@class` in their `.h`. The project file is edited as in §3.
A lightweight generic class is ported as a generic Swift core under an
`@objc` wrapper, except in the cases of
[translation-rules.md §10](translation-rules.md), “Exceptions”, which the
commit message records, keeps every user's type arguments, and is listed
in stage-two.md, as that section says, on every path; a port that drops one fails the gate's lints.
A large file is ported incrementally
over many commits (section 2). Steps 6 and 7 apply to each port commit.

**Methods Swift cannot carry** (the owner, 2026-12-19;
[phase0.md §9](phase0.md), “Methods a port drops”). A port whose Swift
class has no `deinit` drops the Objective-C `-dealloc`, and a port always
drops `+initialize` and `+load` (the trivial path excludes all three and
the light path the last two, so there this concerns only a light unit's
`-dealloc`, and a full unit's port or flip). The author writes one line per dropped
method in the commit message, in a paragraph of their own before the
paragraph of the `Swift-Port` trailer, saying where
its work went: `Swift-Port-Dropped: -[Class dealloc]: nothing left to do`
for a `-dealloc` that only released, and `Swift-Port-Dropped: +[Class
initialize]: <replacement>` or `+[Class load]: <replacement>` naming what
now does the work (a lazy `static let`, an explicit call at startup). It
runs `compare_runtime_snapshots.sh --message <its message file>`, which
turns exactly those drops into check items, and `gate_lints.py`, which
checks their form. A `-dealloc` that does more than release keeps its
work in a `deinit` (section 3, 4c) and is not dropped. The reviewer
verifies each line against the deleted Objective-C, and an unverified or
wrong one is blocking: for `-dealloc`, that everything it did besides
releasing is done elsewhere or no longer needed, naming each observer
removed, timer invalidated, piece of C memory freed and delegate or data
source cleared; for `+initialize` and `+load`, that the replacement does
all of the old method's work and runs no later than the first use the old
method prepared for, and for `+load` also that nothing depended on it
running before `main` (a registration another class's `+load`, a
framework or the first event reads).

**Verifying runtime behavior.** Tests cannot reach everything: the responder
chain with real focus, menu validation, nib loading with the real owner,
drawing, and behavior that depends on the whole app running. Before a port
commit is made, the changed code is exercised by the lightest check that
actually reaches it:

1. **A test**, where the behavior can be reached from the test host. Always
   preferred.
2. **A temporary change to the app** that exercises the code or an assertion:
   a debug menu item or launch argument that calls the ported method, or a
   beta assertion forced to run, in a build that is never committed. The
   dossier records what was changed, what was run, and what was observed.
3. **Hands-on QA on a test VM**, following `docs/vm-qa.md`, only when the
   orchestrator has a genuine concern that the tests do not cover what the
   user would see ([orchestration.md §3](orchestration.md), step 8). Such
   a concern is most likely for units with First Responder actions, units
   with many xib outlets or actions, window and tab lifecycle, drag and
   drop, and anything where focus, timing, or the interplay of several
   windows matters, but those cases do not require it: the orchestrator
   decides from the test coverage. The VM is VM2, which is permanently
   assigned to the migration (the owner, 2026-12-10; it was vm1 before)
   and is used without asking which VM to use; by day, if it is not
   running, the orchestrator asks the owner to start it
   ([workflow.md §3](workflow.md)); a night reaches it through
   `tools/vm/qa.sh` with VM2's own key, and when VM2 is not running does
   as orchestration.md §3, step 8 says. The dossier records the actions
   taken, with screenshots.

Agents do not drive the owner's computer. The plan for this check is part of
the dossier and is reviewed with it.

**Step 6. Independent review.** Every commit, of every kind, goes through the
author and reviewer loop in [workflow.md §1](workflow.md): an author subagent
does the work, a fresh reviewer subagent produces findings, the author
addresses them with tests, and a new reviewer looks again, until a review has
no blocking findings.

For a port, each reviewer receives, from the orchestrator, the dossier, the
deleted Objective-C, the new Swift, and the trap catalogue. It does not
receive the porter's reasoning or anything from earlier rounds. Its
instruction is to find a behavioral difference, not to confirm equivalence.
It walks each method side by side and reports every difference with an input
that shows it. It also verifies that every procedure that applies to the
commit was followed, and checks every unsafe marker and every pointer, C
array and C library call in the port against
[translation-rules.md §9](translation-rules.md): one that nothing forces
(no boundary, and for `SWIFT-MIGRATION-UNSAFE(hot)` no measurement) is a
blocking finding. Likewise it checks every Foundation collection in the
new Swift (`NSMutableSet`, `NSMutableDictionary`, `NSMutableArray` and
their immutable forms, as storage, a local or a member Objective-C does
not see) against [translation-rules.md §4](translation-rules.md), “Swift
collections unless a caller can reach a difference”: one that no
reachable difference forces, or whose comment names none, is a blocking
finding. It verifies each `Swift-Port-Dropped` line as step 5,
“Methods Swift cannot carry”, says. The port is not committed until a
review produces no blocking findings.

**Step 7. Crash reports.** The port ships in nightly builds once the owner
pushes it. Nothing waits for that: units that depend on the port may be
ported as soon as it is committed. There is no soak in nightly builds,
because bug reports from nightly users are rare and a soak would tell
little. This puts more of the weight on the tests and the review in steps 3
to 6.

A report is traced to a port through crash reports, which are acted on when
they arrive ([README.md §7](README.md)). A crash in a file that has `Swift-Port:` trailers
is attributed by line: `git blame` on the crashing line, at the build's
commit, shows whether the line came from a migration commit, and the trailer
names the unit and kind. A crash attributed to a port is recorded as its own file in `bugs/`
([README.md §7](README.md), “Bugs in the app”),
and dependents of that unit are not ported until it is understood. Failures
of beta assertions ([assertions.md](assertions.md)) from nightly builds are checked the same way;
they are the main signal that an arithmetic site overflowed, a conversion
changed a value or clamped, or an assumption was wrong.

Reverting a port after dependents have been ported on top of it is decided
case by case with the owner.

**Step 8. Close.** New traps discovered go into the trap catalogue. Bugs found
go into the bug ledger. The dossier is deleted in the unit's last commit
when there is one to carry it, such as the port, and otherwise in a closing
commit; the claim is released.

## 2. Porting a large file incrementally

Deleting a file and adding its replacement in one commit works for a file with
a handful of methods. It does not work for a file with hundreds: the commit
could not be reviewed, tested in pieces, or reverted without losing
everything. Large files move a few methods at a time.

**Mechanism.** The class stays declared in Objective-C. A Swift file adds an
`extension` of that class. Each port commit moves a small group of methods:
the Swift versions are added to the extension as `@objc` members with the
identical selectors, and the Objective-C versions are deleted from the `.m` in
the same commit. Callers do not change, in either language. The codebase
already works this way (`PTYSession` has 26 Swift extensions).

A test on a toy class confirmed the properties this depends on: a method moved
to a Swift extension is called correctly from the remaining Objective-C,
including through a macro; the runtime's method list for the class is
unchanged; and an extension can override an inherited method. The pilot must
confirm these on a real class.

**Before the first move:**

- The file is under ARC ([arc.md](arc.md)).
- The state the methods use is reachable from Swift. A Swift extension cannot
  see Objective-C ivars at all and cannot add stored properties, and many
  properties are unusable too. [objc-state.md §1](objc-state.md) covers the limits and the remedies
  in detail; it decides which methods can move and in what order. Each remedy
  is its own preparation commit.
- Private methods that Swift will call while they are still Objective-C are
  declared in the private header.

**Choosing what to move.** Work from the leaves inward: methods that call few
other methods of the class first, so that each moved group depends mostly on
code that is already Swift or is declared in a header. Keep each group
cohesive (a feature, a `#pragma mark` section) so it has natural tests.

**What cannot move until the end:**

- Stored state, `init` methods that assign it, and `dealloc`.
- `+load` and `+initialize`.
- Methods that depend on constructs Swift lacks, until those are removed in a
  preparation commit: function-like macros, `@try`, `goto`, C++ in a `.mm`.

**The duplicate-selector hazard.** If a method exists in both the Objective-C
`@implementation` and the Swift extension, nothing fails to compile or link,
and which one runs is not defined. The same happens when a property is
declared in the class interface and its accessor is written only in a
category: the compiler synthesizes a second accessor in the main
`@implementation`. `PTYTask` had this until it was fixed on 2026-11-19. The
runtime snapshot tool ([phase0.md §9](phase0.md)) reports any selector that
appears twice in a class's method list, and the gate fails on it.

**Each move is a full port commit.** It has the dossier entries for the moved
methods, characterization tests, the runtime snapshot comparison, the
interface checks, independent review, and the gate. The dossier for a large
file is built up section by section as the work proceeds, not all at once.

**The flip.** When the `@implementation` holds only state, initializers and
`dealloc`, one last commit moves the class declaration itself to Swift:
`@objc(Name) class Name: Superclass` with stored properties, and the header is
deleted. The extensions written along the way become extensions of a Swift
class and need no change. Until the flip the class is still an Objective-C
class, so Objective-C subclasses and categories keep working; the ordering
constraints in [interop.md](interop.md) apply only at the flip.

**Size.** A port commit that translates one function of more than about 150
lines, or moves far more code than a reviewer can compare side by side, is
handled as in [large-code.md §2](large-code.md).

## 3. Which path: trivial, light or full

Tried first on the second pilot unit, `iTermColorSuggester` ("(pilot 2)"
below). **Further units may start** (the owner, 2026-11-22: decisions.md);
nights work under the ordinary usage rule ([workflow.md §4](workflow.md)).
The trivial path's 50-line limit and what always forces the full path,
the dossier caps (§4), the closing reserve (§5; 75 minutes then, 120
since 2026-12-10), batches
smallest first with no limit but the clock, and the Apple event
comparison by day for sdef-named units were chosen by the migration and
confirmed by the owner on 2026-11-24 (“keep them as is”).

**Which path.** `tools/swift_migration/qualify_unit.py UNIT` prints the
path ([phase0.md §12](phase0.md)); UNIT is a class, or `Class(Category)`
for a category file. It needs only the repository and a current code
database (`tools/swift_migration/codedb/refresh.sh --status` says
whether it is current), or one behind only by commits that leave the
unit alone, which `qualify_unit.py --db-base COMMIT UNIT` checks (any
exit other than 0, 1 or 15 is no answer; decisions.md, 2026-12-09); for when units are qualified and briefed, follow
orchestration.md §1, step 4: `refresh.sh --status` first. An author never
refreshes the database; before it runs `qualify_unit.py` or a database
query, it runs `refresh.sh --root <the checkout holding the database>
--status` and waits while that says `running`. Each condition prints PASS, FAIL, MANUAL
or REQUIRES with its evidence; a MANUAL is one the tool cannot decide, and a
REQUIRES names a check the port carries (below). A MANUAL can carry a
requirement too, and the path line lists every condition that does. A unit with a
file its port would move under a prefix in [reserved.md](reserved.md) is not
ported on any path: the tool prints `Path: reserved` and exits 15 whatever
its conditions say.

- **Trivial** when the trivial conditions T1 to T10 all PASS. Only the tool
  decides: a MANUAL is never settled by reading for this path. In short:
  the method and function bodies total at most 50 lines (counted from
  Clang's AST, brace to brace); no instance variable, property with
  storage, or static that is not const; no lock, queue, thread API or
  timer (a stack trace and a main-thread check are not thread use, here as
  on the light path, decisions.md 2026-12-17, while `dispatch_once` still
  stops this path); compiled with ARC, or nothing in the file that ARC changes or
  rejects (then the port is also the move to ARC and no `arc` commit comes
  first); no Core Foundation ownership, even under ARC (a CF or CG
  `...Ref` returned retained, a Retain, Release or Create Rule call, a
  `__bridge_transfer` or `__bridge_retained` cast); no C++, C pointer or C
  array (a borrowed `...Ref` that only passes through, such as a
  `CGContextRef` handed to drawing calls, is allowed); no `+load`, `+initialize`,
  associated object, swizzling or `-dealloc`; each implementation file
  compiled in one target, and that target with a Swift bridging header (T9:
  a file of `iTerm2Shared` counts as one of `iTerm2SharedARC`, where it
  moves first; a second target, such as `pidinfo`, makes the Swift
  `public` and needs conditional imports, and a target with no bridging
  header cannot see the project's Objective-C from Swift);
  and no Objective-C file under a prefix in [reserved.md](reserved.md)
  that reads the unit's header, directly or through another header, and
  uses something the header declares: one of its methods, its class, one
  of its macros or one of its C functions (T10). When the port deletes the
  header, such a file has to gain an import of the generated Swift header,
  and possibly more for a macro or a C function; that edit to a reserved
  file is the surprise T10 reports. A file that reads the header without
  using anything in it needs at most an import line removed, which
  reserved.md allows. The code database records every file each compiled
  file reads, so an import through another header is seen. It records no
  references to protocols, typedefs, enums or extern constants, so T10
  does not see a reserved file that uses only those. The owner approved
  both on 2026-12-08 (proposal R8,
  decisions.md), after `NSString(CommonAdditions)` printed trivial and
  met each in its port. Being named in the sdef, a
  xib, a selector string or the registry does not stop a trivial unit; the
  trivial path's runtime evidence covers it instead. Whatever its size, a
  unit takes the full path when it is a hot path, writes anything (user
  defaults, a profile, an arrangement, a file, Core Data), is archived, or
  has an Objective-C subclass. A read of stored data, or a key used with
  no write, stops the trivial path (T8) but not the light one; sending a
  selector that only names arrangements stores nothing on either path
  (decisions.md, 2026-12-17).
- **Light** when it is not trivial and every light condition below holds
  (each MANUAL settled by an agent's reading, the owner, 2026-11-21: in the
  dossier, quoting the tool's evidence line, what was read and the
  conclusion; the reviewer checks each. A MANUAL that reading does not
  clearly settle in the unit's favour counts as a FAIL, and a FAIL is never
  overridden). The callers' thread, which no tool decides, is answered by
  the orchestrator from the call sites and recorded with
  `--callers-thread` (printed as RECORDED). Each REQUIRES is met as the
  requirements below say. A category unit is never light:
  the light conditions are written for a class.
- **Full** otherwise.

The light conditions (each is judged for every class the unit's files
implement, since a port moves them all):

- The unit's implementation is 500 lines or fewer. (Pilot 2 was chosen
  from files of 150 lines or fewer; nothing larger has been tried.)
- Ten or fewer files outside the unit use it (code database, `sends` and
  `swiftimports`). The bridging header and the unit's own tests do not
  count.
- No class in it is archived, named in a key-value coding or observing
  site, or the class of a Core Data entity.
- It has no C++, no `+load` or `+initialize`, no atomic property, no
  associated object, no swizzling.
- No instance variable of it is accessed from outside the unit (an
  `@public` ivar used through `->`): Swift cannot express a public ivar.
- It takes no lock, uses no dispatch queue and no thread API, and every
  caller is on one known thread. A stack trace, a main-thread check and
  `dispatch_once` are not thread use. A class whose state is written once before
  the object is handed to anyone else (in its initializer, or by its owner
  before publication) and only read afterward also meets this, whatever
  threads read it. One serial dispatch queue is not one known thread: such a
  unit takes the full path. Two cases meet the condition all the same: an
  instance touched by only one serial context for its whole life, with
  none shared and no static state; and a unit holding no mutable state of
  its own whose every call its caller's lock serializes. Each is shown in
  the dossier and checked by the reviewer (decisions.md, 2026-12-14).
- It is not on the hot-path list ([performance.md §2](performance.md)).
- It writes nothing to user defaults, a profile, an arrangement or a file
  (a key used with no write is read and settled like a MANUAL).
- It has no Objective-C subclass outside the unit and sends nothing to
  Core Data (what the trivial path's T8 forces, whatever the size).
- It has no Core Foundation ownership (T4), and, when it is not compiled
  with ARC, its manual memory management is plain: retain, release,
  autorelease, `[super dealloc]`, results of the alloc, copy,
  mutableCopy and new families, block literals, and retained or copied
  instance variables released in `-dealloc` (9; the owner, 2026-12-19).
  Anything more takes the full path, whose `arc` commit comes before the
  port ([arc.md](arc.md)): Core Foundation ownership (`CFRetain`,
  `CFRelease`, `CFAutorelease`, `CFBridgingRetain`, `CFBridgingRelease`,
  `__bridge_retained`, `__bridge_transfer`, a Create or Copy result); a
  synthesized readwrite object property that does not retain (`assign`,
  `unsafe_unretained`, or no ownership attribute; any other property is
  judged through the instance variable behind it), an
  `__unsafe_unretained` instance variable, or an object instance variable
  written without a retain and never released in a class that retains
  another; `NSAutoreleasePool` or `drain`; `retainCount`; `dealloc` sent
  to anything but `super`; an override of `-retain` or `-release`; a
  `-dealloc` that does more than release (4c's evidence); an associated
  object; `Block_copy` or `Block_release`. An `@autoreleasepool`, a
  `__block` object variable, `[self retain]`, a delegate, data source or
  target cleared by hand, a cast between C and Objective-C pointers, and
  an instance variable whose owner the code does not show are MANUAL,
  read like any other. Such an instance variable settles in the unit's
  favour only when this class in fact owns its object, by a route the
  tool did not see (a helper that returns a retained object); one found
  unretained, deliberately or because another object keeps it alive,
  sends the unit to the full path. A unit with nothing that ARC changes
  and no object instance variable passes 9, whatever it notes for
  reading, unless one of the signals above sends it to the full path.

**Requirements in place of conditions** (decisions.md, 2026-12-17). These
no longer send a unit to the full path; `qualify_unit.py` prints each as
REQUIRES with its evidence (or as MANUAL when the same condition also has
something to read, with the requirement as its first evidence line), and
lists them on the path line. The author
meets each and settles it in the dossier, and the reviewer verifies each;
a missing one is blocking. They are the trivial path's evidence for the
same names (runtime snapshot, a test through each door) made explicit:

- Named in a xib or storyboard of this project (3a): `@objc(Name)`, and a
  nib-loading test of each file: the object is of the class, every outlet
  the file lists is non-nil, every action target responds to its action.
  A file under another project is still MANUAL.
- Named in the sdef or a property list (3b): `@objc(Name)` and a test
  through each entry (and the Apple event comparison below).
- Named in the reflective-site registry or holding a reflective site (3d),
  or a census hit on a selector no other class has (3f: a selector
  reference, a selector by name, key-value coding, the registry,
  Interface Builder or scripting):
  `@objc(Name)`, one test through each door named, and a test of the
  `-description` text where the unit converts its own name. A registry
  entry classified NOT-REFLECTIVE, and a text match in a resource file,
  are not evidence.
- A `-dealloc` that does more than release (4c): a `deinit` doing the same
  non-release work, and a lifetime witness test of each side effect
  ([lifetimes.md](lifetimes.md)). A send inside a log macro is not work.
- `dispatch_once` (5b): a `static let`.
- A read of user defaults, a preference or a file (7): the same key
  constants, and a test that sets each value and observes the read.
- Not compiled with ARC, with plain manual memory management (9; the
  owner, 2026-12-19: “Yeah, fold it into the port. I've never run into
  trouble with an arc move.”): the port is the move to ARC, and there is
  no separate `arc` commit on the light path. The dossier states the
  ownership of every instance variable and property (strong, weak or
  copy; one found unretained sends the unit to the full path), every
  retain, release and autorelease the old file had, and every inner
  pointer kept from an autoreleased object (`UTF8String`, `bytes` and the
  like; [arc.md](arc.md) step 6), and the reviewer verifies each against
  the deleted Objective-C; each instance variable the old code deliberately released
  early or kept alive past a callback gets a test of that lifetime
  ([lifetimes.md](lifetimes.md)).

A unit whose author or reviewer finds, at any point, something its path's
conditions were meant to exclude moves to a heavier path (trivial to light
if it meets the light conditions, otherwise to full), and the reason is
added to these conditions.

Translate-or-improve, the trap catalogue, the nullability rules of the
light path below ([nullability.md §6](nullability.md)) and the
project-file tool apply to every path unchanged.

**A unit named in `iTerm2.sdef`**, on any path, also gets an Apple event
comparison before and after the port: `osascript` sends the unit's
commands and property reads to the build under test addressed by its
full path (`tell application "/full/path/to/Build/Development/iTerm2.app"`;
the owner, 2026-11-24: “You can safely run applescript locally by saying
`tell "/full/path/to/build/i/want/to/test"`”), launched with `-suite
<last path component of the lane>`, and the outputs are compared with
identifiers masked. Afterwards the app and its session daemons (iTermServer
under `~/Library/Application Support/<suite>/`) are stopped by pid,
identified by the build path and the suite, never by name. The night
session may not run `osascript`, so at night such a unit stays *landed,
closing checks pending* with the note "AppleScript comparison owed", and
the orchestrator runs the comparison by day before the unit is called
done. The first, for `iTermApplication+Scripting` on 2026-11-24 by hand,
sent 16 commands and got identical answers before and after. A claim
that a scripting term has no implementation is checked the same way,
with `osascript` against a build addressed by its full path, because
Cocoa scripting can handle a key without any code in the app, and it is
the term's cocoa key in the dictionary, not the term, that decides what
is called (learned 2026-11-27 from `bugs/`'s AppleScript dictionary bug).

### The trivial path

1. **Claim** it in `claims.md` with the path `trivial`.
2. **No dossier.** The commit message carries short unit notes instead:
   what the unit is; the `qualify_unit.py` path line and body-line count;
   each reflective entry (from the entry-point census, `entry_points.py`,
   for the unit's class and selectors: a key, a selector string, a
   scripting specifier, a xib) with the test that covers it; the runtime
   snapshot result; the number of characterization tests seen passing
   against the Objective-C before the port, and how each was seen
   failing; a bridging probe for each parameter or result whose type
   changes meaning across the bridge (for example `NSString *` to
   `String?`; traps.md); for a thread assertion, which case of
   [concurrency.md §9](concurrency.md) applies; each unsafe construct
   that remains, with what forces it
   ([translation-rules.md §9](translation-rules.md)); anything
   surprising.
3. **One author, one lane, one `port` commit** holding the tests and the
   port together. Tests first still holds inside the lane: the author
   writes the characterization tests (§1, step 3), one per reflective
   entry going through the door the system uses (key-value coding, a
   selector built from a string, an object specifier), runs them against
   the Objective-C and sees them pass, then breaks each method's body
   once by hand behind a scratch switch read at run time (the light
   path's mutation bullet, below), and runs `mutation_run.py` once, which
   builds once and sees every test fail with the breaks switched on, one
   run per break, without rebuilding; then it reverts (one broken body
   per method, not one build per test or per kind of breakage). A body is
   broken by returning a wrong value, never by crashing, and each test's
   failure is checked to be its own method's wrong result (the tool's
   `--expect` pairing). It takes the runtime
   snapshot of each class (`runtime_snapshot.sh`), ports, runs the same
   tests, and takes the snapshot again: `compare_runtime_snapshots.sh`
   passes (a system class's own duplicates, identical in both snapshots,
   are listed as ignored and do not stop it: “Yes, of course”, the owner,
   2026-11-25, to “may the comparison ignore a duplicate that is present
   identically in both snapshots and isn't in the unit's own code?”; see
   [phase0.md §9](phase0.md)), a class that stays in Objective-C (a category's class) has
   identical snapshots, and each CHECK AGAINST THE SOURCE line is answered
   in the unit notes. The bridging-header line the tests need against the
   Objective-C is added in the lane and removed by the port, so the commit
   has none. The project file is swapped as below. Its test runs use
   `tools/run_tests.expect -nullability` ([README.md §5](README.md),
   gate step 2), and after the last of them it runs
   `tools/swift_migration/gate_lints.py --message <its message file>`
   (gate step 4; under a minute) and fixes what it finds; nothing else. The migration
   expects (its own figures, not a hard rule, after an author took 38
   minutes for a three-line method on 2026-11-25) about 15 to 20 minutes of authoring
   and 5 to 10 of review for a trivial unit, mostly builds; an author past
   30 minutes says why in its report.
4. **One review** by a fresh reviewer, reading the author's lane, given the diff, the deleted
   Objective-C, the new Swift, the qualifying output, the snapshot
   comparison, `traps.md` and `translation-rules.md`. Since the trivial
   path has no callers'-thread condition, the reviewer compares every
   block's captures (strong, weak, `self`) and every observer or
   notification registration and removal with the Objective-C, and checks
   every unsafe marker, pointer and C library call against
   [translation-rules.md §9](translation-rules.md) and every Foundation
   collection in the new Swift against
   [translation-rules.md §4](translation-rules.md) (one that nothing
   forces is blocking, as in §1, step 6). It does not
   rebuild or rerun tests unless something looks wrong; the gate runs
   them. Another round, with another fresh reviewer, only if a blocking
   finding stood.
5. **The gate** per unit: the build and the unit's targeted tests
   ([README.md §5](README.md)). No whole suite (the owner, 2026-11-24,
   brought it back for light and full only), sanitizer run, `x86_64`
   build or lint per unit: those are the closing checks (§5).
6. **Commit**, then the unit is *landed, closing checks pending* until the
   closing checks pass over it.

Several trivial units may be done in one session, each its own commit
with its own review, under one set of closing checks
([orchestration.md §2](orchestration.md)). At night, up to four units
with no dependency on each other are authored at once in separate
lanes, and each that lands or is parked is replaced by the next (the
owner, 2026-11-24: “allow it”, and 2026-12-09, as an instruction; the
bound is the migration's, four since 2026-12-15); by day one at a time. Commits land one at a time,
each gated on the tree it lands on, except that reviewed units waiting
together are gated as one batch, whose last commit is
the one that lands on the tree gated ([orchestration.md §3](orchestration.md),
"Gating reviewed units in batches").

Before a batch is briefed, follow [orchestration.md §1](orchestration.md),
step 4: `refresh.sh --status` first. The check costs seconds; units
qualified on a stale database can cost a session.

### The light path

**What it keeps.**

- The claim, and characterization tests written and seen passing against the Objective-C
  before the port, and unchanged after it (§1, step 3).
- The whole-class port in one commit, a translation.
- The runtime snapshot comparison before and after, with the message's
  `Swift-Port-Dropped` lines for a dropped `-dealloc` (§1, step 5,
  “Methods Swift cannot carry”), and the comparison of
  the generated Objective-C declaration with the old header.
- A probe of each bridging boundary whose parameter type changes meaning
  (for example `NSString *` to `String?`), with any difference declared in
  the commit message (traps.md).
- One fresh reviewer, for the tests and the port together.
- A build with no new warning, the targeted tests with `-nullability`,
  the lints, and the whole suite with `-nullability` on the unit's
  commit ([README.md §5](README.md), steps 1 to 4). No thread or address
  sanitizer runs for the unit; those verdicts, and its integer
  information, come from the closing checks' runs (§5).

**What it drops or defers.**

- The dossier is one file of at most 60 lines (§4): what the unit is, who
  uses it, the output of the qualifying checks (generated by script), the
  planned Swift declaration, the test list, each unsafe construct that
  remains with what forces it
  ([translation-rules.md §9](translation-rules.md)), and open questions. There is
  no evidence file. It is written for the reviewer and never committed.
- No separate `annotate` commit: the header is deleted by the port, so its
  nullability is stated once, in the Swift. While the tests are run
  against the Objective-C, the header is added to the bridging header in
  the author's lane only; the port removes the line, so the commit never
  holds it (pilot 2).
- One commit holding the tests and the port, as on the trivial path (the
  owner squashed the test commit of the first light unit into its port;
  decisions.md, 2026-11-27). Several qualifying units with no
  dependency on each other may run at once in separate lanes (at night at
  most four, by day one at a time: [orchestration.md §2](orchestration.md)).
  The author keeps the tests' run against the Objective-C as evidence for
  the reviewer (its log and, if the reviewer needs it, a patch of that
  state under `tmp/`).
- A parameter or result the header called nonnull, or did not annotate,
  may be declared optional in the Swift when the Objective-C tolerated nil
  there; that is the safe direction, and the commit message says so. A
  nonnull claim the header did not make needs the full path's `annotate`
  evidence ([nullability.md §6](nullability.md); pilot 2).
- Per unit, the tests run with the nullability sanitizer and the gate
  runs the lints on the change (`gate_lints.py`; [README.md §5](README.md),
  steps 2 to 4, since 2026-12-15). No thread or address sanitizer run,
  no integer verdict and no `x86_64` build per unit: the closing checks
  (§5) cover them, and lint every port commit again after the database
  refresh.
- Mutation to prove each test can fail covers the behaviors the dossier
  lists, by script, not exhaustively. On every path, all of a unit's
  mutations are compiled into one build behind a scratch switch read at
  run time (for example an environment variable naming the active
  mutation, set as `TEST_RUNNER_<NAME>` so that xcodebuild passes it to
  the test host), and the tests are then run once per mutation without
  rebuilding, by `tools/swift_migration/mutation_run.py` (its header is
  the manual) in one build queue job: it builds once, runs the tests
  with the switch off and then once per mutation with `xcodebuild
  test-without-building`, and writes a record under the lane's `tmp/`
  of which tests fail under each mutation and with what message, ending
  in a verdict line (`Mutation run: PASS`); the author gives it the
  pairing of each test with its own method's mutation (`--expect`).
  Authors no longer write their own drivers (decisions.md, 2026-12-28).
  Only a mutation that cannot be switched at run time (a change to a
  declaration) gets a build of its own, outside the tool, which lists
  each test it names as declaration-only apart (`--declaration-only`)
  (decisions.md, 2026-12-14 and 2026-12-17: approved by the owner on
  2026-12-16, after one build of about 3 minutes per mutation kept the
  build queue full on the night of 2026-12-16). The run counts when every
  test passes with the switch off in the same build, each mutation
  returns a wrong value and cannot crash (the tool fails a run whose test
  host crashed, exited or timed out), and the record shows each test
  failing for its own method's mutation (a pass without the pairing says
  `no --expect pairing`, and a mutation that makes no test fail fails the
  run); the author's hand-back gives the record's path and verdict line,
  and the reviewer reads the record. The switch is never staged and is
  gone before hand-back, and the author then runs its `-nullability`
  tests again, since the mutation run left that build compiled from the
  mutated source.

**The project file.** `tools/swift_migration/pbxproj_swap.py` replaces a
`.m` and `.h` with a `.swift` and refuses anything it cannot match exactly.
A unit whose `.m` is compiled in the target without ARC
(`iTerm2Shared`) on the trivial or light path, where the port is the
move to ARC, runs the tool's move mode (`--m <the .m> --from-target
iTerm2Shared --to-target iTerm2SharedARC`) and then its swap in the same
change, and reports both commands in the order it ran them
(`batch_gate.py` takes `--swap` once per run); the full path keeps the
move in its own `arc` commit (traps.md, “A non-ARC file cannot take a
Swift replacement in its own target”).
A port that keeps its `.m` (the `.m` still holds code that cannot move)
adds its new `.swift` beside it with `--m <the .m> --add-swift <the
.swift>`, naming the target with `--target` when the `.m`'s own target
compiles no Swift, as iTerm2Shared does not.
The author runs it in its lane, so that the port builds and is tested
there. The orchestrator takes that change with the port (`collect
--to-index --allow-project`) if no other port landed in between, and
otherwise runs the swap again in its own checkout and stages it; the
tool derives each new identifier from the file name and the target, so
the swap made again writes the same lines as the author's. Either
way the swap is staged before the gate runs, so the tree gated is the tree
committed. Every unit is then gated and committed by
`tools/swift_migration/batch_gate.py`, as a batch or a batch of one, from
a tree assembled from its own saved patch, with its swap made again on a
copy of the project file, since the staged project file may also hold
other staged units' swaps; the tree gated is again the tree committed
([orchestration.md §3](orchestration.md), "Gating reviewed units in
batches"). The author reports the exact `pbxproj_swap.py` command it
ran, the orchestrator records the unit with those arguments, and the tool
refuses arguments that do not make the author's project-file change.

## 4. Dossier length

A dossier lists what was found. A check that found nothing gets one line
saying so and how that was established, never more. The cap, evidence
files included: a trivial unit has no dossier; a light unit's is at most
60 lines; a full unit's is at most one line per line of its
implementation files, never less than 100 or more than 600. A dossier
goes over the cap only with a line `Over the cap: <reason>` among its
first ten lines. `tools/swift_migration/dossier_cap.py DOSSIER --path
light|full [--implementation FILE...]` checks it, in the gate of every
commit that adds or changes a dossier ([README.md §5](README.md)).

## 5. Closing checks, after the session

The heavy checks run once over everything that landed, on every path. The
owner decided on 2026-11-24 that the sanitizer suites, the `x86_64` build
and the lints run once per session over everything that landed, and that
light and full units' commits also pass the whole suite
([README.md §5](README.md), step 3; “Bring it back for light and full”),
which since 2026-12-15 runs with the nullability sanitizer, and since
2026-12-17 on a full unit's `port` commits only, not its step commits; the
combined run below is then the whole suite once more over everything,
with the address sanitizer too, covering the trivial units.

They are run by `tools/swift_migration/closing_checks.py`, unattended
and with no agent (its header is the manual), never by a session step by
step: by the night's supervisor, `nightly_start.sh`, after the night
session has ended, and by a day session that wants verdicts sooner, as
its one heavy job (the owner, 2026-12-13, approving the proposal to move
the closing checks out of the night session: “Do all six.”). The runner
runs the checks below in this order, each through its checkout's build
queue, skips any check that the ledger,
`tools/swift_migration/closing_ledger.py`, shows already passed on the
same code (its header defines “the same code”: documents such as
`claims.md` do not count), records every result in the ledger, and
writes `tmp/closing-checks/latest-result.txt` in the checkout it ran in:
a summary, then, after a line `JSON:`, the details, with the reports
outside a baseline and their frames, the failing tests, the build's
warnings or the end of a lint's output. It refuses a checkout with a
changed tracked file, and stops a check at its deadline or on a signal
and says so in the result. The four tree-wide checks (the combined run,
the thread run, the `x86_64` build and the database refresh) are never
recorded by hand, since a run outside the runner proves nothing about the
whole tree; `closing_checks.py --only CHECK` runs one again. The only
record a person makes by hand is a waived lint (below). Measured durations are in
brackets.

Until 2026-11-26 the plain whole suite, the nullability suite and the
integer suite were three runs, each from its own build. The owner asked
“Can the sanitizer runs be combined? nullability + integer + tsan in one
go?”; the nullability and integer checks are both groups of the
undefined-behavior sanitizer, which also combines with the address
sanitizer the test plan turns on, and only the thread and address
sanitizers cannot share a build, so he was offered one run of the normal
suite that also carries the nullability and integer checks, and one thread
run, and said “Yes, please do”.

1. The combined run, which is also the plain whole suite:
   `sanitizer_tests.sh combined --parallel` with no test names. It builds
   the test plan's normal configuration with the address sanitizer turned
   on, as `tools/run_tests.expect -asan` has it, with both groups compiled
   in, recovering, and
   gives three verdicts: the tests, as for the plain suite; nullability,
   failing on a nullability report outside the nullability baseline
   ([nullability.md §7](nullability.md)); and integer,
   collected and informational ([integer-findings.md](integer-findings.md)).
   The script's header gives the exit statuses. Since 2026-12-15 each
   gate runs its whole suite and its targeted tests with the nullability
   sanitizer, failing by the same baseline ([README.md §5](README.md),
   steps 2 and 3), so a report outside the baseline here is one that came with a trivial
   unit, a commit gated before then, or a test that behaves differently
   in a whole run. When the nullability verdict names a report
   outside the baseline, the session that reads the result attributes it
   to a unit from the report's stack and the tests it names, against the
   files of the commits the run covered, and when that does not settle
   it, by a targeted run in the same mode, `sanitizer_tests.sh combined
   TEST ...`, of the tests of each suspected unit, one unit at a time,
   through the build queue. An integer report that matters is attributed
   the same way. It is then fixed or reverted as “A failure” below says. When
   no unit's tests reproduce it (a report from the host's launch or from
   another thread names no test, [nullability.md §7](nullability.md)),
   the units it may concern stay *landed, closing checks pending*, the
   session's report and [owner-queue.md](owner-queue.md) say so with the
   report, and nothing is added to a baseline. A test that fails in it is
   run again alone in the plain suite (`tools/run_tests.expect CLASS`) and
   under each single sanitizer (`sanitizer_tests.sh nullability CLASS`,
   `integer CLASS`), since instrumentation changes code generation (on
   2026-11-25 six tests failed only under the nullability and thread
   builds); that tells where it fails, and the check has failed either
   way [on 2026-11-26 in a lane, with swap nearly full and load from other
   checkouts: a build from nothing 4.5 min, an incremental one under 1;
   the tests 8.3 min, 14,223 executed, all three verdicts passing, 15
   integer reports at 13 locations].
2. `sanitizer_tests.sh thread`, serially, never `--parallel`
   ([thread-baseline.md](thread-baseline.md)) [17 min on 2026-11-24, plus
   its build; 41 to 44 min on 2026-12-13]. A report outside the thread
   baseline is attributed as in item 1, with `sanitizer_tests.sh thread
   TEST ...`, and the same rule holds when nothing reproduces it. The
   runner runs a stalled combined or thread run once more before it
   records a failure.
3. The `x86_64` build, with no warnings ([README.md §5](README.md)),
   from nothing each time (its products and intermediates in a directory
   the runner removes first), because `xcodebuild` prints a warning only
   for a file it compiles [1 to 8 min].
4. The code database and the lints: `tools/swift_migration/codedb/refresh.sh`
   (the capture, `codedb.py update --accept-removals` and
   `qualify_unit.py --classify` into `tmp/classify.txt` and
   `tmp/classify.json`, where the next session takes its first units
   from; orchestration.md §1, step 4), then, only if its exit status is
   0, the lints of [phase0.md §6](phase0.md), "Where they run" [about 10
   min]. Every `kind=port` commit on `HEAD`'s line authored on or after
   2026-12-13, and not reverted, needs its own passing or waived
   `swift_lints` and `swift_ast_lints` result; the runner finds those
   commits itself (`closing_ledger.py`'s header, “Which commits owe
   lints”), and pushing forgives nothing: a failed lint stays failed and
   one that never ran stays owed, wherever the commit now is. A later
   commit can clear a port's lint by fixing the finding: each lint reads
   the port commit's own content (REV mode), so when `swift_ast_lints`
   is incomplete because later commits changed the files, or when
   `swift_lints` has findings only in the commit's migration files and a
   later commit changed one of them, the runner judges those migration
   files again as they are now (`swift_ast_lints.py --paths`, or
   `swift_lints.py` in tree mode keeping only their findings) and records
   that result, its note saying it was judged on the current content
   (2026-12-15). A finding on ported lines of a file that is not a
   migration file is judged in REV mode only, so it stands until fixed
   and waived as below. Its exit status is read before
   anything else runs, because a failed or interrupted database refresh leaves the
   database behind: a nonzero status is a failed check, with the step and
   its log named in the verdict line (status 3, a file the build or the
   classification reads changed during the database refresh, means it is
   run again once nothing else changes such a file). No such file changes
   while it runs.

The files in `bugs/` are brought up to date by the session itself, at its
end, before its report, since that depends on the source and not on the
closing checks' verdicts, as [README.md §7](README.md), “Bugs in the app”, says
(each file whose named source changed since its “Checked against the
tree” date is read against the code again, then updated or deleted).

In all, about two hours when nothing is skipped and nothing stalls, and
less when the ledger lets checks be skipped (a night whose only commits
since the last pass are documents skips all four tree-wide checks): on
the night of 2026-12-13 the combined run took 25 to 33 minutes, the
thread run 41 to 44, the `x86_64` build 6 to 7 and the database refresh
33. The night's supervisor runs them after the session and stops them at
`NIGHTLY_CLOSING_DEADLINE` (default 11:00), so they no longer take the
night's working hours: until 2026-12-13 the session kept 120 minutes
before its clean stop for them, and that night they took nearly three
hours of it. Their result, `tmp/closing-checks/latest-result.txt` in the
nightly clone, and the supervisor's log say how they went.

**At the start of every session**, night or day, the orchestrator runs
`closing_ledger.py status` (exit 0 every check passed for `HEAD`'s code,
1 a check failed, 3 checks are owed, 2 an error) and reads the newest
`tmp/closing-checks/latest-result.txt` (in the nightly clone at night; a
day session reads the clone's too). Passed: the pending states it covers
are cleared in `claims.md`. Failed or stalled: it is handled first, as
“A failure” below says, in parallel with other work that does not touch
the same code. Owed or not run: nothing is done at the start; the next
run of the runner covers every commit owed, so no session runs a check
that is on record for the same code, and no session starts by running
checks. A day session that wants the verdicts sooner runs
`closing_checks.py` itself, as its one heavy job.

**A failure** is attributed to a unit by its files: the failing test's
subject, the warning's or the finding's file, against the files of the
commits the run covered (`git log --grep 'Swift-Port:'`). It is fixed by a
new commit of that unit through the loop and the gate, or the unit's
commits are undone with `git revert`; never a reset or a rewrite of
history. A sanitizer report attributed to a unit is such a failure, fixed
by a new author and a fresh reviewer. The fix or revert is the first work
of the session that reads the failure, in parallel with other work that
does not touch the same code, and the next run of the runner checks it.
One that cannot be fixed or reverted before the clean stop leaves the
unit *landed, closing checks pending*, with the failed check named in
`claims.md` and the report. A failure that the baseline run also showed
(orchestration.md §1, step 4) is not the session's: it goes to `bugs.md`.
A stall that recurs on its rerun and names no unit (such as the thread
sanitizer's own deadlock of 2026-12-13, bugs.md) is recorded in `bugs.md`,
and the next run of the runner runs the check again.

**Until they pass, the units are pending.** Between a commit and the
closing checks the tree is gated only by the build, the unit's targeted
tests and, on a light unit's commit, a full unit's `port` commits and
`fix`, `tool` and `improve` commits that change app or test code, the
whole suite. A unit or fix committed
in a session is *landed, closing checks pending* in `claims.md` and in the
session's report until the checks have passed over it (the owner,
2026-12-13, approving the proposal that units stay marked pending until
then). Whether they passed is read from the ledger, not judged by hand:
`closing_ledger.py status` names the checks that passed for `HEAD`'s code
and the commits still owed, and the session that reads a passing result,
or a status that owes none of the unit's commits, clears the unit's state
in `claims.md`, citing the result file. `claims.md` also keeps what is not
mechanical, such as “AppleScript comparison owed”. The owner is not told
that a unit is done before the checks passed over it, and may review
commits whose sanitizer verdict arrives later in the morning. A lint
finding judged not the commit's (a tool defect, shown as
[workflow.md §2](workflow.md) says) is recorded in `bugs.md` with the
evidence and in the ledger as waived, `closing_ledger.py record --check
swift_lints` (or `swift_ast_lints`) `--verdict waived --rev COMMIT --log
LOG --note '<why, naming the bugs.md entry>'`, the one record of a lint
the ledger takes by hand, so that the commit is clear and later commits
are not held owed behind it; the session's report says so. A day
session that lands a unit runs at least the
combined run over its units (`closing_checks.py --only combined`, in a
clean checkout or the full-suite lane) before it ends, unless the owner
says otherwise, so that the day's nullability and integer verdicts are
known the same day; a check it could not run is named in its report, and
its units stay pending. A day session runs it as a background job, never in a foreground call,
which the Bash tool ends after ten minutes: `nohup python3 -B
tools/swift_migration/closing_checks.py --root <checkout> [--only CHECK]
--deadline HH:MM > tmp/closing-checks-day.log 2>&1 & echo $!` prints its
pid, and `python3 tools/swift_migration/suite_guard.py wait --pid PID
--seconds 540`, with a Bash timeout of 600000 ms, is run again while it
exits 3 (still running); when it exits 0, the result is in
`tmp/closing-checks/latest-result.txt`.

**The report** of the session that reads a result records each check
with its result, duration and run directory as the result file gives
them, the units it covered, each failure with its fix or revert, and any
check that did not run. The night's own report says that the checks run
after it and where the result will be.
