#!/usr/bin/env python3
"""Run a unit's mutations: one build, the tests once with the switch off,
then once per mutation without building, and a record of what failed.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
lifecycle.md section 3, the light path's mutation bullet; decisions.md,
2026-12-28). macOS only. It replaces the scratch drivers authors used to
write: on the night of 2026-12-28 three of them held the build queue for 50
to 57 minutes each because they rebuilt per mutation, one never ran its
batch because a -destination was missing, and two ports lost a review round
over tests that had never been seen failing.

Usage:
  mutation_run.py --switch NAME --mutations M1,M2,... [--expect FILE]
                  [--declaration-only TEST]... [--no-build] [--out DIR]
                  [--stall-seconds N] [--run-timeout N] [--teardown-seconds N]
                  TEST...

Start it as one build queue job, from the lane:
  tools/swift_migration/build_queue.py start --shared -- \\
      tools/swift_migration/mutation_run.py --switch FOO_MUTATION \\
      --mutations lookup,merge ModernTests/FooTests
then `build_queue.py wait JOB`, again while it exits 86. Started any other
way it puts itself through the queue first (as a shared job), as the suite
scripts do, so it always holds the queue for its whole run.

The scratch switch. Every mutation is compiled into the code under test at
once, each behind a check of one environment variable, NAME, whose value
names the active mutation. The code under test reads NAME itself, never
TEST_RUNNER_NAME (in Swift,
`ProcessInfo.processInfo.environment["FOO_MUTATION"] == "lookup"`; in
Objective-C, `getenv("FOO_MUTATION")`). For each mutation's run the tool
sets TEST_RUNNER_NAME in xcodebuild's environment, and xcodebuild passes
it to the test host with the prefix removed, as NAME; for the run with
the switch off neither is set. --switch takes NAME; given as
TEST_RUNNER_NAME, the prefix is dropped, so both spellings mean the same
variable.

  TEST              An -only-testing name as tools/run_tests.expect takes
                    it: ModernTests/Class or ModernTests/Class/method.
  --switch NAME     The environment variable the mutations read.
  --mutations LIST  The mutation names, comma-separated (letters, digits,
                    `_`, `.` and `-`).
  --expect FILE     The "own method" pairing: each line is
                    `mutation: test test ...`, a test written as
                    ModernTests/Class/method, Class/method, or a class name
                    for every test of the class; `#` starts a comment. Each
                    test that ran must then fail under at least one of the
                    mutations it is paired with, and a test paired with none
                    fails the check.
  --declaration-only TEST
                    One test, ModernTests/Class/method (a class name is
                    refused), whose only mutation is a change to a
                    declaration, which cannot be switched at run time and
                    keeps a build of its own outside this tool. It still
                    runs here; if no mutation here makes it fail it is
                    listed apart, does not fail the verdict, and the verdict
                    line counts it, so that the reviewer asks for that other
                    build's evidence.
  --no-build        Use the existing build instead of building.
  --out DIR         Where the record and the logs go (default
                    tmp/mutation-runs/<time> in this checkout). Never staged.
                    Refused if it already exists and is not an empty directory.
  --stall-seconds N The stall watchdog of each test run (suite_guard.py
                    run): no test progress for N seconds stops the run
                    (default 150, above XCTest's per-test allowance of 60).
  --run-timeout N   The most one test run may take in all (default 1800).
  --teardown-seconds N
                    How long xcodebuild may take to exit once the top-level
                    suite has reported (default 30). It sometimes never
                    exits then (bugs.md, "Test runs stall at teardown"; seen
                    in the tool's first real run, where it cost the stall
                    watchdog's 150 seconds); the tool then stops it and
                    keeps the results, with a note.

What it runs, in this checkout:
  1. Unless --no-build: tools/swift_migration/sanitizer_tests.sh nullability
     --build-only, the build tools/run_tests.expect -nullability uses
     (tmp/sanitizers/nullability/Build), so the author's later -nullability
     run builds only what changed since.
  2. For the switch off and then for each mutation, one run of
       xcodebuild test-without-building -xctestrun <the build's
         ModernTests_ModernTests_*.xctestrun> -destination platform=macOS,arch=<arch>
         -parallel-testing-enabled NO -test-timeouts-enabled YES
         -default-test-execution-time-allowance 60 ... -only-testing:<TEST>...
     under suite_guard.py run --pty (its own session and process group,
     line-buffered output, the stall watchdog, this build's test hosts
     killed afterwards), with TEST_RUNNER_UBSAN_OPTIONS in recover mode
     (a nullability report is written under the run directory and never
     ends the host; the verdict on them is run_tests.expect -nullability's).
     test-without-building builds nothing, so changing TEST_RUNNER_NAME
     between runs cannot cause a rebuild; the tool also compares the build
     products (the .xctestrun, the test host's executables, the test
     bundle) before the first run and after the last, and a change makes
     the whole run invalid. (bugs.md: plain `xcodebuild test` does not
     recompile for a changed TEST_RUNNER_ variable either.)
The run with the switch off must pass every test, or no mutation runs.

After the run, the lane's -nullability build is a build of the mutated
source. Once the switch is reverted, run `tools/run_tests.expect
-nullability <tests>` again before gate_lints.py, which lints with that
build and refuses one of another tree (`Gate lints: ERROR`).

The record, DIR/record.txt, plain text: what ran; each run's counts, time
and log; each failing test with its failure messages; for each test the
mutations that made it fail; the tests never seen failing, by name; with
--expect, each test that did not fail under its own mutation; the
mutations that made no test fail (a name the code does not implement, a
switch that never reached the code, or a method no test covers); and
last, one verdict line:
  Mutation run: PASS
  Mutation run: PASS (no --expect pairing)
  Mutation run: PASS (N declaration-only test(s) left to their own build(s)[; no --expect pairing])
  Mutation run: FAIL (tests never seen failing)
  Mutation run: FAIL (not failing under own mutation)
  Mutation run: FAIL (mutations that made no test fail)
  Mutation run: FAIL (crash or invalid run)
  Mutation run: FAIL (baseline)
  Mutation run: FAIL (build)
  Mutation run: STOPPED (signal N)
The same line ends the tool's output. Each run's log is DIR/<run>.log
(xcodebuild's output; it includes the test host's log lines).

Without --expect a PASS shows only that each test can fail, not that it
fails for its own method's mutation; the line says so.

A mutation run is invalid, and fails the verdict, when the test host
crashed, exited or ran out of its time allowance (xcodebuild restarts it:
a mutation must return a wrong value, never crash or hang), when a test
ran out of its time allowance without a restart (an "exceeded execution
time allowance" line, or a failure that lasted the whole allowance), when a test
started and never reported, when a test of the baseline reported nothing,
when xcodebuild ended with a status other than 0 or 65, or when the run
hit --run-timeout. A run stopped after every test had reported (by
--teardown-seconds, or by the stall watchdog) keeps its results, with a
note. Failures from an invalid run are not counted.

Stopping. INT, TERM or HUP (build_queue.py stop sends TERM) stop the
running step: its process gets SIGTERM (suite_guard.py then kills
xcodebuild's process group and the test hosts; sanitizer_tests.sh kills
its build), then after 30 seconds SIGKILL to its process group and to
xcodebuild's, and this build's test hosts are killed. The record is
written with what ran, and the tool exits 128 + the signal. A run that
reaches --run-timeout is stopped the same way.

Exit status: 0 PASS; 1 a test never seen failing, a test not failing
under its own mutation, or a mutation that made no test fail; 2 usage error (nothing runs); 3 the build or the run
with the switch off failed, or a name matched no test; 4 a crash or other
invalid run; 128 + N when stopped by signal N.
"""

import argparse
import glob
import os
import platform
import re
import signal
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
BUILD = os.path.join(ROOT, 'tmp', 'sanitizers', 'nullability', 'Build')
TEST_HOST = os.path.join(BUILD, 'Development', 'iTerm2.app', 'Contents', 'MacOS', 'iTerm2')
# Compared before the first run and after the last: a change means
# something was built between the runs.
PRODUCTS = [
    TEST_HOST,
    TEST_HOST + '.debug.dylib',
    os.path.join(BUILD, 'Development', 'iTerm2.app', 'Contents', 'PlugIns', 'ModernTests.xctest',
                 'Contents', 'MacOS', 'ModernTests'),
]

EXIT_PASS = 0
EXIT_NOT_FAILED = 1
EXIT_USAGE = 2
EXIT_BASELINE = 3
EXIT_INVALID = 4

ALLOWANCE_SECONDS = 60
# XCTest rounds the allowance up to whole minutes.
ALLOWANCE_LIMIT = -(-ALLOWANCE_SECONDS // 60) * 60
BUILD_TIMEOUT_SECONDS = 3600
TERM_GRACE_SECONDS = 30
MAX_MESSAGES = 3
MAX_MESSAGE_LENGTH = 300
# The options sanitizer_common.sh gives every UBSan run, in recover mode.
UBSAN_BASE = 'print_stacktrace=1:report_error_type=1:print_summary=1:color=never:halt_on_error=0'

USAGE = ('mutation_run.py --switch NAME --mutations M1,M2,... [--expect FILE] '
         '[--declaration-only TEST]... [--no-build] [--out DIR] [--stall-seconds N] '
         '[--run-timeout N] [--teardown-seconds N] TEST...')
NAME_RE = re.compile(r'^[A-Za-z0-9_.-]+$')
ANSI = re.compile(r'\x1b\[[0-9;]*[A-Za-z]')
IDENT = r'[A-Za-z_][A-Za-z0-9_]*'
IDENT_RE = re.compile('^%s$' % IDENT)
# Serial xcodebuild output, for example
#   Test Case '-[ModernTests.FooTests testBar]' started.
#   /path/FooTests.swift:12: error: -[ModernTests.FooTests testBar] : XCTAssertTrue failed
#   Test Case '-[ModernTests.FooTests testBar]' failed (0.002 seconds).
# An Objective-C test has no module prefix: -[FooTests testBar].
STARTED = re.compile(r"^Test [Cc]ase '-\[(?:%s\.)?(%s) (%s)\]' started\.$" % (IDENT, IDENT, IDENT))
RESULT = re.compile(r"^Test [Cc]ase '-\[(?:%s\.)?(%s) (%s)\]' (.+?) \(([0-9.]+) seconds\)\.?$"
                    % (IDENT, IDENT, IDENT))
# A test that ran out of XCTest's time allowance. `xcodebuild test` prints
# this line; test-without-building may print only a failure that lasted the
# allowance rounded up to whole minutes (sanitizer_common.sh,
# san_allowance_report).
EXCEEDED = re.compile(r"^Test [Cc]ase '-\[(?:%s\.)?(%s) (%s)\]' exceeded execution time allowance"
                      % (IDENT, IDENT, IDENT))
FAILURE = re.compile(r'^(.*?):(\d+): error: -\[(?:%s\.)?(%s) (%s)\] : (.*)$' % (IDENT, IDENT, IDENT))
RESTARTED = 'Restarting after unexpected exit, crash, or test timeout'
# The top-level suite's end. After a crash xcodebuild starts the suite again,
# so this line comes once, after the last test.
SUITE_END = re.compile(r"^Test Suite '(?:Selected tests|All tests)' (?:passed|failed) at ")


class UsageError(Exception):
    pass


class Stop:
    """The first INT, TERM or HUP received. The handler only records it;
    the step that is running notices within a second and stops its child."""
    signum = None

    @classmethod
    def install(cls):
        for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(signum, cls.handle)

    @classmethod
    def handle(cls, signum, _frame):
        if cls.signum is None:
            cls.signum = signum


def say(text):
    print(text, flush=True)


def normalize(name):
    """Class or Class/method, from ModernTests/Class[/method[()]] or
    Class[/method]."""
    parts = [p for p in name.strip().split('/') if p]
    if parts and parts[0] == 'ModernTests':
        parts = parts[1:]
    if len(parts) == 2 and parts[1].endswith('()'):
        parts[1] = parts[1][:-2]
    if not 1 <= len(parts) <= 2 or not all(IDENT_RE.match(p) for p in parts):
        raise UsageError('not a test name: %r (expected ModernTests/Class or ModernTests/Class/method)'
                         % name)
    return '/'.join(parts)


def matches(pattern, test):
    """Whether a normalized name (a class, or Class/method) names test."""
    return pattern == test or pattern == test.split('/')[0]


def parse_args(argv):
    parser = argparse.ArgumentParser(prog='mutation_run.py', usage=USAGE,
                                     description='See the header of this file for the manual.')
    parser.add_argument('--switch', required=True)
    parser.add_argument('--mutations', required=True)
    parser.add_argument('--expect')
    parser.add_argument('--declaration-only', action='append', default=[])
    parser.add_argument('--no-build', action='store_true')
    parser.add_argument('--out')
    parser.add_argument('--stall-seconds', type=int, default=150)
    parser.add_argument('--run-timeout', type=int, default=1800)
    parser.add_argument('--teardown-seconds', type=int, default=30)
    parser.add_argument('tests', nargs='+')
    try:
        args = parser.parse_args(argv)
    except SystemExit as e:
        if e.code == 0:
            raise
        # argparse has already printed the usage and the error.
        raise UsageError('')
    switch = args.switch
    if switch.startswith('TEST_RUNNER_'):
        switch = switch[len('TEST_RUNNER_'):]
    if not IDENT_RE.match(switch):
        raise UsageError('--switch must be an environment variable name, not %r' % args.switch)
    args.switch = switch
    names = args.mutations.split(',')
    if any(not NAME_RE.match(m) for m in names):
        raise UsageError('--mutations takes names of letters, digits, _, . and -, comma-separated, not %r'
                         % args.mutations)
    if len(set(names)) != len(names):
        raise UsageError('a mutation is named twice in --mutations: %r' % args.mutations)
    if 'baseline' in names:
        raise UsageError('"baseline" is the name of the run with the switch off; name the mutation otherwise')
    args.mutations = names
    if args.stall_seconds < 1 or args.run_timeout < 1 or args.teardown_seconds < 1:
        raise UsageError('--stall-seconds, --run-timeout and --teardown-seconds take a whole number of '
                         'seconds of at least 1')
    for test in args.tests:
        normalize(test)
    args.declaration_only = [normalize(t) for t in args.declaration_only]
    classes = [t for t in args.declaration_only if '/' not in t]
    if classes:
        raise UsageError('--declaration-only takes one test, ModernTests/Class/method, not a class: %s'
                         % ', '.join(classes))
    args.expectations = read_expectations(args.expect, names) if args.expect else None
    args.out = os.path.abspath(args.out or os.path.join(
        ROOT, 'tmp', 'mutation-runs', time.strftime('%Y%m%d-%H%M%S')))
    check_out_dir(args.out)
    return args


def check_out_dir(path):
    """Refuses an existing non-empty --out directory (or non-directory path)
    so a rerun cannot collide with an earlier run's .xcresult bundles, append
    to its logs, or count its nullability reports."""
    if not os.path.lexists(path):
        return
    if not os.path.isdir(path):
        raise UsageError('--out %s already exists and is not a directory' % path)
    try:
        entries = os.listdir(path)
    except OSError as e:
        raise UsageError('cannot read --out %s: %s' % (path, e.strerror or e))
    if entries:
        raise UsageError('--out %s already exists and is not empty; pass a new or empty directory' % path)


def read_expectations(path, mutations):
    """{mutation: [normalized test name, ...]} from the --expect file."""
    try:
        with open(path) as f:
            lines = f.read().splitlines()
    except OSError as e:
        raise UsageError('cannot read --expect %s: %s' % (path, e.strerror or e))
    result = {}
    for number, line in enumerate(lines, 1):
        line = line.split('#', 1)[0].strip()
        if not line:
            continue
        mutation, colon, rest = line.partition(':')
        mutation = mutation.strip()
        if not colon or not rest.split():
            raise UsageError('%s line %d: expected "mutation: test test ..."' % (path, number))
        if mutation not in mutations:
            raise UsageError('%s line %d: %r is not one of --mutations' % (path, number, mutation))
        result.setdefault(mutation, []).extend(normalize(t) for t in rest.split())
    return result


def hold_build_queue(argv):
    """Runs this tool again through the checkout's build queue, as a shared
    job, unless this run already holds it (build_queue_take.sh does the same
    for the suite scripts). Does not return in that case."""
    if HERE not in sys.path:
        sys.path.insert(0, HERE)
    import build_queue
    if build_queue.held_by_ancestor(build_queue.lock_path()):
        return
    say('mutation_run.py: pid %d' % os.getpid())
    os.execv(sys.executable, [sys.executable, '-B', os.path.join(HERE, 'build_queue.py'), '--shared',
                              '--no-pid-line', '--label', 'mutation_run.py ' + ' '.join(argv), '--',
                              sys.executable, '-B', os.path.abspath(__file__), *argv])


# --- Running a step ----------------------------------------------------------

def kill_test_hosts():
    """Kills this build's test hosts: processes whose command is the test
    host's executable exactly, alone or followed by arguments. suite_guard.py
    kills them itself; this covers the case where it had to be killed."""
    try:
        listing = subprocess.run([os.environ.get('MUTATION_RUN_PS', 'ps'), '-axo', 'pid=,command='],
                                 stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                                 timeout=20).stdout
    except (OSError, subprocess.SubprocessError):
        return
    for line in listing.splitlines():
        pid, _, command = line.strip().partition(' ')
        command = command.strip()
        if pid.isdigit() and (command == TEST_HOST or command.startswith(TEST_HOST + ' ')):
            try:
                os.kill(int(pid), signal.SIGKILL)
            except OSError:
                pass


def kill_group(pgid):
    try:
        os.killpg(pgid, signal.SIGKILL)
    except OSError:
        pass


def run_step(command, stdout_path, stderr_path, env, timeout, pgid_file=None, finished=None,
             teardown=0):
    """Runs command in a session of its own and returns (status, ended),
    ended being None when it exited by itself, 'timeout', 'teardown' (still
    running teardown seconds after finished() first returned true; checked
    once a second) or 'signal'. Unless it exited by itself: SIGTERM, and
    after TERM_GRACE_SECONDS SIGKILL to its process group; then SIGKILL to
    the group named in pgid_file (xcodebuild's, which suite_guard.py starts
    in a session of its own) and to this build's test hosts."""
    with open(stdout_path, 'ab') as out, open(stderr_path, 'ab') as err:
        child = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=out, stderr=err, env=env,
                                 cwd=ROOT, start_new_session=True)
    deadline = time.monotonic() + timeout
    teardown_deadline = None
    ended = None
    while True:
        try:
            status = child.wait(timeout=1)
            break
        except subprocess.TimeoutExpired:
            pass
        now = time.monotonic()
        if teardown_deadline is None and finished is not None and finished():
            teardown_deadline = now + teardown
        if Stop.signum is not None:
            ended = 'signal'
        elif now >= deadline:
            ended = 'timeout'
        elif teardown_deadline is not None and now >= teardown_deadline:
            ended = 'teardown'
        else:
            continue
        try:
            child.send_signal(signal.SIGTERM)
        except OSError:
            pass
        try:
            status = child.wait(timeout=TERM_GRACE_SECONDS)
        except subprocess.TimeoutExpired:
            kill_group(child.pid)
            status = child.wait()
        break
    if ended is not None:
        kill_group(child.pid)
        if pgid_file:
            try:
                with open(pgid_file) as f:
                    text = f.read().strip()
                if text.isdigit():
                    kill_group(int(text))
            except OSError:
                pass
        kill_test_hosts()
    return (128 - status if status < 0 else status), ended


# --- Reading a run -----------------------------------------------------------

class Run:
    """One test run: what each test did, read from xcodebuild's output."""

    def __init__(self, name):
        self.name = name
        self.results = {}      # Class/method -> passed, failed, skipped, ...
        self.messages = {}     # Class/method -> [failure message, ...]
        self.started = set()
        self.restarted = False
        self.out_of_time = set()  # tests that ran out of their time allowance
        self.suite_ended = False
        self.status = None
        self.ended = None      # how run_step ended it: None, timeout, teardown or signal
        self.offset = 0        # how far into the log read() has got
        self.seconds = 0
        self.problems = []     # why the run is invalid; empty when it is valid
        self.notes = []
        self.reports = 0       # nullability report files written

    def failed(self):
        return [t for t, r in self.results.items() if r == 'failed']

    def read(self, path, final=True):
        """Reads the log's lines from where the last call stopped; a line
        still being written is left for the next call unless final."""
        try:
            with open(path, 'rb') as f:
                f.seek(self.offset)
                data = f.read()
        except OSError:
            return
        end = len(data) if final else data.rfind(b'\n') + 1
        self.offset += end
        for raw in data[:end].decode('utf-8', 'replace').splitlines():
            line = ANSI.sub('', raw).rstrip('\r\n')
            m = STARTED.match(line)
            if m:
                self.started.add('%s/%s' % m.groups())
                continue
            m = RESULT.match(line)
            if m:
                test, word = '%s/%s' % m.group(1, 2), m.group(3)
                self.results[test] = 'failed' if word == 'failed' else word
                if word == 'failed' and float(m.group(4)) >= ALLOWANCE_LIMIT - 0.5:
                    self.out_of_time.add(test)
                continue
            m = EXCEEDED.match(line)
            if m:
                self.out_of_time.add('%s/%s' % m.groups())
                continue
            m = FAILURE.match(line)
            if m:
                test = '%s/%s' % m.group(3, 4)
                text = '%s:%s: %s' % (os.path.basename(m.group(1)), m.group(2), m.group(5))
                found = self.messages.setdefault(test, [])
                if 'ANTHROPIC' not in text and len(found) < MAX_MESSAGES:
                    found.append(text[:MAX_MESSAGE_LENGTH])
                continue
            if RESTARTED in line:
                self.restarted = True
            elif SUITE_END.match(line):
                self.suite_ended = True

    def finished(self, path):
        """Whether the tests have finished, reading what the log has so far."""
        self.read(path, final=False)
        return self.suite_ended

    def judge(self, expected):
        """Fills problems and notes; expected are the tests that must report."""
        if self.ended == 'timeout':
            self.problems.append('stopped at --run-timeout')
        if self.restarted:
            self.problems.append('crash: the test host crashed, exited or ran out of its time allowance, '
                                 'and xcodebuild restarted it')
        if self.out_of_time:
            self.problems.append('ran out of the time allowance: ' + ', '.join(sorted(self.out_of_time)))
        unfinished = sorted(self.started - set(self.results))
        if unfinished:
            self.problems.append('started and never reported: ' + ', '.join(unfinished))
        missing = sorted(set(expected) - set(self.results) - set(unfinished))
        if missing:
            self.problems.append('no result: ' + ', '.join(missing))
        if self.status == 124:
            if self.problems:
                self.problems.append('stopped by the stall watchdog (see stall-%s/)' % self.name)
            else:
                self.notes.append('stalled after every test reported; stopped by the stall watchdog, '
                                  'results kept')
        elif self.ended == 'teardown':
            if self.problems:
                self.problems.append('xcodebuild did not exit after the tests finished')
            else:
                self.notes.append('xcodebuild had not exited %d s after the tests finished; stopped, '
                                  'results kept' % self.teardown)
        elif self.status not in (0, 65) and self.ended is None:
            self.problems.append('xcodebuild exited with status %s' % self.status)

    def summary(self):
        failed = len(self.failed())
        state = 'INVALID (%s), ' % '; '.join(self.problems) if self.problems else ''
        notes = ''.join(', %s' % n for n in self.notes)
        return '%s%d failed, %d passed, status %s, %d s, log %s.log%s, nullability reports %d (not judged here)' % (
            state, failed, len(self.results) - failed, self.status, self.seconds, self.name, notes,
            self.reports)


def find_xctestrun():
    """The newest of the build's .xctestrun files: an Xcode update leaves the
    old SDK's file beside the new one."""
    found = glob.glob(os.path.join(BUILD, 'ModernTests_ModernTests_*-%s.xctestrun' % platform.machine()))
    return max(found, key=os.path.getmtime) if found else None


def fingerprint(xctestrun):
    result = {}
    for path in [xctestrun] + PRODUCTS:
        try:
            st = os.stat(path)
            result[path] = (st.st_mtime_ns, st.st_size)
        except OSError:
            pass
    return result


def test_run(args, name, xctestrun, mutation):
    """Runs the tests once and reads the result; mutation None is the run
    with the switch off."""
    run = Run(name)
    run.teardown = args.teardown_seconds
    env = dict(os.environ)
    for key in (args.switch, 'TEST_RUNNER_' + args.switch):
        env.pop(key, None)
    if mutation is not None:
        env['TEST_RUNNER_' + args.switch] = mutation
    reports = os.path.join(args.out, 'ubsan', name)
    os.makedirs(reports, exist_ok=True)
    env['TEST_RUNNER_UBSAN_OPTIONS'] = '%s:log_path=%s' % (UBSAN_BASE, os.path.join(reports, 'ubsan'))
    log = os.path.join(args.out, name + '.log')
    bundle = os.path.join(args.out, 'results', name + '.xcresult')
    pgid_file = os.path.join(args.out, '.pgid-' + name)
    command = [sys.executable, '-B', os.path.join(HERE, 'suite_guard.py'), 'run', '--pty',
               '--log', log, '--stall-seconds', str(args.stall_seconds),
               '--stall-dir', os.path.join(args.out, 'stall-' + name),
               '--result-bundle', bundle, '--host-prefix', BUILD, '--pgid-file', pgid_file,
               '--label', 'mutation_run.py %s (%s)' % (name, args.out), '--',
               'xcodebuild', 'test-without-building', '-xctestrun', xctestrun,
               '-destination', 'platform=macOS,arch=%s' % platform.machine(),
               '-parallel-testing-enabled', 'NO',
               '-test-timeouts-enabled', 'YES',
               '-default-test-execution-time-allowance', str(ALLOWANCE_SECONDS),
               '-maximum-test-execution-time-allowance', str(ALLOWANCE_SECONDS),
               '-resultBundlePath', bundle]
    command += ['-only-testing:' + t for t in args.tests]
    start = time.monotonic()
    run.status, run.ended = run_step(command, os.devnull, os.path.join(args.out, name + '.guard.txt'),
                                     env, args.run_timeout, pgid_file, lambda: run.finished(log),
                                     args.teardown_seconds)
    run.seconds = round(time.monotonic() - start)
    run.read(log)
    run.reports = len(os.listdir(reports))
    return run


# --- The whole run -----------------------------------------------------------

class Record:
    def __init__(self, out):
        self.out = out
        self.lines = []
        self.started = time.monotonic()

    def add(self, text=''):
        self.lines.append(text)

    def describe(self, run):
        self.add()
        self.add('Run %s: %s' % (run.name, run.summary()))
        for test in sorted(run.failed()):
            self.add('  failed %s' % test)
            for message in run.messages.get(test, []):
                self.add('    %s' % message)
        for test in sorted(run.started - set(run.results)):
            self.add('  started and never reported %s' % test)

    def finish(self, verdict, status):
        self.add()
        self.add('Wall time: %d s' % round(time.monotonic() - self.started))
        self.add(verdict)
        path = os.path.join(self.out, 'record.txt')
        with open(path, 'w') as f:
            f.write('\n'.join(self.lines) + '\n')
        say('Record: %s' % path)
        say(verdict)
        return status

    def stopped(self):
        return self.finish('Mutation run: STOPPED (signal %d)' % Stop.signum, 128 + Stop.signum)


def build(args, record):
    """Builds unless --no-build. Returns the .xctestrun to run, or None
    after finishing the record."""
    if args.no_build:
        record.add('Build: none (--no-build); the existing build in %s' % os.path.relpath(BUILD, ROOT))
    else:
        log = os.path.join(args.out, 'build.log')
        say('Building (sanitizer_tests.sh nullability --build-only; log %s)...' % log)
        start = time.monotonic()
        status, ended = run_step([os.path.join(HERE, 'sanitizer_tests.sh'), 'nullability', '--build-only'],
                                 log, log, dict(os.environ), BUILD_TIMEOUT_SECONDS)
        seconds = round(time.monotonic() - start)
        record.add('Build: sanitizer_tests.sh nullability --build-only, status %d%s, %d s, log build.log'
                   % (status, ' (timed out)' if ended == 'timeout' else '', seconds))
        say('Build finished with status %d in %d s.' % (status, seconds))
        if Stop.signum is not None:
            record.stopped()
            return None
        if status != 0:
            record.finish('Mutation run: FAIL (build)', EXIT_BASELINE)
            return None
    xctestrun = find_xctestrun()
    if xctestrun is None:
        record.add('There is no build to test: no ModernTests_ModernTests_*-%s.xctestrun in %s.'
                   % (platform.machine(), os.path.relpath(BUILD, ROOT)))
        record.finish('Mutation run: FAIL (build)', EXIT_BASELINE)
        return None
    record.add('Runs: xcodebuild test-without-building -xctestrun %s, serial; nothing is built between runs'
               % os.path.relpath(xctestrun, ROOT))
    return xctestrun


def judge_baseline(args, baseline):
    """Adds to the baseline's problems whatever stops the mutations."""
    baseline.judge(())
    tests = sorted(baseline.results)
    if not tests:
        baseline.problems.append('no test ran')
    unmatched = [n for n in args.tests if not any(matches(normalize(n), t) for t in tests)]
    if unmatched:
        baseline.problems.append('matched no test: ' + ', '.join(unmatched))
    named = list(args.declaration_only)
    for patterns in (args.expectations or {}).values():
        named += patterns
    unmatched = sorted(set(p for p in named if not any(matches(p, t) for t in tests)))
    if unmatched:
        baseline.problems.append('named in --expect or --declaration-only but matched no test that ran: '
                                 + ', '.join(unmatched))
    if baseline.failed():
        baseline.problems.append('failed with the switch off: ' + ', '.join(sorted(baseline.failed())))
    return tests


def verdict(args, record, tests, runs, unchanged):
    valid = [r for r in runs if not r.problems]
    failed_under = {t: [r.name for r in valid if r.results.get(t) == 'failed'] for t in tests}
    record.add()
    record.add('Tests (%d), with the mutations that made each fail:' % len(tests))
    for test in tests:
        record.add('  %s: %s' % (test, ' '.join(failed_under[test]) or 'none'))
    declared = [t for t in tests if any(matches(p, t) for p in args.declaration_only)]
    never = [t for t in tests if not failed_under[t] and t not in declared]
    declared_never = [t for t in declared if not failed_under[t]]
    record.add()
    record.add('Never seen failing (%d):' % len(never))
    for test in never:
        record.add('  %s' % test)
    if declared_never:
        record.add('Declaration-only, never seen failing in this run (each needs its own build):')
        for test in declared_never:
            record.add('  %s' % test)
    own_problems = []
    if args.expectations is not None:
        for test in tests:
            if test in declared:
                continue
            own = sorted(m for m, patterns in args.expectations.items()
                         if any(matches(p, test) for p in patterns))
            if not own:
                own_problems.append('%s: paired with no mutation' % test)
            elif not set(own) & set(failed_under[test]):
                own_problems.append('%s: expected to fail under %s; failed under %s'
                                    % (test, ' or '.join(own), ' '.join(failed_under[test]) or 'none'))
        record.add('Own mutation (%s): %s' % (
            os.path.abspath(args.expect),
            '%d problem(s)' % len(own_problems) if own_problems else 'every test failed under its own mutation'))
        for problem in own_problems:
            record.add('  %s' % problem)
    idle = [r.name for r in valid if not r.failed()]
    record.add('Mutations that made no test fail: %s' % (' '.join(idle) or 'none'))
    invalid = [r.name for r in runs if r.problems]
    if invalid:
        record.add('Invalid runs (their failures are not counted): %s' % ' '.join(invalid))

    if invalid or not unchanged:
        return record.finish('Mutation run: FAIL (crash or invalid run)', EXIT_INVALID)
    if never:
        return record.finish('Mutation run: FAIL (tests never seen failing)', EXIT_NOT_FAILED)
    if own_problems:
        return record.finish('Mutation run: FAIL (not failing under own mutation)', EXIT_NOT_FAILED)
    if idle:
        return record.finish('Mutation run: FAIL (mutations that made no test fail)', EXIT_NOT_FAILED)
    qualifiers = []
    if declared_never:
        n = len(declared_never)
        qualifiers.append('%d declaration-only %s left to %s' % (
            n, 'test' if n == 1 else 'tests', 'its own build' if n == 1 else 'their own builds'))
    if args.expectations is None:
        qualifiers.append('no --expect pairing')
    return record.finish('Mutation run: PASS' + (' (%s)' % '; '.join(qualifiers) if qualifiers else ''),
                         EXIT_PASS)


def main(argv):
    try:
        args = parse_args(argv)
    except UsageError as e:
        if str(e):
            print('mutation_run.py: error: %s' % e, file=sys.stderr)
        return EXIT_USAGE
    hold_build_queue(argv)
    Stop.install()
    try:
        os.makedirs(args.out, exist_ok=True)
    except OSError as e:
        print('mutation_run.py: error: cannot create --out %s: %s' % (args.out, e.strerror or e),
              file=sys.stderr)
        return EXIT_USAGE
    record = Record(args.out)
    record.add('Mutation run record')
    record.add('Checkout: %s' % ROOT)
    record.add('Tests: %s' % ' '.join(args.tests))
    record.add('Switch: %s (set as TEST_RUNNER_%s for each mutation; unset for the baseline)'
               % (args.switch, args.switch))
    record.add('Mutations: %s' % ' '.join(args.mutations))
    record.add('Expectations: %s' % (os.path.abspath(args.expect) if args.expect else 'none'))
    record.add('Declaration-only tests: %s' % (' '.join(args.declaration_only) or 'none'))

    xctestrun = build(args, record)
    if xctestrun is None:
        return Stop.signum and 128 + Stop.signum or EXIT_BASELINE
    before = fingerprint(xctestrun)

    baseline = test_run(args, 'baseline', xctestrun, None)
    if Stop.signum is not None:
        record.describe(baseline)
        return record.stopped()
    tests = judge_baseline(args, baseline)
    say('Run baseline (switch off): %s' % baseline.summary())
    record.describe(baseline)
    if baseline.problems:
        return record.finish('Mutation run: FAIL (baseline)', EXIT_BASELINE)

    runs = []
    for mutation in args.mutations:
        run = test_run(args, mutation, xctestrun, mutation)
        if Stop.signum is not None:
            record.describe(run)
            return record.stopped()
        run.judge(tests)
        say('Run %s: %s' % (mutation, run.summary()))
        record.describe(run)
        runs.append(run)
    unchanged = fingerprint(xctestrun) == before
    record.add()
    record.add('Build products unchanged across the runs: %s (%d files compared)'
               % ('yes' if unchanged else 'no', len(before)))
    return verdict(args, record, tests, runs, unchanged)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
