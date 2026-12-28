"""Tests for tools/swift_migration/whole_suite.sh: the gate's whole suite,
run as tools/swift_migration/sanitizer_tests.sh nullability.

Run from the repository root:
    python3 -B -m unittest tools/swift_migration/tests/test_whole_suite_sh.py

WHOLE_SUITE_SANITIZER_TESTS names a stand-in for sanitizer_tests.sh that
records its arguments and the directory it ran in, and exits with
$STUB_STATUS. The build queue, the whole-suite lock, the watchdog and the
verdicts belong to sanitizer_tests.sh and are tested with it
(test_sanitizer_tests_sh.py); these tests check that whole_suite.sh asks
for them. Nothing is built or tested: setUp refuses to go on unless the
stand-in is the one whole_suite.sh will run.
"""

import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
SCRIPT = os.path.join(TOOLS, 'whole_suite.sh')
ROOT = os.path.realpath(os.path.dirname(os.path.dirname(TOOLS)))

STUB = '''#!/bin/sh
printf '%s\\n' "$@" > "$STUB_DIR/args"
pwd > "$STUB_DIR/pwd"
printf '%s' "${SWIFT_MIGRATION_RECORD_WHOLE_SUITE-unset}" > "$STUB_DIR/record"
echo "stand-in pid $$"
exit "${STUB_STATUS:-0}"
'''


class WholeSuiteTests(unittest.TestCase):
    def setUp(self):
        # A whole_suite.sh that ignored the stand-in would start a real build and whole suite.
        with open(SCRIPT) as f:
            if 'WHOLE_SUITE_SANITIZER_TESTS' not in f.read():
                self.fail('whole_suite.sh does not read WHOLE_SUITE_SANITIZER_TESTS; refusing to run it')
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='whole_suite_test.'))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.stub = os.path.join(self.tmp, 'sanitizer_tests.sh')
        with open(self.stub, 'w') as f:
            f.write(STUB)
        os.chmod(self.stub, 0o755)
        self.env = dict(os.environ, WHOLE_SUITE_SANITIZER_TESTS=self.stub, STUB_DIR=self.tmp)

    def run_script(self, *args, **env):
        e = dict(self.env)
        e.update(env)
        p = subprocess.run(['bash', SCRIPT] + list(args), env=e, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, universal_newlines=True, timeout=120)
        return p.returncode, p.stdout

    def read(self, name):
        with open(os.path.join(self.tmp, name)) as f:
            return f.read()

    def test_runs_the_nullability_parallel_whole_suite(self):
        # The nullability run fails on a report outside the baseline, as the closing checks do, and shares its
        # build tree with the targeted -nullability runs (the owner, 2026-12-15).
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertEqual(self.read('args'), 'nullability\n--parallel\n')
        self.assertEqual(self.read('pwd').strip(), ROOT)
        self.assertRegex(out, r'(?m)^whole_suite\.sh: pid [0-9]+$')
        # exec keeps the pid, so the pid printed is the one to wait for.
        pid = out.split('whole_suite.sh: pid ')[1].split()[0]
        self.assertIn('stand-in pid %s' % pid, out)

    def test_the_run_takes_the_build_queue(self):
        # sanitizer_tests.sh takes the queue unless told not to, so nothing may tell it not to.
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertNotIn('--no-build-queue', self.read('args'))

    def test_no_build_queue_runs_outside_the_queue(self):
        # The session's starting baseline runs beside the authors' queued builds (orchestration.md section 1,
        # step 4).
        status, out = self.run_script('--no-build-queue')
        self.assertEqual(status, 0, out)
        self.assertEqual(self.read('args'), 'nullability\n--parallel\n--no-build-queue\n')

    def test_the_run_records_its_result_in_the_ledger(self):
        # sanitizer_tests.sh records a nullability whole suite in the closing checks' ledger only when asked, so
        # that a later session may skip its starting baseline on the same code; the gate's whole suite and the
        # baseline both run through this script.
        for args in ((), ('--no-build-queue',), ('--serial',)):
            with self.subTest(args=args):
                status, out = self.run_script(*args, SWIFT_MIGRATION_RECORD_WHOLE_SUITE='')
                self.assertEqual(status, 0, out)
                self.assertEqual(self.read('record'), '1')

    def test_serial_runs_without_parallel(self):
        status, out = self.run_script('--serial')
        self.assertEqual(status, 0, out)
        self.assertEqual(self.read('args'), 'nullability\n')

    def test_no_wait_is_passed_on(self):
        status, out = self.run_script('--no-wait', STUB_STATUS='75')
        self.assertEqual(status, 75, out)
        self.assertEqual(self.read('args'), 'nullability\n--parallel\n--no-wait\n')

    def test_the_status_passes_through(self):
        for code in ('65', '1', '124'):
            with self.subTest(code=code):
                status, out = self.run_script(STUB_STATUS=code)
                self.assertEqual(status, int(code), out)

    def test_test_names_are_refused(self):
        status, out = self.run_script('ModernTests/FooTests')
        self.assertEqual(status, 2, out)
        self.assertIn('takes no test names', out)
        self.assertIn('run_tests.expect -nullability', out)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, 'args')))

    def test_a_wrong_argument_fails_before_anything_runs(self):
        status, out = self.run_script('--serial', '--parallel')
        self.assertEqual(status, 2, out)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, 'args')))

    def test_help_runs_nothing(self):
        status, out = self.run_script('--help')
        self.assertEqual(status, 0, out)
        self.assertIn('sanitizer_tests.sh nullability --parallel', out)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, 'args')))


if __name__ == '__main__':
    unittest.main()
