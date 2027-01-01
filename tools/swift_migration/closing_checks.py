#!/usr/bin/env python3
"""Run the session's closing checks unattended, with no agent, skipping
every check the ledger shows already passed on the same code.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
lifecycle.md section 5, the closing checks). The owner, 2026-12-13, on a
night that spent most of its hours on set-up and closing checks: “Do all
six.” This script serves three of the six proposals: never redo a check
that already passed on the same code (closing_ledger.py decides what “the
same code” means); move the closing checks out of the night session, so
that the supervisor runs this script after the session ends, or a day
session runs it; and leave a result that the next session reads instead of
running the checks again.

Usage:
  closing_checks.py [--root DIR] [--ledger FILE] [--deadline HH:MM|SECONDS]
                    [--only CHECK] [--rev-range A..B] [--dry-run]

What it runs, in the order of lifecycle.md section 5, one at a time, each
through this checkout's build queue (build_queue.py start, then wait, which
the script repeats until the job ends), in DIR (default: the checkout this
script belongs to), on HEAD:
  1. combined   nice -n 15 tools/swift_migration/sanitizer_tests.sh combined --parallel
                (also the plain whole suite); a stall (exit 124) is run
                again once
  2. thread     nice -n 15 tools/swift_migration/sanitizer_tests.sh thread, serially;
                a stall is run again once
  3. x86_64     nice -n 15 xcodebuild -scheme iTerm2 -configuration
                Development -destination generic/platform=macOS
                -skipPackagePluginValidation ARCHS=x86_64 ONLY_ACTIVE_ARCH=NO
                SYMROOT=B/Products OBJROOT=B/Intermediates build, B being
                DIR/tmp/closing-checks/Build-x86_64, which is removed first:
                xcodebuild prints a warning only for a file it compiles, so
                every build starts from nothing. It fails on a compiler
                warning (a file:line:column: warning: line) as well as on a
                failed build. After a build that passed, README.md section
                5's reading of the ported classes' type encodings: otool -ov
                on the x86_64 app, keeping the blocks of the classes that the
                lint range's port commits name, in a file and in the result,
                as information for a person (nothing compares them)
  4. refresh    tools/swift_migration/codedb/refresh.sh --root DIR; any
                nonzero status is a failed check, except that status 3 (a
                file changed during it) is run again once. Skipped only when
                the ledger has a pass on this code and refresh.sh --status
                says this checkout's database is current, since the lints
                need this checkout's database and the ledger is shared by
                checkouts.
  5. lints      only after a refresh that passed or was rightly skipped. For
                each port commit that owes lints (closing_ledger.py's
                header, "Which commits owe lints": a kind=port commit within
                HEAD's newest 2000 first-parent commits, authored since
                2026-12-13, not reverted), oldest first, as phase0.md
                section 6 says: swift_lints.py REV and swift_ast_lints.py
                REV. No other commit is linted (a fix commit's findings on
                lines it did not change are not the fix's: bugs.md,
                2026-12-13). A swift_ast_lints status of 3
                (incomplete, usually because later commits changed the
                files) is run again with --paths on the commit's migration
                files as they are now (swift_lints.py's definition: files
                created by port commits); the commit's other Swift files,
                whose ported lines REV mode lints by line, would be linted
                whole by --paths, so they are left out and named in the
                record's note. With no migration file left, the lint ends in
                error: owed, until a person waives it. A swift_lints status
                of 1 whose findings are all in the commit's migration files,
                at least one of which a later commit changed, is judged
                again on those files as they are now (swift_lints.py --json
                in tree mode, keeping only the findings in them), since REV
                mode reads the commit's own content and a later fix could
                otherwise never clear it; the record's note says so. A
                finding on ported lines of another file stands. A commit's lint
                already passed or waived in the ledger, under its hash or
                its patch-id, is skipped. Then, over the port commits linted
                in this run, informational and never failing the run:
                swift_interface.py check --sections import --rev A (A the
                parent of the oldest of them) and warning_survey.py run
                --mode baseline --file PATH for each Objective-C or C file
                of the app (not a test) that they added or changed and that
                still exists (a large file's Objective-C remains while it is
                ported a few methods at a time).
No range is needed: the runner and closing_ledger.py status judge the same
commits, so they agree. --rev-range A..B (A excluded) narrows the search to
that range of B's first-parent line; the same rule then picks the ports.

Remarks on the lints. Trailers are read as inventory.py reads them,
%(trailers:key=Swift-Port,valueonly), without unfolding: a folded
Swift-Port trailer, or one git does not see as a trailer (no blank line
before it), makes a port neither linted nor owed. The otool reading takes a
unit's name up to its first space as the class name, so a category unit
(NSString(CommonAdditions)) finds no block and its encodings are missing
from that informational part.

Skipping. A tree-wide check (1 to 4) with a passing record in the ledger
for HEAD's code is not run; the result names the record.

Results. Every check that ran gets a ledger record (closing_ledger.py),
including each stalled attempt. Each check's output goes to
DIR/tmp/closing-checks/<time>/<check>.log, never to this script's own
output, since test output can hold secrets. When the run ends, normally, at
the deadline or on a signal, it writes DIR/tmp/closing-checks/<time>/
result.txt and the same file as DIR/tmp/closing-checks/latest-result.txt:
a short summary for a person, a line "JSON:", then the same as JSON: per
check the verdict, counts, log and run directory, and for a failure the
reports outside the baseline with their frames (from the sanitizer run's
summary.txt), the failing tests (from its test.log), the build's warnings,
or the end of the lint's output; the checks skipped, the checks not run
with the reason, how the lint range was chosen, and the commits still owed
after the run (what closing_ledger.py status would list, so that a failed
check's commits are named without another command). A per-commit lint that
ended in error counts as owed, as status counts it, never as failed.

The deadline. --deadline HH:MM (the next such local time) or a number of
seconds from now. A check is not started when less time remains than its
shortest measured duration (combined 20 min, thread 30, x86_64 2, refresh
20, lints 5); a running check is stopped at the deadline with
build_queue.py stop (its process group is killed after the queue's grace),
and is recorded in the result, not in the ledger, as not run. Without
--deadline the run is unbounded, though each suite has its own watchdog.

Signals. On TERM, INT or HUP the running job is stopped the same way, the
result is written with overall "interrupted", and the script exits with
128 plus the signal. It leaves no process behind: the jobs run in the
build queue's own process groups, which build_queue.py stop ends, and the
script returns only after stop says the job has ended. Once stopping has
begun, further signals are ignored, so a second TERM cannot cut stop short.
A signal that arrives while build_queue.py start runs is held until the
job's id is known and then acted on, so that job is stopped too. Send the
signal to this script's pid only (kill -TERM PID), never to its process
group: a signal to the group also reaches the build_queue.py start child,
which, killed after it has started a job and before it prints the job's
id, would leave a job the script never learns of.

What it never does: push, fetch, commit, or change a tracked file. It
refuses to start (exit 2) when the checkout has a change to a tracked file
or an untracked file where the build compiles every file (ModernTests/,
PerformanceTests/, sources/), and it stops (exit 1) if HEAD or the tree
changes while it runs, since the checks would no longer describe one
commit; that check is recorded as error against the commit it started
on, the code it tested. A second run in the same checkout while one runs
exits 75.

--only CHECK runs one of combined, thread, x86_64, refresh, lints (lints
still needs this checkout's database to be current). --dry-run prints what
would run and what would be skipped, runs nothing but refresh.sh --status,
and writes nothing; on a checkout a real run would refuse it says so and
plans anyway.

Disk space. Before it starts, the runner prunes old run folders (the
newest three earlier DIR/tmp/closing-checks/<time> folders are kept, and
the sanitizer run folders as sanitizer_tests.sh prunes them; a folder
whose run may still be going is kept; scratch_prune.py's header), then refuses to start when the volume holding DIR has less free
space than SWIFT_MIGRATION_MIN_FREE_GB (gigabytes, default 50; 0 turns
the check off): it writes the result with overall "not started (low disk
space)", runs nothing and exits 28. A check whose command exits 28 (a
suite that found the disk short itself) is recorded as error, never as a
failure of the code.

Exit status: 0 every selected check passed or was skipped as passed; 1 a
check failed, stalled twice, or ended in error; 3 a check did not run (the
deadline, no lint range, a refresh that did not pass); 2 usage error or a
refused checkout; 28 not started, the disk being below the free-space
floor; 75 another run holds this checkout; 128 plus the signal when
interrupted.

Testing. SWIFT_MIGRATION_CLOSING_COMMANDS names a JSON file that replaces
the command table (keys as in default_commands below, plus
"_minimum_seconds"), SWIFT_MIGRATION_CLOSING_POLL the seconds of each
build_queue.py wait (default 60), and SWIFT_MIGRATION_BUILD_QUEUE_LOCK the
queue's lock, as for build_queue.py.

Python 3 standard library only.
"""

import argparse
import datetime
import fcntl
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import closing_ledger as cl  # noqa: E402
import scratch_prune  # noqa: E402

BUILD_QUEUE = os.path.join(HERE, 'build_queue.py')
COMMANDS_ENV = 'SWIFT_MIGRATION_CLOSING_COMMANDS'
POLL_ENV = 'SWIFT_MIGRATION_CLOSING_POLL'
ORDER = ('combined', 'thread', 'x86_64', 'refresh', 'lints')
# The shortest durations measured for each check, in seconds (lifecycle.md
# section 5 and the night of 2026-12-13): a check is not started with less
# time than this before the deadline.
MINIMUM_SECONDS = {'combined': 1200, 'thread': 1800, 'x86_64': 120, 'refresh': 1200, 'lints': 300}
OBJC_EXTENSIONS = ('.m', '.mm', '.c', '.cc', '.cpp')
TEST_DIRECTORIES = ('ModernTests/', 'PerformanceTests/')
SECRET_MARKERS = ('ANTHROPIC_API_KEY', 'OPENAI_API_KEY', 'API_KEY=')
EXIT_OK, EXIT_FAILED, EXIT_USAGE, EXIT_NOT_RUN, EXIT_BUSY = 0, 1, 2, 3, 75
EXIT_LOW_SPACE = scratch_prune.EXIT_LOW_SPACE
MAX_REPORT_LINES = 60


class Stop(Exception):
    """The deadline passed or a signal arrived."""

    def __init__(self, why, signum=None):
        Exception.__init__(self, why)
        self.why = why
        self.signum = signum


def default_commands(root):
    tools = os.path.join(root, 'tools', 'swift_migration')
    py = [sys.executable, '-B']
    sanitizer = os.path.join(tools, 'sanitizer_tests.sh')
    refresh = os.path.join(tools, 'codedb', 'refresh.sh')
    return {
        # nice reaches xcodebuild and the compilers, not the test hosts
        # (orchestration.md section 3); the script may run while the owner
        # uses the machine.
        'combined': ['nice', '-n', '15', sanitizer, 'combined', '--parallel'],
        'thread': ['nice', '-n', '15', sanitizer, 'thread'],
        # Products and intermediates both go in a directory removed before
        # each build: xcodebuild prints a warning only for a file it
        # compiles, so an incremental build could hide one.
        'x86_64': ['nice', '-n', '15', 'xcodebuild', '-scheme', 'iTerm2', '-configuration', 'Development',
                   '-destination', 'generic/platform=macOS', '-skipPackagePluginValidation', 'ARCHS=x86_64',
                   'ONLY_ACTIVE_ARCH=NO', 'SYMROOT={x86_64_dir}/Products', 'OBJROOT={x86_64_dir}/Intermediates',
                   'build'],
        'x86_64_encodings': ['otool', '-ov', '{binary}'],
        'refresh': [refresh, '--root', '{root}'],
        'refresh_status': [refresh, '--root', '{root}', '--status'],
        'swift_lints': py + [os.path.join(tools, 'swift_lints.py'), '{rev}'],
        'swift_ast_lints': py + [os.path.join(tools, 'swift_ast_lints.py'), '{rev}'],
        'swift_ast_lints_paths': py + [os.path.join(tools, 'swift_ast_lints.py'), '--paths', '{paths}'],
        # Tree mode: every migration file as it is now, as JSON; the runner keeps the findings in the files it
        # asked about.
        'swift_lints_now': py + [os.path.join(tools, 'swift_lints.py'), '--json'],
        'warning_survey': py + [os.path.join(tools, 'warning_survey.py'), 'run', '--mode', 'baseline',
                                '--file', '{path}'],
        'swift_interface': py + [os.path.join(tools, 'swift_interface.py'), 'check', '--sections', 'import',
                                 '--rev', '{base}'],
        '_minimum_seconds': MINIMUM_SECONDS,
    }


def expand(template, **values):
    argv = []
    for arg in template:
        if arg == '{paths}':
            argv.extend(values['paths'])
        else:
            argv.append(arg.format(**{k: v for k, v in values.items() if k != 'paths'}))
    return argv


def now_iso():
    return datetime.datetime.now().astimezone().replace(microsecond=0).isoformat()


def clean(line):
    """A line fit for the result file: never one that names a secret."""
    if any(marker in line for marker in SECRET_MARKERS):
        return '[a line naming a secret was left out]'
    return line.rstrip('\n')[:400]


def parse_deadline(text, now=None):
    now = now or time.time()
    if re.fullmatch(r'\d+', text):
        return now + int(text)
    m = re.fullmatch(r'(\d{1,2}):(\d{2})', text)
    if not m or int(m.group(1)) > 23 or int(m.group(2)) > 59:
        raise ValueError('a deadline is HH:MM or a number of seconds: %r' % text)
    local = datetime.datetime.fromtimestamp(now)
    target = local.replace(hour=int(m.group(1)), minute=int(m.group(2)), second=0, microsecond=0)
    if target.timestamp() <= now:
        target += datetime.timedelta(days=1)
    return target.timestamp()


# --- Reading what a check left behind ------------------------------------------

def tail_lines(path, count, max_bytes=1 << 16):
    """The last count lines of a file, reading at most max_bytes from its end."""
    try:
        with open(path, 'rb') as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - max_bytes))
            data = f.read().decode('utf-8', 'replace')
    except OSError:
        return []
    return [clean(line) for line in data.splitlines()[-count:]]


def find_run_dir(log, max_lines=20000):
    """The sanitizer run directory named in a check's log, read as a stream."""
    try:
        with open(log, 'r', errors='replace') as f:
            for number, line in enumerate(f):
                if number >= max_lines:
                    break
                m = re.search(r'Run directory: (\S+)\s*$', line)
                if m:
                    return m.group(1)
    except OSError:
        pass
    return None


# A finding line of swift_lints.py's text output: path:line:column: lint-id: message. Findings on ported lines of
# files that are not migration files are printed indented under their own heading, so leading spaces are allowed.
LINT_FINDING = re.compile(r'^\s*(\S+\.swift):\d+:\d+: [a-z][a-z0-9-]*: ')

REPORT_HEADERS = (re.compile(r'^Nullability reports that fail the run'),
                  re.compile(r'^UBSan reports that fail the run'),
                  re.compile(r'^  Outside the baseline \(these fail\): [1-9]'),
                  re.compile(r'^  Unmatchable \(these fail\): [1-9]'))
REPORT_ENDS = ('Verdict', '  A test is named', '  Accepted by the baseline', '  Baseline entries not seen',
               '  Unmatchable (these fail)', '  incomplete report', '  not a report')


def read_summary(run_dir):
    """Counts and the reports outside the baseline from a sanitizer run's
    summary.txt and verdicts.txt, read line by line."""
    counts, reports = {}, []
    capturing = False
    try:
        with open(os.path.join(run_dir, 'summary.txt'), 'r', errors='replace') as f:
            for line in f:
                line = line.rstrip('\n')
                m = re.match(r'Tests executed: (\d+) \(passed (\d+), failed (\d+)', line)
                if m:
                    counts['tests_executed'] = int(m.group(1))
                    counts['tests_failed'] = int(m.group(3))
                if line.startswith('Verdict: '):
                    m = re.search(r'(\d+) (?:nullability )?report\(s\)(?: at \d+ location\(s\))? outside', line)
                    outside = int(m.group(1)) if m else 0
                    m = re.search(r'(\d+) unmatchable', line)
                    outside += int(m.group(1)) if m else 0
                    counts['outside_baseline'] = counts.get('outside_baseline', 0) + outside
                    # Thread leaks that system code created do not fail the
                    # thread run, but the ledger keeps their number.
                    m = re.search(r'(\d+) thread leak report\(s\) created by system code', line)
                    if m:
                        counts['system_thread_leaks'] = int(m.group(1))
                if capturing and line.startswith(REPORT_ENDS):
                    capturing = False
                if any(h.match(line) for h in REPORT_HEADERS):
                    capturing = True
                if capturing and len(reports) < MAX_REPORT_LINES:
                    reports.append(clean(line))
    except OSError:
        pass
    try:
        with open(os.path.join(run_dir, 'verdicts.txt')) as f:
            for line in f:
                key, _, value = line.strip().partition('=')
                if key == 'tests':
                    counts['tests_verdict'] = 'pass' if value == 'PASS' else 'fail'
                elif key == 'integer' and value.isdigit():
                    counts['integer_reports'] = int(value)
    except OSError:
        pass
    return counts, reports


def failing_tests(run_dir, limit=20):
    found = []
    try:
        with open(os.path.join(run_dir, 'test.log'), 'r', errors='replace') as f:
            for line in f:
                m = re.search(r"Test Case '([^']+)' failed", line)
                if m and m.group(1) not in found:
                    found.append(m.group(1))
                    if len(found) >= limit:
                        break
    except OSError:
        pass
    return ['failed: %s' % clean(t) for t in found]


CLASS_BLOCK = re.compile(r'^[0-9a-f]{8,16} 0x[0-9a-f]+(?: _OBJC_(?:META)?CLASS_\$_(\S+))?\s*$')
MAX_BLOCK_LINES = 4000


def class_blocks(lines):
    """The blocks of otool -ov output, each a list of lines starting with a
    class's address line, read as a stream; a block longer than
    MAX_BLOCK_LINES is cut there."""
    block = None
    for line in lines:
        if CLASS_BLOCK.match(line) or line.startswith('Contents of '):
            if block:
                yield block
            block = [line] if CLASS_BLOCK.match(line) else None
        elif block is not None and len(block) < MAX_BLOCK_LINES:
            block.append(line)
    if block:
        yield block


def block_class(block):
    """The class name of an otool -ov block: from its symbol, else from
    its first name line."""
    m = CLASS_BLOCK.match(block[0])
    if m and m.group(1):
        return m.group(1)
    for line in block[1:]:
        m = re.match(r'^\s+name 0x[0-9a-f]+ (\S+)\s*$', line)
        if m:
            return m.group(1)
    return None


def build_warnings(log, limit=20):
    """The distinct compiler warnings and errors in a build log, streamed."""
    warnings, errors = [], []
    pattern = re.compile(r'^/\S.*:\d+:\d+: (warning|error): ')
    try:
        with open(log, 'r', errors='replace') as f:
            for line in f:
                m = pattern.match(line)
                if not m:
                    continue
                bucket = warnings if m.group(1) == 'warning' else errors
                text = clean(line)
                if text not in bucket:
                    bucket.append(text)
    except OSError:
        pass
    return warnings, errors


# --- The runner ------------------------------------------------------------------

class Runner:
    def __init__(self, args, commands):
        self.args = args
        self.root = os.path.realpath(args.root)
        self.ledger = cl.ledger_path(args.ledger)
        self.commands = commands
        self.minimum = commands.get('_minimum_seconds', {})
        self.deadline = args.deadline_at
        self.poll = float(os.environ.get(POLL_ENV, '60'))
        self.job = None
        self.starting = False
        self.stopping = False
        self.pending_signal = None
        self.current_check = None
        self.stamp = time.strftime('%Y%m%d-%H%M%S')
        self.out_dir = os.path.join(self.root, 'tmp', 'closing-checks', self.stamp)
        self.x86_64_dir = os.path.join(self.root, 'tmp', 'closing-checks', 'Build-x86_64')
        self.results = []      # one entry per attempt that ran
        self.skipped = []
        self.not_run = []
        self.informational = []
        self.migration_files = None
        self.lint_range_how = None
        self.final = {}        # check -> final verdict of this run
        self.started = now_iso()
        self.head = None
        self.index = None
        self.overall = None

    # Git and the checkout.

    def git(self, *args):
        return cl.git(self.root, *args)

    def dirty(self):
        """Why the checkout cannot be checked as HEAD (empty when it can)."""
        return cl.dirty(self.root)

    def same_checkout(self):
        return cl.resolve(self.root, 'HEAD') == self.head and not self.dirty()

    # Time.

    def remaining(self):
        return None if self.deadline is None else self.deadline - time.time()

    def can_start(self, check):
        remaining = self.remaining()
        if remaining is None:
            return True
        return remaining >= self.minimum.get(check, 0) and remaining > 0

    # Running one command through the build queue.

    def log_path(self, name):
        os.makedirs(self.out_dir, exist_ok=True)
        path = os.path.join(self.out_dir, '%s.log' % name)
        n = 2
        while os.path.exists(path):
            path = os.path.join(self.out_dir, '%s-%d.log' % (name, n))
            n += 1
        return path

    def queue(self, *args):
        return subprocess.run([sys.executable, '-B', BUILD_QUEUE] + list(args), cwd=self.root,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)

    def run_job(self, label, argv, log):
        """Runs argv in the build queue with its output in log; returns its
        exit status. Raises Stop at the deadline or on a signal, after
        stopping the job."""
        self.current_check = label.split()[0]
        wrapper = ['/bin/sh', '-c', 'log=$1; shift; exec "$@" >>"$log" 2>&1', 'sh', log] + argv
        # A signal that arrives while build_queue.py start runs is held by
        # the handler (self.starting) and acted on below, once the job's id
        # is known, so the job is stopped instead of lost. Signals are not
        # blocked instead, because the queue's processes would inherit the
        # blocked mask and never see the SIGTERM that stops them.
        self.starting = True
        try:
            proc = self.queue('start', '--label', 'closing checks: %s' % label, '--', *wrapper)
            m = re.search(r'job (\S+) started', proc.stdout)
            if m:
                self.job = m.group(1)
        finally:
            self.starting = False
        if self.job is None:
            raise RuntimeError('build_queue.py start failed: %s' % proc.stdout.strip())
        # Printed so that whoever must end this script with SIGKILL can still
        # stop the job with build_queue.py stop.
        self.say('build queue job %s: %s' % (self.job, label))
        try:
            if self.pending_signal is not None:
                raise Stop('signal', self.pending_signal)
            while True:
                remaining = self.remaining()
                if remaining is not None and remaining <= 0:
                    raise Stop('deadline')
                seconds = self.poll if remaining is None else max(0.1, min(self.poll, remaining))
                proc = self.queue('wait', self.job, '--seconds', str(seconds))
                if proc.returncode != 86:
                    self.job = None
                    return proc.returncode
        except Stop:
            self.stop_job()
            raise

    def stop_job(self):
        """Stops the running job, if any, and returns once it has ended.
        From here on the signal handler ignores signals, so that a second
        signal cannot interrupt build_queue.py stop during the queue's grace
        and leave the job running; the job's id is kept until stop says the
        job has ended."""
        if self.job is None:
            return
        self.stopping = True
        self.say('stopping build queue job %s' % self.job)
        for _ in range(50):
            proc = self.queue('stop', self.job)
            if proc.returncode == 0:
                self.job = None
                return
            # Status 1: the job has not recorded its process yet, and
            # build_queue.py says to ask again.
            time.sleep(0.2)
        self.say('could not stop build queue job %s: %s' % (self.job, proc.stdout.strip()))

    # Recording.

    def record(self, check, verdict, rev='HEAD', counts=None, started=None, log=None, run_dir=None, note=None,
               rev_range=None, seconds=None, reports=None, attempt=1):
        rec = cl.make_record(self.root, check, verdict, rev=rev, rev_range=rev_range, counts=counts,
                             started=started, log=log, run_dir=run_dir, note=note, seconds=seconds)
        cl.append(self.ledger, rec)
        self.results.append({'check': check, 'verdict': verdict, 'commit': rec['commit'],
                             'subject': rec['subject'], 'rev_range': rec['rev_range'], 'counts': rec['counts'],
                             'log': log, 'run_dir': run_dir, 'seconds': seconds, 'note': note,
                             'attempt': attempt, 'reports': reports or []})
        return rec

    def say(self, text):
        print('closing_checks: %s' % text, flush=True)

    # The tree-wide checks.

    def passed_on_record(self, check):
        verdict, record = self.index.tree_verdict(check, self.code)
        return record if verdict in cl.PASSING else None

    def refresh_current(self):
        argv = expand(self.commands['refresh_status'], root=self.root)
        proc = subprocess.run(argv, cwd=self.root, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return proc.returncode == 0

    def skip_reason(self, check):
        record = self.passed_on_record(check)
        if record is None:
            return None
        if check == 'refresh' and not self.refresh_current():
            return None
        same = '' if record['commit'] == self.head else ', same code'
        return 'passed on %s (%s), %s, in %s%s' % (record['commit'][:10], record.get('subject') or '',
                                                   record.get('ended') or '', record.get('checkout'), same)

    def run_tree_check(self, check):
        attempts = 2 if check in ('combined', 'thread', 'refresh') else 1
        for attempt in range(1, attempts + 1):
            if not self.can_start(check):
                self.not_run.append({'check': check, 'reason': 'not started: too little time before the deadline'})
                return None
            log = self.log_path(check)
            started, t0 = now_iso(), time.time()
            if check == 'x86_64':
                self.remove_x86_64_build()
            self.say('%s: started (log %s)' % (check, log))
            status = self.run_job(check, expand(self.commands[check], root=self.root,
                                                x86_64_dir=self.x86_64_dir), log)
            seconds = int(time.time() - t0)
            verdict, counts, reports, run_dir, note = self.judge(check, status, log)
            if not self.same_checkout():
                verdict, note = 'error', 'HEAD or the tree changed while the check ran'
            counts['exit_status'] = status
            # Recorded against the commit the check started on, the code it
            # tested, even when HEAD moved while it ran.
            self.record(check, verdict, rev=self.head, counts=counts, started=started, log=log, run_dir=run_dir,
                        note=note, seconds=seconds, reports=reports, attempt=attempt)
            self.say('%s: %s (exit status %d, %d s)' % (check, verdict, status, seconds))
            if note == 'HEAD or the tree changed while the check ran':
                raise RuntimeError('HEAD or the tree changed while %s ran; the run stops' % check)
            if check == 'x86_64' and verdict == 'pass':
                self.x86_64_encodings()
            retry = (check in ('combined', 'thread') and verdict == 'stalled') or \
                    (check == 'refresh' and status == 3)
            if not retry:
                return verdict
        return verdict

    def ported_classes(self):
        """The units named by the kind=port commits of the lint range, or
        (None, why) when there is no range."""
        try:
            _, commits, why = self.lint_range()
        except ValueError as e:
            return None, str(e)
        if why:
            return None, why
        names = []
        for c in commits:
            for trailer in c.trailers:
                if re.search(r'\bkind=port\b', trailer):
                    name = trailer.split()[0]
                    if name not in names:
                        names.append(name)
        return names, None

    def x86_64_encodings(self):
        """README.md section 5: read the ported classes' type encodings in
        the x86_64 build with otool -ov. Nothing compares them with anything,
        so the result keeps them for a person to read, as information: the
        otool blocks of the classes the range's port commits name, in a file
        and, the first lines, in the result."""
        entry = {'check': 'x86_64 type encodings', 'classes': [], 'file': None, 'lines': [], 'note': None}
        self.informational.append(entry)
        classes, why = self.ported_classes()
        if classes is None:
            entry['note'] = 'not read: %s' % why
            return
        entry['classes'] = classes
        if not classes:
            entry['note'] = 'no port commit in the lint range'
            return
        macos = os.path.join(self.x86_64_dir, 'Products', 'Development', 'iTerm2.app', 'Contents', 'MacOS')
        binary = os.path.join(macos, 'iTerm2.debug.dylib')
        if not os.path.exists(binary) and os.path.exists(os.path.join(macos, 'iTerm2')):
            binary = os.path.join(macos, 'iTerm2')
        path = self.log_path('x86_64-type-encodings')
        argv = expand(self.commands['x86_64_encodings'], root=self.root, binary=binary)
        kept = 0
        with open(path, 'w') as out, subprocess.Popen(argv, cwd=self.root, stdout=subprocess.PIPE,
                                                      stderr=subprocess.DEVNULL, universal_newlines=True,
                                                      errors='replace') as proc:
            for block in class_blocks(proc.stdout):
                if block_class(block) in classes:
                    out.write(''.join(block))
                    for line in block:
                        if kept < MAX_REPORT_LINES:
                            entry['lines'].append(clean(line))
                            kept += 1
        entry['file'] = path
        if proc.returncode != 0:
            entry['note'] = 'otool -ov exited %d on %s' % (proc.returncode, binary)
        else:
            entry['note'] = 'informational: for a person to compare with the arm64 encodings'

    def remove_x86_64_build(self):
        """Removes the x86_64 build directory, so that the build compiles
        every file and prints every warning."""
        base = os.path.join(self.root, 'tmp', 'closing-checks')
        if os.path.dirname(self.x86_64_dir) != base:
            raise RuntimeError('refusing to remove %s, which is not in %s' % (self.x86_64_dir, base))
        shutil.rmtree(self.x86_64_dir, ignore_errors=True)
        if os.path.exists(self.x86_64_dir):
            raise RuntimeError('could not remove the old x86_64 build in %s' % self.x86_64_dir)

    def judge(self, check, status, log):
        """(verdict, counts, reports, run_dir, note) for a finished check."""
        counts, reports, run_dir, note = {}, [], None, None
        if check in ('combined', 'thread'):
            run_dir = find_run_dir(log)
            if run_dir:
                counts, reports = read_summary(run_dir)
                if counts.get('tests_failed'):
                    reports += failing_tests(run_dir)
            verdict = 'pass' if status == 0 else 'stalled' if status == 124 else \
                'error' if status in (2, 75, EXIT_LOW_SPACE) else 'fail'
            if verdict != 'pass' and not reports:
                reports = tail_lines(log, 15)
        elif check == 'x86_64':
            warnings, errors = build_warnings(log)
            counts = {'warnings': len(warnings), 'errors': len(errors)}
            reports = (errors + warnings)[:MAX_REPORT_LINES]
            verdict = 'pass' if status == 0 and not warnings else 'fail'
            if verdict == 'fail' and not reports:
                reports = tail_lines(log, 15)
        else:
            verdict = 'pass' if status == 0 else 'error' if status in (3, 5, 75) else 'fail'
            if status == 3:
                note = 'a file the build or the classification reads changed during the refresh'
            if verdict != 'pass':
                reports = tail_lines(log, 10)
        return verdict, counts, reports, run_dir, note

    # The lints.

    def lint_range(self):
        """(base, [Commit oldest first], why-not) for the lints."""
        if self.args.rev_range:
            first, _, last = self.args.rev_range.partition('..')
            base, end = cl.resolve(self.root, first), cl.resolve(self.root, last or 'HEAD')
            if base is None or end is None:
                raise ValueError('--rev-range %s names no commit' % self.args.rev_range)
            commits = cl.first_parent_history(self.root, end, 100000)
            shas = [c.sha for c in commits]
            if base not in shas:
                raise ValueError('--rev-range: %s is not on the first-parent line of %s' % (first, last or 'HEAD'))
            self.lint_range_how = 'given with --rev-range'
            return base, list(reversed(commits[:shas.index(base)])), None
        # The same commits as closing_ledger.py status judges, so that the
        # two agree: lint_needs picks the ports that owe lints among them.
        commits = cl.first_parent_history(self.root, self.head, cl.LINT_WINDOW)
        self.lint_range_how = ('every port commit since %s on the newest %d commits of HEAD\'s line'
                               % (cl.LINTS_SINCE[:10], cl.LINT_WINDOW))
        return None, list(reversed(commits)), None

    def lint_plan(self, commits):
        """[(check, commit)] still to run, and [(check, commit, reason)] skipped."""
        todo, skipped = [], []
        for c in commits:
            for check in cl.lint_needs(c):
                verdict, record = self.index.commit_verdict(check, c)
                if verdict in cl.PASSING:
                    skipped.append((check, c, '%s %s' % (verdict, record.get('ended') or '')))
                else:
                    todo.append((check, c))
        return todo, skipped

    def objc_files(self, commits):
        """The app's Objective-C and C files that the range's port commits
        added or changed and that still exist: what the warning survey
        covers, as phase0.md section 6 has the lints run over port commits.
        Test files are not the app's code."""
        files = []
        for c in commits:
            if 'port' not in c.kinds:
                continue
            out = self.git('show', '--name-only', '--diff-filter=AM', '--format=', c.sha)
            for path in out.splitlines():
                if path.endswith(OBJC_EXTENSIONS) and not path.startswith(TEST_DIRECTORIES) \
                        and os.path.isfile(os.path.join(self.root, path)) and path not in files:
                    files.append(path)
        return files

    def migration_files_now(self, commit):
        """([paths], [left out]): the Swift files the commit added, changed
        or renamed to that are migration files at HEAD (swift_lints.py's own
        definition: files created by port commits, renames followed) and
        exist, which --paths lints whole; and the commit's other Swift files,
        whose ported lines REV mode would have linted by line and --paths
        would lint whole, so they are left out and named."""
        if self.migration_files is None:
            import swift_lints
            self.migration_files = set(swift_lints.migration_files(swift_lints.Repo(self.root), 'HEAD').files)
        out = self.git('show', '--name-only', '--diff-filter=AMR', '--format=', commit.sha)
        swift = [p for p in out.splitlines() if p.endswith('.swift') and os.path.isfile(os.path.join(self.root, p))]
        return ([p for p in swift if p in self.migration_files],
                [p for p in swift if p not in self.migration_files])

    def run_lints(self, base, commits):
        todo, skipped = self.lint_plan(commits)
        for check, c, reason in skipped:
            self.skipped.append({'check': check, 'commit': c.sha, 'reason': reason})
        all_passed = True
        for check, c in todo:
            if not self.can_start('lints'):
                self.not_run.append({'check': '%s %s' % (check, c.sha[:10]), 'reason': 'the deadline'})
                all_passed = False
                continue
            log = self.log_path('%s-%s' % (check, c.sha[:10]))
            started, t0 = now_iso(), time.time()
            argv = expand(self.commands[check], root=self.root, rev=c.sha)
            status = self.run_job('%s %s' % (check, c.sha[:10]), argv, log)
            note = None
            if check == 'swift_lints' and status == 1:
                status, log, note = self.swift_lints_now(c, log, status)
            if check == 'swift_ast_lints' and status == 3:
                paths, left_out = self.migration_files_now(c)
                if paths:
                    log2 = self.log_path('%s-%s-paths' % (check, c.sha[:10]))
                    status = self.run_job('%s --paths' % check, expand(self.commands['swift_ast_lints_paths'],
                                                                       root=self.root, paths=paths), log2)
                    note = ('REV mode was incomplete (later commits changed the files); linted the migration '
                            'files %s as they are now with --paths (log %s)' % (' '.join(paths), log2))
                    if left_out:
                        note += ('; ported lines of %s not linted: REV mode incomplete, and --paths would lint '
                                 'those files whole' % ' '.join(left_out))
                    log = log2
                else:
                    note = ('REV mode was incomplete and none of the commit\'s migration files exists now; '
                            'a person waives it (closing_ledger.py record --verdict waived) or lints it')
            verdict = 'pass' if status == 0 else 'fail' if status == 1 else 'error'
            reports = [] if verdict == 'pass' else tail_lines(log, 30)
            self.record(check, verdict, rev=c.sha, counts={'exit_status': status}, started=started, log=log,
                        note=note, seconds=int(time.time() - t0), reports=reports)
            self.say('%s %s: %s' % (check, c.sha[:10], verdict))
            if verdict not in cl.PASSING:
                all_passed = False
        if not self.same_checkout():
            raise RuntimeError('HEAD or the tree changed while the lints ran')
        # As closing_ledger.py status judges it: a lint that failed is a
        # failure; one that ended in error or did not run is owed.
        self.final['lints'] = 'pass' if all_passed else (
            'fail' if any(r['check'] in cl.COMMIT_CHECKS and r['verdict'] == 'fail'
                          for r in self.results) else 'not run')
        ported = []
        for _, c in todo:
            if c not in ported:
                ported.append(c)
        if ported:
            self.run_informational(ported)

    def swift_lints_now(self, commit, log, status):
        """(status, log, note) for a port commit whose swift_lints REV run had findings. REV mode lints the
        commit's own content, so a later commit that fixed a finding could never clear it. When a later commit
        changed a file with a finding, the commit's migration files are judged again as they are now (tree mode,
        keeping only the findings in those files), as swift_ast_lints is with --paths; otherwise the findings
        stand."""
        flagged = sorted(set(m.group(1) for m in (LINT_FINDING.match(line) for line in tail_lines(log, 2000))
                             if m))
        if not flagged:
            return status, log, None
        changed = subprocess.run(['git', '-C', self.root, 'diff', '--quiet', commit.sha, self.head, '--'] + flagged)
        if changed.returncode != 1:
            return status, log, None
        paths, _ = self.migration_files_now(commit)
        if not paths or any(path not in paths for path in flagged):
            # A finding on ported lines of a file that is not a migration file is judged by lines in REV mode
            # only, so it stands.
            return status, log, None
        log2 = self.log_path('swift_lints-%s-now' % commit.sha[:10])
        tree_status = self.run_job('swift_lints now', expand(self.commands['swift_lints_now'], root=self.root),
                                   log2)
        report = None
        try:
            with open(log2, errors='replace') as f:
                text = f.read()
            report = json.loads(text[text.index('{'):])
        except (OSError, ValueError):
            pass
        if report is None or tree_status not in (0, 1) or report.get('errors'):
            return 2, log2, ('a later commit changed %s; linting the migration files as they are now failed '
                             '(log %s)' % (' '.join(flagged), log2))
        found = ['%s:%s:%s: %s: %s' % (f['path'], f['line'], f['column'], f['lint'], f['message'])
                 for f in report.get('findings', []) if f.get('path') in paths]
        log3 = self.log_path('swift_lints-%s-now-findings' % commit.sha[:10])
        with open(log3, 'w') as f:
            f.write(''.join(line + '\n' for line in found) or 'no findings\n')
        note = ('REV mode had findings in %s, which later commits changed; judged on the current content of the '
                'migration files %s (tree mode, log %s)' % (' '.join(flagged), ' '.join(paths), log2))
        return (1 if found else 0), log3, note

    def run_informational(self, commits):
        """The information for a person over the port commits linted in
        this run (oldest first): the Swift interface since the parent of the
        oldest, and the warning survey of their remaining Objective-C."""
        base = cl.resolve(self.root, commits[0].sha + '^')
        rev_range = '%s..%s' % (base or commits[0].sha, self.head)
        if base and self.can_start('lints'):
            log = self.log_path('swift_interface')
            started, t0 = now_iso(), time.time()
            status = self.run_job('swift_interface', expand(self.commands['swift_interface'], root=self.root,
                                                            base=base), log)
            verdict = 'pass' if status == 0 else 'review' if status in (1, 3) else 'error'
            self.record('swift_interface', verdict, rev_range=rev_range, counts={'exit_status': status},
                        started=started, log=log, seconds=int(time.time() - t0),
                        reports=[] if verdict == 'pass' else tail_lines(log, 30),
                        note=None if verdict == 'pass' else 'differences for a person to explain (informational)')
        files = self.objc_files(commits)
        statuses = []
        logs = []
        for path in files:
            if not self.can_start('lints'):
                break
            log = self.log_path('warning_survey')
            logs.append(log)
            statuses.append(self.run_job('warning_survey %s' % path, expand(self.commands['warning_survey'],
                                                                            root=self.root, path=path), log))
        if statuses:
            verdict = 'pass' if all(s == 0 for s in statuses) else 'error' if 2 in statuses else 'review'
            self.record('warning_survey', verdict, rev_range=rev_range,
                        counts={'files': len(files), 'exit_statuses': statuses}, log=logs[0],
                        note='%s; logs: %s' % (' '.join(files), ' '.join(logs)))

    # The whole run.

    def plan_tree_check(self, check):
        reason = self.skip_reason(check)
        if reason:
            self.skipped.append({'check': check, 'commit': self.head, 'reason': reason})
            self.final[check] = 'skipped'
            return False
        return True

    def run(self):
        selected = [self.args.only] if self.args.only else list(ORDER)
        refresh_ok = True
        for check in selected:
            if check == 'lints':
                break
            if not self.plan_tree_check(check):
                continue
            verdict = self.run_tree_check(check)
            self.final[check] = verdict or 'not run'
            if check == 'refresh':
                refresh_ok = verdict == 'pass'
        if 'lints' in selected:
            if self.args.only == 'lints' and not self.refresh_current():
                refresh_ok = False
            if not refresh_ok and 'refresh' in selected:
                self.not_run.append({'check': 'lints', 'reason': 'the code database refresh did not pass'})
                self.final['lints'] = 'not run'
            elif not refresh_ok:
                self.not_run.append({'check': 'lints', 'reason': "this checkout's code database is not current "
                                                                 "(refresh.sh --status)"})
                self.final['lints'] = 'not run'
            elif not self.can_start('lints'):
                self.not_run.append({'check': 'lints', 'reason': 'not started: too little time before the deadline'})
                self.final['lints'] = 'not run'
            else:
                base, commits, why = self.lint_range()
                if why:
                    self.not_run.append({'check': 'lints', 'reason': why})
                    self.final['lints'] = 'not run'
                else:
                    self.run_lints(base, commits)

    def dry_run(self):
        selected = [self.args.only] if self.args.only else list(ORDER)
        for check in selected:
            if check == 'lints':
                continue
            reason = self.skip_reason(check)
            if reason:
                print('would skip: %s: %s' % (check, reason))
            else:
                argv = expand(self.commands[check], root=self.root, x86_64_dir=self.x86_64_dir)
                print('would run: %s: %s' % (check, ' '.join(argv)))
        if 'lints' in selected:
            try:
                base, commits, why = self.lint_range()
            except ValueError as e:
                print('would not run: lints: %s' % e)
                return
            if why:
                print('would not run: lints: %s' % why)
                return
            print('lints (%s), after a refresh that passes:' % self.lint_range_how)
            todo, skipped = self.lint_plan(commits)
            for check, c, reason in skipped:
                print('would skip: %s %s %s: %s' % (check, c.sha[:10], c.subject, reason))
            for check, c in todo:
                print('would run: %s %s %s [%s]' % (check, c.sha[:10], c.subject, '; '.join(c.trailers)))
            ported = []
            for _, c in todo:
                if c not in ported:
                    ported.append(c)
            if ported:
                parent = cl.resolve(self.root, ported[0].sha + '^')
                if parent:
                    print('would run: swift_interface check --sections import --rev %s (informational)'
                          % parent[:10])
            for path in self.objc_files(ported):
                print('would run: warning_survey run --mode baseline --file %s (informational)' % path)

    def outcome(self, interrupted=None):
        if interrupted:
            return 'interrupted', 128 + interrupted
        verdicts = list(self.final.values())
        if any(v in ('fail', 'stalled', 'error') for v in verdicts):
            return 'failed', EXIT_FAILED
        if self.not_run or any(v == 'not run' for v in verdicts):
            return 'owed', EXIT_NOT_RUN
        return 'passed', EXIT_OK

    def owed_after(self):
        """The commits still owed after this run, as closing_ledger.py status
        computes them from the ledger as it is now, and a word on how that
        went: the commits a failed check covers, listed so that the next
        session need not ask."""
        try:
            result = cl.evaluate(self.root, cl.Index(cl.read_records(self.ledger)), self.head, 500)
        except (cl.LedgerError, OSError) as e:
            return [], 'not computed: %s' % e
        verdict = {cl.EXIT_PASSED: 'PASSED', cl.EXIT_FAILED: 'FAILED', cl.EXIT_OWED: 'OWED'}[result['exit']]
        if not result['owed']:
            return [], 'none (status %s)' % verdict
        if result['owed_complete']:
            how = 'status %s; since %s, the last commit at which every check passed' % (
                verdict, result['clear_at'][:10])
        else:
            how = 'status %s; no commit within the last %d passed every check' % (verdict, result['limit'])
        return result['owed'], how

    def write_result(self, overall, status, stopped_check=None, stopped_by=None):
        selected = [self.args.only] if self.args.only else list(ORDER)
        ran = set(self.final) | {r['check'] for r in self.not_run}
        if stopped_check and stopped_check not in {r['check'] for r in self.not_run}:
            self.not_run.append({'check': stopped_check, 'reason': 'stopped by %s while it ran' % stopped_by})
        for check in selected:
            if check not in ran and check != stopped_check:
                self.not_run.append({'check': check, 'reason': 'not reached: stopped by %s' % stopped_by
                                     if stopped_by else 'not reached'})
        data = {'root': self.root, 'head': self.head, 'subject': self.subject, 'started': self.started,
                'ended': now_iso(), 'overall': overall, 'exit': status, 'ledger': self.ledger,
                'deadline': (datetime.datetime.fromtimestamp(self.deadline).astimezone().isoformat()
                             if self.deadline else None),
                'stopped_by': stopped_by, 'checks': self.results, 'skipped': self.skipped,
                'not_run': self.not_run, 'informational': self.informational,
                'lint_range_how': self.lint_range_how}
        data['owed'], owed_note = self.owed_after()
        lines = ['Closing checks in %s on %s (%s)' % (self.root, (self.head or '')[:10], self.subject),
                 'Started %s, ended %s. Overall: %s%s (exit status %d). Ledger: %s'
                 % (data['started'], data['ended'], overall, ', stopped by %s' % stopped_by if stopped_by else '',
                    status, self.ledger)]
        for r in self.results:
            what = r['check'] if r['check'] not in cl.COMMIT_CHECKS else '%s %s' % (r['check'], r['commit'][:10])
            if r['rev_range']:
                what += ' %s' % '..'.join(x[:10] for x in r['rev_range'].split('..'))
            counts = ', '.join('%s %s' % (k, v) for k, v in sorted(r['counts'].items()))
            line = '  %s: %s' % (what, r['verdict'])
            if r['attempt'] > 1:
                line += ' (attempt %d)' % r['attempt']
            if counts:
                line += ' (%s)' % counts
            if r['seconds'] is not None:
                line += ', %d min' % round(r['seconds'] / 60.0)
            if r['log']:
                line += '; log %s' % r['log']
            if r['run_dir']:
                line += '; run %s' % r['run_dir']
            lines.append(line)
            if r['note']:
                lines.append('      note: %s' % r['note'])
            for report in r['reports'][:25]:
                lines.append('      | %s' % report)
        for s in self.skipped:
            name = s['check'] if s['check'] not in cl.COMMIT_CHECKS else '%s %s' % (s['check'], s['commit'][:10])
            lines.append('  %s: skipped: %s' % (name, s['reason']))
        for n in self.not_run:
            lines.append('  %s: NOT RUN: %s' % (n['check'], n['reason']))
        if self.lint_range_how:
            lines.append('  lints range: %s' % self.lint_range_how)
        if data['owed']:
            lines.append('  Owed (closing_ledger.py status after this run: %s), %d commit(s):'
                         % (owed_note, len(data['owed'])))
            for c in data['owed'][:cl.OWED_SHOWN]:
                trailer = (' [%s]' % '; '.join(c['trailers'])) if c['trailers'] else ''
                lines.append('    %s %s%s' % (c['commit'][:10], c['subject'], trailer))
            if len(data['owed']) > cl.OWED_SHOWN:
                lines.append('    ... and %d more (the JSON lists them all)' % (len(data['owed']) - cl.OWED_SHOWN))
        else:
            lines.append('  Owed: %s' % owed_note)
        for i in self.informational:
            lines.append('  %s (informational, never a verdict): %s; classes %s; file %s'
                         % (i['check'], i['note'], ', '.join(i['classes']) or 'none', i['file']))
        text = '\n'.join(lines) + '\nJSON:\n' + json.dumps(data, indent=1) + '\n'
        os.makedirs(self.out_dir, exist_ok=True)
        path = os.path.join(self.out_dir, 'result.txt')
        with open(path, 'w') as f:
            f.write(text)
        latest = os.path.join(os.path.dirname(self.out_dir), 'latest-result.txt')
        with open(latest + '.tmp', 'w') as f:
            f.write(text)
        os.replace(latest + '.tmp', latest)
        print('\n'.join(lines))
        print('closing_checks: result written to %s and %s' % (path, latest))


def parse_args(argv):
    parser = argparse.ArgumentParser(description='Run the closing checks unattended (see the header).')
    parser.add_argument('--root', default=os.path.dirname(os.path.dirname(HERE)))
    parser.add_argument('--ledger')
    parser.add_argument('--deadline')
    parser.add_argument('--only', choices=ORDER)
    parser.add_argument('--rev-range')
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args(argv)
    args.deadline_at = parse_deadline(args.deadline) if args.deadline else None
    return args


def install_signal_handlers(runner):
    """TERM, INT and HUP stop the run: Stop is raised where the runner is,
    except while build_queue.py start runs (the signal is kept for run_job
    to act on) and once a job is being stopped (the signal is ignored)."""
    def on_signal(signum, frame):
        if runner.stopping:
            return
        if runner.starting:
            runner.pending_signal = signum
            return
        raise Stop('signal', signum)

    for signum in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(signum, on_signal)


def main(argv):
    try:
        args = parse_args(argv)
    except SystemExit as e:
        return EXIT_USAGE if e.code else 0
    except ValueError as e:
        print('error: %s' % e, file=sys.stderr)
        return EXIT_USAGE
    commands = default_commands(os.path.realpath(args.root))
    override = os.environ.get(COMMANDS_ENV)
    if override:
        with open(override) as f:
            commands = json.load(f)
    runner = Runner(args, commands)
    try:
        runner.head = cl.resolve(runner.root, 'HEAD')
        if runner.head is None:
            print('error: %s is not a checkout with a HEAD commit' % runner.root, file=sys.stderr)
            return EXIT_USAGE
        problems = runner.dirty()
        if problems and args.dry_run:
            print('closing_checks: a real run would refuse: the checkout has changes the checks would test '
                  'instead of HEAD: %s' % ', '.join(problems[:10]))
        elif problems:
            print('error: the checkout has changes the checks would test instead of HEAD: %s'
                  % ', '.join(problems[:10]), file=sys.stderr)
            return EXIT_USAGE
        runner.subject = runner.git('log', '-1', '--format=%s', runner.head).strip()
        runner.code = cl.code_fingerprint(runner.root, runner.head)
        bad = []
        runner.index = cl.Index(cl.read_records(runner.ledger, bad=bad))
        if bad:
            print('warning: %d line(s) of the ledger do not parse and were skipped' % len(bad), file=sys.stderr)
    except (cl.LedgerError, OSError) as e:
        print('error: %s' % e, file=sys.stderr)
        return EXIT_USAGE
    if runner.deadline:
        print('closing_checks: deadline %s' % datetime.datetime.fromtimestamp(runner.deadline).strftime('%c'))
    if args.dry_run:
        print('closing_checks: dry run in %s on %s (%s); ledger %s'
              % (runner.root, runner.head[:10], runner.subject, runner.ledger))
        try:
            runner.dry_run()
        except (ValueError, cl.LedgerError) as e:
            print('error: %s' % e, file=sys.stderr)
            return EXIT_USAGE
        return EXIT_OK

    lock_dir = os.path.join(runner.root, 'tmp', 'closing-checks')
    os.makedirs(lock_dir, exist_ok=True)
    lock = open(os.path.join(lock_dir, 'runner.lock'), 'w')
    try:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print('error: another closing_checks.py run holds %s' % lock_dir, file=sys.stderr)
        return EXIT_BUSY

    # Old run folders go before this run makes its own, and the free space
    # is judged after that (the header, "Disk space").
    scratch_prune.report_pruned(os.path.join(runner.root, scratch_prune.CLOSING_CHECKS),
                                scratch_prune.prune_closing_checks(runner.root))
    scratch_prune.report_pruned(os.path.join(runner.root, scratch_prune.SANITIZER_RUNS),
                                scratch_prune.prune_sanitizer_runs(runner.root))
    try:
        low = scratch_prune.low_space_message(runner.root)
    except (ValueError, OSError) as e:
        print('error: %s' % e, file=sys.stderr)
        lock.close()
        return EXIT_USAGE
    if low:
        print('error: refusing to start: %s' % low, file=sys.stderr)
        runner.not_run.append({'check': 'closing checks', 'reason': 'not started: %s' % low})
        runner.write_result('not started (low disk space)', EXIT_LOW_SPACE)
        lock.close()
        return EXIT_LOW_SPACE

    install_signal_handlers(runner)
    try:
        try:
            runner.run()
            overall, status = runner.outcome()
            runner.write_result(overall, status)
        except Stop as stop:
            runner.stop_job()
            runner.stopping = True
            stopped = runner.current_check
            if stop.why == 'deadline':
                overall, status = 'owed', EXIT_NOT_RUN
                if runner.outcome()[1] == EXIT_FAILED:
                    overall, status = 'failed', EXIT_FAILED
                runner.write_result(overall, status, stopped_check=stopped, stopped_by='the deadline')
            else:
                status = 128 + stop.signum
                runner.write_result('interrupted', status, stopped_check=stopped,
                                    stopped_by='signal %d' % stop.signum)
        except Exception as e:  # Every failure still gets a result file.
            runner.stop_job()
            runner.stopping = True
            if not isinstance(e, (RuntimeError, ValueError, cl.LedgerError)):
                traceback.print_exc()
            print('error: %s' % e, file=sys.stderr)
            runner.not_run.append({'check': runner.current_check or 'closing checks', 'reason': str(e)})
            status = EXIT_FAILED
            runner.write_result('failed', status)
    finally:
        runner.stop_job()
        lock.close()
    return status


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
