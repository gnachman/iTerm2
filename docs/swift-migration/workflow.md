# Unattended workflow

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

The migration runs mostly unattended. If every change waited for the owner to
review it, the work would never finish. This file says how a change is made
and reviewed without the owner, when the agents run, when they stop, and what
still reaches the owner.

## 1. The author and reviewer loop

Every migration commit, of every kind, is produced by this loop. It replaces
a single review pass.

1. **An author does the work.** The orchestrator assigns one step of a unit
   to an Opus subagent, with the dossier and the topic files that step needs
   ([README.md §1](README.md)).
2. **A reviewer reviews it.** A different Opus subagent reviews the change
   for correctness and verifies that it follows every documented procedure
   that applies to it. It produces findings.
3. **The author addresses the findings.** For a finding that claims a
   behavior difference or a bug, the author first writes a test that fails
   because of it, then fixes it. For a finding about procedure, the author
   does the missing step.
4. **Back to step 2, with a new reviewer.** The loop ends when a review
   produces no blocking findings. The orchestrator then runs the gate
   ([README.md §5](README.md)) and commits: at once and alone when it is
   the only unit waiting, and otherwise in one gate over the units waiting
   (those whose reviews ended while a gate ran or while the orchestrator
   was busy), up to four, each then landing as its own commit ([orchestration.md §3](orchestration.md), “Gating reviewed
   units in batches”; the owner, 2026-12-11).

Rules for the loop:

- **Bugs outside the change** that an author or reviewer comes across are
  reported only if a real user could plausibly hit one, with the scenario
  stated, and only with the advanced settings at their defaults unless
  the app itself sets the one involved ([README.md §7](README.md), “Bugs
  in the app”; decisions.md, 2026-12-05). Latent, hardening-only and
  contrived findings are left out of the report.

- **A reviewer is never reused.** Every review, in every round, is done by a
  fresh subagent that has seen nothing of the earlier rounds: not the earlier
  findings, not the author's responses, not the author's reasoning. It judges
  the change as it now stands. A reviewer that has seen earlier rounds starts
  checking whether its findings were addressed instead of whether the change
  is right.
- **What the reviewer is given:** the dossier, the diff, the code before and
  after, `traps.md`, and the topic files for that kind of commit. For a
  `port` commit its first instruction is the one in
  [lifecycle.md §1](lifecycle.md), step 6: find a behavioral difference,
  with an input that shows it.
- **Findings are labeled.** *Blocking*: a behavior difference, a procedure
  not followed, a missing or inadequate test, a test a fix or improve
  commit adds that was not seen failing for its own reason, a claim
  without its required
  evidence, a lint or snapshot that should have failed. *Non-blocking*:
  style, naming within the rules, optional improvements. Non-blocking
  findings are fixed if cheap and otherwise dropped; they never keep the loop
  running.
- **A finding that is unlikely to occur in practice is non-blocking,**
  whatever its kind. That covers a defect that only hand-edited or hostile
  input can reach, a form that does not occur in this tree, and a failure
  that needs an improbable sequence of events. The orchestrator makes that
  judgment and records each finding it lets slide in the night's report,
  with the reason. A wrong result on real code in this tree is never let
  slide.
- **Each finding says how to check it:** the input, the line, or the rule and
  the file that states it. A finding that cannot be checked is not blocking.
- **A finding the author believes is wrong** is answered with evidence,
  normally a test that passes and would fail if the finding were right. The
  author does not comply silently and does not ignore it. The orchestrator
  decides. If the finding is rejected, the dossier gains a short entry under
  "Considered and rejected" stating the claim and the evidence, so that the
  next fresh reviewer sees it as a fact about the unit. A later reviewer may
  still raise it again with new evidence.
- **Every test a fix or improve commit adds is seen failing,** for its
  own reason: by the unfixed code, or, for a guard test the unfixed code
  cannot make fail, by a named mutation of the code it guards. A test
  that was not is shown failing, changed or removed before the change
  lands (the owner, 2026-12-13: “Since you're using test-driven
  development, you should always have a failing test that is fixed by
  the change.”; the orchestrator reads this as covering commits that
  change behavior, while a port's characterization tests keep the rules
  [lifecycle.md](lifecycle.md) gives them: section 1 for the full path,
  section 3 for the trivial and light paths). When only a sanitizer can
  detect the fault a test guards, the failing and passing runs are made
  in that mode: a nil crossing a nonnull parameter in the author's own
  `-nullability` run; a data race in one targeted thread-mode run of
  that test, with the fix undone and then with it, which the author
  asks of the orchestrator (the one exception to the gate's rule of no
  thread sanitizer, README.md §5), and the test's
  comment says that only that check detects the fault.
- **A test written for a finding stays.** It is part of the unit's tests from
  then on.
- **The author is the same subagent across rounds** where that is possible,
  so that it keeps its understanding of the unit. If it has to be replaced,
  the new author works from the dossier and the current diff.

## 2. When the loop does not converge

- **The cap is four rounds.** If the fourth review still has blocking
  findings, the unit is parked, unless the reviews are converging: each has
  fewer or narrower blocking findings than the last, and none of the latest
  is a wrong result on real code in this tree. Then the orchestrator may
  run further rounds, and records each extra round in the night's report.
  A review whose blocking findings are as broad as the previous one's still
  means split or park.
- **Parking** means: the uncommitted work is saved as a patch, the working
  tree is returned to the last commit, the unit's entry in `claims.md` says
  it is parked and why, and an entry is added to `owner-queue.md` with the
  outstanding findings and the author's position on each.
- **Never park on a tool defect** (the owner, 2026-11-25: “It is absurd to
  stop on something like this”). When a lint, comparison or other gate
  tool (not the build and not a test) fails for a reason shown not to be
  the unit's, by the same failure on the unmodified tree or on the before
  state compared with itself, the orchestrator first records it in
  `bugs.md` with the command and its output on that tree or state, then
  says so in the commit message and the night's report, and commits the
  unit. A build failure or a failing test is never a tool defect: one that
  also fails on the unmodified tree is the baseline's (lifecycle.md §5,
  “A failure”; orchestration.md §1, step 4), and a flaky one is README.md
  §5's. In that case, a rule only the owner may change stays as it is:
  the orchestrator proceeds past the defective check for this unit and
  puts the proposed rule change in `owner-queue.md`. It parks, as above,
  when the failure may be the unit's, when that evidence is missing, or
  when the question is a behavior change for users.
- **The orchestrator then moves on to another unit.** It parks and continues;
  it never blocks on the owner. There is enough other work to keep it busy
  for a long time. It does not need the owner's permission to move to the
  next unit or class.
- A unit that will not converge is usually too large or has a wrong dossier.
  Before parking, the orchestrator considers splitting the step into smaller
  commits; if that is possible, it does so and the count starts again for
  each piece.
- The owner helps with parked units when convenient. Nothing else depends on
  when.

## 3. What reaches the owner

The orchestrator never waits for the owner. Anything that needs the owner
goes into [owner-queue.md](owner-queue.md), a committed file that lists the
items needing the owner's attention, and work continues elsewhere.

Things that require the owner before they happen:

- **A change to a rule** in these files.
- **Anything in a hot path** that [hot-paths.md](hot-paths.md) defers
  by its test (“What counts as a hot path”; a simple unit reached once
  per line is not one, and is ported with a timing in its commit message;
  [performance.md §2](performance.md)).
- **The end of Phase 0** ([plan.md §1](plan.md)).
- **Moving from one tier to the next** ([plan.md §1](plan.md)). The
  orchestrator queues the request before the current tier runs out, and
  until it is answered it keeps working on what remains in the current tier,
  on giant-class extractions, and on parked units that have been answered.
- **Deleting or weakening a test, or disabling one** for any reason other
  than being flaky ([test-speed.md §3](test-speed.md)).
- **Reverting a port that has dependents.**
- **Pushing.** Agents never push (section 5).
- **Starting VM2.** VM2 is permanently assigned to the migration (the
  owner, 2026-12-10; it was vm1 before) and may be used for hands-on QA
  without asking which VM to use. By day, when VM work is ready and VM2
  is not running, the orchestrator asks the owner to start it, and a unit
  that needs VM QA is taken up to that step and queued until VM2 is
  running. A night reaches VM2 through `tools/vm/qa.sh` with VM2's own
  key, and when VM2 is not running it does not hold the unit for it
  (orchestration.md §3, step 8).

Things that do not require the owner: choosing the next unit, moving from one
class to the next, starting or continuing the extractions from a giant class,
moving a test to the slow tier, disabling a flaky test (which is then
reported to the owner), parking a unit, and every ordinary commit that
passes the loop and the gate.

Each entry in `owner-queue.md` has the date, the unit, what is needed, and
what the orchestrator did in the meantime. The owner removes an entry by
answering it; the orchestrator reads the queue at the start of each night.

## 4. Schedule and usage budget

**Start.** The agents begin at local midnight.

**Budget.** They stop when the owner's weekly Claude Code usage reaches the
fraction of the week that the night represents. The quota resets on Saturday
at noon, so the first midnight after a reset is Sunday's:

| Night beginning at midnight on | Work until weekly usage reaches |
|---|---|
| Sunday | 1/7 (14%) |
| Monday | 2/7 (29%) |
| Tuesday | 3/7 (43%) |
| Wednesday | 4/7 (57%) |
| Thursday | 5/7 (71%) |
| Friday | 6/7 (86%) |
| Saturday | 7/7 (100%) |

In general the cap is the number of midnights since the last reset, divided
by seven. If the reset time changes, the table follows it.

- The owner's own use during the day counts toward the same number. If usage
  is already at or above the night's cap at midnight, no work is done that
  night.
- The exception is an "at least one unit" night, which the owner orders
  for a given date. It began as a one-unit night for the night beginning
  2026-11-23 (2026-11-22: “Have tonight's midnight run just do one unit. We
  can move to the regular 1/7 rule for the next night.”); on 2026-11-24 the
  owner made it at least one: “Ensure the agent does at least one unit
  tonight even if it goes over quota”. The plist sets
  `NIGHTLY_ONE_UNIT_DATE=YYYY-MM-DD` (the name is kept). On that local date
  only, `nightly_start.sh` starts even when usage is at or over the cap.
  If usage at the start is under the cap, the night is ordinary, except
  that until one unit has landed (committed), reaching the cap is not a
  reason to stop: if no unit has started yet, the orchestrator takes one
  (the unparked claimed unit, else the next eligible one); if units are in
  progress, it starts no new one, carries the one nearest to landing to
  its commits and saves the others as "Stopping cleanly" says. It does not
  park that unit because of the cap; if the documents require parking it
  for another reason, it takes the next eligible unit the same way, unless
  that unit could no longer be committed by the clean stop. Once a unit has landed, the
  cap stops the night as on any other night. If usage at the start is at
  or over the cap, the prompt tells the orchestrator to do exactly one
  unit (resume the unparked claimed unit, else take the next eligible
  one), start no second, stop cleanly and write the report; usage at or
  over the cap is not a reason to stop that night. Unknown usage still
  is, before the start and during the night. On any other date the
  setting does nothing, so it expires by itself; an empty value means unset and a malformed one refuses the night
  (exit 64). The script's header has the details.
- The owner may also set the ceiling for one run, in place of the table
  (2026-12-18: “You can start immediately and run til 98%”). It is given
  only by the environment variable `SWIFT_MIGRATION_USAGE_CEILING`, a whole
  percent from 1 to 100, which `usage_check.py` reads; a nightly run gets it
  from `NIGHTLY_USAGE_CEILING`, which `nightly_start.sh` exports to the
  session, and its prompt says so. A session never chooses, sets, changes
  or removes it. A malformed value is unknown usage for `usage_check.py`
  and refuses the night for `nightly_start.sh` (exit 64).
- Usage is checked before each subagent is started and before each gate run.
  A subagent that is already running is allowed to finish, so the overshoot
  is bounded by one subagent's work.
- Work also stops when the owner starts using the checkout in the morning,
  whatever the budget says.

**Closing checks after the session.** The whole suites (the combined run,
which is also the plain whole suite again after those in the gates of light
commits and full units' port commits, and the thread run), the `x86_64` build, the database
refresh and the lints run once over everything that landed
([lifecycle.md §5](lifecycle.md)); the durations are there. They give the
only thread sanitizer verdict; the gates give the nullability verdict
for each light and full unit too, since 2026-12-15 (README.md §5). Since 2026-12-13 the night session runs none of them: after
it ends, `nightly_start.sh` runs `tools/swift_migration/closing_checks.py`
in the clone, unattended, until `NIGHTLY_CLOSING_DEADLINE` (default 11:00),
skipping every check the ledger shows already passed on the same code (the
owner, 2026-12-13: “Do all six.”). Until then the prompt named a time 120
minutes before the clean stop by which the session had to start them; now
no unit starts that cannot be committed by the clean stop. The session
never ends early for lack of a database refresh: it starts one as soon as
one is needed and works until the clean stop unless the usage check says
stop (the owner, 2026-12-14: “You could have run until hitting 28% quota
but stopped around 15%”). A unit
committed before the closing checks pass is *landed, closing checks
pending*; the next session reads the result and the ledger first
([lifecycle.md §5](lifecycle.md), “At the start of every session”).

**Stopping cleanly.** When the cap is reached, or at the night's clean
stop time, the orchestrator:

1. Starts nothing new and lets running subagents finish. A background
   job that has not finished (a suite run, a build) is stopped or
   abandoned, and the report says which.
2. Commits anything that has completed the loop and passed the gate
   (through `batch_gate.py land`; a batch whose landing stopped part way
   is ended with `batch_gate.py abandon`).
3. Saves any other uncommitted work as a patch and records it in
   `claims.md`, with the round the loop had reached.
4. Returns the working tree to the last commit, so that in the morning the
   tree is clean and builds, and nothing is left staged: the closing
   checks after a night session run only on a clean tree. The records under `tmp/units/` and
   `tmp/batch/` are left as they are: the next `batch_gate.py` command
   marks each unit the return took out as absent, and a resumed unit is
   collected and recorded again ([orchestration.md §3](orchestration.md),
   "Records never go stale").
5. Brings the files in `bugs/` up to date ([README.md §7](README.md),
   “Bugs in the app”: each file whose source changed is read against the
   code again), then writes the night's report, which says that the
   closing checks run
   after the session and that their result will be in
   `tmp/closing-checks/latest-result.txt` in the clone.
6. In a nightly session, releases its lanes and, as its last action, runs
   `tools/swift_migration/nightly_done.sh`, also when the work is done
   before the clean stop. It writes `session.done` in the run directory,
   and the supervisor then logs “session reported done” and ends the
   session at once instead of at the hard limit (2026-11-25: a night done
   at 01:40 sat at its prompt until 05:54).

The orchestrator never waits on a background job without a bound: it
waits in the foreground and looks at the clock after each return, instead
of ending its turn to wait for the job's notification. A build or test run
is waited on with `build_queue.py wait JOB`; only the two jobs outside
the build queue, the starting baseline and the starting database refresh,
are waited on with `python3 tools/swift_migration/suite_guard.py wait
--pid PID --seconds 540` ([orchestration.md §3](orchestration.md)). While authors
or reviewers run, it checks each of them for actual progress at least once
an hour, nudges one that shows none and replaces one that still does not
respond, by day through a recurring scheduled check and at night through
its waits and one armed monitor of the Monitor tool, whose expiry is
meant to give it a turn, which has not yet been seen at night
([orchestration.md §3](orchestration.md),
“Checking on running agents”; the owner, 2026-12-11). An
interactive session idle at its prompt gets no turn until something
arrives: on 2026-11-24 the session ended its turn waiting for three suite
runs that had hung, never got another turn, missed its clean stop at 05:15
and was killed at the hard limit with no report. Since then the supervisor
also types a fixed line into the session at the clean stop, once (the
nudge, below), and the suite runs themselves have time bounds
([orchestration.md §3](orchestration.md)).

Every stop is resumable by a new orchestrator with no memory of the night:
`claims.md`, the commit trailers, the saved patches, and `owner-queue.md`
are enough.

**Mechanism.** The pieces were built in Phase 0 and dry-run on
2026-11-22, when the owner allowed the nights to start (decisions.md); the
first unattended night is the one-unit night of 2026-11-23. Until several
nights have run, treat the mechanism as unproven.

- *Reading usage.* Running `claude /usage` from a shell printed the figures as
  text, without an interactive session. The owner confirmed this on
  2026-11-18; the output included:

  ```
  Current week (all models): 20% used · resets Nov 21 at 12pm (America/Los_Angeles)
  Current week (Fable): 15% used · resets Nov 21 at 12pm (America/Los_Angeles)
  ```

  The orchestrator runs that command and reads the percentage and the reset
  time from the "all models" line. The budget in the table applies to that
  line. The reset time is read from the same line, so the table is computed
  from it and not hard-coded. This is text meant for people, not a stable
  interface: if the line is missing or does not parse, the orchestrator
  treats usage as unknown and stops. `tools/swift_migration/usage_check.py
  --run` does this: exit status 0 means another agent may start, 1 that
  usage is at or above tonight's ceiling, and 2 that usage is unknown.
  Since 2026-12-29 the command no longer finishes without a terminal, so
  `usage_check.py --run` runs it on a pseudo-terminal and reads the same
  figures from its interactive screen, where the heading “Current week
  (all models)”, the “N% used” and the “Resets” time are separate lines
  (decisions.md, 2026-12-29).
- *Per-model lines.* The whole run uses Opus, for the orchestrator as well as
  the author and reviewer subagents. Lines for other models, such as the
  Fable line above, are not relevant and are ignored. Only the "all models"
  line governs.
- *Starting at midnight.* The night runs in a separate clone of the owner's
  checkout, never in the checkout itself (decisions.md, 2026-11-20). The
  owner makes the clone once by hand with
  `tools/swift_migration/nightly_clone.sh setup`; its only remote is a
  read-only bare mirror of the project's `origin/master`, so nothing in it
  can push to his repository or to GitHub through its own configuration.
  The clone's master starts as his local master, so commits of his that
  are not on GitHub yet start in the clone as its own; `setup` prints how
  far his master is ahead of and behind his `origin/master`, and he
  rebases and pushes first. The owner also
  accepts Claude Code's workspace trust dialog for the clone once by hand,
  since nobody is there at night to answer it. A launchd user agent, from
  the template `com.googlecode.iterm2.swift-migration-nightly.plist`, runs
  `tools/swift_migration/nightly_start.sh` at local midnight. Before each
  night it runs `nightly_clone.sh refresh` (section 5), which fetches the
  project's `origin/master` from GitHub over https and brings the clone up
  to it: fast-forward, keep the clone's commits when it is strictly ahead,
  reset when everything they change is already upstream, otherwise rebase
  them onto it, and refuse the night only when the rebase fails or the
  upstream was force-pushed. The upstream is GitHub, not the owner's
  checkout, because porting stale code is pointless (the owner,
  2026-11-20). Only that trusted script fetches from GitHub; a push by
  the session is stopped or reported as below. The session is not headless: it is an ordinary
  interactive `claude` session in tmux on a private socket, in the clone,
  under `tools/swift_migration/deadline_run.py`, which ends it by a hard
  time limit and kills everything it started. The owner can attach to watch
  or intervene. Git in the session may use local-path and `file://`
  transports, as in the owner's own shell (the owner, 2026-11-23: “I
  don't understand why the nightly session can't clone. That is a
  senseless rule.”), so it can clone and fetch from a local repository,
  and Xcode resolves Swift packages in the clone and the lanes as it does
  anywhere else (SwiftPM makes each package's working copy with a local
  `git clone`); nothing needs to be copied into DerivedData. A push to
  any URL, to a path whose first character is `/` or `.`, or to origin still fails.
  What the session can now do to the owner's checkout by local path,
  with no environment guard against it: push through a remote with an
  explicit pushurl, through `git send-pack`, or to a relative path whose
  first character is neither, from any directory (from the clone,
  `tmp/../../<his checkout>`), which the deny rules catch in their plain
  forms; and fetch or pull into his checkout from the clone or a lane
  (`git -C <his checkout> pull --ff-only <clone> master` moves his
  checked-out branch and changes his working tree), which no deny rule
  matches, so only the classifier reviews it. The owner-refs comparison
  below reports any ref change from these routes; working tree changes
  are not compared. The orchestrator is
  told to have stopped cleanly 45 minutes before the hard limit; the stop
  sequence starts early enough to end by the hard limit. At the clean stop
  `deadline_run.py --nudge-text` types one fixed line into the session,
  then presses Enter as a separate tmux call a second later, once each,
  bounded, logged and never retried: “It is the clean stop time. Stop now
  as docs/swift-migration/workflow.md section 4 says: start nothing new,
  stop or abandon background jobs that have not finished, commit what
  passed, write the night's report, release lanes, then stop.” Observed
  with Claude Code 2.1.331 in a private tmux server on 2026-11-24: idle at
  its prompt, the session took the line as a message and started a turn;
  typed during a turn, the line was shown as “Queued” and delivered when
  the turn ended; the same line with Enter in one tmux call was taken for
  a paste and stayed unsubmitted in the input, so the Enter goes
  separately. The stop sequence clears the input line with Ctrl-C before
  it types /exit (text left in the input would otherwise have /exit
  appended and go as a message): with leftover text, with an empty input
  (one Ctrl-C there only shows a hint) and during a turn, the session
  exited. An open dialog takes the nudge as its answer and the nudge is
  lost (observed with AskUserQuestion), so the session runs without
  AskUserQuestion; any other dialog open at the clean stop would still
  take it. For the scheduled
  midnight start the eight-hour limit comes first: clean stop 07:15, hard
  limit 08:00. The 09:00 limit applies only to a later start (then 08:15
  and 09:00). Both limits moved two hours later on 2026-12-09 (the owner:
  “Hard limit should be 2 hours later”; decisions.md). After the session
  the script compares the refs of the owner's repositories with a record
  taken before it and lists any that moved in the morning log; this is a
  report, not a stop, since his other agents and worktrees share the
  repository. Then it runs the closing checks in the clone, still holding
  its lock, until `NIGHTLY_CLOSING_DEADLINE` (default 11:00): about two
  hours when nothing is skipped, so on a night that used its time they
  end around 10:00. They do not run when the session never started
  working, when the clone's layout check fails, or when the tree is not
  clean; the log says why and how to run them later. The morning log
  names the result file and gives one line per check; the night's exit
  status stays the session's whatever they find. To stop them, the owner
  runs the same command that stops a night in progress, `launchctl kill
  SIGTERM gui/$(id -u)/com.googlecode.iterm2.swift-migration-nightly`:
  the runner stops its build queue job and writes its result within
  about 150 seconds. The headers of the three scripts say what each checks, how
  the session's permissions are restricted, and what a misbehaving session
  could still do. Nothing is installed.
- *Judging a dry run.* `nightly_start.sh --dry-run` runs the checks a
  real night runs at its start, in this shell's environment and against
  the clone and usage as they are now, and goes on past one that would
  stop a real run, so that one pass lists every problem. It also asks
  launchd whether the nightly job is loaded. Its last line, after the
  log's date and pid prefix, ends with the verdict, `dry run: verdict: a
  real run would start` or `dry run: verdict: a real run would NOT start
  (exit N): <the first reason>`, with the number of further reasons, and
  it exits 0 only in the first case: 13 when a real run would not start,
  or the status of a check that stops the dry run too (a bad `NIGHTLY_`
  variable 64, a failed setup step 7), still with the verdict last. The
  night is ready only when the dry run exits 0 and its last line ends
  with the start verdict; judge it by those two, never by the lines
  before them or by a filtered view of them. Run it by day with
  `NIGHTLY_NOW=<date of the coming midnight>T00:00:00`, since without it
  the start window itself is a refusal. “Would start” means only that the
  session would be launched. The dry run cannot see the launchd plist's
  own environment (`PATH`, `PYTHON`, `NIGHTLY_ONE_UNIT_DATE`,
  `NIGHTLY_CLONE`); whether the owner is logged in and the Mac awake at
  midnight; usage between now and midnight; a rebase conflict, a
  force-push or a failed fetch in the refresh; rule or agent-definition
  changes that arrive with the refresh; changes to the clone, the lock,
  the socket or the lanes made after it; or failures after the start (the
  trust dialog, a stall, a session that does not start). On 2026-12-15 two dry runs logged
  “a real run would exit 8” (the clone's master changed an agent
  definition that was not upstream) and still exited 0; the night was
  judged ready on the exit status and a filtered view, and the real run
  refused at midnight.
- *Build lanes.* The nightly orchestrator uses build lanes as the daytime
  one does ([orchestration.md §3](orchestration.md); decisions.md,
  2026-11-20). The nightly clone's lanes live in `<clone>.lanes/`, beside
  the clone and outside it. `nightly_start.sh` creates that directory with
  mode 0700 and starts the session with `--add-dir <clone>.lanes`, so the
  session is allowed to edit there without a prompt, as in the clone.
  Lanes are `git worktree add` checkouts whose submodules borrow objects
  through alternates, so they need no git transport. Each lane registers
  itself in the clone's `.git/worktrees/`, in the one shape that
  `nightly_clone.sh check` allows there. After the refresh and before the
  session, `nightly_start.sh` logs `lane_clone.py status` and runs
  `release --stale`, which frees lanes left held by an earlier night and
  saves their uncollected work under `<clone>.lanes/saved/`.
- *Models.* The nightly session is started on Opus. A subagent's model is set
  by the `model` parameter when it is started, or by `model:` in an agent
  definition. The author and the reviewer have agent definitions,
  `.claude/agents/migration-author.md` and
  `migration-reviewer.md`, which pin Opus and name the files to read.
  `.claude/agents/` is tracked in git (the rest of `.claude/` is ignored),
  so the clone has them and Claude Code loads them from there; nothing is
  passed on the command line. `tools/swift_migration/agents_json.py` only
  checks, before each night, that they parse and pin Opus.
- *A hard stop.* `claude --help` on this machine lists no limit on turns.
  It has `--max-budget-usd`, a limit on dollars spent on API calls that
  works only with `--print`. The hard stop is a time limit:
  `tools/swift_migration/deadline_run.py` ends the run at a deadline and
  then kills every process the run started.

Until the usage reading has been proven over several nights, the run is also
capped by a conservative limit on its own length, so that a failure to read
usage cannot spend the week's quota.

## 5. Commits, pushing, and the morning review

- **Agents commit locally on master and never push.** At night that is
  the clone's master (section 4). In the morning the owner reviews the
  night's work, takes it into his checkout, and pushes.
- **Before each night** `nightly_clone.sh refresh`, run by
  `nightly_start.sh` and not by the orchestrator, fetches `master` from the
  URL the owner's checkout names as `origin` (https only: an ssh form is
  fetched as its https equivalent; no credentials) into the clone's
  read-only mirror. The fetched commit must be a fast-forward of what the
  mirror had: if it is not, someone force-pushed, and the night is refused.
  If GitHub cannot be reached, the night goes on with the mirror as it was
  and the run's `refresh.status` says so. Then, against that
  `origin/master`: the clone fast-forwards when it has no commits of its
  own; keeps its commits when it is strictly ahead (they are not pushed
  yet); resets to `origin/master`, saving its old master under
  `refs/nightly-saved/`, when everything its commits change is already
  upstream (the owner pushed them, perhaps squashed or reworded);
  otherwise rebases its own commits onto `origin/master`, dropping those
  already upstream as equivalent patches and those that become empty,
  keeping authors and author dates, never making a merge commit. The
  rebase is all or nothing: on a conflict, a merge commit or a commit that
  moves a submodule pointer, if the owner's checkout holds the clone's
  commits (its refs or reflogs reach the clone's tip), the clone resets to
  `origin/master`, saving its old master under `refs/nightly-saved/`
  (`taken-by-owner`); otherwise the clone is left exactly as it was, its
  old master is kept under `refs/nightly/pre-rebase/`, the log names the
  commit and the files, and the night does not start (exit 9). Taken
  commits that replay cleanly are rebased like any others. Submodule
  commits the new code records and no local repository has are fetched
  from the submodule's https URL in `.gitmodules`; one that cannot be is
  left at its old commit, loudly. The orchestrator never fetches, rebases
  or merges.
- **The owner takes the night's commits** with the fetch and fast-forward
  command that `nightly_start.sh` prints, which does nothing unless his
  checkout has master checked out, reviews them, and pushes. If the
  fast-forward refuses because his master has commits the clone does not
  (his own unpushed commits, or an earlier night's commits he took and did
  not push), he runs the printed `git rebase FETCH_HEAD` after the same
  fetch: it replays his own commits on top of the night's work and drops
  those already in it as equivalent patches. A cherry-pick of
  `master..FETCH_HEAD` would be wrong, since that range also holds
  upstream commits his master lacks. Nothing needs to be remembered after
  taking them, squashing, rewording or amending: when replaying the
  clone's commits conflicts and the night's tip is in the owner's checkout
  (on a branch, or in a reflog after the fast-forward), the next refresh
  resets the clone to `origin/master` itself; otherwise its unpushed
  commits are kept or rebased as before. `nightly_clone.sh reset` remains
  for other cases, such as a conflict in commits nobody took.
- **If the owner does not push on some day**, the clone keeps its commits
  and rebases them onto the new `origin/master` the next night. Nothing
  waits for him.
- **If a rebase fails** and the owner's checkout does not hold the clone's
  commits, the night is skipped; the log says which commit conflicted, in
  which files, and how to rebase the clone by hand or set its commits
  aside with `nightly_clone.sh reset`.
- **Before the first night** the owner's own unpushed commits must be on
  GitHub, or the clone carries them as its own and rebases them every
  night until they are. `setup` names any of them that change a rule file
  (CLAUDE.md, CLAUDE.local.md, `.claude/`, `.mcp.json`): until those are
  on GitHub every night is refused.
- **After a force-push upstream** the night is refused;
  `nightly_clone.sh reset --accept-rewritten-upstream` takes the rewritten
  master, keeping the old one under `refs/nightly/rewritten/` in the
  mirror.
- **The night's report** is for the morning review. It lists, from the
  commit trailers, each unit touched with its commits and kinds; how many
  review rounds each took; findings that were rejected, with the evidence;
  anything parked; which units were gated together as a batch, and for
  a batch gate that failed, what failed and how it was resolved; each
  agent nudged or replaced for showing no progress, and whether the
  Monitor tool's expiry notices gave the session turns; for each change the user can see, whether it was checked
  by hand on VM2 and why or why not; what the closing checks' last result
  and the ledger said at the start and what was done about it, that
  tonight's checks run after the session and where their result will be,
  and the units still *landed, closing checks pending*; new entries in `owner-queue.md`, `bugs.md` and
  `traps.md`; the files added to or deleted from `bugs/`, and the bugs fixed; the usage at the start and end; and why the run stopped. It is
  written to `tmp/` and is not committed, since everything in it that
  matters is also in the repository.
- **If the owner rejects a commit in the morning**, it is reverted or
  dropped before the push, the reason goes into `decisions.md` or
  `traps.md` as appropriate, and the unit returns to the queue. Because each
  commit stands alone, dropping one does not disturb the others unless they
  build on it.

## 6. What makes this safe without the owner

The owner's review is replaced by layers that do not depend on anyone's
attention:

- The loop, with a fresh reviewer every round.
- The gate, including the snapshot comparisons and lints, which are
  mechanical and cannot be argued with.
- The morning review before anything leaves the machine.
- Crash reports and beta assertion failures from nightly and beta builds,
  attributed by line when they arrive. Nothing waits for them
  ([lifecycle.md §1](lifecycle.md), step 7).
- Every commit being revertable alone.

The pilot is where this is tested. Its results, including how many real
defects the loop caught and how many it missed, are in front of the owner
before the agents are run at scale.
