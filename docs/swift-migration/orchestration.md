# Orchestrator runbook

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

This file is for the orchestrating agent. It assumes you have no memory of any
earlier session. Following it from the top is enough to pick up the work
wherever it was left. The other files say what the rules are; this one says
what to do, in order.

## 1. Cold start

Do these every time a session begins, before anything else.

1. Read [README.md](README.md) in full, then [workflow.md](workflow.md) and
   [lifecycle.md](lifecycle.md) in full.
2. Check the usage budget ([workflow.md §4](workflow.md)): run
   `claude /usage`, read the "all models" line, and compute tonight's cap
   from the reset time. If usage is at or above the cap, or the line does
   not parse, write the report (section 8) and stop.
   `python3 tools/swift_migration/usage_check.py --run` does this reading
   and computation; its exit status is 0 when work may start, 1 at or above
   the cap, and 2 when usage is unknown. On an "at least one
   unit" night ([workflow.md §4](workflow.md)) the prompt says so: started
   at or over the cap, it does exactly one unit and exit status 1 is not a
   reason to stop; started under it, exit status 1 is not a reason to stop
   until one unit has landed: with no unit started yet, take one; with
   units in progress, start none, carry the one nearest to landing to its
   commits (not parking it for the cap) and save the others; then stop.
   Exit status 2 still stops. When the owner has set the ceiling for this
   run ([workflow.md §4](workflow.md)), `usage_check.py` reads it from
   `SWIFT_MIGRATION_USAGE_CEILING` and the prompt says so; never set,
   change or remove that variable.
3. Look at the working tree: `git status`. It should be clean apart from
   files the owner leaves untracked. If there are uncommitted migration
   changes, an earlier run stopped badly: read `claims.md`, save the changes
   as a patch under `tmp/`, restore the tree, and record what you found.
   In the unattended night this case does not reach you as things stand:
   `nightly_clone.sh refresh` refuses a clone with uncommitted or untracked
   changes (exit 8) and the night does not start, so the owner finds it in
   the morning. Which of the two should handle it is a question for the
   owner. Then run `tools/swift_migration/lane_clone.py status` and free
   lanes held by a dead session with `release --stale` (section 3, "Build
   lanes").
4. In the unattended night, `nightly_start.sh` has already refreshed the
   clone before you start ([workflow.md §5](workflow.md)): it fetched the
   project's `origin/master` from GitHub into the clone's read-only mirror,
   then fast-forwarded the clone to it, kept the clone's commits when the
   clone was strictly ahead, reset the clone to it when everything the
   clone's commits change was already upstream, or rebased the clone's own
   commits onto it. Never fetch, rebase or merge yourself. What it did is
   in the run's `refresh.status` file, which the prompt names (and in
   `nightly_start.log`, prefixed `refresh:`), one line each:
   - `nightly_clone: upstream: refreshed: ...`, or
     `nightly_clone: upstream: NOT REFRESHED: ...` when GitHub could not be
     reached: the night goes on with `origin/master` as old as the last
     fetch that worked, and the night's report says so;
   - `nightly_clone: upstream-commits: none`, or
     `nightly_clone: upstream-commits: taken <base>..<new> (<n> commits)`;
   - `nightly_clone: rebased: <n> commits onto <sha> ...`, or
     `nightly_clone: already-upstream: reset to <sha> ...`;
   - `nightly_clone: submodule-stale: <path>: ...` for a submodule left at
     its old commit because the commit the new code records could not be
     fetched (the build may fail).

   If upstream commits were taken, or a rebase or reset happened, new code
   arrived and the code database is behind. Whether or not it did, this
   rule governs every unit, at the start of a session and later; every
   other place that mentions it points here:

   - **Rule 1.** Run `tools/swift_migration/codedb/refresh.sh --status`
     in the checkout that holds the database before briefing any unit.
   - **Rule 2.** Current (exit 0): qualify and brief. Behind (exit 4):
     for each candidate run `qualify_unit.py --db-base COMMIT UNIT`,
     COMMIT being the commit `refresh.sh --status` names as the last
     successful database refresh's. Exit 0 or 1 is an answer: the tool
     found that the commits since COMMIT leave that unit alone (its
     header lists what it checks and which commits it judges), and the
     unit is qualified and briefed on that answer, on any path, with no
     database refresh first (the owner, 2026-12-09: decisions.md). Exit
     15 means reserved, as without the option. Any other status gives no
     answer: 16 is a refusal, with the reasons, and 2 an error (an older
     `qualify_unit.py` without the option exits 2). Such an answer
     differs from a fresh database's only in the safe direction: the
     light conditions that count other files' uses of the unit (2, 3d,
     3e, 3f, 4g) are MANUAL while a file changed since COMMIT may use it,
     every Swift file added or changed included, conditions 6 and T8 are
     MANUAL when such a file is itself per-frame or per-token code, other
     conditions may be MANUAL after commits that are not ports (the
     tool's header says which), files under `tools/` count as test
     files, and the rows of
     a deleted file can count a user that its Swift replacement counts
     again; each MANUAL is settled by reading, as always. The uncommitted
     change in your checkout, where a collected unit or fix stays staged
     through its review and gate, is checked too, as the tool's header
     says. A refusal whose
     problems all end with `(uncommitted)` (the JSON's `db_base.temporary`)
     is temporary: wait for the staged change to be committed or put
     away, then qualify that unit again, and if it is still refused (a
     committed change is checked as a landed commit and usually refused
     for the same reason), handle it as no answer; until then it is never a
     reason to start a database refresh. `--db-base` assumes that the only
     uncommitted code in your checkout is what you collected. Start
     no database refresh while a unit is staged, and collect into the
     index, land or drop no unit while one runs, for two reasons in `refresh.sh`'s
     header: the stamp records every uncommitted file the build reads,
     and `--db-base` refuses a stamp that records one, so a refresh
     over a staged unit gives no `--db-base` answer afterwards; and a
     file the build reads that changes while the refresh runs (a
     collection, a landing or a drop does that) makes it exit 3, its
     work thrown away. So a refresh is started as soon as one is needed
     and nothing is staged: the staged units land first. While it runs
     (about an hour, a clean capture build), take a finished unit with
     `lane_clone.py collect N > tmp/<unit>.patch`, which only reads the
     lane (`tmp/` is ignored, so the refresh does not see the file),
     release its lane, and give its reviewer, or its author's next
     round, a lane acquired with `--apply-patch tmp/<unit>.patch`;
     `collect --to-index` (or `git apply --index tmp/<unit>.patch` once
     the lane is released) and `batch_gate.py save` follow after the
     refresh. Reviews and new authors never wait for a refresh; authors
     do not need it, only qualification and collection into the index
     do.
     Run `--db-base` again just before
     collecting the unit, since other ports may have landed meanwhile:
     settle the MANUALs for any file the re-run lists that the dossier did
     not read, and handle a refusal as below. This is what lets a
     night port unit after unit with one database refresh at the start
     and one in the closing checks after it. After a commit that is not a
     port (a fix, an improvement, an upstream commit), `--db-base` either
     answers for a unit, possibly with more conditions MANUAL, or refuses
     it; its header says when. A commit whose every changed path is a
     document (under `docs/` or `.claude/`), a file under a test folder,
     a string catalog (`.xcstrings`) or a file under
     `tools/swift_migration/` other than those that build the database
     is no reason to refuse by itself; its files still go through the
     per-file checks, so a changed Swift test can leave conditions
     MANUAL (decisions.md, 2026-12-14). A refusal that is not temporary waits for
     the database refresh like any other. The starting database refresh
     starts at once, as soon as a candidate needs it and nothing is
     staged, on every night, with fixes or without; it never waits for the
     last fix (the owner, 2026-12-13, approving the proposal to let a fix
     commit not invalidate the code database when it leaves a unit's
     files alone: “Do all six.”). Ports may be qualified and started
     while fixes are in progress (section 2, step 4). Authors start at
     once, at midnight and whenever a slot is free, on every path, also
     while a database refresh runs. While one runs, `qualify_unit.py`
     gives no answer: `--db-base` refuses while the refresh's
     `tmp/codedb/refresh.incomplete` exists (the refresh writes it when
     it starts), and a plain run would read a database being rewritten,
     so run neither. Instead qualify the unit provisionally on the
     database of record: take its path from its line in
     `tmp/classify.txt`, which the last successful refresh wrote, after
     your own check of `hot-paths.md` and the thread conditions
     (section 2, step 4), and brief it on that path. A unit with no
     answer that is not a temporary refusal is qualified provisionally
     the same way, and the database refresh (item 1 of the list below)
     is started for it. After the refresh exits 0, qualify every
     provisionally qualified unit again by this rule before collecting
     it (`refresh.sh --status` first: a plain run when the database is
     current, `--db-base COMMIT` when it is behind, as it is again once
     a unit has landed); a unit whose path changes is redone on the
     path it prints (the owner, 2026-12-14, on a night when no author
     ran from 00:05 to 01:15: “Why did so little work get done?”).
     Running (exit 75): qualify provisionally, as above.
   - **Rule 3.** Read the database refresh's exit status before anything
     depends on it, and change no file the build or the classification
     reads in that checkout while it runs (section 6, "The code
     database").

   The candidates come from `tmp/classify.txt`, which the last successful
   database refresh wrote (`tmp/` is ignored by git and stays in the
   clone from night to night); if it is missing, no unit is briefed before
   a database refresh has exited 0. Authors briefed while a database
   refresh runs are told not to run `qualify_unit.py`, the census or a
   database query until it has ended, and to do meanwhile the work that
   needs none of them (reading the code, the tests, the translation).
   An author briefed on a `--db-base` answer is told
   the COMMIT, runs `qualify_unit.py` with the same `--db-base COMMIT`,
   and is told that `codedb.py` queries and the entry-point census
   answer but exit 3 ("incomplete") on such a database: their rows about
   the unit's own files and the files it reads are current (that is what
   `--db-base` checked), rows marked not current come from files a
   landed port deleted or edited and describe the code before that port,
   and the files `--db-base` lists as unparsed are read by hand for uses
   of the unit. Qualifying again matters because a
   stale database can print a wrong trivial (T8 does not see a subclass in
   a file the database lacks); a unit that no longer prints trivial moves
   to its heavier path ([lifecycle.md §3](lifecycle.md)). The derived data
   below runs in the background and does not delay the first trivial
   units (on the owner's words of 2026-11-25,
   [workflow.md §2](workflow.md)): start item 1 and, when item 5 calls
   for it, the baseline. A light or full unit's author runs its census
   and the dossier's database queries only after items 1 to 3 have
   finished, since they read the database and the run-time method list.
   Before any of this, the session
   reads the closing checks' ledger and last result and acts on them as
   [lifecycle.md §5](lifecycle.md), “At the start of every session”,
   says: a passing result clears pending states, a failure is fixed or
   reverted first, and checks merely owed need nothing at the start.

   Reviewers of trivial units read the author's lane meanwhile. Items 1
   and 5 do not go through the build queue (section 3, "Heavy jobs and
   the machine"), and authors' builds do, at most two at a time at night
   (shared jobs), so at most four builds run at once while they run. Everything named here lives inside the
   clone and is ignored by git: the code database and its inputs in
   `<clone>/tmp/codedb/` (the compile command fragments in
   `cdb-fragments/`, `compile_commands.jsonl`, the database
   `codedb.sqlite`, the refresh's stamp and logs), and build products in
   `<clone>/Build/`.
   1. **The code database and the classification**:
      `tools/swift_migration/codedb/refresh.sh`, the one command that
      brings them up to date (its header is the manual). It runs three
      steps, each only if the one before succeeded: the capture
      (`capture_compile_commands.sh`, one clean Development build of the
      ModernTests scheme with clang writing a compile command fragment
      for every file it compiles; it counts as one of the three builds
      that may run at once and takes as long as any clean build of the
      app), `codedb.py update --accept-removals` (incremental: it extracts
      every Objective-C unit and reads again every Swift module that is
      not current; a whole-tree extraction took about 7 minutes on a quiet
      machine and 20 to 30 minutes under load), and `qualify_unit.py
      --classify`, whose output reaches `tmp/classify.txt` and
      `tmp/classify.json` only when every step succeeded. It runs in the
      checkout that holds the database (the clone at night; a lane has
      none). The three steps are not run by hand, and nothing
      that depends on the database refresh starts before its exit status
      has been read, because whatever runs after a failed database
      refresh works from a half-refreshed database: 0 is success; 3 means
      a file the build or the classification reads changed while it ran,
      so nothing it produced is trusted and it is run again; 5 means a rebase, merge or similar git
      operation is in progress, so it did not start; 11, 12 and 13 name
      the step that failed (capture, update, classify) and the last line
      names its log; 75 means another database refresh is running. When
      the update fails with units recorded with parse errors, the script
      extracts each of those files again once and updates once more
      before it calls the step failed (bugs.md, "`codedb.py update` never
      re-extracts a unit recorded with parse errors"). Classification
      lines about the reflective-site registry or the resource files are
      a warning in the verdict, not a failure, since a database refresh
      cannot change them. A failed database refresh writes no stamp and
      leaves the previous classification in place, so that `refresh.sh
      --status` reports the database as behind. Until the database is current, a query answers
      but exits 3 ("incomplete": some unit is not current) instead of 0 or
      1 (`codedb.py --help`, "Exit status" and "Unit states"). While a
      database refresh runs, no file the build or the classification
      reads changes in that checkout (section 6, "The code database").
   2. **`codedb.py macrolint`** (every macro of the kinds in
      [hidden-callers.md](hidden-callers.md) §6 has a current row in
      `macro-classification.tsv`) and **`codedb.py crosscheck`** (each
      Objective-C unit against its object file under `Build/`; exit 0
      nothing unexplained, 1 unexplained differences, 3 some units not
      compared, for example because their object is older than their
      sources, 2 error). See `codedb.py --help` for their options.
   3. **The run-time method list**, if the OS build changed since it was
      written: `tools/swift_migration/sdk_selectors.py --runtime-methods
      OUTPUT` writes it, with a `# os: NAME VERSION (BUILD)` line to compare
      with `sw_vers`. The entry-point census reads it
      (`entry_points.py --runtime-methods FILE`). `nightly_clone.sh setup`
      copies only `tmp/parked/` and `tmp/stored-state-corpus/` into the
      clone, so the clone has no list until one is written under
      `<clone>/tmp/`.
   4. **`inventory.py summary`**, which recomputes the progress measures
      from the tree; nothing is stored.
   5. **The whole-suite baseline**, if the new commits touched `sources/`
      or `ModernTests/` (`git diff --stat <base>..<new> -- sources
      ModernTests`) and none is on record for this code: run it only when
      `python3 -B tools/swift_migration/closing_ledger.py
      baseline-on-record` exits 1 (exit 0 names a whole suite or a
      combined run that passed outright on the same code, in any
      checkout: its tests and its nullability verdict both, since a
      run with a nullability report outside the baseline would leave the
      night's first gate failing on a report it inherited, 2026-12-15;
      the owner, 2026-12-13, approving the proposal to skip the starting
      baseline when the tree already passed: “Do all six.”). Then run
      `tools/swift_migration/whole_suite.sh
      --no-build-queue` (which runs the whole suite with the nullability
      sanitizer, `sanitizer_tests.sh nullability --parallel`, under the whole-suite
      lock, section 3, outside the build queue) in
      the full-suite lane (`lane_clone.py acquire --full-suite`) on the new
      `HEAD`, so that a failure that arrived with the new code is recorded
      as such and not blamed on the night's first unit. It runs in the
      background; its result is needed only before the session's first
      light or full commit's own whole suite is judged and before a
      closing check's failure is judged, to tell a failure the session
      caused from one it inherited. It is not recorded in the ledger by
      hand: a `whole_suite.sh` run records itself, by the content of the
      checkout's index, when it built and ran the whole suite on a
      checkout whose files are its index (a build failure, an
      interruption or a lock refusal records nothing), so the baseline
      and each gate's whole suite on its assembled tree count, as does a
      combined run the closing checks recorded. "The same code" here leaves out the iOS companion app's
      own files as well as the documents (`closing_ledger.py`'s header,
      the suite fingerprint; the owner, 2026-12-28).
   6. **Lanes.** `nightly_start.sh` released lanes left held by a dead
      session after the refresh; a free lane is reset to the new `HEAD`
      when it is next acquired. A lane you still hold from before is
      released and acquired again.
5. Read [owner-queue.md](owner-queue.md). Act on everything under
   "Answered": do what the answer says, record any resulting rule in
   `decisions.md`, and remove the item.
6. Read `claims.md` to see what was in progress and what is parked. Run
   `tools/swift_migration/erased_generics.py due`; each class it names is
   due for the `improve` commit of [translation-rules.md §10](translation-rules.md).
7. Check for new crash reports and beta assertion failures, and attribute
   any that have arrived ([lifecycle.md §1](lifecycle.md), step 7).
8. Decide what to work on (section 2).

Never wait for the owner. If something needs the owner, add it to
[owner-queue.md](owner-queue.md), park what depends on it, and continue with
other work.

You own the decisions (the owner, 2026-12-14: “I need you to exercise
discretion. Subagents should not make nonsensical decisions like that and
have the final say.”). An author's or reviewer's statement that a rule
forbids going on, or that a unit should be deferred, parked or dropped, is
a recommendation. Check it against what the rule is for, overrule one that
makes no sense, and leave a question to the owner only when the judgment
is truly his. On the night of 2026-12-14 two finished pieces of work were
set aside on a literal reading (`iTermBijection` as hot, `MovingAverage`
as on the full path), and the same day both were found to meet their
rule's purpose, so check such a finding the same night.

## 2. Deciding what to work on

Work out which stage the migration is in, in this order:

1. **Phase 0 is not finished** if any box in section 9 is unchecked. Work on
   the first unchecked item whose dependencies are done. Phase 0 items are
   `tool` and `test` commits and go through the same author and reviewer
   loop as everything else.
2. **Phase 0 is finished but the owner has not approved its end.** Queue the
   request under "Needs a decision" if it is not already there. Meanwhile,
   improve Phase 0 tooling, work on test speed, and prepare dossiers for
   pilot candidates. Do not start pilot ports.
3. **After the two pilot units** the owner allowed further units on
   2026-11-22 ([lifecycle.md §3](lifecycle.md)): one unit in the night of
   2026-11-23, then the ordinary usage rule.
4. **Further units.** At night bugs come first: the scheduled night
   session fixes the bugs in `bugs/` by
   [README.md §5](README.md), “Fixing a bug in the app”, in parallel (the
   owner, 2026-12-13: “You should definitely fix bugs in parallel. Try to
   pick bugs that will not touch the same code.”): choosing in file-name
   order, it launches up to four bug authors together (the
   orchestrator's reading, as for units), each in its own
   lane, on bugs whose fixes will not touch the same code, holds back a
   bug whose fix would touch code that a fix in flight touches until that
   fix lands, and gates and lands each fix as it would a unit, reviewed
   fixes waiting together as one batch (section 3, “Gating reviewed units
   in batches”). Bugs come first (the owner, 2026-11-27: “Do bugs first,
   then ports”): every bug that can be started gets its author before any
   unit does, and a unit takes only an author slot that no bug can use,
   because `bugs/` is empty or every remaining bug has its author, waits
   for a fix in flight that touches the same code, or waits on the owner.
   So ports may be qualified and started while fixes are in review or at
   the gate (section 1, step 4, rule 2). By day a
   session does what the owner asks and fixes bugs when he says so (the
   owner, 2026-11-27: “Night only”). A bug whose fix would change a file
   under a prefix in [reserved.md](reserved.md) waits on the owner (none
   has been reserved since 2026-12-12). Then
   resume anything in `claims.md` that is in progress and not parked. Otherwise take the next eligible unit. When
   `tmp/classify.txt` lists eligible trivial units, prefer a
   batch of them (the owner, 2026-11-24: “Batch trivial units”), smallest
   body first (chosen by the migration and confirmed by the owner on
   2026-11-24: “keep them as is”), each its own commit with its own
   review, under the session's one set of closing checks; otherwise take the inventory
   script's ordering. Before briefing any unit of a batch, follow
   section 1, step 4: `refresh.sh --status` first. A unit is eligible when:
   - it is in the current tier, or it is a giant-class extraction;
   - it is not a hot path, and not listed in `hot-paths.md`;
   - none of its implementation files is under a prefix in
     [reserved.md](reserved.md) (the classification gives such a unit the
     path `reserved`, never trivial, light or full);
   - its subclasses and categories are done
     ([interop.md](interop.md));
   - it is not parked.

   Assign its path as [lifecycle.md §3](lifecycle.md) says. Before a
   unit gets an author, check it yourself against `hot-paths.md` (“What
   counts as a hot path”) and the light path's thread conditions
   ([lifecycle.md §3](lifecycle.md): no lock, no dispatch queue, every
   caller on one known thread, and “One serial dispatch queue is not one
   known thread”), reading the unit's source and its users for where its
   instances live and which threads use them, so that no unit is
   authored on the wrong path or parked after it is finished (on the
   night of 2026-12-14 `MovingAverage`'s instance on a serial queue was
   questioned only after its author had finished). At night,
   run units in parallel; this is an instruction, not a permission (the
   owner, 2026-12-09, after a night that launched one unit and ported
   one). Once units may start (at once, on every path, qualified
   provisionally while a refresh runs, by section 1, step 4), pick up to
   four eligible trivial or light units with no dependency on each
   other (neither uses the other, neither's files import the other's
   header, neither is a subclass or category of the other, and they
   share no file) and launch their authors together,
   each in its own lane (trivial units: the owner, 2026-11-24, “allow
   it”; light units were already allowed; four is the migration's
   number since 2026-12-15: six, the number from 2026-12-14, only
   lengthened each build queue job's wait to 25 to 40 minutes, since
   the queue runs one job at a time; decisions.md). Whenever one lands or is parked,
   qualify the next eligible unit (with `--db-base`, rule 2 of section 1,
   step 4) and launch its author, so that four are in flight until no
   further unit could be committed by the clean stop. Do
   not wait idle on one author: gate and commit each unit as it comes
   back, and launch the next. Commits land one at a time; reviewed units
   waiting together, such as those whose reviews ended while a gate ran,
   are gated together as one batch (section 3, "Gating reviewed units in batches"); whole suites
   serialize through their lock. When a later
   unit's project-file change no longer applies, run `pbxproj_swap.py`
   again in your checkout ([lifecycle.md §3](lifecycle.md), "The project
   file"). By day the owner's one heavy job at a time (section 3) holds,
   so units are authored one at a time. Start no unit that
   cannot be committed by the session's clean stop (the prompt names the
   time; [workflow.md §4](workflow.md)). A database refresh still to run
   is no reason to end early (section 1, step 4).
5. **The current tier is nearly exhausted.** Queue a tier-transition request
   in [owner-queue.md](owner-queue.md) with what was done and any crash
   reports attributed to its ports. Keep working on what remains, on
   giant-class extractions, and on parked units whose queue items have been
   answered.

## 3. Running one step of a unit

A unit's steps are in [lifecycle.md §1](lifecycle.md). Each step that
produces a commit goes through this sequence.

1. **Check the budget** (section 1, step 2). Do this before starting every
   subagent and before every gate run.
2. **Record the step** in `claims.md`: unit, step, date, round 1.
3. **Start the author** (section 4).
4. **Start a fresh reviewer** (section 5) on what the author produced.
5. **Read the findings.** For each blocking finding, decide whether it
   stands. If the author disputes one, weigh the evidence yourself; a test
   that would fail if the finding were right settles it. Record rejected
   findings in the dossier under "Considered and rejected".
6. **If there are blocking findings that stand**, send them to the author,
   then go back to step 4 with a new reviewer. Update the round in
   `claims.md`.
7. **After the fourth review with blocking findings**, consider splitting
   the step into smaller commits. If that is not possible, park the unit
   ([workflow.md §2](workflow.md)) and return to section 2.
8. **When a review has no blocking findings**, run the gate
   ([README.md §5](README.md)). You run it, not a subagent,
   in the full-suite lane ("Build lanes" below), each of its commands
   (the build, the targeted tests, `whole_suite.sh` where
   [README.md §5](README.md), step 3, calls for it: not on the trivial
   path or a full-path step commit) in the build queue
   ("Heavy jobs and the machine" below); the targeted tests run with
   `-nullability`, the whole suite is the nullability run, and
   `gate_lints.py` lints the change ([README.md §5](README.md), steps 2
   to 4).
   When more than one reviewed unit is waiting, they are gated together
   as one batch; a lone unit is held up to 20 minutes for a unit whose
   review is running or which is being collected, and otherwise gated at
   once as a batch of one; and a unit whose review ends while a gate runs
   waits for it ("Gating reviewed units in batches" below).
   If the gate fails, the failure goes back to the author as a finding and
   the loop continues.
   For a change the user can see (a view, a window, drawing, layout,
   keyboard or mouse handling), decide before the commit whether the tests
   cover what the user would see. Usually they do, and no more is needed.
   Only when there is genuine concern that they do not (behavior that only
   a real window shows and no test drives, and a plausible way for the
   change to break it), check it by hand on VM2, which the owner has
   permanently assigned to the migration (2026-12-10), following
   `docs/vm-qa.md` but without asking which VM. Hands-on QA is slow and
   costs many tokens, so it is the exception. Use no other VM without
   asking, and never the owner's Mac. A failure found there goes back to
   the author as a finding. One unit at a time uses the VM. A night
   session has no ssh agent and may not run `ssh` or `scp` itself; it
   reaches VM2 only through `tools/vm/qa.sh --host vm2`, which uses VM2's
   own key, `~/.ssh/iterm2_vm2_qa` (no passphrase; authorized on VM2
   only, so it opens no other host; `tools/vm/vm2_key.sh`; the owner,
   2026-12-10). Never read, print, copy or move that key and never pass
   it to a command yourself: only `qa.sh` and `tools/run_tests_vm.sh`
   use it, and the night's deny rules refuse any command that names it.
   If `qa.sh` cannot reach VM2, treat it like a VM that is not running
   (by day ask the owner, at night record it in the night's report), and
   never work around it by another route. When VM2 is not running or
   does not answer, the night cannot ask the owner to start it: it
   records in the night's report that the change wanted a hands-on check
   and why, and goes on with the unit; it parks the unit
   ([workflow.md §2](workflow.md)) only when the concern is serious
   enough that landing it unchecked would be wrong.
9. **Commit** (section 6).
10. **At the close of a unit**, do the closing updates in
    [lifecycle.md §1](lifecycle.md), step 8, and mark the unit *landed,
    closing checks pending* in `claims.md`. The closing checks run after
    the session, by `closing_checks.py` ([lifecycle.md §5](lifecycle.md));
    a unit leaves `claims.md` when a later session reads that they passed
    over it.

**Gating reviewed units in batches** (the owner, 2026-12-11;
decisions.md). On the night of 2026-12-11 four authors worked in parallel,
but their units landed 35 to 50 minutes apart, because each got a gate of
its own and gates run one command at a time through the build queue. The
owner asked “Could the four ports have run in parallel?”, was offered
batch gating, and answered “Yes.” The rule, by day and at night, for units
of every kind and path, ports and bug fixes alike. The tool is
`tools/swift_migration/batch_gate.py`; its header is the manual.

- *When.* Whenever you come to gate and more than one reviewed unit is
  waiting, they form a batch: units whose reviews ended while a gate ran
  (a unit never joins a gate already running), and units whose reviews
  ended while you were busy with something else. A batch holds up to four,
  in landing order: the order in which their reviews ended. Units beyond
  four wait for the next gate, which runs as soon as this one ends. A unit
  that is the only one waiting is held back only while another unit's
  review is running or its author has handed back and it is being
  collected: the gate then waits for that review to end, for at most 20
  minutes counted from the end of the first unit's review, and gates what
  is ready together, up to four. When no other unit is that close, the
  lone unit is gated at once as a batch of one (the owner, 2026-12-13,
  approving the proposal to batch the gates: “Do all six.”). The 20
  minutes are less than one whole suite, so a fix held back never waits
  longer than a gate of its own would have cost the next one.
- *Why four.* When four was chosen, at most three authors worked at
  once at night, and a fourth unit could be launched when one landed, so
  four covered what could queue behind one gate. Four authors (six
  from 2026-12-14 to 2026-12-15) can queue as many; the cap stays at four because a batch
  whose failure names no unit is gated again one unit at a time
  (below), so a larger batch would risk losing more time
  than it saves, and a whole-suite failure over many units is harder to
  attribute.
- *Why a tool, and what it guarantees.* Your index holds every staged
  unit's change at once, so a file two units change (the bridging header,
  which most ports edit, and the project file) holds both units' hunks
  there. `batch_gate.py` therefore builds each unit's step from that unit's
  own saved patch, in a temporary index, makes each project-file swap
  again on a copy, records a tree per unit, and commits each unit from its
  tree: each commit holds exactly what its unit's commit would hold alone,
  and the last commit's tree is the tree gated. `pbxproj_swap.py` derives
  its new identifiers from the file names and targets, so a swap made
  again, and an assembly made again, gives the same bytes. It touches your index,
  your working tree and HEAD only in `land`, `abandon`, `cleanup`,
  `replace` and `drop`; it refuses, changing nothing, when a precondition
  fails, and it never overwrites a change in your working tree that your
  index does not hold (it names the paths; stage or discard them first).
- *Every unit lands through the tool.* A unit gated alone is a batch of
  one (`assemble UNIT`, the gate, `passed`, `land`), also when no other
  unit is staged, so that its record is closed when it lands; a unit is
  never committed by pathspec. A reviewer's lane, while another unit is
  staged, starts from `batch_gate.py assemble UNIT --patch-only <file>`
  and `lane_clone.py acquire --apply-patch <file>`, since `acquire
  --apply-staged` takes whole files from your index and would carry the
  other staged units' hunks in a shared file into the review.
- *Recording a unit.* Every time you collect a unit for the first time,
  stage it, then record it: `lane_clone.py collect N > <file>`, `collect N
  --to-index` (or the skill's collect step), then `batch_gate.py save
  UNIT --path <path> --patch <file> --swap '<arguments>'`, where the
  arguments are those of the `pbxproj_swap.py` command the author ran
  and reported (section 4), without `--project`, with `--swap` given once
  per run in the order the author ran them (a commit porting two units
  runs it twice); give `--project-hunks` instead for a project-file change
  not made by the swap. `save` refuses,
  recording nothing, a unit whose change is not in your index, so a
  refused `--to-index` leaves no record behind; and it refuses `--swap`
  arguments that, run on HEAD's project file, do not add and remove the
  lines the author's patch adds and removes there (identifiers aside), so
  a wrong guess fails at once instead of reaching the gate. The paths the
  unit's commit leaves out are computed, never judged: a dossier under
  `docs/swift-migration/units/` unless the unit is on the full path (the
  light path's dossier is never committed, [lifecycle.md §3](lifecycle.md)),
  plus any `--leave-out PATH`. When a unit that is already recorded is
  collected again (a later round, or the way back below), use
  `batch_gate.py replace UNIT --patch <file>` instead of `collect
  --to-index` and `save`: it takes the old change out of your index and
  puts the new one in, and keeps the patch it replaced as
  `tmp/units/<name>.patch.old`. Add `--path <path>` when the unit's path
  changed (a light unit made full keeps its dossier in its commit).
- *Records never go stale.* Every `batch_gate.py` command that reads the
  records first compares each unit recorded as staged with HEAD and your
  index: one whose change HEAD already holds is marked landed (its
  clean-up still due), and one whose change is in neither (taken out by
  hand, or by the clean stop) is marked absent, which every command
  ignores until the unit is staged and saved again. One only part of
  whose change is in your index (some of its files committed or put back
  by hand) is marked partial, and `cleanup`, `land`, `abandon`, and
  `replace` or `drop` of any other unit refuse until it is taken out whole
  with `batch_gate.py drop UNIT`, or, if nothing of it was committed, put
  back whole with `batch_gate.py replace UNIT --patch
  tmp/units/<name>.patch` (which cannot apply once HEAD holds part of
  it). So take a unit out only
  with `drop` (to park it, for example), never by hand. The clean stop
  ([workflow.md §4](workflow.md), "Stopping cleanly") leaves `tmp/units/`
  and `tmp/batch/` as they are; the patch it saves in `claims.md` is what
  resumes a unit. At the start of a session, run `batch_gate.py list`: the
  units the stop took out show as absent, and a resumed unit is collected,
  staged and recorded again with `save`. An assembly left from an earlier
  session is replaced by the next `assemble`; one that is partly landed
  is first ended with `batch_gate.py abandon` (below).
- *The gate.* `batch_gate.py assemble UNIT...` in landing order. A unit
  whose patch does not apply after the earlier units', or whose swap is
  refused, is left out whole and reported; it takes the way back below.
  Then `lane_clone.py acquire --full-suite --apply-patch
  tmp/batch/batch.patch`, and in that lane, each command in the build
  queue: one build, with no new warning and none
  from a file any unit touches; one run of `tools/run_tests.expect
  -nullability` naming every unit's targeted tests, without `-parallel`,
  ending in `Verdict: PASS`; then, in the lane, `gate_lints.py` with one
  `--message` per unit (its message file), whose last line must be
  exactly `Gate lints: PASS` or, for a file the type-aware lint could
  not compile, `Gate lints: NOT CHECKED (N file(s)), no findings` (put
  the files and the reason it names in that unit's commit message; any
  finding fails the gate); and one
  whole suite through `whole_suite.sh` (with the nullability
  sanitizer) when any unit of the batch would get one alone ([README.md §5](README.md), step 3), so a batch of trivial
  units and full-path step commits runs none. The gate's other steps (`dossier_cap.py`, new files
  added) apply to each unit as they would alone. When all of it passed,
  `batch_gate.py passed --lane <the gate lane>` records the verdict for
  exactly this assembly.
- *Landing.* `batch_gate.py land --message UNIT FILE [--message UNIT
  FILE]...`, the flag once per unit, each with its message file and its
  own trailer (UNIT is the name given to `save`, or that name without its
  directories). Each unit lands as its own commit, in landing order. The
  tool refuses, committing nothing, unless the pass was recorded for this
  assembly and no unit of it was collected again since it was assembled
  (a `replace` after `passed` means assembling and gating again); and
  before each commit unless HEAD is exactly the commit the unit was
  gated to land on. So commit nothing else until the batch's last unit
  has landed: do the units' closing updates (step 10) after it. While a
  database refresh runs, nothing is landed (section 6, "The code
  database"), batch or not.
- *A landing that stops part way.* The pre-commit hook sees a unit's
  change for the first time in `land`, since authors never commit, and it
  refuses content (an added `@synchronized` without `ITNonnilLock`, an
  untranslated string). When a commit of the batch is refused, the units
  landed before it stand. If the cause lies outside the unit's change (a
  hook that could not run, a full disk), remove it and run `land` again:
  the gated trees have not changed, and it resumes with the refused unit.
  If the unit's own content was refused, run `batch_gate.py abandon`: it
  ends the assembly where it stopped, keeps the remaining units staged,
  and runs the clean-up (when the clean-up would refuse, `abandon`
  refuses first and leaves the assembly as it is, so fix what it names
  and run `abandon` again). The refused unit goes back to its author as a
  blocking finding, comes back through `replace` and a review as step 8
  says, and is gated again; the units after it are assembled and gated
  again as the next batch. A commit that something else made between the
  batch's commits also stops `land`, and is handled the same way with
  `abandon`. If the tool stopped right after one of its commits, before
  recording it, `land` run again recognizes that commit as the unit's
  (its parent is the commit expected and its tree is the unit's) and
  goes on.
- *The clean-up.* `land` and `abandon` end by running `batch_gate.py
  cleanup`, and exit with its status; run it yourself only after it
  refused (it names any path whose working-tree change it would
  overwrite) or after a unit was marked landed outside the tool. It sets
  each landed unit's paths in your index and working tree to HEAD, plus
  the changes of units still staged that share them; it leaves every
  path of a staged unit whose patch no longer applies on HEAD exactly as
  it is, a merge you made there by hand included, and reports that unit:
  it takes the way back. A landed unit's left-out paths (its light-path
  dossier) stay staged until its close, when `batch_gate.py drop UNIT`
  takes them out of the index and keeps them under `tmp/units/`. Its
  last check, that every staged path belongs to a recorded unit, exits 5
  and names the paths when it does not hold; then find which unit each
  belongs to before anything else is committed. `batch_gate.py drop
  UNIT` also takes a parked unit's change out of your index.
- *The way back for a unit left out.* Its saved patch will not apply on
  HEAD once the unit it conflicts with has landed (two ports that remove
  adjacent lines of the bridging header are enough), so it gets a new
  patch first. Its author, or a new `migration-author` if its author is
  gone, works in a lane acquired at the new HEAD: it applies the saved
  patch (`tmp/units/<name>.patch`) with `git -c rerere.enabled=false
  apply --index --3way`, resolves each conflict by keeping HEAD's lines
  and making the unit's own change and nothing else, rebuilds, reruns the
  unit's targeted tests and hands back. You collect it into a file and
  run `batch_gate.py same-lines tmp/units/<name>.patch <file>`: exit 0
  (the two add and remove the same lines, outside the project file and
  dossiers) means the change is mechanical and needs no new review; exit
  1 means a fresh reviewer reviews it as a new round. Then `batch_gate.py
  replace UNIT --patch <file>`, and the unit is gated, alone or in the
  next batch.
- *Trees between the commits are not gated.* Of a batch's commits, only
  the last one's tree was built and tested; the trees of the commits
  before it were not built or tested as such. This is accepted. Each unit
  was built and its targeted tests run by its author, in its own lane, on
  a tree without the other units of the batch; the units' patches applied
  one after the other without a conflict, and the swaps either compose or
  are refused; the final tree passed the gate; and the next gate and the
  session's closing checks run on trees that contain it. What is given up
  is the certainty that each earlier commit of the batch builds alone,
  which matters only to someone who bisects or reverts one of them, and a
  revert is a change that goes through the gate in its own right.
- *A batch gate that fails* lands nothing from the batch (no `passed`,
  so `land` refuses). When every failure names one unit unambiguously (a
  compile error in a file that only that unit changed, or a failing test
  that is among that unit's targeted tests and no other unit's), each
  unit so named goes back to its author as a blocking finding, as step 8
  says, and the rest are assembled and gated again as a batch (or as a
  batch of one). The finding names the other units of the batch and their
  changes, since a compile error in one unit's file can come from another
  unit's change (a renamed method its new Swift calls); an author who
  finds that is the cause says so, and you then gate the units one at a
  time. When the only failure is a test outside every unit's targeted
  tests in the whole suite, first run that test alone on the batch tree,
  in the same lane, through the build queue: if it fails again, the
  failure is real; if it passes, it is judged by the definition of a flaky
  test in [test-speed.md §3](test-speed.md) and handled as section 10
  says, as it would be for a single unit. Any other failure (a compile
  error in a file no unit changed, a real failure outside every unit's
  targeted tests, a stall) means the batch's units are gated one at a
  time, in landing order, each as a batch of one, each landing if it
  passes; units whose reviews end meanwhile wait until these single gates
  are done. A whole-suite failure that the baseline shows was inherited is
  judged as for a single unit ([lifecycle.md §5](lifecycle.md)).
- *The record.* The night's report says which units were gated together,
  and for a batch that failed, what failed and how it was resolved.

**Build lanes.** Agents that change code or run builds each work in their
own checkout, so that they neither wait on one shared `Build/` nor
overwrite each other's working tree (decisions.md, 2026-11-20). The tool is
`tools/swift_migration/lane_clone.py`, run from your own checkout (the
owner's checkout in the day, the nightly clone at night); its header is
the manual.

- Each author or reviewer that builds or tests works in a lane: run
  `lane_clone.py acquire --purpose "<unit> <role>"` and give the agent the
  path it prints (section 4). For a reviewer, or an author in a later
  round, add `--apply-staged <the unit's paths>` so that the lane starts
  from the change as it stands in your index; while another unit is
  staged, use `--apply-patch` of the file `batch_gate.py assemble UNIT
  --patch-only <file>` writes instead ("Gating reviewed units in batches"
  above), since `--apply-staged` takes whole files and would bring the
  other unit's hunks in a shared file.
- At most four author lanes are held at once at night (the night's number
  of authors), and their builds run in the build queue, at most two at
  once.
  Reviewers' lanes come on top of the four: the night prompt has the
  orchestrator create the night's number of lanes plus three (two for
  reviewers that build, one for the gate), and when `acquire` finds no
  free lane, it waits for one.
  The highest-numbered lane is kept for
  the gate's full-suite run and is handed out only to
  `acquire --full-suite`; you run the gate (section 3, step 8) there,
  always with `--apply-patch tmp/batch/batch.patch` from `batch_gate.py
  assemble`, as a batch or a batch of one ("Gating reviewed units in
  batches" above).
- Take an agent's change with `lane_clone.py collect N` to read it, then
  `collect N --to-index`, which applies it to your index and working tree
  and refuses a patch that does not apply cleanly, one that changes a
  submodule, and one that touches an Xcode project file unless you pass
  `--allow-project` after reading that part of the diff. After it,
  record the unit with `batch_gate.py save`, which refuses a unit whose
  change is not in your index; for a unit already recorded use
  `batch_gate.py replace` instead of `--to-index` ("Gating reviewed units
  in batches" above). Then free the lane with `release N`.
- A unit lands only through `batch_gate.py land`, as a batch or a batch
  of one ("Gating reviewed units in batches" above), never by pathspec.
  Any other commit (the session's document commit, a `tool` commit) is
  by explicit pathspec (`git commit -F <message file> -- <paths>`), never
  everything staged: units' changes share the index. Note that `git
  commit -- <paths>` commits the working-tree version of those paths, not
  what is staged for them.
- At the start of a session, run `lane_clone.py status`: a lane whose holder
  is dead (an earlier session that was killed or ended) shows as `stale`.
  `release --stale` frees every such lane and saves its uncollected work as
  patches under `<lanes>/saved/`, naming each one. In the unattended night
  `nightly_start.sh` has already done this before you start and logged it
  in `nightly_start.log`.
- A lane has no code database of its own. Agents query your checkout's
  database read-only by its absolute path, with your checkout's
  `codedb.py`: a `codedb.py` of another schema version refuses to query
  it, and its `update` would rebuild it. The lane instructions in the
  tool's header say this. A lane whose code database tools differ from
  your checkout's (a unit that changes the extractor) builds and passes
  its own binary with `--extractor`, and its tests name a lane-local
  binary: `codedb.py` refuses to rebuild another checkout's binary, since
  a lane's tests once replaced the main checkout's during a re-extraction.
- Lanes live beside your checkout, in `<checkout>.lanes/`. The nightly
  clone's are in `<clone>.lanes/`, which the session is allowed to edit
  ([workflow.md §4](workflow.md)).
- *Scratch and disk space* (decisions.md, 2027-01-01, after migration
  scratch filled the disk). A released lane's records (mutation records,
  test logs, a light-path dossier) stay for four hours
  (`SWIFT_MIGRATION_LANE_SCRATCH_HOURS`), then go at the next `acquire`
  of that lane or the next `lane_clone.py prune`, which keep the code
  database capture, the nullability build and the lint's reader binary.
  `acquire` hands out the free lane released longest ago, so a lane just
  released is the last to be reused. A review that will take longer than
  four hours keeps the author's lane held, or collects the records first.
  `nightly_start.sh` runs `prune` after `release --stale`; when space is
  short, `prune --all` clears every free lane whatever its age. Each
  sanitizer run and each closing checks run deletes the older run folders
  of its kind, keeping the newest three and any that may still be
  running. A whole suite (`whole_suite.sh`, `sanitizer_tests.sh` with no
  test names) and `closing_checks.py` refuse to start, with exit status
  28, when the volume has less free space than
  `SWIFT_MIGRATION_MIN_FREE_GB` (default 50): free space (`prune --all`
  first) and run it again. `prune --all` holds each free lane's lock
  while it clears it, so run it when no `acquire` is expected (an
  `acquire` during it may make a new lane, or a full-suite `acquire` may
  find its lane locked).

**Checking on running agents** (the owner, 2026-12-11: “You should
always check on running agents once an hour to make sure they are making
progress.”; decisions.md). By day on 2026-12-10 an author sat stalled for
hours waiting for a notification that never came while the orchestrator
waited for its hand-back, and the night before an author lost 25 minutes
the same way. By day and at night:

- *At least once an hour,* check every author and reviewer that is
  running for actual progress, not merely for a message from it. When you
  launch an agent, touch a marker file for its lane,
  `tmp/agent-check-<lane>`, and touch it again at each check, so that its
  modification time is the last check's. Since then, progress is any of:
  a file in its lane changed (`find LANE -newer tmp/agent-check-<lane>
  -type f -not -path '*/.git/*' | head -1`; build products under `Build/`
  count, since a build writes them, and so does a reviewer's report under
  the lane's `tmp/`); a process is running in its lane (`ps -axo
  pid,etime,command | /usr/bin/grep -F LANE`, ignoring the search
  itself); or its build queue job started, ended or wrote to its log
  (`build_queue.py status`, and the job logs under the lanes directory's
  `build-queue-jobs/`). A job still waiting for the queue behind someone
  else's is waiting, not stalled.
- *A nudge.* An agent that shows none of these is sent a message with
  SendMessage: continue the task in the foreground; if it is waiting for
  a build or test, run `build_queue.py wait JOB` again instead of waiting
  for a notification; and reply in one line saying what it is doing. A
  reviewer that reads and builds nothing changes no file until it writes
  its report, so for one that has not written it yet the nudge is the
  check. A reply that says what it is doing, or progress seen at a later
  check, lets it continue.
- *Replacement.* An agent that has neither replied nor shown progress at
  the first check 15 minutes or more after the nudge (by day 15 minutes;
  at night, where checks come at the returns of waits and the monitor's
  expiries, 15 to 30 minutes) is replaced: stop its build queue jobs
  (`build_queue.py stop JOB`), stop the agent with TaskStop, and start a
  fresh agent of the same role in the same lane, with the original brief.
  A new author is told that it takes over unfinished work and is given
  the lane's current diff ([workflow.md §1](workflow.md): the new author
  works from the dossier and the current diff); a replaced reviewer's
  review starts over with a fresh reviewer, as every review does. The
  night's report lists each nudge and each replacement.
- *Without sleeping, by day:* when the first author or reviewer starts,
  create a recurring scheduled check at most an hour apart (CronCreate,
  or the `/loop` command) that does the above, and delete it when none
  runs.
- *Without sleeping, at night:* CronCreate and ScheduleWakeup are denied
  (`nightly_start.sh`), and an idle session gets no turn until something
  arrives. So check whenever any foreground wait returns
  (`build_queue.py wait`, `suite_guard.py wait`) and an hour has passed
  since the last check. And before ending a turn while an author or
  reviewer runs, make sure one monitor of yours is armed: the Monitor
  tool, which the night does not deny and which is loaded with ToolSearch
  (`select:Monitor`) before its first use, with `timeout_ms` 1800000 (its
  maximum, 30 minutes) on a command that prints nothing, `tail -f
  /dev/null`. Arm one only when none armed by you is still running: keep
  the task id Monitor returns, and treat that monitor as running until
  its expiry notice or its end arrives; TaskStop with that id cancels it,
  for example when no agent is left running. Its expiry notice is meant
  to give the session a turn, in which it checks if an hour has passed
  and arms a new monitor if agents still run. That an expiry notice gives
  an idle night session a turn has not yet been observed. If it does not,
  the session gets a turn only when an agent finishes, a message arrives,
  or the clean stop's line is typed, and the check happens at those
  turns. The night's report says whether expiry turns arrived.

You may run several units at once when they do not touch the same files.
Every commit gated alone, and the last commit of every batch, must be
built and tested against the tree it lands on: the gate runs in the
full-suite lane on your current `HEAD` with the batch's changes applied
(a unit gated alone is a batch of one), so that the batch's last commit
lands on the tree gated ("Gating reviewed units in
batches" above). The project-file swap is staged before the gate
([lifecycle.md §3](lifecycle.md), "The project file").

**Heavy jobs and the machine** (the owner, 2026-11-23: decisions.md). A
heavy job is a whole-suite run, any suite run under a sanitizer, a full or
`x86_64` build, or a code database capture.

- *While the owner is using the machine:* at most one heavy job at a time
  across you and every agent you started, each started with `nice -n 15`.
  If he says the machine is slow, stop your processes first and find the
  cause afterwards.
- *One whole suite at a time, by day and by night* (the orchestrator's
  decision of 2026-11-24, recorded in decisions.md and open to the
  owner). At most one whole-suite run, plain or under a sanitizer or coverage, at
  a time across you and every agent you started. Builds and targeted
  test runs go through the build queue, below, by day and by night. The tools enforce the
  whole-suite part: `sanitizer_tests.sh`, `fast_tests.sh`,
  `coverage_tests.sh` and `test_load_profile.py run` with no test names,
  and `tools/swift_migration/whole_suite.sh` (the gate's whole suite,
  `sanitizer_tests.sh nullability --parallel` since 2026-12-15), hold a
  machine-wide lock for their test step,
  wait for it saying who holds it, and with `--no-wait` fail at once
  (exit 75). A holder that died leaves no lock (`suite_guard.py`'s
  header). Run the whole suite through `whole_suite.sh`, never
  `run_tests.expect -parallel` directly. The owner, after the night of
  2026-11-24: “We need this process to be reliable.” That night the session started
  the thread, integer and nullability sanitized whole suites at once,
  one per lane: five test hosts each entered a test that waits with no
  deadline for a dispatch or XPC callback that was never delivered (the
  cause, confirmed by observation the same day with the screen locked:
  AppKit's window open and close animations never finish while the screen
  is locked, each parks a user-interactive dispatch thread, and at 80 the
  dispatch pool is exhausted, so global-queue work and XPC replies stop in
  that host; bugs.md, “Dispatch threads pile up in a long-running test
  host”; test hosts now launch with `-NSAutomaticWindowAnimationsEnabled
  NO`; the allowances, the watchdog and the lock remain needed for any
  other cause),
  nothing had a per-test timeout or a stall watchdog, and the session
  waited on the jobs without a bound until it was killed at the hard
  limit with no report. Running three suites at once was not found to be
  the cause (the hangs were per host, and memory pressure was normal);
  one suite at a time bounds the memory in use and makes a failure
  attributable to one run.
- *The build queue: builds and test runs in turn per checkout, by day
  and by night* (the owner, 2026-12-10; decisions.md). Every build and
  test run that an author, a reviewer or you start in your checkout or its
  lanes goes through `tools/swift_migration/build_queue.py` (its header is
  the manual): one lock in your checkout's lanes directory, so the nightly
  clone's queue and the owner's checkout's do not block each other. On the
  night of 2026-12-09 three authors' builds and the gate ran together,
  with load averages of 88 to 177. A job is exclusive, running alone,
  unless it is started with `--shared`, which authors and reviewers use
  for builds and targeted test runs in their own lanes (and scripts that
  run only those, such as `mutation_run.py`) and nothing else; shared
  jobs run two at a time at night (`SWIFT_MIGRATION_NIGHTLY=1`) and one
  at a time by day, two of one lane never together, and an exclusive
  job waits for running shared ones while nothing queued behind it
  passes it, except that a shared job passes another lane's shared job
  that waits only for a job of its own lane (decisions.md, 2026-12-17:
  approved by the owner on 2026-12-16, after authors' jobs of the night
  of 2026-12-16 waited up to an hour; the lanes share no build state, and
  the migration's suite scripts, through `suite_guard.py`, refuse to run
  a whole suite inside a shared job; a bare `tools/run_tests.expect`
  whole run is not refused and must never be started shared). A build or
  test is always run as two foreground commands: `build_queue.py start
  [--shared] -- COMMAND`, with `--shared` exactly as above, which returns at
  once with a job id, then `build_queue.py wait JOB` with a Bash timeout
  of 600000 ms, which returns the command's own exit status with the
  last 40 lines of its log when it has ended, or exit 86 and a line saying
  it is still running (and whether it still waits for the queue) after
  170 seconds, under the 180 seconds after which a subagent's Bash tool
  moves a command to the background whatever its timeout (decisions.md,
  2026-12-17); then the same wait is run again. A time limit on a job goes
  inside the queued command, never around `build_queue.py wait`, whose
  time includes the wait for the queue (decisions.md, 2026-12-14).
  `build_queue.py stop JOB`
  ends a job, queued or running, and its whole process group, after
  giving the command 120 seconds to clean up. No turn ends to wait for a
  notification, since the Bash tool moves a command still running after
  600 seconds to the background and a waiting agent may never see its
  notification. `whole_suite.sh`, `sanitizer_tests.sh`, `fast_tests.sh`,
  `coverage_tests.sh` and `runtime_snapshot.sh` take the queue
  themselves for their whole run, so they hold it however they are
  started; `tools/build.sh`, `tools/run_tests.expect`, the `x86_64`
  build and the closing checks' `refresh.sh` do not, and are started
  through `build_queue.py start`. The gate's commands take the queue one
  at a time, so an author's build can run between the gate's build and
  its whole suite but never beside either. The closing checks take it as
  well: `closing_checks.py` starts each check through the queue of the
  checkout it runs in. The queue is always taken before the machine-wide whole-suite
  lock, never while holding it. The starting database refresh and the
  baseline of section 1, step 4 run outside the queue (the baseline as
  `whole_suite.sh --no-build-queue`), since they would hold every author
  back for their whole run. The queue is not fair, and a whole suite that
  holds it while waiting for the whole-suite lock (behind the baseline,
  or another checkout's suite) holds the authors back meanwhile (bugs.md,
  “The build queue is not fair”).
- *Every suite run has a bound.* Each test gets XCTest's time allowance,
  and each suite script has a stall watchdog behind it, described below.
  The watchdog watches the test step only: each script builds in a step
  of its own before it, so a cold build on a loaded machine is not taken
  for a hung run (until 2026-12-15 `whole_suite.sh` ran
  `tools/run_tests.expect -parallel`, whose 300-second no-output
  watchdog counted the build and twice stopped the baseline of the night
  of 2026-12-15 in a silent module emit). Never wait on a background job without a bound. Every build and
  test run, the suite scripts included, is started with `build_queue.py
  start` and waited on with `build_queue.py wait` (the build queue,
  above). Only the two jobs that run outside the queue, the starting
  baseline (`whole_suite.sh --no-build-queue`) and the starting database
  refresh, are started in the background directly: the scripts print
  their pid first, and `python3 tools/swift_migration/suite_guard.py wait
  --pid PID --seconds 540`, run in the foreground with a Bash timeout
  above that, returns when the job ends (0) or the bound passes (3).
- There is no load threshold, by day or by night: waiting for a load
  figure, or killing a job because of one, only made checks fail
  (2026-11-23). The lock is sequencing, not a threshold.
- *A test or tool that takes the machine is a defect to fix, not something
  to schedule around.* A test that uses many cores at once, spins while it
  waits, or runs for minutes is fixed or disabled (the owner: “if a test
  does something absurd like use 1400% disable or fix the test”), and the
  cause is recorded in bugs.md.

On 2026-11-23 a resumed night session ran a sanitized whole suite, an
`x86_64` build and a database capture together by day; the load average
passed 400.

The scripts that run heavy jobs have options to control them (each
script's header is its manual):
- The per-test time allowance (2026-11-24): `sanitizer_tests.sh`,
  `fast_tests.sh`, `coverage_tests.sh` and `test_load_profile.py run`
  give xcodebuild `-test-timeouts-enabled YES
  -default-test-execution-time-allowance N
  -maximum-test-execution-time-allowance M`, so that XCTest fails a test
  that runs longer than N seconds instead of the run waiting for hours.
  Options `--test-allowance-seconds N` and `--max-test-allowance-seconds
  M` (M defaults to N; 0 turns it off). Defaults: 120 seconds, 300 under
  the thread sanitizer, 60 for the fast tier. The evidence, from the
  night's result bundles of 2026-11-24: in the integer and nullability
  runs (about 24,600 test cases) no test that passed took over 6.3 s, and
  the tests that failed stopped at their own waits of 10 to 90 s; in the
  thread run, whose hosts hung after about 900 cases, no test that passed
  took over 13.1 s. (The slowest test known,
  FramerFlowTwoHopSimulationTests'
  testANestedFloodRecoversWhenAJitteryOuterHopSpeedsUp, up to 271 s with
  the address sanitizer, is skipped unless
  ITERM2_FRAMER_SIMULATION_TESTS=1, so it is not evidence here.) So 120 s
  is about nine times the slowest passing test and above the longest
  wait a test sets for itself (90 s); under the thread sanitizer most of
  the suite has never been timed, so 300 s; the fast tier, without a
  sanitizer and without the slow tier, 60 s. XCTest rounds an allowance
  up to whole minutes. ModernTests.xctestplan sets no test timeouts and
  no test calls `executionTimeAllowance`, so the flags decide. What XCTest
  does when a test runs out of time, observed in a real run on 2026-11-24
  with a 60 s allowance: it prints “Test Case '...' exceeded execution
  time allowance of 1 minute”, still prints the test as passed (83 s) when
  it finishes, prints “Restarting after unexpected exit, crash, or test
  timeout” and goes on in a new host (in the same result bundle
  directory, with a second Session log), lists the test under “Failing
  tests”, and ends with TEST FAILED and exit status 65. Under
  `xcodebuild test-without-building` (`fast_tests.sh`) there is no such
  line: the test prints only “failed ... (60.000 seconds)”, its duration
  the allowance rounded up to whole minutes, and the run fails the same
  way. The scripts count both forms apart, after the summary (“Tests that
  exceeded or probably exceeded their time allowance: N”), the second as
  probably exceeded.
  A spindump attachment was not looked for.
  `tools/run_tests.expect`
  cannot take the flags (it turns every argument but `-parallel` into a
  test name); adding them to its `spawn xcodebuild test` line is a change
  only the owner may make.
- The stall watchdog, the backstop behind the allowance (2026-11-24):
  `sanitizer_tests.sh`, `fast_tests.sh` and `coverage_tests.sh` run their
  test step under `suite_guard.py run` on a pseudo-terminal (through a
  pipe xcodebuild's output was block-buffered: that night each test.log
  stopped mid-line minutes before its tests hung) with the result bundle
  in the run directory. The progress signal is each test host's output in
  the bundle (`Staging/1_Test/Diagnostics/<configuration>/ModernTests-<uuid>/StandardOutputAndStandardError.txt`):
  a host inside one test with no other test event for `--stall-seconds`,
  or no test progress anywhere for that long, stops the run. Before the
  kill, the run directory's `stall/` gets each host's test in progress, a
  `sample` and thread count of each of this run's test hosts (never the
  owner's iTerm2), the process list, `memory_pressure -Q`, `vm_stat`,
  `vm.swapusage` and the log's tail; then the script exits 124
  (`sanitizer_tests.sh` marks summary.txt STALLED). Defaults: the larger
  allowance plus 300 seconds (420, or 600 under the thread sanitizer, 360
  for the fast tier; 600, or 300 for the fast tier, with the allowance
  off); 0 turns it off. `whole_suite.sh` is `sanitizer_tests.sh
  nullability` and has its defaults. A targeted `tools/run_tests.expect`
  run without `-nullability` keeps that script's own watchdog (300
  seconds with no output, the build included; `RUN_TESTS_STALL_SECONDS`
  changes it); with `-nullability` it runs `sanitizer_tests.sh
  nullability`, whose build has no watchdog.
- `sanitizer_tests.sh thread --parallel` is refused: the thread mode runs
  serially (thread-baseline.md section 4); the night of 2026-11-24 ran it
  in parallel anyway.
- `sanitizer_tests.sh` and `coverage_tests.sh`: `--parallel` runs two
  workers, the cap of `tools/run_tests.expect -parallel`, and
  `--workers N` changes the count. `sanitizer_tests.sh --skip
  ModernTests/Class[/test]` (repeatable) leaves a class or test out, so a
  sanitized whole suite can run without a test the owner has excluded.
  `fast_tests.sh` runs two workers too, `--workers N` to change it.
- `sanitizer_tests.sh combined --parallel`, the closing checks' first run
  ([lifecycle.md §5](lifecycle.md)), is the plain whole suite with the
  nullability and integer checks compiled in, so its nullability verdict is
  the one described here; it ends with three verdicts (tests, nullability,
  integer) and `Combined verdict: ...` (its header gives the exit
  statuses). A test that fails only in it is isolated by rerunning that
  class in the plain suite and under each single sanitizer.
  `sanitizer_tests.sh nullability` with no test names
  does not abort on a violation: the tests go on and the run
  fails on every report outside the nullability baseline
  (`docs/swift-migration/nullability-baseline.tsv`, [nullability.md
  §7](nullability.md)), listing the tests where the stack shows them.
  A report outside the baseline fails the closing checks. The baseline
  has been empty since the evening of 2026-11-23, and an entry is added
  only with the owner's word (decisions.md, 2026-11-23 and 2026-12-08). It was first
  generated on 2026-11-23 (69 entries). Generate or refresh it in the
  checkout that ran the whole-suite `--collect` run, with that checkout's
  script (or pass `--root`):
  `python3 -B tools/swift_migration/sanitizer_summary.py
  --write-nullability-baseline docs/swift-migration/nullability-baseline.tsv
  tmp/sanitizers/runs/nullability-<time>/reports`. It prints every entry
  added; a refresh that adds entries is a reviewed change, each added entry
  needing a row in nullability-triage.md. Entries not seen are kept unless
  `--drop-unseen`. The aborting form (test names given, without
  `--recover`) is for targeted classes only, since each violation
  relaunches the test host.
- `--jobs N` (xcodebuild `-jobs N`) limits the build tasks that run at
  once, on `sanitizer_tests.sh`, `coverage_tests.sh`, `fast_tests.sh`,
  `sanitizer_app.sh`, `perf_baseline.py run` and
  `codedb/capture_compile_commands.sh` (with or without
  `--other-projects`), and `codedb/refresh.sh`, which passes it to the
  capture. A limit makes a build gentler and slower; it is not
  a load threshold, and no script checks the load. The one exception is
  `perf_baseline.py`, which waits for a quiet machine before it measures:
  a baseline taken on a loaded machine measures the load, so that check is
  a precondition of the measurement (the owner, 2026-11-22), not a
  scheduling rule.
- `nice -n 15` before a script reaches xcodebuild, its build service
  (`SWBBuildService`, a child of xcodebuild) and the compilers, but not the
  test hosts: xcodebuild has them launched by launchd (parent pid 1), so
  they run at normal priority whatever the script's.

## 4. Briefing the author

The author is an Opus subagent. It knows nothing except what you give it.
Give it:

- The unit, the step, and the commit kind ([README.md §5](README.md)).
- The instruction to read [README.md](README.md) in full first, then the
  topic files for this step, which you name explicitly from the table in
  [README.md §1](README.md).
- The dossier (`units/<name>.md`), or for step 2, the instruction to write
  it within its cap ([lifecycle.md §4](lifecycle.md)); a trivial unit has
  none, and gets its `qualify_unit.py` output instead.
- `traps.md` and `bugs.md`, and for a `fix` commit the bug's file in
  `bugs/`.
- The exact scope: which files and which methods, and what must not be
  touched.
- If it builds or tests, its lane: the path `lane_clone.py acquire`
  printed, and the lane instructions from the header of
  `tools/swift_migration/lane_clone.py`, pasted with `LANE` replaced by
  that path (section 3, "Build lanes").
- What it runs (the owner, 2026-12-10 and 2026-12-15; decisions.md):
  only a plain build (`tools/build.sh`) and the unit's tests with the
  nullability sanitizer (`tools/run_tests.expect -nullability <tests>`,
  ending in `Verdict: PASS`), plus the mutation runs
  (`tools/swift_migration/mutation_run.py`, [lifecycle.md §3](lifecycle.md))
  and snapshots its path calls for, each started with `build_queue.py start --shared --` and
  waited for with `build_queue.py wait JOB` in the foreground, repeated
  while it exits 86, never by ending its turn to wait for a notification
  (section 3, "Heavy jobs and the machine"); a job it must end, a
  mutation run at its timeout or anything still running when it is about
  to hand back, it ends with `build_queue.py stop JOB`. It runs
  no whole suite and no other sanitizer run (`sanitizer_tests.sh`, the
  thread or integer modes): each is a separate build of the app. Before
  it hands back, with its change staged and after its last
  `-nullability` run, it runs `tools/swift_migration/gate_lints.py
  --message <its commit message file>` ([README.md §5](README.md), gate
  step 4), fixes every finding and reports each file the tool says was
  not checked, with the reason; only a last line that is exactly `Gate
  lints: PASS` is a pass. After a small edit it reruns only what the edit touches (a test edit:
  the build and that test's class), not every check again.
- What to return: the change in the working tree, the tests it added, each
  unsafe construct that remains in a port with what forces it
  ([translation-rules.md §9](translation-rules.md)), the
  commands it ran with their results (for a project-file change, the
  exact `pbxproj_swap.py` command, which you give to `batch_gate.py save
  --swap`), the proposed commit message with its trailer, the mutation
  record's path and verdict line, and anything it was unsure about.
The standing instructions are in the agent definition
(`.claude/agents/migration-author.md`). Send findings back verbatim.

## 5. Briefing the reviewer

The reviewer is a different Opus subagent, new for every review. Never
continue or reuse a reviewer. Give it:

- The instruction to read [README.md](README.md) in full first, then the
  topic files for this commit kind, named explicitly.
- The dossier, the diff, the code before and after, `traps.md`, and the
  tool outputs the commit kind requires (runtime snapshot, interface
  snapshot, coverage report). Lint results come from the closing checks,
  not per commit.
- Its task, in two parts: find anything incorrect, and verify that every
  documented procedure that applies to this commit was followed. For a
  `port`, the first instruction is to find a behavioral difference with an
  input that shows it ([lifecycle.md §1](lifecycle.md), step 6); the
  second, to treat an unsafe marker, pointer or C library call that
  nothing forces (no boundary, no measurement) as blocking ([translation-rules.md §9](translation-rules.md)),
  and likewise a Foundation collection in the new Swift that no difference
  a caller can reach forces ([translation-rules.md §4](translation-rules.md)).
- If it builds or tests, its lane, acquired with `--apply-staged` for the
  unit's paths (or, while another unit is staged, `--apply-patch` of the
  unit's change assembled alone: section 3, "Build lanes"), and the lane
  instructions, as for the author (section 4).
- The format for findings: each one labeled blocking or non-blocking
  ([workflow.md §1](workflow.md)), with the file and line, what is wrong,
  and how to check it.
- The instruction that it is not there to confirm the change. A review with
  no findings must say what it checked.

Do not give it: the author's explanation of its reasoning, earlier findings,
the author's responses to earlier findings, or the number of the round.
Rejected findings reach it only through the dossier's "Considered and
rejected" section.

## 6. Committing

- Commit only what has passed the loop and the gate. A unit lands only
  through `batch_gate.py land` (section 3, "Gating reviewed units in
  batches"), never by pathspec.
- One commit is exactly one kind ([README.md §5](README.md)), apart from
  the session's document commit.
- Stage files by name. Never `git add` a submodule. `git add` new files as
  soon as they are created.
- Changes that belong to no unit go in the session's one document commit;
  a new tool or Phase 0 item is its own `tool` commit
  ([README.md §5](README.md), "Where commits go").
- The message says what changed and why. Every commit but the session's
  document commit ends with the trailer `Swift-Port: <unit> kind=<kind>`. A
  commit that ports more than one unit carries one such line for each unit
  (the owner, 2026-12-08), so that a search for any of them finds it. An oversized port also carries
  `Oversize-Port: <function>, <lines>`
  ([large-code.md §2](large-code.md)).
- Follow the owner's rules for commit messages: no em dashes, and no
  co-author line.
- Commit on master. Do not create a branch. Do not push, ever.
- **The code database.** While a database refresh runs, no file the
  build or the classification reads changes in the checkout that holds
  the database (section 1, step 4, rule 3): no commit, cherry-pick,
  rebase, checkout or `collect --to-index` that touches such a file, no
  edit of one, and no new file under `ModernTests/` or `PerformanceTests/`
  (the project compiles every file there). Those files are everything
  except `docs/` and `.claude/`, plus `docs/swift-migration/reflective-sites.md`,
  `hot-paths.md` and `reserved.md`, which `qualify_unit.py` reads. Editing `claims.md`
  or other documents, and committing a change only to them, are allowed:
  the database refresh checks the same set and stops with exit 3 only
  when one of those files changed, and its work is then lost. Before
  landing a port or rebasing, run `refresh.sh --status`; when it says
  `running` (exit 75), wait for the database refresh with a bound, read
  its verdict, and land afterwards. After a rebase onto new upstream
  commits, and after ports land, the database is behind until it is
  refreshed; meanwhile `qualify_unit.py --db-base` tells for each unit
  whether its answers still hold without one (section 1, step
  4, rule 2). A rewritten history leaves the database's stamp behind:
  `refresh.sh` records in `refresh.stamp` the commit the database is
  current with, and when unpushed commits are squashed, rebased or reset
  after a refresh (as before a morning push), that commit is no longer an
  ancestor of `HEAD`, so `--db-base` refuses every unit (“is not an
  ancestor of HEAD”) whatever the commits since, and `refresh.sh
  --status` still says behind. Seen on 2026-12-13, when the main
  checkout's stamp named a commit the squash before the push had
  replaced. Rewriting history therefore costs a database refresh before
  any unit can be qualified from that database again: refresh after the
  rewrite, or rewrite only before a refresh.
- After a `port` commit that lands a feature or fix visible to users, the
  release notes rule in `CLAUDE.md` applies. A faithful port changes no
  behavior and needs no note; a `fix` commit usually does.

## 7. Stopping

Stop when the budget is reached, when usage cannot be read, when the owner
begins using the checkout, or when there is no eligible work. A night
session runs no closing check: the supervisor runs `closing_checks.py`
after it ends ([lifecycle.md §5](lifecycle.md)), on a clean tree only. A
day session may run `closing_checks.py` itself before it stops, as its
one heavy job, and runs at least the combined run when it landed a unit.
Then follow "Stopping cleanly" in [workflow.md §4](workflow.md): start nothing
new, let running subagents finish, commit what is complete, save other
work as a patch and record it in `claims.md`, and restore the tree.

Before you finish, confirm: `git status` is clean, the tree builds, every
unit you touched has an accurate entry in `claims.md` or none, and
everything needing the owner is in [owner-queue.md](owner-queue.md).

When a day session leaves the night ready, or tells the owner that it is,
it checks with `NIGHTLY_NOW=<date of the coming midnight>T00:00:00
tools/swift_migration/nightly_start.sh --dry-run` (with `NIGHTLY_CLONE`
when the clone is not the default) and judges the result by its last line
and its exit status only: ready means exit 0 and a last line that ends
with `dry run: verdict: a real run would start`. Any other ending, exit
13 with `dry run: verdict: a real run would NOT start (exit N): ...` among
them, means the night will not start, for the reason it names and the
further ones listed above it. Ready means only that the session would be
launched; what the dry run cannot see is listed in
[workflow.md §4](workflow.md), “Judging a dry run”.

## 8. The night's report

Write it to `tmp/swift-migration-night-<date>.md`. It is not committed. Its
contents are listed in [workflow.md §5](workflow.md). Write it even when no
work was done, with the reason.

## 9. Phase 0 checklist

The state of Phase 0 cannot be derived from the tree, so it is kept here.
Check a box in the commit that completes the item. Details of each tool are
in [phase0.md](phase0.md) unless another file is named.

Before anything else:

- [x] The process files and the `CLAUDE.md` change are committed.

First, because everything else uses them:

- [x] Inventory script, core ([phase0.md §1](phase0.md)): scope, targets
      and ARC, counts, relations, hazards, trailer history, the progress
      measures ([README.md §2](README.md)), the Objective-C++ classes
      ([objcxx.md](objcxx.md)), and the leaf ordering with its deferred
      lists. Split from one item after three review rounds.
- [x] Code database, extraction: compile commands captured from a real
      build, and an extractor on upstream LLVM (not Xcode's tooling) that
      writes translation units with digests of their inputs, and message
      sends, to SQLite, checked against the app's object files
      ([decisions.md](decisions.md), 2026-11-19). Kept small on purpose; the
      tables below are added one item at a time.
- [x] Code database, methods and selectors: method declarations and
      definitions, what each overrides or satisfies, properties with their
      accessor selectors, `@selector` expressions, and reflective calls
      with their argument kind; the queries `methods`, `selrefs`,
      `reflective` and `reach`.
- [x] Code database, state: ivars and file-level statics with their types
      and ownership, ivar and property references with their use kind,
      macro definitions and expansions, and skipped preprocessor ranges as
      a table. Needed by the ivar table.
- [x] Code database, Swift references: the Swift compiler's JSON AST dump
      for each module, streamed into tables of references to Objective-C
      declarations (calls, properties, `#selector`, key paths, dynamic
      lookups), Swift declarations visible to Objective-C with their
      selectors, and conformances ([decisions.md](decisions.md),
      2026-11-19). The capture keeps the build log and each module's file
      list.
- [x] Code database, what Swift can import: the importable declarations of
      each bridging header, from `swift-symbolgraph-extract`.
- [x] Code database, other projects: capture and extract the in-repository
      code that other Xcode projects build into frameworks the app embeds
      (`ColorPicker/`, and CoreParse from `submodules/CoreParse`, the source of
      `ThirdParty/CoreParse.framework`), so that callers in it are
      parsed and not only searched as text.
- [x] Code database, cross-check: every selector an object file sends is
      explained by the database, and the reverse.
- [x] Inventory scope: add `SignedArchive/`, `pidinfo/`,
      `iTerm2SandboxedWorker/` and the other directories in
      [README.md §2](README.md) to the inventory's scope, with its counts
      and leaf ordering (owner queue Q13).
- [x] Ivar and static table per class ([objc-state.md](objc-state.md)),
      rebuilt as queries on the code database, with types and importability
      from the compiler. The text-based `inventory_state.py`, parked after
      four review rounds, is discarded by the owner's decision (owner queue
      P1); its ivar list, if the saved patch still exists, is only a
      comparison for the new one.
- [x] Inventory verify: the inventory's parsed classes, ivars and methods
      compared with the code database and the runtime snapshot.
- [x] Runtime snapshot of a class, with the duplicate-selector check
      ([phase0.md §9](phase0.md)).
- [x] Ivar ownership in the runtime snapshot, from the runtime's strong and
      weak ivar layouts. Split out of the snapshot tool after four review
      rounds: it must never print "not owned" for a pointer to something
      that holds objects, for C++ members the layout omits, or for a struct
      with both strong and weak members. A saved starting point is at
      `tmp/phase0-snapshot-with-ivar-ownership.patch` if it still exists.
- [x] Runtime snapshot comparison for a class that changes language, by the
      rule "identical in meaning" ([phase0.md §9](phase0.md), decided in
      owner queue R4): classify the systematic differences between an
      Objective-C class and its Swift replacement, fail on the rest, and
      list what needs a check against the source. Needed before any
      whole-class port.

Then, in any order that respects dependencies:

- [x] Entry-point census ([phase0.md §2](phase0.md)), as queries on the
      code database for everything the compiler sees, plus the XML and text
      search for xibs, storyboards, the sdef, plists, Core Data models and
      names built at run time. A text-only version reached its second
      review; its XML parsing, hit classes and exit status are kept, and its
      lexers and macro model are replaced.
- [x] Reflective-site registry (`reflective-sites.md`) built by reading
      every hit, and the macro classification with its lint
      ([hidden-callers.md](hidden-callers.md)).
- [x] Binding tests for xibs, the sdef, and archive class names
      ([phase0.md §3](phase0.md)).
- [x] Sanitizer configurations: nullability, the integer group, and the
      thread sanitizer for tests ([phase0.md §4](phase0.md)).
- [x] First triage of nullability sanitizer reports in the headers that are
      already annotated. The triage and the 16-unit fix plan are in
      `nullability-triage.md`; carrying the plan out is separate work.
- [x] Thread sanitizer baseline of existing races
      ([concurrency.md §10](concurrency.md)).
- [x] Integer sanitizer discovery run
      ([translation-rules.md §1](translation-rules.md)).
- [x] Swift interface snapshot ([phase0.md §5](phase0.md)).
- [x] Lints for migration Swift, and how they apply only to migration files
      ([phase0.md §6](phase0.md)).
- [x] Helper library: `it_betaAssert`, the arithmetic and narrowing
      helpers, float-to-integer conversion, and the synchronized helper
      ([phase0.md §7](phase0.md)).
- [x] `iTermStrictWarnings.h` and the warning survey on both architectures
      ([warnings.md](warnings.md)).
- [x] Pure-move checker ([large-code.md §2.2](large-code.md)).
- [x] Per-function coverage report: the uncovered lines of one named
      function, from a test run with coverage
      ([large-code.md §2.1](large-code.md)).
- [x] Extraction analysis beyond text: the control-flow exits and the
      locals written in an extracted block, from the code database, and the
      comparison of compiled code before and after an extraction
      ([large-code.md §2.2](large-code.md)).
- [x] Instance census and lifetime witness tests for session, tab, and
      window ([lifetimes.md](lifetimes.md)).
- [x] Test-log timing script ([test-speed.md](test-speed.md)).
- [x] Tests over five seconds fixed, starting with the two slowest, aiming
      for under 1 second each ([test-speed.md §2](test-speed.md)): made
      fast, or in the slow tier with the reason
      ([test-tiers.md §4](test-tiers.md)).
- [x] Fast test tier defined, without the address sanitizer, with its time
      budget: 300 s with two test workers (the owner, 2026-11-23: “Let it
      go for 300 seconds”), replacing the 77 s measured with xcodebuild's
      own worker count ([test-tiers.md §1](test-tiers.md)). The gate
      runs the plain whole suite on light commits and full units' port
      commits, not the fast
      tier ([README.md §5](README.md), step 3), and once more among the
      closing checks, as the combined run ([lifecycle.md §5](lifecycle.md)).
- [x] Nil-lock assertions added to the existing Objective-C
      ([concurrency.md §2](concurrency.md)).
- [x] Performance and memory baselines ([phase0.md §8](phase0.md);
      the numbers are in [performance.md §3](performance.md)).
- [x] Stored-state corpus ([stored-state.md](stored-state.md)), produced
      by agents: the current version with `-suite` and AppleScript or the
      Python API, older releases on vm1. The owner is needed only to start
      vm1.
- [x] `traps.md`, `bugs.md`, `claims.md`, and `hot-paths.md` created.
- [x] Agent definitions for the author and the reviewer, pinned to Opus.
- [x] The nightly start mechanism and the usage check, set up and dry-run
      (proving it over several nights follows Phase 0: decisions.md,
      2026-11-20) ([workflow.md §4](workflow.md)). On 2026-11-22
      `nightly_clone.sh setup` made the clone and its mirror, and
      `nightly_start.sh --dry-run` passed every check and read the usage
      (it would not have started: 26% used against a ceiling of 14.3%).
      The owner then said the nights may start (decisions.md); the
      trust dialog in the clone is his step.
- [x] The end of Phase 0 approved by the owner: on 2026-11-21 he approved
      starting the pilot with the unticked items above continuing
      alongside it (decisions.md).

After the pilot:

- [x] Process files revised from what the pilot found.
- [x] The project skill that encodes the lifecycle
      ([README.md §7](README.md)).

## 10. When something goes wrong

| Situation | What to do |
|---|---|
| The gate fails on a commit that passed review | Treat the failure as a blocking finding and continue the loop. Never loosen the gate |
| A test is flaky | Do not retry until it passes. Decide whether it is flaky by the definition in [test-speed.md §3](test-speed.md). If it is, disable it, record it in `bugs.md` with how it failed and when, and queue it for the owner, who has another agent debug it. If it is not, it is a failure: treat it as a blocking finding |
| `xcodebuild` hangs before printing anything, and a sample shows it waiting in CoreDevice | Run `killall CoreDeviceService`; the system restarts it on demand. Then retry |
| A lint, comparison or other gate tool (not the build, not a test) fails for a reason shown not to be the unit's (the same failure on the unmodified tree or on the before state compared with itself) | First record it in `bugs.md` with the evidence, then say so in the commit message and the report, and commit the unit; never park it for that ([workflow.md §2](workflow.md)) |
| `refresh.sh` exits 3 (a file the build or the classification reads changed during the database refresh) | Its stamp, database and classification are not trusted. Find what changed that file (section 6, "The code database"; the message lists files committed meanwhile), let it finish, and run the database refresh again; never act on the step error it would otherwise have shown |
| `refresh.sh` exits 11, 12 or 13 | The step named in its verdict failed; its log is named there. The previous classification and stamp are untouched and `--status` says behind. Fix the cause (a build error in the capture is usually a real build failure on `HEAD`; an update that still names files with parse errors after the script forced each once is recorded in `bugs.md` with those files), run the database refresh again, and start no light or full unit until it succeeds |
| `refresh.sh` exits 5 | A rebase, merge, cherry-pick, revert or bisect is in progress in that checkout; finish or abort it, then run the database refresh |
| A tool from Phase 0 gives a wrong answer | Stop relying on it, fix the tool in a `tool` commit through the loop, and recheck the units that used it since it broke |
| A rule in these files seems wrong | Do not work around it. Queue it under "Rule changes proposed" with the evidence, park what depends on it, and continue elsewhere; a check that is merely defective is the row above |
| A unit turns out to be a hot path | Add it to `hot-paths.md` with the reason, drop the claim, and move on |
| The clone's commits, not taken into the owner's checkout, could not be rebased onto `origin/master` (a conflict, a merge commit, a submodule pointer change), or the upstream was force-pushed | The refresh refuses before the night starts (exit 9), leaves the clone as it was, keeps its old tip under `refs/nightly/pre-rebase/`, and says in the log which commit and which files; nothing runs. The owner rebases the clone by hand or sets its commits aside with `nightly_clone.sh reset`. When replaying the clone's commits conflicts and the owner's checkout holds them (its refs or reflogs reach the clone's tip), the refresh resets the clone to `origin/master` by itself instead (`taken-by-owner`); otherwise unpushed commits are kept or rebased as before; after a force-push, `nightly_clone.sh reset --accept-rewritten-upstream` |
| A crash report is attributed to a port | Record it as its own file in `bugs/` ([README.md §7](README.md), “Bugs in the app”), stop porting that unit's dependents, and queue it for the owner with the attribution |
| A subagent does something outside its instructions (commits, pushes, edits the process files) | Undo what can be undone locally, record it in the report, and queue it for the owner |
| Usage cannot be read | Stop. Do not guess |
