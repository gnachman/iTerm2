"""Tests for tools/swift_migration/closing_checks.py, the unattended runner
of the closing checks.

Run from the repository root:
    python3 -B -m unittest tools/swift_migration/tests/test_closing_checks.py

Nothing heavy runs. Every check's command is replaced, through the
SWIFT_MIGRATION_CLOSING_COMMANDS file, by a small shell script (STUB below)
that records its arguments and does what the test planned for that check:
exit with a given status, or hold until the test releases it. The build
queue is the real build_queue.py with a lock in the test's temporary
directory, and the ledger is a file there too. The repositories are
throwaway ones in the system's temporary directory with the owner's git
configuration ignored. The deadline and signal tests stop a command that
holds forever, so they do not depend on how fast the machine is.
"""

import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
RUNNER = os.path.join(TOOLS, 'closing_checks.py')
if TOOLS not in sys.path:
    sys.path.insert(0, TOOLS)

import closing_ledger as cl  # noqa: E402

GIT_ENV = {'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1',
           'GIT_AUTHOR_NAME': 'Test', 'GIT_AUTHOR_EMAIL': 'test@example.invalid',
           'GIT_COMMITTER_NAME': 'Test', 'GIT_COMMITTER_EMAIL': 'test@example.invalid'}

# The stand-in for every check's command. Its first argument names the
# check. Each run takes the first line of $STUB_DIR/plan.NAME (removing it)
# as what to do: a number is the exit status, "commit" makes an empty
# commit in the repository named by its next argument and exits 0,
# "hold-ignore-term" ignores SIGTERM and holds, "hold" waits until
# $STUB_DIR/release exists or $STUB_DIR is removed (so that a stub left
# holding by a failed test ends with the test's clean-up). With no plan it
# exits 0. It appends its
# arguments to calls.NAME and its pid to pids.NAME. When summary.NAME or
# verdicts.NAME exist, it writes a sanitizer run directory holding them and
# prints the line that names it, as sanitizer_tests.sh does; output.NAME is
# printed as the command's own output.
STUB = r'''#!/bin/sh
name=$1
shift
echo "$$" >> "$STUB_DIR/pids.$name"
printf '%s\n' "$*" >> "$STUB_DIR/calls.$name"
action=0
if [ -s "$STUB_DIR/plan.$name" ]; then
  action=$(head -n 1 "$STUB_DIR/plan.$name")
  tail -n +2 "$STUB_DIR/plan.$name" > "$STUB_DIR/plan.$name.tmp"
  mv "$STUB_DIR/plan.$name.tmp" "$STUB_DIR/plan.$name"
fi
if [ -f "$STUB_DIR/summary.$name" ] || [ -f "$STUB_DIR/verdicts.$name" ]; then
  n=$(wc -l < "$STUB_DIR/calls.$name" | tr -d ' ')
  run="$STUB_DIR/runs/$name-$n"
  mkdir -p "$run"
  [ -f "$STUB_DIR/summary.$name" ] && cp "$STUB_DIR/summary.$name" "$run/summary.txt"
  [ -f "$STUB_DIR/verdicts.$name" ] && cp "$STUB_DIR/verdicts.$name" "$run/verdicts.txt"
  echo "Mode: $name. Build directory: /nowhere. Run directory: $run"
fi
[ -f "$STUB_DIR/output.$name" ] && cat "$STUB_DIR/output.$name"
if [ "$action" = commit ]; then
  git -C "$1" commit -q --allow-empty -m 'Moved during a check'
  action=0
fi
if [ "$action" = hold-ignore-term ]; then
  trap '' TERM
  action=hold
fi
if [ "$action" = hold ]; then
  touch "$STUB_DIR/holding.$name"
  while [ ! -e "$STUB_DIR/release" ] && [ -d "$STUB_DIR" ]; do sleep 0.1; done
  action=0
fi
exit "$action"
'''

COMBINED_FAIL_SUMMARY = '''Tests executed: 18492 (passed 17763, failed 0, skipped 726, started with no result 0) in /x/test.log

Nullability reports that fail the run (--fail-on-reports --combined; integer reports are listed above as findings): 1 location(s)
       1  invalid-null-argument  sources/Settings/iTermColorPresets.m:121:88
          null pointer passed as argument 1, which is declared to never be null
          in +[iTermColorPresets addColorPreset:withColors:]
          declared in NSDictionary.h
          tests:    none identified
          pids:     17509
  A test is named when it is on the report's stack, or when the report file is
  named for it.
Verdict: FAIL: 1 nullability report(s) at 1 location(s) outside the baseline; 0 report(s) accepted by it.

Verdicts of the combined run:
  tests:       PASS (xcodebuild status 0)
  nullability: FAIL
Combined verdict: FAIL (nullability)
'''

THREAD_FAIL_SUMMARY = '''Tests executed: 14000 (passed 13000, failed 0, skipped 1000, started with no result 0) in /x/test.log

Thread baseline: /x/thread-baseline.tsv (2 entries)
  Outside the baseline (these fail): 1 group(s)
         2 report(s) in 1 process(es)  data race
                access:   -[iTermFoo bar]
                previous: -[iTermFoo baz] ; -[iTermFoo qux]
                location: heap block of size 56
                tests:    FooTests.testBar
  Unmatchable (these fail): 0 group(s)
  Accepted by the baseline: 0 group(s)
  Baseline entries not seen in this run: 2
Verdict: FAIL: 2 report(s) outside the baseline, 0 unmatchable; 0 accepted.
'''

# The verdict of the thread run of 2027-01-01 replayed with thread leaks
# created by system code counted apart (thread-baseline.md section 3).
THREAD_SYSTEM_LEAK_SUMMARY = '''Tests executed: 100 (passed 100, failed 0, skipped 0, started with no result 0) in /x/test.log
  Thread leaks created by system code (these do not fail): 1 group(s)
         2 report(s) in 1 process(es)  thread leak
            access:   @objc CharsetPerformanceTests.testPerf_ascii()
            created by system code: WaitForSpotlightQueryToReachState(SpotlightQueryState, int) (DebugSymbolsDT)
Verdict: PASS: 0 report(s) outside the baseline, 0 unmatchable; 3 accepted; 2 thread leak report(s) created by system code.
'''

PASS_SUMMARY = '''Tests executed: 100 (passed 100, failed 0, skipped 0, started with no result 0) in /x/test.log
Verdict: PASS: 0 report(s) outside the baseline, 0 unmatchable; 3 accepted.
'''

CHECK_NAMES = ('combined', 'thread', 'x86_64', 'refresh', 'refresh_status', 'swift_lints', 'swift_ast_lints',
               'swift_ast_lints_paths', 'swift_lints_now', 'warning_survey', 'swift_interface',
               'x86_64_encodings')

# Two classes as otool -ov prints them for an x86_64 build: B, the class
# the port commit names, and Other, which no commit in the range names.
OTOOL_OUTPUT = '''Contents of (__DATA,__objc_classlist) section
0000000100c00000 0x100d00000 _OBJC_CLASS_$_B
           isa 0x100d00028 _OBJC_METACLASS_$_B
    superclass 0x0 _OBJC_CLASS_$_NSObject
          data 0x100e00000 (struct class_ro_t *)
                     name 0x100f00000 B
                      ivars 0x100e00100
                    type 0x100f00010 c
0000000100c00008 0x100d00050 _OBJC_CLASS_$_Other
           isa 0x100d00078 _OBJC_METACLASS_$_Other
                     name 0x100f00020 Other
'''


def git(root, *args):
    env = dict(os.environ, **GIT_ENV)
    proc = subprocess.run(['git', '-C', root] + list(args), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          universal_newlines=True, env=env)
    if proc.returncode != 0:
        raise AssertionError('git %s failed: %s' % (' '.join(args), proc.stderr))
    return proc.stdout.strip()


def wait_for(predicate, seconds=60):
    end = time.monotonic() + seconds
    while not predicate():
        if time.monotonic() > end:
            raise AssertionError('timed out waiting')
        time.sleep(0.05)


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


class RunnerTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='closing-checks-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.stubs = os.path.join(self.tmp, 'stubs')
        os.makedirs(self.stubs)
        # Whatever happens, a held stub is released when the test ends.
        self.addCleanup(lambda: open(os.path.join(self.stubs, 'release'), 'w').close())
        stub = os.path.join(self.tmp, 'stub.sh')
        with open(stub, 'w') as f:
            f.write(STUB)
        os.chmod(stub, 0o755)
        commands = {name: [stub, name, '{root}'] for name in CHECK_NAMES}
        commands['swift_lints'] = [stub, 'swift_lints', '{rev}']
        commands['swift_ast_lints'] = [stub, 'swift_ast_lints', '{rev}']
        commands['swift_ast_lints_paths'] = [stub, 'swift_ast_lints_paths', '--paths', '{paths}']
        commands['swift_lints_now'] = [stub, 'swift_lints_now', '--json']
        commands['warning_survey'] = [stub, 'warning_survey', '--only', '{path}']
        commands['x86_64'] = [stub, 'x86_64', '{root}', '{x86_64_dir}']
        commands['x86_64_encodings'] = [stub, 'x86_64_encodings', '{binary}']
        commands['swift_interface'] = [stub, 'swift_interface', '--rev', '{base}']
        commands['_minimum_seconds'] = {}
        self.commands = os.path.join(self.tmp, 'commands.json')
        with open(self.commands, 'w') as f:
            json.dump(commands, f)
        self.ledger = os.path.join(self.tmp, 'state', 'ledger.jsonl')
        self.root = os.path.join(self.tmp, 'repo')
        os.makedirs(self.root)
        git(self.root, 'init', '-q', '-b', 'master')
        self.write('.gitignore', 'tmp/\n')
        self.write('sources/A.m', 'int a;\n')
        self.base = self.commit('Start')
        self.write('sources/B.swift', 'let b = 1\n')
        self.port = self.commit('Port B\n\nSwift-Port: B kind=port')
        self.write('sources/A.m', 'int a2;\n')
        self.fix = self.commit('Fix A\n\nSwift-Port: 2-wrong-a kind=fix')
        self.write('docs/swift-migration/claims.md', 'claims\n')
        self.docs = self.commit('Record the night')
        self.plan('refresh_status', 4)
        # The free-space floor is off unless a test sets it, so that no test
        # depends on how full the machine's disk is.
        self.floor = '0'

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w') as f:
            f.write(text)

    def commit(self, message):
        git(self.root, 'add', '-A')
        git(self.root, 'commit', '-q', '-m', message)
        return git(self.root, 'rev-parse', 'HEAD')

    def plan(self, name, *actions):
        with open(os.path.join(self.stubs, 'plan.' + name), 'w') as f:
            f.write(''.join('%s\n' % a for a in actions))

    def stub_file(self, kind, name, text):
        with open(os.path.join(self.stubs, '%s.%s' % (kind, name)), 'w') as f:
            f.write(text)

    def calls(self, name):
        try:
            with open(os.path.join(self.stubs, 'calls.' + name)) as f:
                return f.read().splitlines()
        except FileNotFoundError:
            return []

    def env(self, grace='2'):
        return dict(os.environ, SWIFT_MIGRATION_CLOSING_COMMANDS=self.commands, STUB_DIR=self.stubs,
                    SWIFT_MIGRATION_BUILD_QUEUE_LOCK=os.path.join(self.tmp, 'queue', 'build-queue.lock'),
                    SWIFT_MIGRATION_BUILD_QUEUE_GRACE=grace, SWIFT_MIGRATION_CLOSING_POLL='0.2',
                    SWIFT_MIGRATION_MIN_FREE_GB=self.floor, **GIT_ENV)

    def argv(self, *args):
        return [sys.executable, '-B', RUNNER, '--root', self.root, '--ledger', self.ledger] + list(args)

    def run_runner(self, *args, timeout=300):
        # The bound is a backstop for a runner that never ends; the test's
        # clean-up then releases any stub still holding.
        proc = subprocess.run(self.argv(*args), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              universal_newlines=True, env=self.env(), timeout=timeout)
        return proc.returncode, proc.stdout

    def records(self, check=None):
        if not os.path.exists(self.ledger):
            return []
        return [r for r in cl.read_records(self.ledger) if check is None or r['check'] == check]

    def result(self):
        path = os.path.join(self.root, 'tmp', 'closing-checks', 'latest-result.txt')
        with open(path) as f:
            text = f.read()
        summary, _, payload = text.partition('\n' + 'JSON:' + '\n')
        return summary, json.loads(payload)


class OrderAndPassTests(RunnerTestCase):
    def test_every_check_passes_in_the_documented_order(self):
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        order = [r['check'] for r in self.records()]
        self.assertEqual(order[:4], ['combined', 'thread', 'x86_64', 'refresh'])
        self.assertEqual([r['verdict'] for r in self.records()], ['pass'] * len(order))
        lints = [(r['check'], r['commit']) for r in self.records() if r['check'] in ('swift_lints', 'swift_ast_lints')]
        self.assertEqual(sorted(lints), sorted([('swift_lints', self.port), ('swift_ast_lints', self.port)]))
        self.assertEqual(self.calls('swift_interface'), ['--rev %s' % self.base])
        # The fix commit changed sources/A.m, but fix commits get swift_lints only.
        self.assertEqual(self.calls('warning_survey'), [])
        summary, data = self.result()
        self.assertIn('combined: pass', summary)
        self.assertEqual(data['head'], self.docs)
        self.assertEqual(data['overall'], 'passed')
        self.assertEqual(subprocess.run([sys.executable, '-B', os.path.join(TOOLS, 'closing_ledger.py'),
                                         '--ledger', self.ledger, '--root', self.root, 'status'],
                                        stdout=subprocess.PIPE).returncode, cl.EXIT_PASSED)

    def test_counts_are_recorded(self):
        self.stub_file('summary', 'combined', PASS_SUMMARY)
        self.stub_file('verdicts', 'combined', 'tests=PASS\nnullability=PASS\ninteger=3\ncombined=PASS\n')
        self.run_runner('--only', 'combined')
        (rec,) = self.records('combined')
        self.assertEqual(rec['counts']['tests_executed'], 100)
        self.assertEqual(rec['counts']['tests_verdict'], 'pass')
        self.assertEqual(rec['counts']['outside_baseline'], 0)
        self.assertTrue(rec['run_dir'].startswith(self.stubs))

    def test_only_runs_one_check(self):
        status, out = self.run_runner('--only', 'x86_64')
        self.assertEqual(status, 0, out)
        self.assertEqual([r['check'] for r in self.records()], ['x86_64'])
        self.assertEqual(self.calls('combined'), [])

    def test_dry_run_runs_nothing(self):
        cl.append(self.ledger, cl.make_record(self.root, 'thread', 'pass'))
        status, out = self.run_runner('--dry-run', '--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertIn('would run: combined', out)
        self.assertIn('would skip: thread', out)
        self.assertIn('swift_ast_lints %s' % self.port[:10], out)
        for name in CHECK_NAMES:
            if name != 'refresh_status':
                self.assertEqual(self.calls(name), [], name)
        self.assertEqual(len(self.records()), 1)

    def test_a_dry_run_on_a_dirty_tree_says_a_run_would_refuse_and_plans(self):
        self.write('sources/A.m', 'int dirty;\n')
        status, out = self.run_runner('--dry-run')
        self.assertEqual(status, 0, out)
        self.assertIn('a real run would refuse', out)
        self.assertIn('changed sources/A.m', out)
        self.assertIn('would run: combined', out)

    def test_a_dirty_tree_is_refused(self):
        self.write('sources/A.m', 'int dirty;\n')
        status, out = self.run_runner()
        self.assertEqual(status, 2, out)
        self.assertEqual(self.calls('combined'), [])

    def test_an_untracked_file_in_the_test_target_is_refused(self):
        # ModernTests is a synchronized group: Xcode compiles every file in
        # it, tracked or not.
        self.write('ModernTests/Stray.swift', 'let x = 1\n')
        status, out = self.run_runner()
        self.assertEqual(status, 2, out)


class FailureTests(RunnerTestCase):
    def test_a_failure_is_reported_and_the_next_check_runs(self):
        self.plan('combined', 1)
        self.stub_file('summary', 'combined', COMBINED_FAIL_SUMMARY)
        self.stub_file('verdicts', 'combined', 'tests=PASS\nnullability=FAIL\ninteger=22\ncombined=FAIL\n')
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 1, out)
        (rec,) = self.records('combined')
        self.assertEqual(rec['verdict'], 'fail')
        self.assertEqual(rec['counts']['outside_baseline'], 1)
        self.assertEqual(rec['counts']['tests_verdict'], 'pass')
        self.assertEqual(len(self.calls('thread')), 1)
        summary, data = self.result()
        (check,) = [c for c in data['checks'] if c['check'] == 'combined']
        reports = '\n'.join(check['reports'])
        self.assertIn('sources/Settings/iTermColorPresets.m:121:88', reports)
        self.assertIn('in +[iTermColorPresets addColorPreset:withColors:]', reports)
        self.assertIn('iTermColorPresets.m:121:88', summary)
        self.assertEqual(data['overall'], 'failed')

    def test_thread_reports_outside_the_baseline_keep_their_frames(self):
        self.plan('thread', 1)
        self.stub_file('summary', 'thread', THREAD_FAIL_SUMMARY)
        self.run_runner('--only', 'thread')
        (rec,) = self.records('thread')
        self.assertEqual(rec['counts']['outside_baseline'], 2)
        _, data = self.result()
        reports = '\n'.join(data['checks'][0]['reports'])
        self.assertIn('access:   -[iTermFoo bar]', reports)
        self.assertIn('tests:    FooTests.testBar', reports)

    def test_thread_leaks_created_by_system_code_are_counted_not_failed(self):
        self.stub_file('summary', 'thread', THREAD_SYSTEM_LEAK_SUMMARY)
        self.run_runner('--only', 'thread')
        (rec,) = self.records('thread')
        self.assertEqual(rec['verdict'], 'pass')
        self.assertEqual(rec['counts']['outside_baseline'], 0)
        self.assertEqual(rec['counts']['system_thread_leaks'], 2)
        _, data = self.result()
        self.assertEqual(data['checks'][0]['reports'], [])

    def test_x86_64_warnings_fail_the_build(self):
        self.stub_file('output', 'x86_64', '/r/sources/A.m:3:4: warning: implicit conversion [-Wshorten-64-to-32]\n'
                                           '** BUILD SUCCEEDED **\n')
        status, out = self.run_runner('--only', 'x86_64')
        self.assertEqual(status, 1, out)
        (rec,) = self.records('x86_64')
        self.assertEqual(rec['verdict'], 'fail')
        self.assertEqual(rec['counts']['warnings'], 1)

    def test_a_failed_refresh_stops_the_lints(self):
        self.plan('refresh', 12)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 1, out)
        self.assertEqual(self.records('refresh')[0]['verdict'], 'fail')
        self.assertEqual(self.calls('swift_lints'), [])
        _, data = self.result()
        self.assertIn('lints', [c['check'] for c in data['not_run']])

    def test_refresh_exit_3_is_run_again_once(self):
        self.plan('refresh', 3, 0)
        self.run_runner('--only', 'refresh')
        self.assertEqual([r['verdict'] for r in self.records('refresh')], ['error', 'pass'])

    def test_the_warning_survey_covers_port_commits_objective_c_that_remains(self):
        # A large file is ported a few methods at a time, so its Objective-C
        # remains after the port commit.
        self.write('sources/C.m', 'int c;\n')
        self.write('sources/C.swift', 'let c = 1\n')
        self.write('ModernTests/CTests.m', 'int t;\n')
        self.commit('Port part of C\n\nSwift-Port: C kind=port')
        self.write('sources/E.m', 'int e;\n')
        self.commit('Annotate E\n\nSwift-Port: E kind=annotate')
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('warning_survey'), ['--only sources/C.m'])

    def test_a_fix_commit_is_neither_linted_nor_owed(self):
        # phase0.md section 6: the closing lints run over port commits only;
        # a fix commit's findings on lines it did not change are not the
        # fix's (bugs.md, 2026-12-13).
        self.plan('swift_lints', 0, 1)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('swift_lints'), [self.port])
        self.assertEqual([r['commit'] for r in self.records('swift_lints')], [self.port])
        ledger = subprocess.run([sys.executable, '-B', os.path.join(TOOLS, 'closing_ledger.py'), '--ledger',
                                 self.ledger, '--root', self.root, 'status'], stdout=subprocess.PIPE,
                                universal_newlines=True)
        self.assertEqual(ledger.returncode, cl.EXIT_PASSED, ledger.stdout)
        self.assertNotIn(self.fix[:10], ledger.stdout)

    def test_the_dry_run_prints_the_flags_the_run_uses(self):
        self.write('sources/C.m', 'int c;\n')
        self.write('sources/C.swift', 'let c = 1\n')
        self.commit('Port part of C\n\nSwift-Port: C kind=port')
        status, out = self.run_runner('--dry-run', '--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertIn('warning_survey run --mode baseline --file sources/C.m', out)

    # swift_lints.py REV reads the commit's own content, so a finding that a later commit fixed is judged again
    # on the commit's migration files as they are now.
    REV_FINDING = 'sources/B.swift:1:5: unsafe-pointer-unmarked: Unmanaged without a marker\n'

    def tree_report(self, *findings):
        return json.dumps({'findings': [{'path': p, 'line': 1, 'column': 5, 'lint': 'unsafe-pointer-unmarked',
                                         'message': 'Unmanaged without a marker'} for p in findings],
                           'ported_lines': [], 'errors': []})

    def test_a_token_lint_finding_fixed_later_is_judged_on_the_files_as_they_are(self):
        self.write('sources/B.swift', 'let b = 2\n')
        self.commit('Mark the Unmanaged in B')
        self.plan('swift_lints', 1)
        self.stub_file('output', 'swift_lints', self.REV_FINDING)
        # Another migration file's finding is not this commit's.
        self.stub_file('output', 'swift_lints_now', self.tree_report('sources/Other.swift'))
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('swift_lints_now'), ['--json'])
        (rec,) = self.records('swift_lints')
        self.assertEqual(rec['verdict'], 'pass')
        self.assertIn('judged on the current content', rec['note'])
        self.assertIn('sources/B.swift', rec['note'])

    def test_a_token_lint_finding_still_there_now_fails(self):
        self.write('sources/B.swift', 'let b = 2\n')
        self.commit('Touch B')
        self.plan('swift_lints', 1)
        self.stub_file('output', 'swift_lints', self.REV_FINDING)
        self.stub_file('output', 'swift_lints_now', self.tree_report('sources/B.swift'))
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 1, out)
        (rec,) = self.records('swift_lints')
        self.assertEqual(rec['verdict'], 'fail')
        with open(rec['log']) as f:
            self.assertIn('sources/B.swift:1:5: unsafe-pointer-unmarked', f.read())

    def test_a_token_lint_finding_in_an_unchanged_file_stands(self):
        self.plan('swift_lints', 1)
        self.stub_file('output', 'swift_lints', self.REV_FINDING)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 1, out)
        self.assertEqual(self.calls('swift_lints_now'), [])
        (rec,) = self.records('swift_lints')
        self.assertEqual(rec['verdict'], 'fail')

    def test_a_finding_on_ported_lines_of_another_file_keeps_the_lint_failed(self):
        # swift_lints.py prints a finding on ported lines of a file that is not a migration file indented under
        # its own heading. Such a finding is judged in REV mode only, so a later change to the commit's migration
        # file must not clear the commit.
        self.write('sources/B.swift', 'let b = 2\n')
        self.commit('Mark the Unmanaged in B')
        self.plan('swift_lints', 1)
        self.stub_file('output', 'swift_lints',
                       'Findings: 1\n' + self.REV_FINDING + '\n'
                       'Ported lines in files that are not migration files: 1 file, 1 finding\n'
                       '  sources/Old.swift (lines linted: 3)\n'
                       '    sources/Old.swift:3:9: integer-init-nonliteral: Int32(Int) on a non-literal\n')
        self.stub_file('output', 'swift_lints_now', self.tree_report())
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 1, out)
        self.assertEqual(self.calls('swift_lints_now'), [])
        (rec,) = self.records('swift_lints')
        self.assertEqual(rec['verdict'], 'fail', rec)

    def test_an_incomplete_ast_lint_is_run_again_on_the_files_as_they_are(self):
        self.plan('swift_ast_lints', 3)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('swift_ast_lints_paths'), ['--paths sources/B.swift'])
        (rec,) = self.records('swift_ast_lints')
        self.assertEqual(rec['verdict'], 'pass')
        self.assertIn('--paths', rec['note'])


class X86BuildTests(RunnerTestCase):
    def test_the_default_build_puts_products_and_intermediates_in_its_own_directory(self):
        import closing_checks
        argv = closing_checks.default_commands('/r')['x86_64']
        self.assertIn('SYMROOT={x86_64_dir}/Products', argv)
        self.assertIn('OBJROOT={x86_64_dir}/Intermediates', argv)
        self.assertIn('--file', closing_checks.default_commands('/r')['warning_survey'])

    def test_every_build_starts_from_nothing(self):
        # An incremental build prints no warning for a file it does not
        # compile again, so a warning that failed the last build could hide.
        build_dir = os.path.join(self.root, 'tmp', 'closing-checks', 'Build-x86_64')
        stale = os.path.join(build_dir, 'Intermediates', 'W.o')
        os.makedirs(os.path.dirname(stale))
        with open(stale, 'w') as f:
            f.write('compiled by the last run\n')
        status, out = self.run_runner('--only', 'x86_64')
        self.assertEqual(status, 0, out)
        self.assertFalse(os.path.exists(stale))
        real_root = os.path.realpath(self.root)
        self.assertEqual(self.calls('x86_64'),
                         ['%s %s' % (real_root, os.path.join(real_root, 'tmp', 'closing-checks', 'Build-x86_64'))])

    def test_the_ported_classes_type_encodings_are_kept_for_a_person_to_read(self):
        self.stub_file('output', 'x86_64_encodings', OTOOL_OUTPUT)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        summary, data = self.result()
        (info,) = [i for i in data['informational'] if i['check'] == 'x86_64 type encodings']
        self.assertEqual(info['classes'], ['B'])
        text = '\n'.join(info['lines'])
        self.assertIn('_OBJC_CLASS_$_B', text)
        self.assertIn('type 0x100f00010 c', text)
        self.assertNotIn('Other', text)
        with open(info['file']) as f:
            self.assertIn('_OBJC_CLASS_$_B', f.read())
        self.assertIn('x86_64 type encodings', summary)
        self.assertIn('informational', summary)


class MovedHeadTests(RunnerTestCase):
    def test_a_check_during_which_head_moved_is_recorded_against_the_code_it_tested(self):
        self.plan('x86_64', 'commit')
        status, out = self.run_runner('--only', 'x86_64')
        self.assertEqual(status, 1, out)
        (rec,) = self.records('x86_64')
        self.assertEqual(rec['verdict'], 'error')
        self.assertEqual(rec['commit'], self.docs)
        self.assertEqual(rec['code'], cl.code_fingerprint(self.root, self.docs))


class StallTests(RunnerTestCase):
    def test_a_stalled_thread_run_is_run_again_once(self):
        self.plan('thread', 124, 0)
        status, out = self.run_runner('--only', 'thread')
        self.assertEqual(status, 0, out)
        self.assertEqual([r['verdict'] for r in self.records('thread')], ['stalled', 'pass'])

    def test_a_second_stall_is_recorded_and_not_retried(self):
        self.plan('combined', 124, 124, 0)
        status, out = self.run_runner('--only', 'combined')
        self.assertEqual(status, 1, out)
        self.assertEqual([r['verdict'] for r in self.records('combined')], ['stalled', 'stalled'])
        self.assertEqual(len(self.calls('combined')), 2)


class LedgerSkipTests(RunnerTestCase):
    def test_a_check_passed_on_the_same_code_is_skipped(self):
        # A pass recorded on the fix commit counts for HEAD, which adds only
        # a document.
        cl.append(self.ledger, cl.make_record(self.root, 'combined', 'pass', rev=self.fix))
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('combined'), [])
        self.assertEqual(len(self.records('combined')), 1)
        summary, data = self.result()
        self.assertIn('combined: skipped', summary)

    def test_a_current_database_with_a_pass_skips_the_refresh(self):
        cl.append(self.ledger, cl.make_record(self.root, 'refresh', 'pass'))
        self.plan('refresh_status', 0)
        self.run_runner('--only', 'refresh')
        self.assertEqual(self.calls('refresh'), [])

    def test_a_pass_on_record_does_not_skip_a_refresh_this_checkout_needs(self):
        # The ledger is shared by checkouts; the lints need this checkout's
        # database to be current.
        cl.append(self.ledger, cl.make_record(self.root, 'refresh', 'pass'))
        self.plan('refresh_status', 4)
        self.run_runner('--only', 'refresh')
        self.assertEqual(len(self.calls('refresh')), 1)

    def test_the_next_run_lints_only_new_commits(self):
        self.assertEqual(self.run_runner('--rev-range', '%s..HEAD' % self.base)[0], 0)
        self.write('sources/A.m', 'int a3;\n')
        self.write('sources/D.swift', 'let d = 1\n')
        newer = self.commit('Port D\n\nSwift-Port: D kind=port')
        status, out = self.run_runner()
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('swift_lints'), [self.port, newer])
        self.assertEqual(len(self.calls('combined')), 2)

    def test_the_lints_need_no_range(self):
        # Every port commit since the ledger began owes its lints; nothing
        # needs to name a range.
        status, out = self.run_runner()
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('swift_lints'), [self.port])
        self.assertEqual(self.calls('swift_ast_lints'), [self.port])

class RewriteTests(RunnerTestCase):
    def status(self):
        proc = subprocess.run([sys.executable, '-B', os.path.join(TOOLS, 'closing_ledger.py'), '--ledger',
                               self.ledger, '--root', self.root, 'status'], stdout=subprocess.PIPE,
                              universal_newlines=True)
        return proc.returncode, proc.stdout

    def test_rewording_the_last_commit_keeps_the_lints_anchor(self):
        self.assertEqual(self.run_runner('--rev-range', '%s..HEAD' % self.base)[0], 0)
        git(self.root, 'commit', '-q', '--amend', '-m', 'Record the night, reworded')
        code, text = self.status()
        self.assertEqual(code, cl.EXIT_PASSED, text)
        status, out = self.run_runner()
        self.assertEqual(status, 0, out)
        self.assertEqual(len(self.calls('swift_lints')), 1)

    def test_a_rebased_port_is_not_linted_again(self):
        self.assertEqual(self.run_runner('--rev-range', '%s..HEAD' % self.base)[0], 0)
        # Reword the port commit and replay the rest on it: new hashes, same
        # changes.
        git(self.root, 'checkout', '-q', '-b', 'rewrite', self.port)
        git(self.root, 'commit', '-q', '--amend', '-m', 'Port B, reworded\n\nSwift-Port: B kind=port')
        git(self.root, 'cherry-pick', self.fix, self.docs)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertEqual(len(self.calls('swift_lints')), 1)
        self.assertEqual(len(self.calls('swift_ast_lints')), 1)

    def test_a_port_whose_lint_failed_is_linted_again_after_the_push(self):
        # The night: origin/master is the start, the port's swift_lints
        # fails. The owner pushes the night's commits as they are; the next
        # run still owes the port its lint (the reviewer's round 4 case).
        git(self.root, 'update-ref', 'refs/remotes/origin/master', self.base)
        self.plan('swift_lints', 1)
        status, out = self.run_runner()
        self.assertEqual(status, 1, out)
        git(self.root, 'update-ref', 'refs/remotes/origin/master', 'HEAD')
        self.plan('swift_lints', 1)
        status, out = self.run_runner()
        self.assertNotEqual(status, 0, out)
        self.assertEqual(len(self.calls('swift_lints')), 2, out)

    def test_a_reverted_port_is_not_linted(self):
        git(self.root, 'revert', '--no-edit', self.port)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('swift_lints'), [])
        self.assertEqual(self.status()[0], cl.EXIT_PASSED)

    def test_the_paths_rerun_lints_only_the_ports_migration_files(self):
        self.write('sources/Old.swift', 'let old = 1\n')
        base = self.commit('Old Swift file')
        self.write('sources/P.swift', 'let p = 1\n')
        self.write('sources/Old.swift', 'let old = 2\n')
        self.commit('Port P\n\nSwift-Port: P kind=port')
        self.write('sources/P.swift', 'let p = 2\n')
        self.commit('Improve P\n\nSwift-Port: P kind=improve')
        self.plan('swift_ast_lints', 3)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % base)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.calls('swift_ast_lints_paths'), ['--paths sources/P.swift'])
        (rec,) = self.records('swift_ast_lints')
        self.assertIn('sources/Old.swift', rec['note'])

    def test_a_lint_that_cannot_run_is_owed_in_the_runner_and_in_status(self):
        # The port's file is gone, so REV mode is incomplete and there is
        # nothing to lint with --paths: the lint stays owed, not failed.
        os.remove(os.path.join(self.root, 'sources', 'B.swift'))
        self.commit('Remove B\n\nSwift-Port: B kind=improve')
        self.plan('swift_ast_lints', 3)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 3, out)
        self.assertEqual(self.records('swift_ast_lints')[0]['verdict'], 'error')
        self.assertEqual(self.status()[0], cl.EXIT_OWED)

    def test_the_result_lists_the_owed_commits(self):
        self.plan('combined', 1)
        status, out = self.run_runner('--rev-range', '%s..HEAD' % self.base)
        self.assertEqual(status, 1, out)
        summary, data = self.result()
        self.assertEqual([c['commit'] for c in data['owed']][:3], [self.docs, self.fix, self.port])
        self.assertIn(self.port[:10], summary)


class DeadlineAndSignalTests(RunnerTestCase):
    def test_the_deadline_stops_the_running_check_and_records_the_rest(self):
        self.plan('combined', 'hold')
        status, out = self.run_runner('--deadline', '3', '--rev-range', '%s..HEAD' % self.base, timeout=90)
        self.assertEqual(status, 3, out)
        with open(os.path.join(self.stubs, 'pids.combined')) as f:
            pid = int(f.read().split()[0])
        self.assertFalse(alive(pid))
        self.assertEqual(self.records('combined'), [])
        _, data = self.result()
        not_run = [c['check'] for c in data['not_run']]
        for check in ('combined', 'thread', 'x86_64', 'refresh', 'lints'):
            self.assertIn(check, not_run)
        self.assertEqual(self.calls('thread'), [])

    def test_a_signal_stops_the_check_and_leaves_no_process(self):
        self.plan('combined', 'hold')
        proc = subprocess.Popen(self.argv('--rev-range', '%s..HEAD' % self.base), stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, universal_newlines=True, env=self.env())
        try:
            wait_for(lambda: os.path.exists(os.path.join(self.stubs, 'holding.combined')))
            proc.send_signal(signal.SIGTERM)
            out, _ = proc.communicate(timeout=120)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        self.assertEqual(proc.returncode, 128 + signal.SIGTERM, out)
        with open(os.path.join(self.stubs, 'pids.combined')) as f:
            pid = int(f.read().split()[0])
        self.assertFalse(alive(pid))
        summary, data = self.result()
        self.assertEqual(data['overall'], 'interrupted')
        self.assertEqual(self.calls('thread'), [])


class SignalWindowTests(RunnerTestCase):
    def test_a_second_signal_while_stopping_still_stops_the_job(self):
        self.plan('combined', 'hold-ignore-term')
        proc = subprocess.Popen(self.argv('--only', 'combined'), stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, universal_newlines=True, env=self.env(grace='5'))
        seen = []
        try:
            wait_for(lambda: os.path.exists(os.path.join(self.stubs, 'holding.combined')))
            proc.send_signal(signal.SIGTERM)
            for line in proc.stdout:
                seen.append(line)
                if 'stopping build queue job' in line:
                    proc.send_signal(signal.SIGTERM)
                    break
            rest, _ = proc.communicate(timeout=120)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        out = ''.join(seen) + (rest or '')
        with open(os.path.join(self.stubs, 'pids.combined')) as f:
            pid = int(f.read().split()[0])
        # The runner has ended, so the job must have ended before it.
        self.assertFalse(alive(pid), out)
        self.assertIn('stopping build queue job', out)

    def test_signals_are_ignored_once_stopping_has_begun(self):
        # A second signal must not cut build_queue.py stop short: the stop
        # completes once, and no Stop is raised from inside it.
        import closing_checks
        args = closing_checks.parse_args(['--root', self.root, '--ledger', self.ledger])
        runner = closing_checks.Runner(args, closing_checks.default_commands(self.root))
        stopped = []

        def fake_queue(*argv):
            if argv[0] == 'stop':
                os.kill(os.getpid(), signal.SIGTERM)
                stopped.append(argv[1])
                return subprocess.CompletedProcess(argv, 0, '')
            raise AssertionError('unexpected %r' % (argv,))

        runner.queue = fake_queue
        runner.job = 'J2'
        saved = {s: signal.getsignal(s) for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)}
        try:
            closing_checks.install_signal_handlers(runner)
            runner.stop_job()
        finally:
            for s, handler in saved.items():
                signal.signal(s, handler)
        self.assertEqual(stopped, ['J2'])
        self.assertIsNone(runner.job)

    def test_a_signal_during_start_does_not_lose_the_job(self):
        import closing_checks
        args = closing_checks.parse_args(['--root', self.root, '--ledger', self.ledger])
        runner = closing_checks.Runner(args, closing_checks.default_commands(self.root))
        stopped = []

        def fake_queue(*argv):
            if argv[0] == 'start':
                os.kill(os.getpid(), signal.SIGTERM)
                return subprocess.CompletedProcess(argv, 0, 'build_queue: job J1 started (log: x)\n')
            if argv[0] == 'stop':
                stopped.append(argv[1])
                return subprocess.CompletedProcess(argv, 0, '')
            raise AssertionError('unexpected %r' % (argv,))

        runner.queue = fake_queue
        saved = {s: signal.getsignal(s) for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)}
        try:
            closing_checks.install_signal_handlers(runner)
            with self.assertRaises(closing_checks.Stop):
                runner.run_job('combined', ['true'], os.path.join(self.tmp, 'x.log'))
        finally:
            for s, handler in saved.items():
                signal.signal(s, handler)
        self.assertEqual(stopped, ['J1'])


class DiskSpaceTests(RunnerTestCase):
    """Old run folders are pruned before a run, and the runner does not
    start below the free-space floor (decisions.md, 2027-01-01)."""

    def test_refuses_to_start_below_the_floor(self):
        self.floor = '1000000000'
        status, out = self.run_runner()
        self.assertEqual(status, 28, out)
        self.assertIn('below the floor', out)
        for name in CHECK_NAMES:
            self.assertEqual(self.calls(name), [], name)
        self.assertEqual(self.records(), [])
        summary, data = self.result()
        self.assertEqual(data['overall'], 'not started (low disk space)')
        self.assertEqual(data['exit'], 28)
        self.assertIn('below the floor', summary)

    def test_old_run_folders_are_pruned_before_the_run(self):
        base = os.path.join(self.root, 'tmp', 'closing-checks')
        old = ['2026122%d-230000' % i for i in range(1, 6)]
        for stamp in old:
            os.makedirs(os.path.join(base, stamp))
        runs = os.path.join(self.root, 'tmp', 'sanitizers', 'runs')
        old_runs = ['combined-2026122%d-230000' % i for i in range(1, 6)]
        for name in old_runs:
            os.makedirs(os.path.join(runs, name))
        with open(os.path.join(base, 'latest-result.txt'), 'w') as f:
            f.write('earlier\n')
        status, out = self.run_runner('--only', 'x86_64')
        self.assertEqual(status, 0, out)
        left = sorted(os.listdir(base))
        new = [n for n in left if n not in old + ['latest-result.txt', 'runner.lock', 'Build-x86_64']]
        self.assertEqual(len(new), 1, left)
        self.assertEqual(sorted(set(left) - set(new) - {'runner.lock', 'Build-x86_64'}),
                         sorted(old[2:] + ['latest-result.txt']))
        self.assertEqual(sorted(os.listdir(runs)), old_runs[2:])

    def test_a_check_that_found_the_disk_short_is_an_error_not_a_failure(self):
        self.plan('combined', 28)
        self.run_runner('--only', 'combined')
        (rec,) = self.records('combined')
        self.assertEqual(rec['verdict'], 'error')


if __name__ == '__main__':
    unittest.main()
