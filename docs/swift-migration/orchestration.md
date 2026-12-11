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
   Exit status 2 still stops.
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
     successful database refresh's. Exit 0 or 1 is an answer: the
     database is behind only by port commits and document commits that
     leave that unit alone (its header lists the checks: no such commit
     changed the unit's files, a file its compiles read or its project
     file entries, or added Objective-C that names its classes), and the
     unit is qualified and briefed on that answer, on any path, with no
     database refresh first (the owner, 2026-12-09: decisions.md). Exit
     15 means reserved, as without the option. Any other status gives no
     answer: 16 is a refusal, with the reasons, and 2 an error (an older
     `qualify_unit.py` without the option exits 2). Such an answer
     differs from a fresh database's only in the safe direction: the
     light conditions that count other files' uses of the unit (2, 3d,
     3e, 3f, 4g) are MANUAL while a file changed since COMMIT may use it,
     every Swift file a port added or changed included, conditions 6 and
     T8 are MANUAL when such a file is itself per-frame or per-token
     code, files under `tools/` count as test files, and the rows of
     a deleted file can count a user that its Swift replacement counts
     again; each MANUAL is settled by reading, as always. The uncommitted
     change in your checkout, where a collected unit stays staged through
     its review and gate, is checked like one more port. A refusal whose
     problems all end with `(uncommitted)` (the JSON's `db_base.temporary`)
     is temporary: wait for the staged change to be committed or put
     away, then qualify that unit again, and if it is still refused (a
     committed change is checked as a landed port and usually refused for
     the same reason), handle it as no answer; until then it is never a
     reason to start a database refresh. `--db-base` assumes that the only
     uncommitted code in your checkout is collected units: it checks the
     uncommitted change like a port but cannot show that it is one. Start
     no database refresh while a unit is staged, since the
     refresh's stamp would record the staged code and every later
     `--db-base` call would refuse it. Run `--db-base` again just before
     collecting the unit, since other ports may have landed meanwhile:
     settle the MANUALs for any file the re-run lists that the dossier did
     not read, and handle a refusal as below. This is what lets a
     night port unit after unit with one database refresh at the start
     and one in the closing checks. A `fix` commit makes every later
     `--db-base` call refuse, so on a night with bugs to fix the starting
     database refresh is started after the last fix lands (or at once if
     none can be fixed), not before the first. For a unit with no answer
     that is not a temporary refusal, the old order holds: run `qualify_unit.py UNIT` if it is a candidate
     trivial unit, brief it if that prints trivial, then start the
     database refresh (item 1 of the list below), and qualify each such
     unit again after it exits 0 and before collecting it; light and full
     units with no answer wait for the refresh. Running (exit 75): wait,
     and act on no answer from the database.
   - **Rule 3.** Read the database refresh's exit status before anything
     depends on it, and change no file the build or the classification
     reads in that checkout while it runs (section 6, "The code
     database").

   The candidates come from `tmp/classify.txt`, which the last successful
   database refresh wrote (`tmp/` is ignored by git and stays in the
   clone from night to night); if it is missing, no unit is briefed before
   a database refresh has exited 0. Authors briefed while a database
   refresh runs are told not to run `qualify_unit.py` or a database query
   until it has ended. An author briefed on a `--db-base` answer is told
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
   for it, the baseline. A light or full unit starts only after
   items 1 to 3 have finished, since its census and dossier read the
   database and the run-time method list. Units landed, closing checks
   pending, get their closing checks first.

   Reviewers of trivial units read the author's lane meanwhile. Items 1
   and 5 do not go through the build queue (section 3, "Heavy jobs and
   the machine"), and authors' builds do, one at a time, so at most three
   builds run at once while they run. Everything named here lives inside the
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
      ModernTests`): run `tools/swift_migration/whole_suite.sh
      --no-build-queue` (which runs `tools/run_tests.expect -parallel`
      under the whole-suite lock, section 3, outside the build queue) in
      the full-suite lane (`lane_clone.py acquire --full-suite`) on the new
      `HEAD`, so that a failure that arrived with the new code is recorded
      as such and not blamed on the night's first unit. It runs in the
      background; its result is needed only before the session's first
      light or full commit's own whole suite is judged and before the
      closing checks are judged, to tell a failure the session caused
      from one it inherited. Units an earlier
      session left *landed, closing checks pending* (`claims.md`) get the
      closing checks ([lifecycle.md §5](lifecycle.md)) before any new
      unit starts.
   6. **Lanes.** `nightly_start.sh` released lanes left held by a dead
      session after the refresh; a free lane is reset to the new `HEAD`
      when it is next acquired. A lane you still hold from before is
      released and acquired again.
5. Read [owner-queue.md](owner-queue.md). Act on everything under
   "Answered": do what the answer says, record any resulting rule in
   `decisions.md`, and remove the item.
6. Read `claims.md` to see what was in progress and what is parked.
7. Check for new crash reports and beta assertion failures, and attribute
   any that have arrived ([lifecycle.md §1](lifecycle.md), step 7).
8. Decide what to work on (section 2).

Never wait for the owner. If something needs the owner, add it to
[owner-queue.md](owner-queue.md), park what depends on it, and continue with
other work.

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
   session fixes the bugs in `bugs/`, one at a time in file-name order, by
   [README.md §5](README.md), “Fixing a bug in the app”, and takes a unit
   only when `bugs/` is empty or every remaining bug is waiting on the
   owner (the owner, 2026-11-27: “Do bugs first, then ports”). By day a
   session does what the owner asks and fixes bugs when he says so (the
   owner, 2026-11-27: “Night only”). A bug whose fix would change a file
   under a reserved prefix waits on the owner, except the one file
   [reserved.md](reserved.md) names. Then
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

   Assign its path as [lifecycle.md §3](lifecycle.md) says. At night,
   run units in parallel; this is an instruction, not a permission (the
   owner, 2026-12-09, after a night that launched one unit and ported
   one). Once units may start (trivial units at once, light ones after
   the starting database refresh, by section 1, step 4), pick up to
   three eligible trivial or light units with no dependency on each
   other (neither uses the other, neither's files import the other's
   header, neither is a subclass or category of the other, and they
   share no file) and launch their authors together,
   each in its own lane (trivial units: the owner, 2026-11-24, “allow
   it”; light units were already allowed; three is the migration's
   number, since each author builds). Whenever one lands or is parked,
   qualify the next eligible unit (with `--db-base`, rule 2 of section 1,
   step 4) and launch its author, so that three are in flight until no
   further unit could be committed before the closing checks start. Do
   not wait idle on one author: gate and commit each unit as it comes
   back, and launch the next. Commits land one at a time, each gated on the tree it
   lands on; whole suites serialize through their lock. When a later
   unit's project-file change no longer applies, run `pbxproj_swap.py`
   again in your checkout ([lifecycle.md §3](lifecycle.md), "The project
   file"). By day the owner's one heavy job at a time (section 3) holds,
   so units are authored one at a time. Start no unit that
   cannot be committed before the session must start its closing checks
   (the prompt names the time; [workflow.md §4](workflow.md)).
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
   (the build, the targeted tests, `whole_suite.sh`) in the build queue
   ("Heavy jobs and the machine" below), and with no sanitizer.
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
    closing checks pending* in `claims.md`. Once per session, after the
    last unit, run the closing checks ([lifecycle.md §5](lifecycle.md));
    a unit leaves `claims.md` when they pass over it.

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
  from the change as it stands in your index.
- At most three lanes build at once. The highest-numbered lane is kept for
  the gate's full-suite run and is handed out only to
  `acquire --full-suite`; you run the gate (section 3, step 8) there, with
  `--apply-staged` for the unit's paths.
- Take an agent's change with `lane_clone.py collect N` to read it, then
  `collect N --to-index`, which applies it to your index and working tree
  and refuses a patch that does not apply cleanly, one that changes a
  submodule, and one that touches an Xcode project file unless you pass
  `--allow-project` after reading that part of the diff. Then free the lane
  with `release N`.
- Commit by explicit pathspec (`git commit -F <message file> -- <paths>`),
  never everything staged: other units' changes share the index. Note that
  `git commit -- <paths>` commits the working-tree version of those paths,
  not what is staged for them. When two units' changes have been merged into
  one file, either commit the two units together, or split them with a
  temporary index: `GIT_INDEX_FILE=<tmp> git read-tree HEAD`, then
  `GIT_INDEX_FILE=<tmp> git apply --cached <one unit's patch>` (the
  output of `collect N`, saved under `tmp/` before the lane is released),
  then `GIT_INDEX_FILE=<tmp> git commit -F <message file>`.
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

You may run several units at once when they do not touch the same files.
Every commit must be built and tested against the tree it lands on: the
gate runs in the full-suite lane on your current `HEAD` with the unit's
change applied. The project-file swap is staged before the gate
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
  and `tools/swift_migration/whole_suite.sh` (the plain whole suite,
  `tools/run_tests.expect -parallel`, which is the owner's script and
  takes no lock itself), hold a machine-wide lock for their test step,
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
- *The build queue: one build or test run at a time per checkout, by day
  and by night* (the owner, 2026-12-10; decisions.md). Every build and
  test run that an author, a reviewer or you start in your checkout or its
  lanes goes through `tools/swift_migration/build_queue.py` (its header is
  the manual): one lock in your checkout's lanes directory, so the nightly
  clone's queue and the owner's checkout's do not block each other. On the
  night of 2026-12-09 three authors' builds and the gate ran together,
  with load averages of 88 to 177. A build or test is always run as two
  foreground commands: `build_queue.py start -- COMMAND`, which returns at
  once with a job id, then `build_queue.py wait JOB` with a Bash timeout
  of 600000 ms, which returns the command's own exit status with the
  last 40 lines of its log when it has ended, or exit 86 and a line saying
  it is still running (and whether it still waits for the queue) after
  540 seconds; then the same wait is run again. `build_queue.py stop JOB`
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
  well. The queue is always taken before the machine-wide whole-suite
  lock, never while holding it. The starting database refresh and the
  baseline of section 1, step 4 run outside the queue (the baseline as
  `whole_suite.sh --no-build-queue`), since they would hold every author
  back for their whole run. The queue is not fair, and a whole suite that
  holds it while waiting for the whole-suite lock (behind the baseline,
  or another checkout's suite) holds the authors back meanwhile (bugs.md,
  “The build queue is not fair”).
- *Every suite run has a bound.* Each test gets XCTest's time allowance,
  and each suite script has a stall watchdog behind it, described below.
  `whole_suite.sh` is the exception for the allowance: it has
  `run_tests.expect`'s own watchdog (300 seconds with no output), which
  it reports as exit 124 when the stall report `tmp/test-stall-<time>.txt`
  appears. Never wait on a background job without a bound. Every build and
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
  off); 0 turns it off. `run_tests.expect`, under
  `whole_suite.sh`, keeps its own watchdog (300 seconds with no output;
  exit 124 from `whole_suite.sh`).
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
  Judging this run against the baseline was proposed on 2026-11-23 and
  awaits the owner's confirmation (owner-queue.md Q26); until he answers,
  a report outside the baseline fails the closing checks. It was first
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
- What it runs (the owner, 2026-12-10; decisions.md): only a plain build
  (`tools/build.sh`) and the unit's plain tests (`tools/run_tests.expect
  <tests>`, without `-nullability`), plus the mutation runs and snapshots
  its path calls for, each started with `build_queue.py start --` and
  waited for with `build_queue.py wait JOB` in the foreground, repeated
  while it exits 86, never by ending its turn to wait for a notification
  (section 3, "Heavy jobs and the machine"); a job it must end, a
  mutation run at its timeout or anything still running when it is about
  to hand back, it ends with `build_queue.py stop JOB`. It runs
  no nullability, integer or thread sanitizer: each is a separate build of
  the app, and the closing checks' combined run gives those verdicts.
  After a small edit it reruns only what the edit touches (a test edit:
  the build and that test's class), not every check again.
- What to return: the change in the working tree, the tests it added, the
  commands it ran with their results, the proposed commit message with its
  trailer, and anything it was unsure about.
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
  input that shows it ([lifecycle.md §1](lifecycle.md), step 6).
- If it builds or tests, its lane, acquired with `--apply-staged` for the
  unit's paths, and the lane instructions, as for the author (section 4).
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

- Commit only what has passed the loop and the gate.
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
  refreshed; after ports only, `qualify_unit.py --db-base` tells for each
  unit whether its answers still hold without one (section 1, step 4,
  rule 2).
- After a `port` commit that lands a feature or fix visible to users, the
  release notes rule in `CLAUDE.md` applies. A faithful port changes no
  behavior and needs no note; a `fix` commit usually does.

## 7. Stopping

Stop when the budget is reached, when usage cannot be read, when the owner
begins using the checkout, or when there is no eligible work. Run the
closing checks ([lifecycle.md §5](lifecycle.md)) over what landed, then
follow "Stopping cleanly" in [workflow.md §4](workflow.md): start nothing
new, let running subagents finish, commit what is complete, save other
work as a patch and record it in `claims.md`, and restore the tree.

Before you finish, confirm: `git status` is clean, the tree builds, every
unit you touched has an accurate entry in `claims.md` or none, and
everything needing the owner is in [owner-queue.md](owner-queue.md).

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
      runs the plain whole suite on light and full commits, not the fast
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
