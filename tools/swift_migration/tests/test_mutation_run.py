"""Tests for tools/swift_migration/mutation_run.py, the one driver for a
unit's mutation runs.

Run from the repository root:
    python3 -B -m unittest tools/swift_migration/tests/test_mutation_run.py

Each test copies the tool and what it runs (suite_guard.py and its two
modules, build_queue.py) into a temporary root, and replaces the rest:

- tools/swift_migration/sanitizer_tests.sh in the temporary root is a
  stand-in that records its arguments, makes the build products a real
  build would leave in tmp/sanitizers/nullability/Build (the .xctestrun,
  the test host's executables, the test bundle) and exits with
  $STUB_BUILD_STATUS.
- xcodebuild, first on PATH, records its arguments and the variables the
  tool gave it, then plays the run that $STUB_SPEC (a JSON file) gives for
  the active mutation: the value of TEST_RUNNER_<switch>, or "baseline"
  when that variable is not set. A run is a list of lines to print, an exit
  status, and optionally a file to touch (a rebuilt product) or a hang
  (it writes its pid and waits for ever, as a stalled xcodebuild does).
- ps prints nothing, so no real process is ever matched as a test host.

The build queue's lock is a file in the test's temporary directory
(SWIFT_MIGRATION_BUILD_QUEUE_LOCK), never a real checkout's. Nothing is
built and nothing is tested but the tool and the stand-ins. No test
depends on the machine's speed: the stall and stop tests wait for a file
the stand-in writes, with a generous bound, and the hang itself lasts for
ever, so only the tool's own handling can end it.
"""

import json
import os
import platform
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)

COPIED = ['mutation_run.py', 'suite_guard.py', 'deadline_run.py', 'test_load_profile.py',
          'build_queue.py']

ARCH = platform.machine()

SANITIZER_STUB = r'''#!/bin/bash
root="$(cd "$(dirname "$0")/../.." && pwd)"
printf '%%s\n' "$*" >> "$STUB_DIR/build-calls"
[ "${STUB_BUILD_STATUS:-0}" = 0 ] || { echo "stub: build failed" >&2; exit "$STUB_BUILD_STATUS"; }
b="$root/tmp/sanitizers/nullability/Build"
mkdir -p "$b/Development/iTerm2.app/Contents/MacOS" \
         "$b/Development/iTerm2.app/Contents/PlugIns/ModernTests.xctest/Contents/MacOS"
echo host > "$b/Development/iTerm2.app/Contents/MacOS/iTerm2"
echo code > "$b/Development/iTerm2.app/Contents/MacOS/iTerm2.debug.dylib"
echo tests > "$b/Development/iTerm2.app/Contents/PlugIns/ModernTests.xctest/Contents/MacOS/ModernTests"
echo plist > "$b/ModernTests_ModernTests_macosx27.0-%(arch)s.xctestrun"
echo plist > "$b/ModernTests_Benchmark_macosx27.0-%(arch)s.xctestrun"
if [ -n "${STUB_OLD_XCTESTRUN:-}" ]; then
    echo old > "$b/ModernTests_ModernTests_macosx26.0-%(arch)s.xctestrun"
    touch -t 202001010000 "$b/ModernTests_ModernTests_macosx26.0-%(arch)s.xctestrun"
fi
echo "stub: built"
exit 0
''' % {'arch': ARCH}

XCODEBUILD_STUB = r'''#!/usr/bin/env python3
import json, os, sys, time
stub = os.environ['STUB_DIR']
switch = os.environ['STUB_SWITCH']
key = os.environ.get('TEST_RUNNER_' + switch, 'baseline')
with open(os.path.join(stub, 'calls.jsonl'), 'a') as f:
    f.write(json.dumps({
        'args': sys.argv[1:], 'key': key,
        'bare_switch': os.environ.get(switch),
        'held': os.environ.get('SWIFT_MIGRATION_BUILD_QUEUE_HELD', ''),
        'ubsan': os.environ.get('TEST_RUNNER_UBSAN_OPTIONS', ''),
    }) + '\n')
with open(os.environ['STUB_SPEC']) as f:
    run = json.load(f)[key]
if '-resultBundlePath' in sys.argv:
    bundle = sys.argv[sys.argv.index('-resultBundlePath') + 1]
    if os.path.exists(bundle):
        print('xcodebuild: error: Existing file at -resultBundlePath %s' % bundle, flush=True)
        sys.exit(64)
    if run.get('status', 0) != 64:
        os.makedirs(bundle)
for line in run.get('lines', []):
    print(line, flush=True)
if run.get('touch'):
    time.sleep(0.01)
    with open(run['touch'], 'a') as f:
        f.write('rebuilt\n')
if run.get('hang'):
    with open(os.path.join(stub, 'hang.pid'), 'w') as f:
        f.write(str(os.getpid()))
    os.execvp('sleep', ['sleep', '100000'])
sys.exit(run.get('status', 0))
'''

PS_STUB = '#!/bin/sh\nexit 0\n'


def passed(test):
    cls, method = test.split('/')
    return ["Test Case '-[ModernTests.%s %s]' started." % (cls, method),
            "Test Case '-[ModernTests.%s %s]' passed (0.001 seconds)." % (cls, method)]


def failed(test, message):
    cls, method = test.split('/')
    return ["Test Case '-[ModernTests.%s %s]' started." % (cls, method),
            '/x/ModernTests/%s.swift:12: error: -[ModernTests.%s %s] : %s' % (cls, cls, method, message),
            "Test Case '-[ModernTests.%s %s]' failed (0.002 seconds)." % (cls, method)]


def run_of(results, status=None, **extra):
    """A run of the stand-in xcodebuild: results maps each test to None
    (passes) or a failure message."""
    lines = ["Test Suite 'Selected tests' started at 2026-12-28 10:00:00.000."]
    any_failed = False
    for test, message in results.items():
        if message is None:
            lines += passed(test)
        else:
            lines += failed(test, message)
            any_failed = True
    lines.append('** TEST FAILED **' if any_failed else '** TEST SUCCEEDED **')
    run = {'lines': lines, 'status': (65 if any_failed else 0) if status is None else status}
    run.update(extra)
    return run


A = 'FooTests/testA'
B = 'FooTests/testB'
C = 'FooTests/testC'


class MutationRunTests(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='mutation_run_test.'))
        self.addCleanup(self.cleanup)
        self.root = os.path.join(self.tmp, 'root')
        tools = os.path.join(self.root, 'tools', 'swift_migration')
        os.makedirs(tools)
        for name in COPIED:
            shutil.copy(os.path.join(TOOLS, name), tools)
        self.tool = os.path.join(tools, 'mutation_run.py')
        self.write_executable(os.path.join(tools, 'sanitizer_tests.sh'), SANITIZER_STUB)
        bin_dir = os.path.join(self.tmp, 'bin')
        os.makedirs(bin_dir)
        self.write_executable(os.path.join(bin_dir, 'xcodebuild'), XCODEBUILD_STUB)
        self.write_executable(os.path.join(bin_dir, 'ps'), PS_STUB)
        self.stub_dir = os.path.join(self.tmp, 'stub')
        os.makedirs(self.stub_dir)
        self.spec_path = os.path.join(self.tmp, 'spec.json')
        self.out = os.path.join(self.tmp, 'out')
        self.env = dict(os.environ)
        for name in list(self.env):
            if name.startswith('SWIFT_MIGRATION_') or name.startswith('TEST_RUNNER_'):
                del self.env[name]
        self.env.update({
            'PATH': bin_dir + os.pathsep + self.env['PATH'],
            'STUB_DIR': self.stub_dir,
            'STUB_SPEC': self.spec_path,
            'STUB_SWITCH': 'FOO_MUTATION',
            'SWIFT_MIGRATION_BUILD_QUEUE_LOCK': os.path.join(self.tmp, 'queue', 'build-queue.lock'),
            'SWIFT_MIGRATION_SUITE_LOCK': os.path.join(self.tmp, 'whole-suite.lock'),
            'MUTATION_RUN_PS': os.path.join(bin_dir, 'ps'),
        })
        os.makedirs(os.path.join(self.tmp, 'queue'))
        self.hang_pid = None

    def cleanup(self):
        pid_path = os.path.join(self.stub_dir, 'hang.pid')
        if os.path.exists(pid_path):
            try:
                with open(pid_path) as f:
                    os.kill(int(f.read()), signal.SIGKILL)
            except (OSError, ValueError):
                pass
        shutil.rmtree(self.tmp, ignore_errors=True)

    def write_executable(self, path, text):
        with open(path, 'w') as f:
            f.write(text)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)

    def spec(self, runs):
        with open(self.spec_path, 'w') as f:
            json.dump(runs, f)

    def run_tool(self, *args, tests=('ModernTests/FooTests',), mutations='m1,m2', extra_env=None):
        command = [sys.executable, '-B', self.tool, '--switch', 'FOO_MUTATION',
                   '--mutations', mutations, '--out', self.out, *args, *tests]
        env = dict(self.env)
        env.update(extra_env or {})
        return subprocess.run(command, env=env, cwd=self.root, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, timeout=300)

    def record(self):
        with open(os.path.join(self.out, 'record.txt')) as f:
            return f.read()

    def calls(self):
        path = os.path.join(self.stub_dir, 'calls.jsonl')
        if not os.path.exists(path):
            return []
        with open(path) as f:
            return [json.loads(line) for line in f]

    def build_calls(self):
        path = os.path.join(self.stub_dir, 'build-calls')
        if not os.path.exists(path):
            return []
        with open(path) as f:
            return f.read().splitlines()

    def last_line(self, text):
        return text.rstrip('\n').split('\n')[-1]

    # The whole run: one build, a baseline and one test run per mutation,
    # each without building, and a record that ends in the verdict.
    def test_pass_builds_once_runs_each_mutation_without_building_and_records_messages(self):
        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': run_of({A: 'XCTAssertEqual failed: ("1") is not equal to ("2")', B: None}),
            'm2': run_of({A: None, B: 'XCTAssertTrue failed'}),
        })
        result = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.last_line(result.stdout), 'Mutation run: PASS (no --expect pairing)')
        record = self.record()
        self.assertEqual(self.last_line(record), 'Mutation run: PASS (no --expect pairing)')
        self.assertIn('XCTAssertEqual failed: ("1") is not equal to ("2")', record)
        self.assertIn('XCTAssertTrue failed', record)
        self.assertEqual(len(self.build_calls()), 1)
        self.assertIn('nullability --build-only', self.build_calls()[0])
        calls = self.calls()
        self.assertEqual([c['key'] for c in calls], ['baseline', 'm1', 'm2'])
        for call in calls:
            args = call['args']
            self.assertEqual(args[0], 'test-without-building')
            self.assertIn('-destination', args)
            self.assertIn('-xctestrun', args)
            xctestrun = args[args.index('-xctestrun') + 1]
            self.assertTrue(os.path.basename(xctestrun).startswith('ModernTests_ModernTests_'), xctestrun)
            self.assertIn('-only-testing:ModernTests/FooTests', args)
            self.assertIn('-parallel-testing-enabled', args)
            self.assertEqual(args[args.index('-parallel-testing-enabled') + 1], 'NO')
            # The bare name is never set in xcodebuild's own environment:
            # only the TEST_RUNNER_ form, which xcodebuild passes on to the
            # test host without the prefix.
            self.assertIsNone(call['bare_switch'])
            self.assertIn('halt_on_error=0', call['ubsan'])

    def test_a_test_no_mutation_makes_fail_is_listed_by_name_and_fails_with_status_1(self):
        self.spec({
            'baseline': run_of({A: None, B: None, C: None}),
            'm1': run_of({A: 'XCTAssertNil failed', B: None, C: None}),
            'm2': run_of({A: None, B: None, C: None}),
        })
        result = self.run_tool()
        self.assertEqual(result.returncode, 1, result.stdout)
        record = self.record()
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (tests never seen failing)')
        never = record.split('Never seen failing')[1]
        self.assertIn(B, never)
        self.assertIn(C, never)
        self.assertNotIn(A + '\n', never)
        self.assertIn('Mutations that made no test fail: m2', record)

    def test_a_failure_with_the_switch_off_stops_before_any_mutation(self):
        self.spec({
            'baseline': run_of({A: None, B: 'XCTAssertEqual failed'}),
            'm1': run_of({A: 'x', B: None}),
            'm2': run_of({A: None, B: 'y'}),
        })
        result = self.run_tool()
        self.assertEqual(result.returncode, 3, result.stdout)
        self.assertEqual(self.last_line(self.record()), 'Mutation run: FAIL (baseline)')
        self.assertEqual([c['key'] for c in self.calls()], ['baseline'])

    def test_a_failed_build_runs_nothing(self):
        self.spec({'baseline': run_of({A: None})})
        result = self.run_tool(extra_env={'STUB_BUILD_STATUS': '65'})
        self.assertEqual(result.returncode, 3, result.stdout)
        self.assertEqual(self.last_line(self.record()), 'Mutation run: FAIL (build)')
        self.assertEqual(self.calls(), [])

    def test_a_name_that_matches_no_test_is_a_baseline_failure(self):
        self.spec({'baseline': run_of({A: None}), 'm1': run_of({A: 'x'}), 'm2': run_of({A: 'y'})})
        result = self.run_tool(tests=('ModernTests/FooTests/testA', 'ModernTests/FooTests/testMissing'))
        self.assertEqual(result.returncode, 3, result.stdout)
        record = self.record()
        self.assertIn('ModernTests/FooTests/testMissing', record)
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (baseline)')

    def test_a_host_crash_under_a_mutation_is_not_a_valid_result(self):
        crash = run_of({A: 'XCTAssertTrue failed'})
        crash['lines'] = (crash['lines'][:-1] + [
            "Test Case '-[ModernTests.FooTests testB]' started.",
            'Restarting after unexpected exit, crash, or test timeout; summary will include totals '
            'from previous launches.',
            '** TEST FAILED **'])
        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': crash,
            'm2': run_of({A: None, B: 'XCTAssertEqual failed'}),
        })
        result = self.run_tool()
        self.assertEqual(result.returncode, 4, result.stdout)
        record = self.record()
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (crash or invalid run)')
        self.assertIn('crash', record.split('Run m1')[1].split('\n')[0])
        self.assertIn(B, record.split('Run m1')[1].split('Run m2')[0])
        # The other mutation still ran, so its results are in the record.
        self.assertEqual([c['key'] for c in self.calls()], ['baseline', 'm1', 'm2'])

    def test_with_expectations_each_test_must_fail_under_its_own_mutation(self):
        self.spec({
            'baseline': run_of({A: None, B: None, C: None}),
            'm1': run_of({A: 'wrong a', B: 'wrong b', C: None}),
            'm2': run_of({A: None, B: None, C: 'wrong c'}),
        })
        expect = os.path.join(self.tmp, 'expect.txt')
        with open(expect, 'w') as f:
            f.write('# mutation: tests it must make fail\n'
                    'm1: ModernTests/FooTests/testA\n'
                    'm2: FooTests/testB FooTests/testC\n')
        result = self.run_tool('--expect', expect)
        self.assertEqual(result.returncode, 1, result.stdout)
        record = self.record()
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (not failing under own mutation)')
        own = record.split('Own mutation')[1]
        self.assertIn('%s: expected to fail under m2' % B, own)
        self.assertNotIn('%s: expected' % A, own)
        self.assertNotIn('%s: expected' % C, own)

    def test_with_expectations_a_test_paired_with_no_mutation_is_listed(self):
        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': run_of({A: 'wrong a', B: None}),
            'm2': run_of({A: None, B: 'wrong b'}),
        })
        expect = os.path.join(self.tmp, 'expect.txt')
        with open(expect, 'w') as f:
            f.write('m1: FooTests/testA\n')
        result = self.run_tool('--expect', expect)
        self.assertEqual(result.returncode, 1, result.stdout)
        record = self.record()
        self.assertIn('%s: paired with no mutation' % B, record)
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (not failing under own mutation)')

    def test_a_class_name_in_the_expectations_pairs_every_test_of_the_class(self):
        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': run_of({A: 'wrong a', B: 'wrong b'}),
            'm2': run_of({A: None, B: 'wrong b'}),
        })
        expect = os.path.join(self.tmp, 'expect.txt')
        with open(expect, 'w') as f:
            f.write('m1: ModernTests/FooTests\n')
        result = self.run_tool('--expect', expect)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.last_line(self.record()), 'Mutation run: PASS')

    def test_a_declaration_only_test_is_listed_apart_and_does_not_fail_the_verdict(self):
        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': run_of({A: 'wrong a', B: None}),
            'm2': run_of({A: 'wrong a', B: None}),
        })
        result = self.run_tool('--declaration-only', 'ModernTests/FooTests/testB')
        self.assertEqual(result.returncode, 0, result.stdout)
        record = self.record()
        self.assertEqual(self.last_line(record),
                         'Mutation run: PASS (1 declaration-only test left to its own build; '
                         'no --expect pairing)')
        self.assertIn('Declaration-only, never seen failing in this run (each needs its own build):\n  %s'
                      % B, record)

    def test_usage_errors_exit_2_and_run_nothing(self):
        self.spec({'baseline': run_of({A: None})})
        expect = os.path.join(self.tmp, 'expect.txt')
        with open(expect, 'w') as f:
            f.write('m3: FooTests/testA\n')
        for args, mutations in ((('--expect', expect), 'm1,m2'),
                                ((), 'm1,m1'),
                                ((), ''),
                                ((), 'm1,bad/name'),
                                (('--declaration-only', 'ModernTests/FooTests'), 'm1,m2')):
            result = self.run_tool(*args, mutations=mutations)
            self.assertEqual(result.returncode, 2, (args, mutations, result.stdout))
        result = subprocess.run([sys.executable, '-B', self.tool, '--mutations', 'm1',
                                 'ModernTests/FooTests'], env=self.env, cwd=self.root,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.assertEqual(result.returncode, 2, result.stdout)
        result = subprocess.run([sys.executable, '-B', self.tool, '--switch', 'X', '--mutations', 'm1'],
                                env=self.env, cwd=self.root,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.assertEqual(result.returncode, 2, result.stdout)
        self.assertEqual(self.calls(), [])
        self.assertEqual(self.build_calls(), [])

    def test_no_build_uses_the_existing_build_and_builds_nothing(self):
        self.spec({
            'baseline': run_of({A: None}),
            'm1': run_of({A: 'wrong'}),
            'm2': run_of({A: 'wrong'}),
        })
        result = self.run_tool('--no-build')
        self.assertEqual(result.returncode, 3, result.stdout)
        self.assertIn('no build', self.record())
        self.assertEqual(self.calls(), [])
        shutil.rmtree(self.out)
        first = self.run_tool()
        self.assertEqual(first.returncode, 0, first.stdout)
        os.remove(os.path.join(self.stub_dir, 'build-calls'))
        shutil.rmtree(self.out)
        second = self.run_tool('--no-build')
        self.assertEqual(second.returncode, 0, second.stdout)
        self.assertEqual(self.build_calls(), [])

    def test_a_build_product_that_changes_between_runs_invalidates_the_run(self):
        dylib = os.path.join(self.root, 'tmp', 'sanitizers', 'nullability', 'Build', 'Development',
                             'iTerm2.app', 'Contents', 'MacOS', 'iTerm2.debug.dylib')
        self.spec({
            'baseline': run_of({A: None}),
            'm1': run_of({A: 'wrong'}, touch=dylib),
            'm2': run_of({A: 'wrong'}),
        })
        result = self.run_tool()
        self.assertEqual(result.returncode, 4, result.stdout)
        record = self.record()
        self.assertIn('Build products unchanged across the runs: no', record)
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (crash or invalid run)')

    def test_it_holds_the_build_queue_when_started_outside_it(self):
        self.spec({'baseline': run_of({A: None}), 'm1': run_of({A: 'x'}), 'm2': run_of({A: 'y'})})
        result = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stdout)
        lock = self.env['SWIFT_MIGRATION_BUILD_QUEUE_LOCK']
        self.assertEqual(len(self.calls()), 3)
        for call in self.calls():
            self.assertTrue(call['held'].endswith(':' + lock), call['held'])

    def test_a_stall_at_teardown_after_every_result_keeps_the_results(self):
        stalled = run_of({A: 'wrong a'})
        stalled['lines'] = stalled['lines'][:-1]
        stalled['hang'] = True
        self.spec({'baseline': run_of({A: None}), 'm1': stalled, 'm2': run_of({A: 'wrong'})})
        result = self.run_tool('--stall-seconds', '3')
        self.assertEqual(result.returncode, 0, result.stdout)
        record = self.record()
        self.assertIn('stalled after every test reported', record)
        self.assertEqual(self.last_line(record), 'Mutation run: PASS (no --expect pairing)')

    # xcodebuild sometimes never exits after the last test (bugs.md, "Test
    # runs stall at teardown"). Once the top-level suite has reported, the
    # tool stops it after --teardown-seconds instead of waiting for the stall
    # watchdog or the run timeout, here both far away.
    def test_a_run_that_does_not_exit_after_its_suite_finished_is_stopped_and_kept(self):
        stalled = run_of({A: 'wrong a'})
        stalled['lines'] = stalled['lines'][:-1] + [
            "Test Suite 'Selected tests' failed at 2026-12-28 10:00:01.000."]
        stalled['hang'] = True
        self.spec({'baseline': run_of({A: None}), 'm1': stalled, 'm2': run_of({A: 'wrong'})})
        result = self.run_tool('--stall-seconds', '600', '--run-timeout', '60', '--teardown-seconds', '1')
        self.assertEqual(result.returncode, 0, result.stdout)
        record = self.record()
        self.assertIn('xcodebuild had not exited 1 s after the tests finished; stopped, results kept', record)
        self.assertEqual(self.last_line(record), 'Mutation run: PASS (no --expect pairing)')

    # A mutation that makes no test fail is a name the code does not
    # implement, a switch that never reached the code, or a method no test
    # covers; the run must not pass.
    def test_a_mutation_that_makes_no_test_fail_fails_the_verdict(self):
        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': run_of({A: 'wrong a', B: 'wrong b'}),
            'm2': run_of({A: None, B: None}),
        })
        result = self.run_tool()
        self.assertEqual(result.returncode, 1, result.stdout)
        record = self.record()
        self.assertIn('Mutations that made no test fail: m2', record)
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (mutations that made no test fail)')

    def test_with_an_expect_pairing_the_pass_line_has_no_qualifier(self):
        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': run_of({A: 'wrong a', B: None}),
            'm2': run_of({A: None, B: 'wrong b'}),
        })
        expect = os.path.join(self.tmp, 'expect.txt')
        with open(expect, 'w') as f:
            f.write('m1: FooTests/testA\nm2: FooTests/testB\n')
        result = self.run_tool('--expect', expect)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.last_line(self.record()), 'Mutation run: PASS')

    # XCTest's time allowance can end a test without a restart line: it
    # prints that the test exceeded its allowance, or only a failure that
    # lasted the whole allowance (rounded up to a minute).
    def test_a_test_that_exceeded_its_time_allowance_makes_the_run_invalid(self):
        exceeded = run_of({A: 'wrong a', B: None})
        exceeded['lines'].insert(-1, "Test Case '-[ModernTests.FooTests testB]' exceeded execution time "
                                     "allowance of 1 minute")
        timed_out = run_of({A: None})
        timed_out['lines'] = timed_out['lines'][:1] + [
            "Test Case '-[ModernTests.FooTests testA]' started.",
            "Test Case '-[ModernTests.FooTests testA]' failed (60.000 seconds).",
            "Test Case '-[ModernTests.FooTests testB]' started.",
            "Test Case '-[ModernTests.FooTests testB]' passed (0.001 seconds).",
            '** TEST FAILED **']
        timed_out['status'] = 65
        self.spec({'baseline': run_of({A: None, B: None}), 'm1': exceeded, 'm2': timed_out})
        result = self.run_tool()
        self.assertEqual(result.returncode, 4, result.stdout)
        record = self.record()
        self.assertIn('time allowance', record.split('Run m1')[1].split('\n')[0])
        self.assertIn('time allowance', record.split('Run m2')[1].split('\n')[0])
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (crash or invalid run)')

    # An Xcode update leaves the old SDK's .xctestrun beside the new one.
    def test_with_two_xctestrun_files_the_newest_is_run(self):
        self.spec({'baseline': run_of({A: None}), 'm1': run_of({A: 'x'}), 'm2': run_of({A: 'y'})})
        result = self.run_tool(extra_env={'STUB_OLD_XCTESTRUN': '1'})
        self.assertEqual(result.returncode, 0, result.stdout)
        for call in self.calls():
            args = call['args']
            self.assertIn('macosx27.0', args[args.index('-xctestrun') + 1])

    def test_stopping_the_queue_job_stops_a_hung_test_run(self):
        self.spec({'baseline': run_of({A: None}), 'm1': {'lines': [
            "Test Case '-[ModernTests.FooTests testA]' started."], 'hang': True},
            'm2': run_of({A: 'wrong'})})
        env = dict(self.env)
        env['SWIFT_MIGRATION_BUILD_QUEUE_GRACE'] = '20'
        queue = os.path.join(self.root, 'tools', 'swift_migration', 'build_queue.py')
        started = subprocess.run(
            [sys.executable, '-B', queue, 'start', '--shared', '--', sys.executable, '-B', self.tool,
             '--switch', 'FOO_MUTATION', '--mutations', 'm1,m2', '--out', self.out,
             'ModernTests/FooTests'],
            env=env, cwd=self.root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            timeout=60)
        self.assertEqual(started.returncode, 0, started.stdout)
        job = started.stdout.split()[started.stdout.split().index('job') + 1] \
            if 'job' in started.stdout.split() else None
        self.assertIsNotNone(job, started.stdout)
        pid_path = os.path.join(self.stub_dir, 'hang.pid')
        deadline = time.monotonic() + 120
        while not os.path.exists(pid_path) and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertTrue(os.path.exists(pid_path), 'the hung run never started')
        with open(pid_path) as f:
            hung = int(f.read())
        stopped = subprocess.run([sys.executable, '-B', queue, 'stop', job], env=env, cwd=self.root,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                 timeout=120)
        self.assertEqual(stopped.returncode, 0, stopped.stdout)
        deadline = time.monotonic() + 30
        alive = True
        while alive and time.monotonic() < deadline:
            try:
                os.kill(hung, 0)
                time.sleep(0.05)
            except ProcessLookupError:
                alive = False
        self.assertFalse(alive, 'the hung xcodebuild outlived the stopped job')
        self.assertNotIn('m2', [c['key'] for c in self.calls()])

    # Reusing a non-empty --out directory used to let xcodebuild exit 64 on the
    # existing baseline.xcresult while suite_guard.py appended to the stale
    # baseline.log, making the new run blame an earlier run's failed test.
    def test_reusing_a_non_empty_out_directory_after_failure_is_refused(self):
        self.spec({
            'baseline': run_of({A: None, B: 'stale baseline failure'}),
            'm1': run_of({A: 'x', B: None}),
            'm2': run_of({A: None, B: 'y'}),
        })
        first = self.run_tool()
        self.assertEqual(first.returncode, 3, first.stdout)
        first_record = self.record()
        with open(os.path.join(self.out, 'baseline.log'), 'rb') as f:
            first_log = f.read()
        first_calls = len(self.calls())
        first_builds = len(self.build_calls())

        self.spec({
            'baseline': run_of({A: None, B: None}),
            'm1': run_of({A: 'x', B: None}),
            'm2': run_of({A: None, B: 'y'}),
        })
        second = self.run_tool()
        self.assertEqual(second.returncode, 2, second.stdout)
        self.assertIn('--out', second.stdout)
        self.assertIn('not empty', second.stdout)
        self.assertEqual(len(self.calls()), first_calls)
        self.assertEqual(len(self.build_calls()), first_builds)
        self.assertEqual(self.record(), first_record)
        with open(os.path.join(self.out, 'baseline.log'), 'rb') as f:
            self.assertEqual(f.read(), first_log)

    def test_reusing_a_non_empty_out_directory_after_pass_is_refused(self):
        self.spec({
            'baseline': run_of({A: None}),
            'm1': run_of({A: 'x'}),
            'm2': run_of({A: 'y'}),
        })
        first = self.run_tool()
        self.assertEqual(first.returncode, 0, first.stdout)
        first_record = self.record()
        first_calls = len(self.calls())
        first_builds = len(self.build_calls())

        second = self.run_tool()
        self.assertEqual(second.returncode, 2, second.stdout)
        self.assertIn('--out', second.stdout)
        self.assertIn('not empty', second.stdout)
        self.assertEqual(len(self.calls()), first_calls)
        self.assertEqual(len(self.build_calls()), first_builds)
        self.assertEqual(self.record(), first_record)

    def test_an_existing_empty_out_directory_is_accepted(self):
        os.makedirs(self.out)
        self.spec({
            'baseline': run_of({A: None}),
            'm1': run_of({A: 'x'}),
            'm2': run_of({A: 'y'}),
        })
        result = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.last_line(self.record()), 'Mutation run: PASS (no --expect pairing)')

    def test_non_directory_and_broken_symlink_out_paths_are_refused(self):
        self.spec({'baseline': run_of({A: None}), 'm1': run_of({A: 'x'}), 'm2': run_of({A: 'y'})})
        with open(self.out, 'w') as f:
            f.write('keep me\n')
        file_result = self.run_tool()
        self.assertEqual(file_result.returncode, 2, file_result.stdout)
        self.assertIn('--out', file_result.stdout)
        self.assertIn('not a directory', file_result.stdout)
        with open(self.out) as f:
            self.assertEqual(f.read(), 'keep me\n')

        os.remove(self.out)
        os.symlink(os.path.join(self.tmp, 'missing-target'), self.out)
        link_result = self.run_tool()
        self.assertEqual(link_result.returncode, 2, link_result.stdout)
        self.assertIn('--out', link_result.stdout)
        self.assertIn('not a directory', link_result.stdout)
        self.assertTrue(os.path.islink(self.out))

        os.remove(self.out)
        parent_file = os.path.join(self.tmp, 'not-a-dir')
        with open(parent_file, 'w') as f:
            f.write('file\n')
        saved_out = self.out
        try:
            self.out = os.path.join(parent_file, 'child')
            nested_result = self.run_tool()
        finally:
            self.out = saved_out
        self.assertEqual(nested_result.returncode, 2, nested_result.stdout)
        self.assertIn('--out', nested_result.stdout)
        self.assertIn('cannot create', nested_result.stdout)
        self.assertEqual(self.calls(), [])
        self.assertEqual(self.build_calls(), [])

    def test_xcodebuild_status_64_fails_baseline_and_mutation_without_blaming_a_test(self):
        self.spec({
            'baseline': {'lines': ['xcodebuild: error: Existing file at -resultBundlePath'], 'status': 64},
            'm1': run_of({A: 'x'}),
            'm2': run_of({A: 'y'}),
        })
        base_res = self.run_tool()
        self.assertEqual(base_res.returncode, 3, base_res.stdout)
        record = self.record()
        self.assertIn('xcodebuild exited with status 64', record)
        self.assertNotIn('failed with the switch off', record)
        self.assertEqual([c['key'] for c in self.calls()], ['baseline'])

        shutil.rmtree(self.out)
        os.remove(os.path.join(self.stub_dir, 'calls.jsonl'))
        self.spec({
            'baseline': run_of({A: None}),
            'm1': {'lines': ['xcodebuild: error: Existing file at -resultBundlePath'], 'status': 64},
            'm2': run_of({A: 'y'}),
        })
        mut_res = self.run_tool('--no-build')
        self.assertEqual(mut_res.returncode, 4, mut_res.stdout)
        record = self.record()
        self.assertIn('xcodebuild exited with status 64', record)
        self.assertIn('Invalid runs (their failures are not counted): m1', record)
        self.assertEqual(self.last_line(record), 'Mutation run: FAIL (crash or invalid run)')


if __name__ == '__main__':
    unittest.main()
