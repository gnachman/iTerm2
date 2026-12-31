---
name: swift-migration-unit
description: Run one unit of the iTerm2 Objective-C to Swift migration as its orchestrator, on the trivial, light or full path, from claim to commit, and read or run the closing checks. Give a unit name (an Objective-C class, Class(Category), or file), or none to pick the next eligible unit.
argument-hint: "[unit]"
---

# Run one Swift migration unit

You are the orchestrator. This skill is the order of work; the rules are in
`docs/swift-migration/`, and where this file and they disagree, they win.
"§" means a numbered section of the file named.

Read the rules for their evident purpose and stated reason, not
literally (`README.md` §7, “Rules are read for their purpose”). Where a
literal reading defeats a rule's purpose, act on the sensible reading
and record it in `decisions.md` instead of parking the unit or queueing
a question; ask the owner only when the sensible reading is genuinely
uncertain or its consequence is hard to undo.

You own the decisions (the owner, 2026-12-14: “I need you to exercise
discretion. Subagents should not make nonsensical decisions like that and
have the final say.”). An author's or reviewer's statement that a rule
forbids going on, or that a unit should be deferred, parked or dropped, is
a recommendation: check it against what the rule is for, overrule one that
makes no sense, and leave a question to the owner only when the judgment
is truly his (`orchestration.md` §1).

## 0. Before any unit

1. Do the cold start in `orchestration.md` §1 (read `README.md`,
   `workflow.md` and `lifecycle.md` in full; usage; `git status`; lanes;
   `owner-queue.md`; `claims.md`; `erased_generics.py due`, whose notices
   are `improve` commits owed, `translation-rules.md` §10). Then read the closing checks' state
   (`lifecycle.md` §5, “At the start of every session”): run `python3 -B
   tools/swift_migration/closing_ledger.py status` (exit 0 every check
   passed for `HEAD`'s code, 1 a check failed, 3 checks are owed) and read
   the newest `tmp/closing-checks/latest-result.txt` (by day, the nightly
   clone's too). Passed: clear the *landed, closing checks pending*
   states it covers in `claims.md`. Failed or stalled: fix or revert it
   first, in parallel with work that does not touch the same code. Owed:
   nothing to do now; the next run covers it.
2. Check that units may start (`lifecycle.md` §3; `owner-queue.md`,
   `decisions.md`) and how many this session may do. If they may not,
   stop here and say why.

## 1. Pick and assign the path

0. At night, bugs first: the scheduled night session fixes the bugs in
   `docs/swift-migration/bugs/` by `README.md` §5, “Fixing a bug in the
   app”, in parallel (the owner, 2026-12-13): chosen in file-name order,
   up to four at once (the orchestrator's reading, as for units), each
   in its own lane, on bugs whose fixes will not
   touch the same code, each its own commit, review and gate, reviewed
   fixes waiting together gated as one batch. Every bug that can be
   started gets its author before any unit does; a unit takes only an
   author slot no bug can use (every remaining bug has its author, waits
   for a fix in flight on the same code, or waits on the owner), so ports
   may start while fixes are in review or at the gate. By day
   do what the owner asks, and fix bugs when he says so
   (`orchestration.md` §2, step 4). A bug whose fix would change a file
   under a reserved prefix (`reserved.md`) waits on the owner; none has
   been reserved since 2026-12-12. A fix that changes behavior in
   settings is made in both the classic and the new settings windows
   (`reserved.md`).
1. Unit given: use it, unless it prints reserved (`reserved.md`): then
   it is not ported, unless the owner himself named it after the
   reservation, in which case ask him. None given: resume an unparked entry in `claims.md`,
   else take the next eligible unit (`orchestration.md` §2, step 4),
   preferring a batch of eligible trivial units from
   `tmp/classify.txt` (never a row whose path is reserved), which the last successful
   `tools/swift_migration/codedb/refresh.sh` wrote (`orchestration.md` §1,
   step 4), smallest first. Before briefing any unit, follow
   `orchestration.md` §1, step 4: `refresh.sh --status` first; when it
   says behind, qualify with `qualify_unit.py --db-base COMMIT UNIT`
   (rule 2 there): exit 0 or 1 is an answer and needs no database
   refresh, 15 is reserved, and any other status (16 refused, 2 error)
   is no answer. A refusal whose problems all end with `(uncommitted)`
   comes from a unit you hold staged: wait for it to be committed, then
   qualify again, and if it is still refused, handle it as no answer;
   never refresh before that, and start no database refresh while a unit
   is staged. `--db-base` assumes that the only uncommitted code is
   what you collected. After a commit that is not a port, `--db-base`
   either answers for a unit (possibly with more conditions MANUAL) or
   refuses it; a commit that changes only documents, test files, string
   catalogs or migration tools that do not build the database is no
   reason to refuse by itself (`orchestration.md` §1, step 4); a refusal that is not temporary waits for the database
   refresh. Start the night's first database refresh at once when a
   candidate needs it, on every night, with fixes or without, and
   qualify each unit with `--db-base` again just before collecting it.
   Authors start at once, on every path, also while a database refresh
   runs: `qualify_unit.py` gives no answer then, so qualify provisionally
   from the unit's line in `tmp/classify.txt`, after your own check of
   step 2's hot path and threads, and qualify again by rule 2 after the
   refresh exits 0 and before collecting (`refresh.sh --status` first:
   plain when current, `--db-base COMMIT` when behind);
   a unit whose path changes is redone on the printed path. While a
   refresh runs, collect nothing into the index, land and drop nothing
   (it would exit 3; take a finished unit with `lane_clone.py collect N >
   tmp/<unit>.patch` and give its reviewer a lane with `--apply-patch`), and
   never end the session early for lack of one (`orchestration.md` §1,
   step 4). At night launch up to four trivial or light units with no dependency
   on each other together, each in its own lane, commits landing one at
   a time, and whenever one lands or is parked, qualify the next and
   launch its author; never wait idle on one author: gate and commit each
   as it returns and launch the next; by day one at a time
   (`orchestration.md` §2, step 4). Reviewed units waiting together (for
   example behind a running gate) are gated together as one batch, by
   day and at night (below, "Batch gate"). Start no unit that cannot be
   committed by the clean stop.
2. Assign the path that
   `tools/swift_migration/qualify_unit.py UNIT --callers-thread "<answer>"`
   prints (`lifecycle.md` §3; UNIT is a class or `Class(Category)`; answer
   the callers' thread from the call sites). Trivial only when T1 to T10
   all PASS. Light only when no light condition FAILs (a REQUIRES is no
   FAIL: the path line lists each, the author meets it and the reviewer
   verifies it, `lifecycle.md` §3); each MANUAL is
   settled by an agent's reading, recorded in the dossier (the tool's
   evidence line, what was read, the conclusion) and checked by the
   reviewer; a MANUAL not clearly settled in the unit's favour counts as a
   FAIL, and a FAIL is never overridden. Otherwise full. Reserved (the
   tool prints `Path: reserved`; `reserved.md`): do not port it, claim
   nothing, and pick another unit. Before the unit gets an author, check
   it yourself against `hot-paths.md` (“What counts as a hot path”: a
   simple unit reached once per line is not hot, and is ported with a
   before-and-after timing of the per-line call in its commit message)
   and the thread conditions of `lifecycle.md` §3 (“One serial dispatch
   queue is not one known thread”), reading the unit's source and its
   users for where its instances live (`orchestration.md` §2, step 4).
   Hot path by that test: add it to `hot-paths.md` and pick another.
3. Claim it in `claims.md`: unit, path, step, date, round 1.

## 2. Trivial path (`lifecycle.md` §3, "The trivial path")

Check the budget before each subagent and each gate run, on every path
(`orchestration.md` §3 step 1; `workflow.md` §4). On every path, authors
run only a plain build and the unit's tests with `-nullability`
(`tools/run_tests.expect -nullability <tests>`, ending in `Verdict:
PASS`), their mutations with `tools/swift_migration/mutation_run.py`
(one build, one test run per mutation, a record ending in `Mutation run:
PASS`, whose path and verdict line the hand-back gives and the reviewer
reads; `lifecycle.md` §3, the mutation bullet), then `gate_lints.py
--message <message>` before they hand back, and after a small edit rerun
only what it touches. Every
build and test, theirs and your gate's, is run as
`tools/swift_migration/build_queue.py start [--shared] -- COMMAND`
(`--shared` for authors' and reviewers' lane builds and targeted tests,
below; never for your gate), then
`build_queue.py wait JOB` in the foreground, repeated while it exits 86
(still running); the wait returns the command's own status
(`orchestration.md` §3, "Heavy jobs and the machine", and §4; the owner,
2026-12-10). Authors and reviewers start their builds and targeted test
runs in their own lanes with `start --shared`, which at night lets two
run at once; everything else, the gate's commands included, is started
without it.

1. **Lane.** `lane_clone.py acquire --purpose "<unit> author"`.
2. **Author** (agent `migration-author`), kind `port`. Give it: `README.md`
   in full; `lifecycle.md` §1 step 3 and §3; `translation-rules.md`;
   `assertions.md`; `concurrency.md` §9; `nullability.md` §6; `phase0.md`
   §9; `traps.md`; `bugs.md`; the `qualify_unit.py` output; the lane instructions. No
   dossier. It writes the tests (one per reflective entry, through the
   system's door), sees them pass against the Objective-C, breaks each
   method's body once behind a scratch switch read at run time and sees
   every test fail in one build, running the tests per break without
   rebuilding, by `mutation_run.py` with its `--expect` pairing (break a
   body by returning a wrong value, never by crashing, and check that
   each test's failure is its own method's wrong result; `lifecycle.md`
   §3), snapshots,
   ports, runs `pbxproj_swap.py`, snapshots again, and returns one change
   with the unit notes for the commit message and the exact
   `pbxproj_swap.py` command it ran; nothing more (about 15 to
   20 minutes; `lifecycle.md` §3).
3. **One reviewer** (new), reading the author's lane, given the diff, the
   deleted Objective-C, the new Swift, the qualifying output, the snapshot
   comparison, `traps.md` and `translation-rules.md`; it compares block
   captures and observer or notification registrations with the
   Objective-C, checks every unsafe marker, pointer and C library call
   against `translation-rules.md` §9 (one that nothing forces is
   blocking) and every Foundation collection in the new Swift against
   `translation-rules.md` §4 (one that no reachable difference forces is
   blocking), checks that a lightweight generic class is a generic core under a
   forwarding `@objc` wrapper or records an exception, and that no type
   argument was dropped (`translation-rules.md` §10; either failing is
   blocking),
   and does not rebuild or rerun tests unless something looks
   wrong. Another round only for a blocking finding that stood.
4. **Collect** as on the light path (step 3 below). For a unit qualified with `--db-base`, run it again just
   before collecting, and settle the MANUALs for any file it newly lists;
   if it no longer gives an answer, handle the unit as one briefed with no
   answer (for a temporary refusal, only after the staged unit is
   committed and a new run still refuses). For a unit qualified
   provisionally (briefed with no `--db-base` answer, or while a refresh
   ran), collect only
   after the database refresh has exited 0 and qualifying again by
   rule 2 (plain when current, `--db-base COMMIT` when behind) prints
   trivial, else redo it on the path printed (follow `orchestration.md` §1, step 4:
   `refresh.sh --status` first). Collect nothing that touches a file the
   build or the classification reads while it says `running`
   (`orchestration.md` §6, "The code database").
5. **Gate**: `README.md` §5 (the build and the targeted tests with
   `-nullability`, each in the build queue, then `gate_lints.py
   --message <message>`, whose last line must be exactly `Gate lints:
   PASS` or a NOT CHECKED line whose files go in the message; no
   whole suite on the trivial path), in a batch when another reviewed unit is waiting too or
   is close (below, "Batch gate"), otherwise at once as a batch of one.
6. **Commit** one `port` commit with `batch_gate.py land`, as a batch or a
   batch of one, never by pathspec (below, "Batch gate"); trailer
   `Swift-Port: <unit> kind=port`, the unit notes in the message. Mark the
   unit *landed, closing checks pending* (and, for a unit named in the
   sdef, "AppleScript comparison owed" until a day session runs it,
   `lifecycle.md` §3); release its lanes. Next unit.

## 3. Light path (`lifecycle.md` §3, "The light path")

1. **Lane.** `lane_clone.py acquire --purpose "<unit> author"`.
2. **Author** (agent `migration-author`). Give it: the unit, kind `port`
   (one commit holding the tests and the port); `README.md` in full; `lifecycle.md` §1 steps 3 and 5, and
   §3; `translation-rules.md`; `assertions.md`; `nullability.md` §6;
   `concurrency.md` §9; `phase0.md` §6 and §9; `traps.md`; `bugs.md`; the
   qualifying output; the lane instructions from the header of
   `tools/swift_migration/lane_clone.py` with `LANE` filled in; for a
   REQUIRES 9 (not compiled with ARC: the port is the move to ARC, with no
   separate `arc` commit), also `arc.md` and `lifetimes.md`. It writes
   the short dossier, settling each MANUAL and each REQUIRES of the
   qualifying output in it, and the tests, sees them pass against the Objective-C (keeping the
   log for the reviewer), then ports, running `pbxproj_swap.py` in its
   lane, and reports the exact `pbxproj_swap.py` command it ran.
3. **Collect**: for a unit qualified with `--db-base`, first run it again and settle the MANUALs for any file it
   newly lists. With no answer now the unit waits for a database refresh and is qualified again; for a
   temporary refusal, first wait for the staged unit to be committed and run it once more, and only if it is
   still refused does the unit wait for a refresh. Then `collect N > <file>` and read it. A unit already
   recorded (a later round, the way back) is put in your index with `batch_gate.py replace UNIT --patch
   <file>` (adding `--path <path>` if its path changed) instead of the rest of this step. If no other port landed
   since the lane's base (compare the base in `LANES/state/lane-N.json`
   with HEAD), then `collect N --to-index --allow-project` after reading
   the project diff. If one did, do not take the lane's project file:
   apply the `collect N` patch without it
   (`git apply --index --3way --exclude=iTerm2.xcodeproj/project.pbxproj`)
   and run `pbxproj_swap.py` in your checkout instead; stage the project
   file either way before the gate. Then record it: `batch_gate.py save UNIT --path <path> --patch
   <file> --swap '<the arguments of the pbxproj_swap.py command the author reported, without
   --project>'` (below, "Batch gate"; a hand-back that changed the project file without that command
   goes back to the author for it, never guessed from the diff); `save` refuses a unit that is not in your index and swap
   arguments that do not make the author's project-file change. Keep the
   author's lane until the review is over if it may be needed again.
4. **Reviewer** (agent `migration-reviewer`, new every round), in a lane
   acquired with `--apply-staged <unit paths>` (the project file is one
   of the unit's paths, here and at the gate) when no other unit is
   staged; while one is, with `--apply-patch <file>` after
   `batch_gate.py assemble UNIT --patch-only <file>`, since
   `--apply-staged` takes whole files, other units' hunks in the project
   file and the bridging header included. Give it: `README.md` in
   full; `lifecycle.md` §1 step 6 and §3; `translation-rules.md`;
   `traps.md`; the dossier; the diff; the deleted Objective-C; the new
   Swift; the snapshot comparison, the comparison of the generated
   Objective-C declaration with the old header and the bridging-boundary
   probes (`lifecycle.md` §3, "What it keeps"; `orchestration.md` §5), and
   for a REQUIRES 9 `arc.md` and `lifetimes.md`. It checks each MANUAL reading and each REQUIRES (a missing one is blocking) in the
   dossier, every unsafe marker, pointer and C library call against
   `translation-rules.md` §9 (one that nothing forces is blocking), every
   Foundation collection in the new Swift against `translation-rules.md`
   §4 (one that no reachable difference forces is blocking), that a
   lightweight generic class is a generic core under a forwarding `@objc`
   wrapper or records an exception and drops no type argument
   (`translation-rules.md` §10; either failing is blocking), and
   each `Swift-Port-Dropped` line against the deleted Objective-C
   (`lifecycle.md` §1 step 5, “Methods Swift cannot carry”). Never the author's reasoning or earlier rounds.
5. **Findings.** Loop as in `orchestration.md` §3 steps 5 to 7 and
   `workflow.md` §1 and §2. A finding showing the unit fails a qualifying
   condition moves it to the full path.
6. **Gate.** You run it in the full-suite lane (`acquire --full-suite
   --apply-patch tmp/batch/batch.patch` after `batch_gate.py assemble`, as
   a batch or a batch of one; below, "Batch gate"): `README.md` §5, the
   build, the targeted tests with `-nullability`, `gate_lints.py` and
   the whole suite through `whole_suite.sh` (the whole suite with the
   nullability sanitizer) before the commit, each run in the build queue
   (the whole suite also under the whole-suite lock, which serializes
   whole suites; a stall is exit 124); alone, or in a
   batch when another reviewed unit is waiting too (below, "Batch
   gate").
7. **Commit** with `batch_gate.py land`, as a batch or a batch of one,
   never by pathspec (below, "Batch gate"): one commit holding the tests
   and the port, every unit path, including
   the project file; no bridging-header line (the port removed the one the
   tests needed in the lane) and no dossier (it is never committed).
   Trailer `Swift-Port: <unit> kind=port`, with the author's
   `Swift-Port-Dropped` line for a dropped `-dealloc` in a paragraph of its own before the trailer's
   (`phase0.md` §9, “Methods a port drops”).
8. **Release** every lane the unit held.
9. **Close**: new traps into `traps.md`; a bug in the app into its own
   file in `bugs/`, anything else into `bugs.md` (`README.md` §7, “Bugs
   in the app”)
   (`lifecycle.md` §1 step 8; `orchestration.md` §3 step 10); the claim
   becomes *landed, closing checks pending*.

## 4. Full path (`lifecycle.md` §1)

Each step that commits goes through `orchestration.md` §3: record the step,
lane, author, fresh reviewer, findings, the gate (the build, the
targeted tests with `-nullability` and `gate_lints.py`, plus the whole
suite through `whole_suite.sh` on `port` commits only, not on step
commits, the owner, 2026-12-17; alone or in a batch: below, "Batch
gate"; when a gate's whole suite fails because of an earlier step
commit of any unit, that step gets a new commit of its unit fixing it,
`README.md` §5 step 3), commit (with `batch_gate.py
land`, as a batch or a batch of one, never by pathspec), release. Give every author and reviewer `README.md` in full,
`traps.md`, `bugs.md`, the dossier and the lane instructions, plus:

| Step and kind | Also give |
|---|---|
| 2 `dossier` | `lifecycle.md` §1 step 2; `hidden-callers.md`; `concurrency.md` §10; `objc-state.md`; `phase0.md` §2, §9, §10; `warnings.md` |
| 3 `test` | `lifecycle.md` §1 step 3; `test-speed.md` §3; `large-code.md` §2 for a function over about 150 lines |
| 4 `annotate` | `nullability.md` |
| 4 `arc` | `arc.md`; `lifetimes.md` |
| 4 `undynamic` | `hidden-callers.md` |
| 4 `explicit` | `warnings.md` |
| 4 `decxx` | `objcxx.md` |
| 5 `port` | `lifecycle.md` §1 steps 5 and 6 (§2 for a large file; step 5's “Methods Swift cannot carry” for the message's `Swift-Port-Dropped` lines, which the reviewer verifies); `translation-rules.md`; `assertions.md`; `concurrency.md`; as the dossier shows, `objc-state.md`, `lifetimes.md`, `stored-state.md`, `interop.md`, `performance.md` |
| `fix` | `README.md` §4 and §5 (“Fixing a bug in the app”); the bug's file in `bugs/` |

Reviewers also get the tool outputs the kind requires (`orchestration.md`
§5). VM checks, only on genuine concern, use VM2 (`orchestration.md` §3 step 8); by day, if it is not running, queue that and work elsewhere; a night reaches it only through `tools/vm/qa.sh --host vm2`, which uses VM2's own key, and if VM2 is not running says in the report that the change wanted a hands-on check and why, and goes on, parking only for a serious concern.
Dossier commits pass `dossier_cap.py` (`lifecycle.md` §4). **Close** as
`lifecycle.md` §1 step 8 and `orchestration.md` §3 step 10 say (the commit
deleting the dossier; the claim becomes *landed, closing checks pending*).

## Batch gate (`orchestration.md` §3, "Gating reviewed units in batches")

The owner, 2026-12-11, by day and at night, for every kind of unit,
ports and fixes alike; the tool is `tools/swift_migration/batch_gate.py`
(its header is the manual). Whenever you come to gate and more than one
reviewed unit is waiting (behind a running gate, which no unit joins, or
while you were busy elsewhere), gate up to four together, in the order
their reviews ended. A unit that is the only one waiting is held back
only while another unit's review is running or its author has handed
back and you are collecting it: wait for that review to end, for at most
20 minutes from the end of the first unit's review, then gate what is
ready together; when no other unit is that close, gate it at once as a
batch of one (the owner, 2026-12-13). Every unit is gated and landed
through the tool, a lone unit as a batch of one, never with
`--apply-staged` and never committed by pathspec, so that its record is
closed when it lands. Every command first brings the records in line
with HEAD and your index (a unit found in HEAD becomes landed, one in
neither becomes absent and is ignored), so a unit taken out by the clean
stop or by hand never blocks the others; park a unit with `batch_gate.py
drop UNIT`, and start each session with `batch_gate.py list`.

1. Every collected unit is staged and then recorded (`save`, or
   `replace` when already recorded), so the tool has its own patch and
   knows what its commit leaves out (a dossier, unless on the full path).
2. `batch_gate.py assemble UNIT...` in landing order. A unit left out (its
   patch does not apply after the earlier ones, or its swap is refused)
   takes the way back (5).
3. `lane_clone.py acquire --full-suite --apply-patch
   tmp/batch/batch.patch`; one build, one `run_tests.expect` naming every
   unit's targeted tests, and one whole suite if any unit would get one
   alone; when all passed, `batch_gate.py passed --lane <lane>`.
4. `batch_gate.py land --message UNIT FILE [--message UNIT FILE]...`
   (each unit its own commit, message and trailer), committing nothing
   else until it is done, closing updates included. It ends with the
   clean-up (`cleanup`), which keeps a hand merge of a unit that no
   longer applies, refuses to overwrite a working-tree change your index
   does not hold, and exits 5 if a staged path belongs to no unit. A
   refused commit stops it with the earlier units landed: a cause outside
   the unit's change (a hook that could not run), remove it and run
   `land` again; the unit's own content (the pre-commit hook), or another
   commit in between, run `batch_gate.py abandon` (which runs the
   clean-up), send the unit back to its author, and gate the rest again.
   At a light unit's close, `batch_gate.py drop UNIT` takes its dossier
   out of the index.
5. The way back: the unit's author (or a new one) applies
   `tmp/units/<name>.patch` with `--3way` in a lane acquired at the new
   HEAD, resolves the conflict keeping HEAD's lines and making only its
   own change, rebuilds, reruns its targeted tests and hands back;
   `batch_gate.py same-lines OLD NEW` exit 0 means only the gate, exit 1
   a fresh reviewer first; then `batch_gate.py replace UNIT --patch NEW`.

A failure lands nothing. Units it names unambiguously (a compile error
in a file only one unit changed, a failing test among one unit's
targeted tests) go back to their authors, with the other units of the
batch named in the finding, since another unit's change can break a
unit's file; the rest are gated again as a batch. A failure only in a
whole-suite test outside every unit's targeted tests is first rerun
alone on the batch tree: failing again, it is real; passing, it is judged
by `test-speed.md` §3's definition of flaky and handled as
`orchestration.md` §10 says. Any other failure means gating the units one
at a time in landing order, each as a batch of one. The trees between a
batch's commits are not gated, which the rule accepts. The night's report
names each batch and what happened to any that failed.

## 5. Stop conditions

- A qualifying condition fails during the trivial or light path: the unit
  moves to a heavier path, and the reason is recorded as `lifecycle.md` §3
  says.
- Blocking findings still standing at the round cap: split or park
  (`workflow.md` §2), then take another unit.
- A defective lint, comparison or other gate tool: `workflow.md` §2.
- Anything the owner must decide (`workflow.md` §3): add it to
  `owner-queue.md`, park what depends on it, continue elsewhere. Never wait.
- Usage at the night's cap, usage unknown, or the owner at the checkout:
  stop cleanly (`workflow.md` §4).

## 6. End of session

A night session runs no closing check: after it ends, the supervisor
runs `tools/swift_migration/closing_checks.py` in the clone
(`lifecycle.md` §5), which runs the combined run, the thread run, the
`x86_64` build, `codedb/refresh.sh` and the lints, one at a time through
the build queue, skips every check the ledger shows passed on the same
code, records every result in the ledger and writes
`tmp/closing-checks/latest-result.txt`. It runs only on a clean tree, so
leave nothing staged or changed. By day, run `python3 -B
tools/swift_migration/closing_checks.py --root <checkout>` yourself when
the verdicts are wanted sooner (`--dry-run` first shows what it would
run and skip; `--only combined` at least when the session landed a unit,
unless the owner says otherwise), in a clean checkout or the full-suite
lane, as the one heavy job; never run the checks step by step, and never
record a tree-wide check by hand. It takes 25 minutes or more, so run it
as a background job, never in a foreground call, which the Bash tool
ends after ten minutes: `nohup python3 -B
tools/swift_migration/closing_checks.py --root <checkout> [--only CHECK]
--deadline HH:MM > tmp/closing-checks-day.log 2>&1 & echo $!` prints its
pid; then run `python3 tools/swift_migration/suite_guard.py wait --pid
PID --seconds 540` in the foreground with a Bash timeout of 600000 ms,
again while it exits 3 (still running), and when it exits 0 read
`tmp/closing-checks/latest-result.txt`. A lint finding shown to be a
tool defect is recorded in `bugs.md` and waived in the ledger
(`lifecycle.md` §5). A
failure is fixed by a new commit of the unit or `git revert`, never a
reset, by the session that reads it, first. Before the report, bring the
files in `bugs/` up to date (`README.md` §7, “Bugs in the app”). Units
committed this session stay *landed, closing checks pending*; a later
session clears them when it reads that the checks passed. Put changes
that belong to no unit into the session's one document commit, with no
trailer, amended while unpushed (`README.md` §5, "Where commits go"); a
new tool or a Phase 0 item is its own `tool` commit. Write the report
(`orchestration.md` §8), saying that the checks run after the session
and where their result will be. Leave the tree clean, every lane
released and no process of yours running.

## Standing limits

- Never push, fetch, rebase or merge. Commit on master, never
  everything staged: a unit only with `batch_gate.py land` (above,
  "Batch gate"), any other commit by pathspec.
- Never refresh the database by running the capture, a whole
  `codedb.py update` or `qualify_unit.py --classify` by hand:
  `refresh.sh` is the one command (it also forces the files recorded
  with parse errors once), and no file the build or the classification
  reads changes in its checkout while it runs. Forcing a single file with `codedb.py update --file PATH
  --force` by hand stays allowed when no database refresh is running.
- Never touch a submodule, another checkout, `CLAUDE.md`, a settings file
  or `tools/add_file_to_xcodeproj.rb`. Subagents never commit.
- One author lane per unit at a time; at most four unit authors at once,
  and only at night, their builds and test runs through `build_queue.py`
  with `start --shared`, at most two at once.
- Check every running author and reviewer at least once an hour for
  actual progress (files changing in its lane since its marker
  `tmp/agent-check-<lane>`, touched at launch and at each check; its
  processes; its build queue job), not merely for a message; nudge one
  that shows none with SendMessage to continue in the foreground and
  reply with its state, and replace one that has neither replied nor
  shown progress at the first check 15 minutes or more after the nudge
  (15 to 30 minutes at night) with a fresh agent of the same role in its
  lane, after stopping its build queue jobs and the agent (TaskStop). By
  day keep a recurring scheduled check at most an hour apart (CronCreate
  or `/loop`) while agents run. At night, where CronCreate and
  ScheduleWakeup are denied, check whenever a foreground wait returns and
  an hour has passed, and before ending a turn while agents run make sure
  one monitor of yours is armed: the Monitor tool (load it with
  ToolSearch `select:Monitor` first) with `timeout_ms` 1800000 on `tail
  -f /dev/null`, armed only when none armed by you is still running (keep
  its task id; TaskStop cancels it). Its expiry is meant to give you a
  turn; that has not yet been seen at night, so the night's report says
  whether expiry turns arrived (`orchestration.md` §3, "Checking on
  running agents"; the owner, 2026-12-11).
