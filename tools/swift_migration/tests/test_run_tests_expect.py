"""Tests for tools/run_tests.expect: its -nullability flag, which hands the
run to tools/swift_migration/sanitizer_tests.sh nullability, and the plain
run without that flag.

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_run_tests_expect.py'

The script is run for real, copied into a temporary root (it finds
sanitizer_tests.sh from its own path), with the working directory in that
temporary directory, which is not inside a git checkout. Nothing is built:

- tools/swift_migration/sanitizer_tests.sh in the temporary root is a
  stand-in that records its arguments (one JSON line per call in
  $FAKE_RECORD), prints the lines of $STUB_OUTPUT and exits with
  $STUB_STATUS (default 0).
- xcodebuild, first on PATH, records its arguments the same way, prints the
  lines of $STUB_OUTPUT and exits with $STUB_STATUS.
"""

import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', '..'))
SCRIPT = os.path.join(REPO, 'tools', 'run_tests.expect')

STUB = """#!/bin/bash
python3 -c 'import json, os, sys; open(os.environ["FAKE_RECORD"], "a").write(json.dumps({"tool": sys.argv[1], "args": sys.argv[2:]}) + "\\n")' "$(basename "$0")" "$@"
if [ -n "${STUB_OUTPUT-}" ]; then printf '%s\\n' "$STUB_OUTPUT"; fi
exit "${STUB_STATUS:-0}"
"""

PASSED_SERIAL = "Test Case '-[ModernTests.FooTests testBar]' passed (0.001 seconds)."
PASSED_PARALLEL = "Test case 'FooTests.testBar()' passed on 'Clone 1 of My Mac' (0.001 seconds)"


class RunTestsExpectTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='run-tests-expect-test.')
        self.addCleanup(shutil.rmtree, self.tmp)
        tools = os.path.join(self.tmp, 'root', 'tools')
        os.makedirs(os.path.join(tools, 'swift_migration'))
        self.script = os.path.join(tools, 'run_tests.expect')
        shutil.copy(SCRIPT, self.script)
        bin_dir = os.path.join(self.tmp, 'bin')
        os.makedirs(bin_dir)
        for path in (os.path.join(tools, 'swift_migration', 'sanitizer_tests.sh'),
                     os.path.join(bin_dir, 'xcodebuild')):
            with open(path, 'w') as f:
                f.write(STUB)
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        self.record = os.path.join(self.tmp, 'record.jsonl')
        self.work = os.path.join(self.tmp, 'work')
        os.makedirs(self.work)
        self.env = dict(os.environ)
        self.env['PATH'] = bin_dir + os.pathsep + self.env['PATH']
        self.env['FAKE_RECORD'] = self.record
        self.env.pop('STUB_OUTPUT', None)
        self.env.pop('STUB_STATUS', None)

    def run_script(self, *args, output='', status=0):
        env = dict(self.env)
        env['STUB_OUTPUT'] = output
        env['STUB_STATUS'] = str(status)
        result = subprocess.run(['expect', self.script, *args], cwd=self.work, env=env,
                                capture_output=True, text=True, timeout=60)
        return result

    def calls(self):
        if not os.path.exists(self.record):
            return []
        with open(self.record) as f:
            return [json.loads(line) for line in f]

    # Argument translation.

    def test_nullability_passes_test_names_to_sanitizer_script(self):
        result = self.run_script('-nullability', 'ModernTests/FooTests', 'ModernTests/BarTests/testBaz',
                                 output=PASSED_SERIAL + "\nTest Case '-[ModernTests.BarTests testBaz]' passed (0.001 seconds).\nVerdict: PASS")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls(), [{'tool': 'sanitizer_tests.sh',
                                         'args': ['nullability', 'ModernTests/FooTests',
                                                  'ModernTests/BarTests/testBaz']}])

    def test_nullability_translates_parallel_in_any_position(self):
        self.run_script('ModernTests/FooTests', '-nullability', '-parallel', output=PASSED_PARALLEL)
        self.assertEqual(self.calls(), [{'tool': 'sanitizer_tests.sh',
                                         'args': ['nullability', '--parallel', 'ModernTests/FooTests']}])

    def test_nullability_alone_runs_the_whole_suite(self):
        self.run_script('-nullability', output=PASSED_SERIAL)
        self.assertEqual(self.calls(), [{'tool': 'sanitizer_tests.sh', 'args': ['nullability']}])

    def test_double_dash_spelling_is_accepted(self):
        self.run_script('--nullability', '--parallel', 'ModernTests/FooTests', output=PASSED_PARALLEL)
        self.assertEqual(self.calls(), [{'tool': 'sanitizer_tests.sh',
                                         'args': ['nullability', '--parallel', 'ModernTests/FooTests']}])

    # Exit status and the closing lines.

    def test_failed_verdict_exit_status_is_kept(self):
        result = self.run_script('-nullability', 'ModernTests/FooTests',
                                 output=PASSED_SERIAL + "\n** TEST SUCCEEDED **\nVerdict: FAIL", status=1)
        self.assertEqual(result.returncode, 1)
        self.assertTrue(result.stdout.rstrip().endswith('Verdict: FAIL'), result.stdout)

    def test_failed_tests_exit_status_is_kept(self):
        result = self.run_script('-nullability', 'ModernTests/FooTests',
                                 output="Test Case '-[ModernTests.FooTests testBar]' failed (0.001 seconds).\n"
                                        "** TEST FAILED **\nVerdict: PASS", status=65)
        self.assertEqual(result.returncode, 65)
        tail = result.stdout.rstrip().splitlines()[-2:]
        self.assertEqual(tail, ['Tests: ** TEST FAILED **', 'Verdict: PASS'], result.stdout)

    def test_success_ends_with_test_result_and_verdict(self):
        result = self.run_script('-nullability', 'ModernTests/FooTests',
                                 output=PASSED_SERIAL + "\n** TEST SUCCEEDED **\nsome summary line\nVerdict: PASS\nmore")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        tail = result.stdout.rstrip().splitlines()[-2:]
        self.assertEqual(tail, ['Tests: ** TEST SUCCEEDED **', 'Verdict: PASS'], result.stdout)

    def test_test_result_line_with_color_and_duration_is_recognized(self):
        # xcodebuild prints the result in bold with the run's duration after it.
        result = self.run_script('-nullability', 'ModernTests/FooTests',
                                 output=PASSED_SERIAL + "\n\x1b[1m** TEST SUCCEEDED ** [99.628 sec]\n"
                                        "Verdict: PASS: no report outside the baseline; 0 report(s) accepted by it.")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        tail = result.stdout.rstrip().splitlines()[-2:]
        self.assertEqual(tail, ['Tests: ** TEST SUCCEEDED ** [99.628 sec]',
                                'Verdict: PASS: no report outside the baseline; 0 report(s) accepted by it.'],
                         result.stdout)

    def test_missing_verdict_fails_a_successful_run(self):
        result = self.run_script('-nullability', 'ModernTests/FooTests', output=PASSED_SERIAL)
        self.assertEqual(result.returncode, 1)
        self.assertIn('no verdict', result.stdout + result.stderr)

    def test_name_that_ran_nothing_fails_the_run(self):
        result = self.run_script('-nullability', 'ModernTests/FooTests', 'ModernTests/NoSuchTests',
                                 output=PASSED_SERIAL + "\nVerdict: PASS")
        self.assertEqual(result.returncode, 1)
        self.assertIn('ModernTests/NoSuchTests', result.stdout + result.stderr)

    def test_stall_seconds_are_passed_on(self):
        self.env['RUN_TESTS_STALL_SECONDS'] = '900'
        self.run_script('-nullability', 'ModernTests/FooTests', output=PASSED_SERIAL + "\nVerdict: PASS")
        self.assertEqual(self.calls(), [{'tool': 'sanitizer_tests.sh',
                                         'args': ['nullability', '--stall-seconds', '900',
                                                  'ModernTests/FooTests']}])

    def test_unparsable_result_name_prints_the_notice(self):
        result = self.run_script('-nullability', 'ModernTests/FooTests',
                                 output="Test Case 'some odd name' passed (0.001 seconds).\nVerdict: PASS")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('Could not tell which test names ran', result.stdout + result.stderr)

    def test_failed_parallel_tests_print_the_rerun_hint(self):
        result = self.run_script('-nullability', '-parallel', 'ModernTests/FooTests',
                                 output="Test case 'FooTests.testBar()' failed on 'Clone 1 of My Mac' (0.001 seconds)\n"
                                        "** TEST FAILED **\nVerdict: PASS", status=65)
        self.assertEqual(result.returncode, 65)
        self.assertIn('re-run without -parallel', result.stdout + result.stderr)

    def test_missing_sanitizer_script_gives_one_line_message(self):
        os.remove(os.path.join(self.tmp, 'root', 'tools', 'swift_migration', 'sanitizer_tests.sh'))
        result = self.run_script('-nullability', 'ModernTests/FooTests')
        self.assertEqual(result.returncode, 1)
        self.assertIn('sanitizer_tests.sh', result.stderr)
        self.assertNotIn('while executing', result.stdout + result.stderr)
        self.assertEqual(len(result.stderr.strip().splitlines()), 1, result.stderr)

    def test_term_to_expect_alone_stops_a_quiet_sanitizer_run(self):
        # A stand-in that prints nothing, as sanitizer_tests.sh does while it
        # builds, records its pid, and on TERM writes a marker and exits.
        path = os.path.join(self.tmp, 'root', 'tools', 'swift_migration', 'sanitizer_tests.sh')
        pid_file = os.path.join(self.tmp, 'stub.pid')
        marker = os.path.join(self.tmp, 'stub.terminated')
        with open(path, 'w') as f:
            f.write('#!/bin/bash\n'
                    'echo $$ > "%s.tmp" && mv "%s.tmp" "%s"\n'
                    'trap \'kill "$child" 2>/dev/null; echo TERM > "%s"; exit 130\' TERM\n'
                    'sleep 600 & child=$!\n'
                    'wait "$child"\n' % (pid_file, pid_file, pid_file, marker))
        process = subprocess.Popen(['expect', self.script, '-nullability', 'ModernTests/FooTests'],
                                   cwd=self.work, env=self.env, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.DEVNULL, start_new_session=True)
        try:
            # Wait for the stand-in to start: the pid file appears once it runs.
            watcher = subprocess.run(['/bin/bash', '-c', 'until [ -s "$1" ]; do sleep 0.1; done', '-', pid_file],
                                     timeout=30)
            self.assertEqual(watcher.returncode, 0)
            with open(pid_file) as f:
                stub_pid = int(f.read())
            os.kill(process.pid, 15)
            self.assertNotEqual(process.wait(timeout=30), 0)
            self.assertTrue(os.path.exists(marker), 'the stand-in did not receive TERM')
        finally:
            if process.poll() is None:
                os.killpg(process.pid, 9)
                process.wait()
        try:
            os.kill(stub_pid, 0)
            alive = True
        except ProcessLookupError:
            alive = False
        self.assertFalse(alive, 'the stand-in is still running')

    # Without the flag nothing changes.

    def test_plain_run_does_not_use_sanitizer_script(self):
        result = self.run_script('-parallel', 'ModernTests/FooTests', output=PASSED_PARALLEL)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = self.calls()
        self.assertEqual([c['tool'] for c in calls], ['xcodebuild'])
        args = calls[0]['args']
        self.assertEqual(args[:5], ['test', '-project', 'iTerm2.xcodeproj', '-scheme', 'ModernTests'])
        self.assertIn('-only-testing:ModernTests/FooTests', args)
        self.assertIn('-parallel-testing-enabled', args)
        self.assertNotIn('nullability', ' '.join(args))

    def test_no_arguments_prints_usage_with_the_flag(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 1)
        self.assertIn('-nullability', result.stdout)
        self.assertEqual(self.calls(), [])


if __name__ == '__main__':
    unittest.main()
