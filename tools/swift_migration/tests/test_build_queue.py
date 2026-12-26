"""Tests for tools/swift_migration/build_queue.py, the one-at-a-time queue
for builds and test runs.

Run from the repository root:
    python3 -B -m unittest tools/swift_migration/tests/test_build_queue.py

The lock is a file in the test's temporary directory
(SWIFT_MIGRATION_BUILD_QUEUE_LOCK), never a real checkout's, except in the
tests of where the lock lives, which build throwaway repositories in a
temporary directory with the owner's git configuration ignored. The
commands run are small shell scripts that record what they saw; nothing is
built or tested. No test depends on timing: a command that must keep the
lock waits for a file the test creates, and a dead holder is a process
that has been killed and waited for.
"""

import fcntl
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
SCRIPT = os.path.join(TOOLS, 'build_queue.py')
if TOOLS not in sys.path:
    sys.path.insert(0, TOOLS)

import build_queue  # noqa: E402

# Sets its TERM trap first, so that a test that sees the started file can
# rely on the trap; records its arguments and the queue variables it was
# given; then, with STUB_HOLD set, waits for $STUB_DIR/release, or for
# $STUB_DIR to be removed, so that a command orphaned by a killed queue
# process ends with the test; prints a line and exits with $STUB_STATUS.
# With STUB_IGNORE_TERM set, the trap records SIGTERM and carries on.
STUB = '''#!/bin/sh
trap 'touch "$STUB_DIR/terminated.$STUB_NAME"; [ -n "${STUB_IGNORE_TERM:-}" ] || exit 143' TERM
printf '%s\\n' "$@" >> "$STUB_DIR/args.$STUB_NAME"
printf '%s' "${SWIFT_MIGRATION_BUILD_QUEUE_HELD:-}" > "$STUB_DIR/held.$STUB_NAME"
printf '%s' "${SWIFT_MIGRATION_BUILD_QUEUE_SHARED:-}" > "$STUB_DIR/shared.$STUB_NAME"
touch "$STUB_DIR/started.$STUB_NAME"
if [ -n "${STUB_HOLD:-}" ]; then
  while [ ! -e "$STUB_DIR/release" ] && [ -d "$STUB_DIR" ]; do sleep 0.05; done
fi
echo "stub $STUB_NAME done"
exit "${STUB_STATUS:-0}"
'''

GIT_ENV = {'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1',
           'GIT_AUTHOR_NAME': 'Test', 'GIT_AUTHOR_EMAIL': 'test@example.invalid',
           'GIT_COMMITTER_NAME': 'Test', 'GIT_COMMITTER_EMAIL': 'test@example.invalid'}


def read_or_none(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return None


def wait_for(predicate, seconds=60):
    end = time.monotonic() + seconds
    while not predicate():
        if time.monotonic() > end:
            return False
        time.sleep(0.05)
    return True


class BuildQueueTests(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='build_queue_test.'))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.stub = os.path.join(self.tmp, 'stub.sh')
        with open(self.stub, 'w') as f:
            f.write(STUB)
        os.chmod(self.stub, 0o755)
        self.lock = os.path.join(self.tmp, 'lanes', 'build-queue.lock')
        self.env = dict(os.environ)
        self.env.pop(build_queue.HELD_ENV, None)
        # By day unless a test says otherwise, and never inside a shared job.
        self.env.pop(build_queue.NIGHTLY_ENV, None)
        self.env.pop(build_queue.SHARED_ENV, None)
        self.env.update({build_queue.LOCK_ENV: self.lock, 'STUB_DIR': self.tmp,
                         'STUB_NAME': 'one'})
        self.procs = []
        self.addCleanup(self.stop_all)

    def stop_all(self):
        open(os.path.join(self.tmp, 'release'), 'w').close()
        for p in self.procs:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=60)
                except subprocess.TimeoutExpired:
                    p.kill()
                    p.wait()

    def path(self, name):
        return os.path.join(self.tmp, name)

    def read(self, name):
        with open(self.path(name)) as f:
            return f.read()

    def run_queue(self, *args, **env):
        """Runs the script to its end; _cwd, if given, is the directory it
        runs in, and the other keywords are added to its environment."""
        cwd = env.pop('_cwd', None)
        e = dict(self.env)
        e.update(env)
        p = subprocess.run([sys.executable, '-B', SCRIPT] + list(args), env=e, cwd=cwd,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           universal_newlines=True, timeout=120)
        return p.returncode, p.stdout

    def start_queue(self, out_name, *args, **env):
        cwd = env.pop('_cwd', None)
        e = dict(self.env)
        e.update(env)
        out = open(self.path(out_name), 'w')
        self.addCleanup(out.close)
        p = subprocess.Popen([sys.executable, '-B', SCRIPT] + list(args), env=e, cwd=cwd,
                             stdout=out, stderr=subprocess.STDOUT)
        self.procs.append(p)
        return p

    def start_holder(self):
        """A queue run whose command keeps the lock until the release file
        exists; returns once the command has started."""
        p = self.start_queue('holder.out', '--label', 'the first build', '--', self.stub,
                             STUB_HOLD='1', STUB_NAME='holder')
        self.assertTrue(wait_for(lambda: os.path.exists(self.path('started.holder'))),
                        self.read('holder.out'))
        return p

    def test_runs_the_command_under_the_lock_and_passes_its_status(self):
        status, out = self.run_queue('--', self.stub, '-parallel', 'ModernTests/FooTests',
                                     STUB_STATUS='65')
        self.assertEqual(status, 65, out)
        self.assertEqual(self.read('args.one'), '-parallel\nModernTests/FooTests\n')
        self.assertTrue(self.read('held.one').endswith(':' + self.lock), out)
        self.assertRegex(out, r'(?m)^build_queue: pid [0-9]+$')
        # Released afterwards, with the holder's record emptied.
        self.assertEqual(self.run_queue('status')[0], 1)
        self.assertEqual(self.read(os.path.join('lanes', 'build-queue.lock')), '')

    def test_options_of_the_command_after_the_separator_are_its_own(self):
        status, out = self.run_queue('--label', 'x', '--', self.stub, '--poll', '--label')
        self.assertEqual(status, 0, out)
        self.assertEqual(self.read('args.one'), '--poll\n--label\n')

    def test_no_command_is_a_usage_error(self):
        status, out = self.run_queue('--')
        self.assertEqual(status, build_queue.EXIT_USAGE, out)
        self.assertIn('no command given', out)

    def test_a_second_run_waits_naming_the_holder_and_runs_after_it(self):
        first = self.start_holder()
        second = self.start_queue('second.out', '--poll', '0.1', '--', self.stub, STUB_NAME='two')
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.read('second.out')))
        self.assertIn('the first build', self.read('second.out'))
        self.assertIn('(running)', self.read('second.out'))
        self.assertFalse(os.path.exists(self.path('started.two')))
        status, out = self.run_queue('status')
        self.assertEqual(status, 0, out)
        self.assertIn('held by pid %d' % first.pid, out)
        open(self.path('release'), 'w').close()
        self.assertEqual(first.wait(timeout=60), 0)
        self.assertEqual(second.wait(timeout=60), 0, self.read('second.out'))
        self.assertTrue(os.path.exists(self.path('started.two')))
        self.assertIn('got the build queue after', self.read('second.out'))

    def start_job(self, *args, **env):
        status, out = self.run_queue('start', '--poll', '0.1', *args, **env)
        self.assertEqual(status, 0, out)
        match = re.search(r'(?m)^build_queue: job (\S+) started \(log: (.*)\)$', out)
        self.assertIsNotNone(match, out)
        # A job still waiting when a test fails would otherwise outlive the
        # test: once it takes the queue it makes the lock's directory, and
        # so the stub's directory, again, and its stub then never ends.
        # Cleanups run last first, so this runs before the directory goes.
        self.addCleanup(self.run_queue, 'stop', match.group(1))
        return match.group(1), match.group(2)

    def test_start_returns_at_once_and_wait_gives_the_commands_status(self):
        # The command keeps running until the release file exists, so a
        # start that waited for it would not return (the run's timeout).
        job, log = self.start_job('--', self.stub, 'an argument', STUB_HOLD='1', STUB_STATUS='65')
        self.assertTrue(log.startswith(os.path.join(self.tmp, 'lanes', 'build-queue-jobs', job)))
        self.assertTrue(wait_for(lambda: os.path.exists(self.path('started.one'))))
        status, out = self.run_queue('wait', job, '--seconds', '0')
        self.assertEqual(status, build_queue.EXIT_STILL_RUNNING, out)
        self.assertIn('is still running after 0 seconds (running the command); run the same wait again',
                      out)
        open(self.path('release'), 'w').close()
        status, out = self.run_queue('wait', job)
        self.assertEqual(status, 65, out)
        self.assertIn('stub one done', out)
        self.assertIn('build_queue: job %s finished with exit status 65' % job, out)
        self.assertEqual(self.read('args.one'), 'an argument\n')
        self.assertTrue(self.read('held.one').endswith(':' + self.lock))

    def test_a_job_waits_for_the_queue_and_wait_says_so(self):
        self.start_holder()
        job, _log = self.start_job('--', self.stub, STUB_NAME='two')
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.run_queue(
            'wait', job, '--seconds', '0')[1]))
        self.assertFalse(os.path.exists(self.path('started.two')))
        open(self.path('release'), 'w').close()
        status, out = self.run_queue('wait', job)
        self.assertEqual(status, 0, out)
        self.assertTrue(os.path.exists(self.path('started.two')))

    def test_wait_reports_a_job_that_was_killed(self):
        job, _log = self.start_job('--', self.stub, STUB_HOLD='1')
        self.assertTrue(wait_for(lambda: os.path.exists(self.path('started.one'))))
        pid = int(self.read(os.path.join('lanes', 'build-queue-jobs', job, 'pid')).split()[0])
        os.kill(pid, signal.SIGKILL)
        status, out = self.run_queue('wait', job)
        self.assertEqual(status, 1, out)
        self.assertIn('ended without recording an exit status', out)

    def test_a_command_that_cannot_start_is_reported_as_such(self):
        job, _log = self.start_job('--', os.path.join(self.tmp, 'no-such-command'))
        status, out = self.run_queue('wait', job)
        self.assertEqual(status, 127, out)
        self.assertIn('could not start the command', out)
        self.assertNotIn('killed', out)
        status, out = self.run_queue('--', self.lock + '.not-a-program-dir')
        self.assertEqual(status, 127, out)
        not_executable = os.path.join(self.tmp, 'plain.txt')
        open(not_executable, 'w').close()
        status, out = self.run_queue('--', not_executable)
        self.assertEqual(status, 126, out)

    def test_still_running_is_a_status_no_tool_uses(self):
        self.assertEqual(build_queue.EXIT_STILL_RUNNING, 86)

    def test_stop_ends_a_running_job_and_wait_reports_it_stopped(self):
        job, _log = self.start_job('--', self.stub, STUB_HOLD='1')
        self.assertTrue(wait_for(lambda: os.path.exists(self.path('started.one'))))
        status, out = self.run_queue('stop', job)
        self.assertEqual(status, 0, out)
        self.assertIn('job %s stopped' % job, out)
        # The command got SIGTERM through the job and ran its own cleanup.
        self.assertTrue(os.path.exists(self.path('terminated.one')))
        status, out = self.run_queue('wait', job)
        self.assertEqual(status, 128 + signal.SIGTERM, out)
        self.assertIn('was stopped with build_queue.py stop', out)
        self.assertEqual(self.run_queue('status')[0], 1)

    def test_stop_ends_a_job_still_waiting_for_the_queue_without_running_it(self):
        self.start_holder()
        job, _log = self.start_job('--', self.stub, STUB_NAME='two')
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.run_queue(
            'wait', job, '--seconds', '0')[1]))
        status, out = self.run_queue('stop', job)
        self.assertEqual(status, 0, out)
        status, out = self.run_queue('wait', job)
        self.assertNotEqual(status, 0, out)
        self.assertIn('was stopped with build_queue.py stop', out)
        self.assertFalse(os.path.exists(self.path('started.two')))

    def test_stop_kills_a_command_that_ignores_sigterm_after_the_grace(self):
        job, _log = self.start_job('--', self.stub, STUB_HOLD='1', STUB_IGNORE_TERM='1',
                                   SWIFT_MIGRATION_BUILD_QUEUE_GRACE='1')
        self.assertTrue(wait_for(lambda: os.path.exists(self.path('started.one'))))
        status, out = self.run_queue('stop', job, SWIFT_MIGRATION_BUILD_QUEUE_GRACE='1')
        self.assertEqual(status, 0, out)
        self.assertTrue(os.path.exists(self.path('terminated.one')))
        status, out = self.run_queue('wait', job)
        self.assertNotEqual(status, 0, out)
        self.assertIn('stopped with build_queue.py stop', out)
        # The whole process group went, the command included.
        self.assertEqual(subprocess.run(['pgrep', '-f', self.stub], stdout=subprocess.DEVNULL).returncode, 1)

    def test_repeated_signals_to_a_queued_job_still_record_its_status(self):
        # Two stops of one job send its runner two SIGTERMs. However they
        # fall, the runner must stop waiting, record a status and leave no
        # half-written file. The test sends SIGTERM until the runner is
        # gone, so the second and later signals arrive at every point of
        # its way out, whatever the machine's speed.
        self.start_holder()
        job, _log = self.start_job('--', self.stub, STUB_NAME='two')
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.run_queue(
            'wait', job, '--seconds', '0')[1]))
        job_dir = os.path.join(self.tmp, 'lanes', 'build-queue-jobs', job)
        runner = int(self.read(os.path.join(job_dir, 'pid')).split()[0])
        while True:
            try:
                os.kill(runner, signal.SIGTERM)
            except ProcessLookupError:
                break
        status, out = self.run_queue('wait', job)
        self.assertEqual(status, 128 + signal.SIGTERM, out)
        self.assertNotIn('Traceback', out)
        self.assertEqual(sorted(n for n in os.listdir(job_dir) if n.endswith('.tmp')), [])
        self.assertFalse(os.path.exists(self.path('started.two')))

    def test_a_grace_that_is_not_a_number_falls_back_with_a_warning(self):
        status, out = self.run_queue('status', SWIFT_MIGRATION_BUILD_QUEUE_GRACE='30s')
        self.assertEqual(status, 1, out)
        self.assertIn("SWIFT_MIGRATION_BUILD_QUEUE_GRACE='30s' is not a whole number", out)
        self.assertNotIn('Traceback', out)

    def test_stop_of_a_finished_job_says_so(self):
        job, _log = self.start_job('--', self.stub)
        self.assertEqual(self.run_queue('wait', job)[0], 0)
        status, out = self.run_queue('stop', job)
        self.assertEqual(status, 0, out)
        self.assertIn('has already ended', out)

    def test_wait_returns_before_a_subagent_s_bash_tool_moves_it_to_the_background(self):
        # On the run of 2026-12-16 every subagent's foreground command was
        # moved to the background after 180 seconds, whatever its Bash
        # timeout (119 times), so a 540 second wait never returned in the
        # foreground: authors ended their turns to wait, were made to hand
        # back, and stopped the jobs they had queued.
        seen = []
        original = build_queue.wait
        build_queue.wait = lambda job, seconds: seen.append(seconds) or 0
        try:
            self.assertEqual(build_queue.main(['wait', 'some-job']), 0)
        finally:
            build_queue.wait = original
        self.assertEqual(seen, [build_queue.WAIT_SECONDS])
        self.assertLess(build_queue.WAIT_SECONDS, 180)
        self.assertGreaterEqual(build_queue.WAIT_SECONDS, 120)

    def test_wait_for_an_unknown_job_is_a_usage_error(self):
        status, out = self.run_queue('wait', 'no-such-job')
        self.assertEqual(status, build_queue.EXIT_USAGE, out)
        self.assertIn('no such job', out)

    def test_a_holder_killed_with_sigkill_holds_nothing(self):
        first = self.start_holder()
        first.kill()
        first.wait(timeout=60)
        # Its command, orphaned, is still running; the lock is free anyway.
        status, out = self.run_queue('--poll', '0.1', '--', self.stub, STUB_NAME='two')
        self.assertEqual(status, 0, out)
        self.assertNotIn('waiting for the build queue', out)

    def test_terminating_the_queue_stops_the_command_and_frees_the_lock(self):
        first = self.start_holder()
        first.terminate()
        self.assertEqual(first.wait(timeout=60), 128 + signal.SIGTERM)
        self.assertTrue(os.path.exists(self.path('terminated.holder')))
        self.assertEqual(self.run_queue('status')[0], 1)

    def test_a_queue_run_inside_the_command_does_not_wait_for_itself(self):
        inner = '%s -B %s --poll 0.1 -- %s' % (sys.executable, SCRIPT, self.stub)
        status, out = self.run_queue('--', '/bin/sh', '-c', inner, STUB_NAME='inner')
        self.assertEqual(status, 0, out)
        self.assertIn('already held for this run', out)
        self.assertTrue(os.path.exists(self.path('started.inner')))

    def test_status_of_a_queue_never_used_is_free(self):
        status, out = self.run_queue('status')
        self.assertEqual(status, 1, out)
        self.assertIn('free', out)

    # --- The line: first come, first served ---------------------------------

    def hold_lock_here(self):
        """Holds the queue's lock in this process, as an old copy of the
        script or any other holder would; returns a function that releases
        it."""
        os.makedirs(os.path.dirname(self.lock), exist_ok=True)
        fd = os.open(self.lock, os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        released = []

        def release():
            if not released:
                released.append(True)
                fcntl.flock(fd, fcntl.LOCK_UN)
                os.close(fd)
        self.addCleanup(release)
        return release

    def tickets(self):
        directory = os.path.join(self.tmp, 'lanes', 'build-queue-tickets')
        if not os.path.isdir(directory):
            return []
        return sorted(n for n in os.listdir(directory) if re.match(r'^[0-9]+-[0-9]+$', n))

    def waiting(self, out_name):
        return wait_for(lambda: 'waiting for the build queue' in self.read(out_name))

    # Appends the waiter's name to the order file and ends.
    RECORD_ORDER = ['/bin/sh', '-c', 'echo "$STUB_NAME" >> "$STUB_DIR/order"']

    def order(self):
        return (read_or_none(self.path('order')) or '').split()

    def test_waiters_get_the_queue_in_the_order_they_arrived(self):
        # The first waiter is a job asked to poll once an hour, which the
        # queue caps at once a second; the two after it try every 0.05
        # seconds. Whoever tries first after the release would therefore
        # almost never be the first waiter, so a queue that is not first
        # come, first served fails here nearly every time.
        release = self.hold_lock_here()
        status, out = self.run_queue('start', '--poll', '3600', '--', *self.RECORD_ORDER)
        self.assertEqual(status, 0, out)
        job = re.search(r'(?m)^build_queue: job (\S+) started \(log: (.*)\)$', out)
        self.addCleanup(self.run_queue, 'stop', job.group(1))
        log = job.group(2)
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in (read_or_none(log) or '')))
        self.start_queue('two.out', '--poll', '0.05', '--', *self.RECORD_ORDER, STUB_NAME='two')
        self.assertTrue(self.waiting('two.out'))
        self.start_queue('three.out', '--poll', '0.05', '--', *self.RECORD_ORDER, STUB_NAME='three')
        self.assertTrue(self.waiting('three.out'))
        release()
        self.assertTrue(wait_for(lambda: self.order()), 'nobody got the queue')
        self.assertEqual(self.order()[0], 'one')
        self.assertTrue(wait_for(lambda: len(self.order()) == 3), self.order())
        self.assertEqual(self.order(), ['one', 'two', 'three'])
        self.assertEqual(self.tickets(), [])

    def test_a_waiter_killed_at_the_head_of_the_line_does_not_block_the_next(self):
        release = self.hold_lock_here()
        first = self.start_queue('one.out', '--poll', '0.05', '--', *self.RECORD_ORDER)
        self.assertTrue(self.waiting('one.out'))
        second = self.start_queue('two.out', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                  STUB_NAME='two')
        self.assertTrue(self.waiting('two.out'))
        self.assertEqual(len(self.tickets()), 2)
        first.kill()
        first.wait(timeout=60)
        release()
        self.assertEqual(second.wait(timeout=60), 0, self.read('two.out'))
        self.assertEqual(self.order(), ['two'])
        # The dead waiter's ticket was swept away by the one behind it.
        self.assertEqual(self.tickets(), [])

    def test_a_suspended_waiter_at_the_head_does_not_stall_the_line(self):
        # A waiter suspended by SIGSTOP or Ctrl-Z stops refreshing its
        # ticket. Instead of waiting the real staleness margin, the test
        # sets the suspended waiter's ticket an hour into the past.
        self.check_a_suspended_head_is_skipped(-3600)

    def test_a_suspended_head_whose_ticket_is_in_the_future_does_not_stall_the_line(self):
        # When the wall clock steps back, a suspended waiter's ticket has a
        # modification time in the future. Its age is then negative, and
        # the ticket must still count as stale rather than look fresh for
        # as long as the step.
        self.check_a_suspended_head_is_skipped(3600)

    def check_a_suspended_head_is_skipped(self, offset):
        """Suspends the head waiter, moves its ticket's modification time
        by offset seconds from now, and checks that the waiter behind it
        gets the queue, and that the head runs once it is resumed."""
        release = self.hold_lock_here()
        first = self.start_queue('one.out', '--poll', '0.05', '--', *self.RECORD_ORDER)
        self.assertTrue(self.waiting('one.out'))
        second = self.start_queue('two.out', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                  STUB_NAME='two')
        self.assertTrue(self.waiting('two.out'))
        first_ticket = self.tickets()[0]
        self.assertTrue(first_ticket.endswith('-%d' % first.pid), self.tickets())
        os.kill(first.pid, signal.SIGSTOP)
        self.addCleanup(lambda: first.poll() is None and os.kill(first.pid, signal.SIGCONT))
        # The kernel's process status 4 is SSTOP: the waiter is suspended
        # and can no longer refresh its ticket after the change below.
        self.assertTrue(wait_for(lambda: build_queue.dr.proc_info(first.pid).status == 4))
        moved = time.time() + offset
        os.utime(os.path.join(self.tmp, 'lanes', 'build-queue-tickets', first_ticket),
                 (moved, moved))
        release()
        self.assertTrue(wait_for(lambda: second.poll() is not None),
                        'the suspended head held the line: ' + self.read('two.out'))
        self.assertEqual(second.returncode, 0, self.read('two.out'))
        self.assertEqual(self.order(), ['two'])
        # Resumed, the first waiter refreshes its ticket and runs too.
        os.kill(first.pid, signal.SIGCONT)
        self.assertEqual(first.wait(timeout=60), 0, self.read('one.out'))
        self.assertEqual(self.order(), ['two', 'one'])
        self.assertEqual(self.tickets(), [])

    def test_a_waiter_that_becomes_the_head_does_not_sleep_out_its_poll(self):
        # Both waiters were told to poll once an hour; the second becomes
        # the head when the first gets the queue, and must take the queue
        # soon after the first's short command ends.
        release = self.hold_lock_here()
        first = self.start_queue('one.out', '--poll', '3600', '--', *self.RECORD_ORDER)
        self.assertTrue(self.waiting('one.out'))
        second = self.start_queue('two.out', '--poll', '3600', '--', *self.RECORD_ORDER,
                                  STUB_NAME='two')
        self.assertTrue(self.waiting('two.out'))
        release()
        self.assertEqual(first.wait(timeout=60), 0, self.read('one.out'))
        self.assertEqual(second.wait(timeout=60), 0, self.read('two.out'))
        self.assertEqual(self.order(), ['one', 'two'])

    def test_a_waiter_refreshes_its_ticket_and_so_keeps_its_place(self):
        # The first waiter's ticket is set an hour into the past, which
        # would make it look suspended. A waiter that is running refreshes
        # its own ticket at least once a second, so the ticket becomes
        # recent again and the first waiter still goes first. The first
        # waiter tries for the queue at most once a second and the second
        # every 0.05 seconds, so if the first were skipped as suspended,
        # the second would get the queue first.
        release = self.hold_lock_here()
        first = self.start_queue('one.out', '--poll', '3600', '--', *self.RECORD_ORDER)
        self.assertTrue(self.waiting('one.out'))
        second = self.start_queue('two.out', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                  STUB_NAME='two')
        self.assertTrue(self.waiting('two.out'))
        first_ticket = os.path.join(self.tmp, 'lanes', 'build-queue-tickets', self.tickets()[0])
        self.assertTrue(first_ticket.endswith('-%d' % first.pid), self.tickets())
        an_hour_ago = time.time() - 3600
        os.utime(first_ticket, (an_hour_ago, an_hour_ago))
        self.assertTrue(wait_for(lambda: os.stat(first_ticket).st_mtime > an_hour_ago + 1800),
                        'the first waiter never refreshed its ticket')
        release()
        self.assertEqual(first.wait(timeout=60), 0, self.read('one.out'))
        self.assertEqual(second.wait(timeout=60), 0, self.read('two.out'))
        self.assertEqual(self.order(), ['one', 'two'])

    def test_a_leftover_temporary_ticket_of_a_dead_writer_is_removed(self):
        directory = os.path.join(self.tmp, 'lanes', build_queue.TICKETS_NAME)
        os.makedirs(directory)
        dead = subprocess.Popen(['/usr/bin/true'])
        dead.wait()
        leftover = os.path.join(directory, '%012d-%d.%d.tmp' % (1, dead.pid, dead.pid))
        open(leftover, 'w').close()
        status, out = self.run_queue('--poll', '0.05', '--', *self.RECORD_ORDER)
        self.assertEqual(status, 0, out)
        self.assertFalse(os.path.exists(leftover))

    def test_a_stopped_job_leaves_no_ticket(self):
        self.hold_lock_here()
        job, _log = self.start_job('--', self.stub, STUB_NAME='two')
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.run_queue(
            'wait', job, '--seconds', '0')[1]))
        self.assertEqual(len(self.tickets()), 1)
        status, out = self.run_queue('stop', job)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.tickets(), [])

    def test_a_ticket_whose_pid_now_belongs_to_another_process_holds_nothing(self):
        # The ticket names this test's own pid, which is alive but is not
        # the process that took the ticket: its start time differs.
        directory = os.path.join(self.tmp, 'lanes', build_queue.TICKETS_NAME)
        os.makedirs(directory)
        name = '%012d-%d' % (1, os.getpid())
        with open(os.path.join(directory, name), 'w') as f:
            f.write(json.dumps({'pid': os.getpid(), 'start': 1, 'arrived': time.time(),
                                'label': 'gone', 'command': ['x']}))
        waiter = self.start_queue('two.out', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                  STUB_NAME='two')
        self.assertEqual(waiter.wait(timeout=60), 0, self.read('two.out'))
        self.assertEqual(self.order(), ['two'])
        self.assertEqual(self.tickets(), [])

    def test_status_lists_the_waiters_in_order(self):
        first = self.start_holder()
        self.start_queue('one.out', '--poll', '0.05', '--label', 'the second build', '--',
                         self.stub, STUB_NAME='two')
        self.assertTrue(self.waiting('one.out'))
        self.start_queue('two.out', '--poll', '0.05', '--', self.stub, 'an argument',
                         STUB_NAME='three')
        self.assertTrue(self.waiting('two.out'))
        status, out = self.run_queue('status')
        self.assertEqual(status, 0, out)
        self.assertIn('held by pid %d' % first.pid, out)
        waiters = [line for line in out.splitlines() if line.startswith('waiting ')]
        self.assertEqual(len(waiters), 2, out)
        self.assertRegex(waiters[0], r'^waiting 1: pid [0-9]+ for [0-9]+m[0-9]{2}s: the second build$')
        self.assertRegex(waiters[1], r'^waiting 2: pid [0-9]+ for [0-9]+m[0-9]{2}s: %s an argument$'
                         % re.escape(self.stub))

    # --- Shared jobs ---------------------------------------------------------

    def lane(self, name):
        """A directory outside any git repository, standing for a lane: a
        job started in it belongs to that directory's checkout."""
        directory = os.path.join(self.tmp, 'lane-' + name)
        os.makedirs(directory, exist_ok=True)
        return directory

    def start_shared_holder(self, name, lane=None):
        """A shared job, started in its own lane unless lane is given, whose
        command keeps its place until the release file exists; returns its
        id once the command has started."""
        job, _log = self.start_job('--shared', '--', self.stub, STUB_HOLD='1', STUB_NAME=name,
                                   _cwd=self.lane(lane or name))
        self.assertTrue(wait_for(lambda: os.path.exists(self.path('started.' + name))),
                        self.run_queue('wait', job, '--seconds', '0')[1])
        return job

    def by_night(self):
        self.env[build_queue.NIGHTLY_ENV] = '1'

    def test_two_shared_jobs_run_together_at_night(self):
        self.by_night()
        first = self.start_shared_holder('a')
        # The second starts while the first still runs.
        second = self.start_shared_holder('b')
        self.assertEqual(self.read('shared.a'), '1')
        self.assertTrue(self.read('held.b').endswith(':' + self.lock))
        status, out = self.run_queue('status')
        self.assertEqual(status, 0, out)
        for job in (first, second):
            runner = int(self.read(os.path.join('lanes', 'build-queue-jobs', job, 'pid')).split()[0])
            self.assertIn('held (shared) by pid %d' % runner, out)
        self.assertIn('shared jobs run 2 at a time (by night', out)
        open(self.path('release'), 'w').close()
        self.assertEqual(self.run_queue('wait', first)[0], 0)
        self.assertEqual(self.run_queue('wait', second)[0], 0)
        self.assertEqual(self.run_queue('status')[0], 1)

    def test_a_third_shared_job_waits_at_the_limit_of_two(self):
        self.by_night()
        self.start_shared_holder('a')
        self.start_shared_holder('b')
        third = self.start_queue('c.out', '--shared', '--poll', '0.05', '--', self.stub,
                                 STUB_NAME='c', _cwd=self.lane('c'))
        self.assertTrue(self.waiting('c.out'))
        self.assertIn('(shared)', self.read('c.out'))
        self.assertFalse(os.path.exists(self.path('started.c')))
        out = self.run_queue('status')[1]
        self.assertRegex(out, r'(?m)^waiting 1: pid %d for [0-9]+m[0-9]{2}s \(shared\): ' % third.pid)
        open(self.path('release'), 'w').close()
        self.assertEqual(third.wait(timeout=60), 0, self.read('c.out'))
        self.assertTrue(os.path.exists(self.path('started.c')))

    def test_an_exclusive_job_waits_for_the_shared_ones(self):
        self.by_night()
        self.start_shared_holder('a')
        self.start_shared_holder('b')
        exclusive = self.start_queue('e.out', '--poll', '0.05', '--', self.stub, STUB_NAME='e',
                                     _cwd=self.lane('e'))
        self.assertTrue(self.waiting('e.out'))
        self.assertIn('(shared)', self.read('e.out'))
        self.assertFalse(os.path.exists(self.path('started.e')))
        open(self.path('release'), 'w').close()
        self.assertEqual(exclusive.wait(timeout=60), 0, self.read('e.out'))
        self.assertTrue(os.path.exists(self.path('started.e')))

    def test_a_shared_job_does_not_pass_a_waiting_exclusive_one(self):
        # One shared job runs, so a second shared place is free. An
        # exclusive job waits for the running one; a shared job that comes
        # after it must wait behind it, although it could run at once. A
        # queue that let it pass would run it before the release, so it
        # would come first in the order file every time.
        self.by_night()
        self.start_shared_holder('a')
        exclusive = self.start_queue('e.out', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                     STUB_NAME='e', _cwd=self.lane('e'))
        self.assertTrue(self.waiting('e.out'))
        shared = self.start_queue('s.out', '--shared', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                  STUB_NAME='s', _cwd=self.lane('s'))
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.read('s.out')
                                 or 's' in self.order()))
        open(self.path('release'), 'w').close()
        self.assertEqual(exclusive.wait(timeout=60), 0, self.read('e.out'))
        self.assertEqual(shared.wait(timeout=60), 0, self.read('s.out'))
        self.assertEqual(self.order(), ['e', 's'])

    def test_start_is_exclusive_by_default(self):
        # At night, with one shared job running and a shared place free, a
        # job started without --shared still waits, and its command is not
        # told that it is shared even when the caller's environment says so.
        self.by_night()
        self.start_shared_holder('a')
        job, _log = self.start_job('--', self.stub, STUB_NAME='two', _cwd=self.lane('two'),
                                   **{build_queue.SHARED_ENV: '1'})
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.run_queue(
            'wait', job, '--seconds', '0')[1]))
        self.assertFalse(os.path.exists(self.path('started.two')))
        open(self.path('release'), 'w').close()
        status, out = self.run_queue('wait', job)
        self.assertEqual(status, 0, out)
        self.assertEqual(self.read('shared.two'), '')

    def test_by_day_shared_jobs_run_one_at_a_time(self):
        self.start_shared_holder('a')
        second = self.start_queue('b.out', '--shared', '--poll', '0.05', '--', self.stub,
                                  STUB_NAME='b', _cwd=self.lane('b'))
        self.assertTrue(self.waiting('b.out'))
        self.assertFalse(os.path.exists(self.path('started.b')))
        self.assertIn('shared jobs run 1 at a time (by day)', self.run_queue('status')[1])
        open(self.path('release'), 'w').close()
        self.assertEqual(second.wait(timeout=60), 0, self.read('b.out'))
        self.assertTrue(os.path.exists(self.path('started.b')))

    def test_two_shared_jobs_of_one_checkout_do_not_run_together(self):
        # They would build into the same products.
        self.by_night()
        self.start_shared_holder('a')
        second = self.start_queue('b.out', '--shared', '--poll', '0.05', '--', self.stub,
                                  STUB_NAME='b', _cwd=self.lane('a'))
        self.assertTrue(self.waiting('b.out'))
        self.assertIn('another shared job of the same checkout', self.read('b.out'))
        self.assertFalse(os.path.exists(self.path('started.b')))
        open(self.path('release'), 'w').close()
        self.assertEqual(second.wait(timeout=60), 0, self.read('b.out'))
        self.assertTrue(os.path.exists(self.path('started.b')))

    def test_another_lanes_shared_job_passes_one_waiting_for_its_own_lane(self):
        # Lane a builds; its test run, queued at once, waits for that build.
        # A build of lane c, queued after it, takes the free second place
        # instead of waiting behind a job that cannot run yet. A queue that
        # kept it in line would start it only after the release, so it
        # would come after lane a's test run in the order file every time.
        self.by_night()
        self.start_shared_holder('a')
        same_lane = self.start_queue('b.out', '--shared', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                     STUB_NAME='b', _cwd=self.lane('a'))
        self.assertTrue(self.waiting('b.out'))
        other_lane = self.start_queue('c.out', '--shared', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                      STUB_NAME='c', _cwd=self.lane('c'))
        self.assertTrue(wait_for(lambda: 'c' in self.order() or 'b' in self.order()))
        open(self.path('release'), 'w').close()
        self.assertEqual(same_lane.wait(timeout=60), 0, self.read('b.out'))
        self.assertEqual(other_lane.wait(timeout=60), 0, self.read('c.out'))
        self.assertEqual(self.order(), ['c', 'b'])

    def test_a_shared_job_does_not_pass_an_exclusive_one_behind_a_lane_blocked_job(self):
        # Lane a builds and its test run waits for it; an exclusive job
        # queues next, then a build of lane c. Lane c's build may pass lane
        # a's test run but not the exclusive job, which would otherwise
        # wait for as long as shared jobs keep arriving. After the release
        # the line runs in order: lane a's test run, the exclusive job,
        # then lane c. A queue that let lane c pass the exclusive job would
        # run it before the release, so it would come first.
        self.by_night()
        self.start_shared_holder('a')
        same_lane = self.start_queue('b.out', '--shared', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                     STUB_NAME='b', _cwd=self.lane('a'))
        self.assertTrue(self.waiting('b.out'))
        exclusive = self.start_queue('e.out', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                     STUB_NAME='e', _cwd=self.lane('e'))
        self.assertTrue(self.waiting('e.out'))
        other_lane = self.start_queue('c.out', '--shared', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                      STUB_NAME='c', _cwd=self.lane('c'))
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.read('c.out')
                                 or 'c' in self.order()))
        open(self.path('release'), 'w').close()
        for p, out in ((same_lane, 'b.out'), (exclusive, 'e.out'), (other_lane, 'c.out')):
            self.assertEqual(p.wait(timeout=60), 0, self.read(out))
        self.assertEqual(self.order(), ['b', 'e', 'c'])

    def test_a_shared_job_does_not_pass_one_whose_lane_is_idle(self):
        # An exclusive holder keeps both shared waiters out. The waiter of
        # lane t has nothing of its own lane running, so lane w's waiter,
        # behind it, must count it. Lane t's waiter holds its lane's lock
        # for an instant each time it tries, so lane w may now and then see
        # it as blocked by its own lane; the test therefore waits until
        # lane w has said that it waits behind lane t, which a queue that
        # ignored the lane's lock would never say.
        self.by_night()
        release = self.hold_lock_here()
        first = self.start_queue('t.out', '--shared', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                 STUB_NAME='t', _cwd=self.lane('t'))
        self.assertTrue(self.waiting('t.out'))
        second = self.start_queue('w.out', '--shared', '--poll', '0.05', '--', *self.RECORD_ORDER,
                                  STUB_NAME='w', _cwd=self.lane('w'))
        self.assertTrue(wait_for(lambda: 'behind 1 earlier waiter(s)' in self.read('w.out')),
                        self.read('w.out'))
        release()
        self.assertEqual(first.wait(timeout=60), 0, self.read('t.out'))
        self.assertEqual(second.wait(timeout=60), 0, self.read('w.out'))


class TakeTests(unittest.TestCase):
    """build_queue_take.sh, which the migration's build and test scripts
    source to hold the queue for their whole run."""

    SCRIPT_TEXT = '''#!/bin/bash
set -euo pipefail
source "%s"
build_queue_take "$0" "$@"
printf '%%s\\n' "$@" > "$STUB_DIR/args"
printf '%%s' "${SWIFT_MIGRATION_BUILD_QUEUE_HELD:-}" > "$STUB_DIR/queue"
exit "${STUB_STATUS:-0}"
'''

    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='build_queue_take.'))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.script = os.path.join(self.tmp, 'a script.sh')
        with open(self.script, 'w') as f:
            f.write(self.SCRIPT_TEXT % os.path.join(TOOLS, 'build_queue_take.sh'))
        self.lock = os.path.join(self.tmp, 'lanes', 'build-queue.lock')
        self.env = dict(os.environ)
        self.env.pop(build_queue.HELD_ENV, None)
        self.env.update({build_queue.LOCK_ENV: self.lock, 'STUB_DIR': self.tmp})

    def run_script(self, *args, **env):
        e = dict(self.env)
        e.update(env)
        p = subprocess.run(['bash', self.script] + list(args), env=e, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, universal_newlines=True, timeout=120)
        return p.returncode, p.stdout

    def read(self, name):
        with open(os.path.join(self.tmp, name)) as f:
            return f.read()

    def test_the_script_runs_again_holding_the_queue_with_its_arguments_and_status(self):
        status, out = self.run_script('one', 'two words', STUB_STATUS='65')
        self.assertEqual(status, 65, out)
        self.assertEqual(self.read('args'), 'one\ntwo words\n')
        self.assertTrue(self.read('queue').endswith(':' + self.lock), out)
        # The script's own name and pid come first, as the migration's
        # scripts print them for a caller that waits on the pid.
        self.assertRegex(out.splitlines()[0], r'^a script\.sh: pid [0-9]+$')
        self.assertNotIn('build_queue: pid', out)

    def test_the_script_waits_for_a_queue_held_by_another_run(self):
        os.makedirs(os.path.dirname(self.lock))
        fd = os.open(self.lock, os.O_RDWR | os.O_CREAT, 0o600)
        self.addCleanup(os.close, fd)
        import fcntl
        fcntl.flock(fd, fcntl.LOCK_EX)
        out_path = os.path.join(self.tmp, 'out')
        with open(out_path, 'w') as out:
            p = subprocess.Popen(['bash', self.script], env=self.env, stdout=out, stderr=subprocess.STDOUT)
        self.addCleanup(lambda: p.poll() is None and (p.kill(), p.wait()))
        self.assertTrue(wait_for(lambda: 'waiting for the build queue' in self.read('out')))
        self.assertFalse(os.path.exists(os.path.join(self.tmp, 'args')))
        fcntl.flock(fd, fcntl.LOCK_UN)
        self.assertEqual(p.wait(timeout=120), 0, self.read('out'))
        self.assertTrue(os.path.exists(os.path.join(self.tmp, 'args')))

    def test_help_and_a_queue_already_held_skip_the_queue(self):
        status, out = self.run_script('--help')
        self.assertEqual(status, 0, out)
        self.assertEqual(self.read('queue'), '')
        held = '%d:%s' % (os.getpid(), self.lock)
        status, out = self.run_script(**{build_queue.HELD_ENV: held})
        self.assertEqual(status, 0, out)
        self.assertEqual(self.read('queue'), held)
        self.assertNotIn('pid', out)

    def test_a_queue_held_in_another_checkout_does_not_count(self):
        status, out = self.run_script(**{build_queue.HELD_ENV: '%d:/elsewhere/build-queue.lock' % os.getpid()})
        self.assertEqual(status, 0, out)
        self.assertTrue(self.read('queue').endswith(':' + self.lock), out)


class LockPathTests(unittest.TestCase):
    """The lock lives in the lanes directory of the checkout the script
    belongs to, shared by its lanes and by nothing else."""

    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='build_queue_paths.'))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.saved = {k: os.environ.get(k) for k in list(GIT_ENV) + [build_queue.LOCK_ENV]}
        self.addCleanup(self.restore)
        os.environ.update(GIT_ENV)
        os.environ.pop(build_queue.LOCK_ENV, None)

    def restore(self):
        for k, v in self.saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    def git(self, cwd, *args):
        subprocess.run(['git', '-C', cwd] + list(args), check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def make_repo(self, name):
        repo = os.path.join(self.tmp, name)
        os.makedirs(repo)
        self.git(repo, 'init', '-q', '-b', 'master')
        self.git(repo, 'commit', '-q', '--allow-empty', '-m', 'first')
        return repo

    def test_a_checkout_and_its_lane_share_the_lock_in_its_lanes_directory(self):
        repo = self.make_repo('checkout')
        lane = os.path.join(self.tmp, 'checkout.lanes', 'lane-1')
        self.git(repo, 'worktree', 'add', '-q', '--detach', lane)
        expected = os.path.join(self.tmp, 'checkout.lanes', 'build-queue.lock')
        self.assertEqual(build_queue.lock_path(repo), expected)
        self.assertEqual(build_queue.lock_path(lane), expected)

    def test_two_checkouts_have_separate_locks(self):
        day = self.make_repo('day')
        night = self.make_repo('night')
        self.assertNotEqual(build_queue.lock_path(day), build_queue.lock_path(night))
        self.assertEqual(build_queue.lock_path(night),
                         os.path.join(self.tmp, 'night.lanes', 'build-queue.lock'))

    def test_the_variable_names_another_file(self):
        os.environ[build_queue.LOCK_ENV] = os.path.join(self.tmp, 'elsewhere.lock')
        self.assertEqual(build_queue.lock_path(self.make_repo('checkout')),
                         os.path.join(self.tmp, 'elsewhere.lock'))


class RemoveOldJobsTests(unittest.TestCase):
    """remove_old_jobs drops expired jobs whose runner is confirmed dead or
    replaced (even without status), while preserving live, recent, freshly
    completed, and uncertain (missing/unreadable/inaccessible pid) jobs."""

    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='build_queue_old_jobs.'))
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def make_job(self, name, pid_text=None, status_text=None, old=True):
        job = os.path.join(self.tmp, name)
        os.mkdir(job, 0o700)
        with open(os.path.join(job, 'log'), 'w') as f:
            f.write('log output\n')
        if pid_text is not None:
            with open(os.path.join(job, 'pid'), 'w') as f:
                f.write(pid_text)
        if status_text is not None:
            with open(os.path.join(job, 'status'), 'w') as f:
                f.write(status_text)
        if old:
            expired = time.time() - build_queue.JOB_KEEP_SECONDS - 60
            os.utime(job, (expired, expired))
        return job

    def dead_pid_line(self):
        proc = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)'])
        try:
            start = build_queue.process_start(proc.pid)
        finally:
            proc.kill()
            proc.wait()
        return '%d %s\n' % (proc.pid, start)

    def live_pid_line(self):
        pid = os.getpid()
        start = build_queue.process_start(pid)
        self.assertIsNotNone(start)
        return '%d %s\n' % (pid, start)

    def test_old_job_with_dead_runner_and_no_status_is_removed(self):
        job = self.make_job('old-dead', pid_text=self.dead_pid_line(), old=True)
        build_queue.remove_old_jobs(self.tmp)
        self.assertFalse(os.path.exists(job))

    def test_old_job_with_reused_pid_and_wrong_start_time_is_removed(self):
        current = build_queue.process_start(os.getpid())
        self.assertIsNotNone(current)
        different = current - 1 if current > 1 else current + 1
        job = self.make_job('old-reused', pid_text='%d %d\n' % (os.getpid(), different), old=True)
        build_queue.remove_old_jobs(self.tmp)
        self.assertFalse(os.path.exists(job))

    def test_old_job_with_pid_only_and_live_runner_is_kept(self):
        job = self.make_job('old-pid-only', pid_text='%d\n' % os.getpid(), old=True)
        build_queue.remove_old_jobs(self.tmp)
        self.assertTrue(os.path.exists(job))

    def test_old_job_with_none_start_time_and_live_runner_is_kept(self):
        job = self.make_job('old-none-start', pid_text='%d None\n' % os.getpid(), old=True)
        build_queue.remove_old_jobs(self.tmp)
        self.assertTrue(os.path.exists(job))

    def test_old_job_with_none_start_time_and_dead_runner_is_removed(self):
        job = self.make_job('old-none-dead', pid_text='1 None\n', old=True)
        orig_start = build_queue.process_start
        orig_alive = build_queue.pid_alive
        build_queue.process_start = lambda _pid: None
        build_queue.pid_alive = lambda _pid: False
        try:
            build_queue.remove_old_jobs(self.tmp)
        finally:
            build_queue.process_start = orig_start
            build_queue.pid_alive = orig_alive
        self.assertFalse(os.path.exists(job))

    def test_old_job_with_malformed_pid_is_kept(self):
        dead_line = self.dead_pid_line().rstrip('\n')
        dead_pid = int(dead_line.split()[0])
        jobs = []
        for name, raw in (
            ('old-bad-utf8', b'\xff\xfe\n'),
            ('old-non-ascii', b'\xc2\xb2\n'),
            ('old-huge-pid', b'99999999999999999999999 0\n'),
            ('old-huge-start-live', ('%d %s\n' % (os.getpid(), '9' * 100)).encode('ascii')),
            ('old-junk-start-dead', ('%d junk\n' % dead_pid).encode('ascii')),
            ('old-oversized', dead_line.encode('ascii') + b' ' * 300),
            ('old-extra-token', (dead_line + ' extra\n').encode('ascii')),
        ):
            job = self.make_job(name, pid_text=None, status_text=None, old=False)
            with open(os.path.join(job, 'pid'), 'wb') as f:
                f.write(raw)
            expired = time.time() - build_queue.JOB_KEEP_SECONDS - 60
            os.utime(job, (expired, expired))
            jobs.append(job)
        build_queue.remove_old_jobs(self.tmp)
        for job in jobs:
            self.assertTrue(os.path.exists(os.path.join(job, 'log')), job)

    def test_old_job_without_pid_or_status_is_kept(self):
        job = self.make_job('old-no-pid', pid_text=None, status_text=None, old=True)
        build_queue.remove_old_jobs(self.tmp)
        self.assertTrue(os.path.exists(job))

    def test_old_job_with_unreadable_pid_is_kept(self):
        # Making pid a directory causes open(..., 'rb') to raise IsADirectoryError
        # (an OSError) for every user, including root.
        job = self.make_job('old-unreadable-pid', pid_text=None, status_text=None, old=False)
        os.mkdir(os.path.join(job, 'pid'))
        expired = time.time() - build_queue.JOB_KEEP_SECONDS - 60
        os.utime(job, (expired, expired))
        build_queue.remove_old_jobs(self.tmp)
        self.assertTrue(os.path.exists(job))

    def test_old_job_with_inaccessible_live_pid_is_kept(self):
        # proc_info returns None for an invisible process, while os.kill(pid, 0)
        # raises PermissionError (pid_alive True); cleanup must preserve it.
        job = self.make_job('old-inaccessible', pid_text='1 0\n', old=True)
        orig_start = build_queue.process_start
        orig_alive = build_queue.pid_alive
        build_queue.process_start = lambda _pid: None
        build_queue.pid_alive = lambda _pid: True
        try:
            build_queue.remove_old_jobs(self.tmp)
        finally:
            build_queue.process_start = orig_start
            build_queue.pid_alive = orig_alive
        self.assertTrue(os.path.exists(job))

    def test_old_job_publishing_status_after_initial_stat_is_kept(self):
        job = self.make_job('old-publish-after-stat', pid_text=self.dead_pid_line(), old=True)
        orig_stat = build_queue.os.stat
        published = []

        def stat_and_publish(path, *args, **kwargs):
            st = orig_stat(path, *args, **kwargs)
            if path == job and not published:
                published.append(True)
                build_queue.write_atomically(os.path.join(job, 'status'), '0\n')
            return st

        build_queue.os.stat = stat_and_publish
        try:
            build_queue.remove_old_jobs(self.tmp)
        finally:
            build_queue.os.stat = orig_stat
        self.assertTrue(published)
        self.assertTrue(os.path.exists(os.path.join(job, 'status')))
        self.assertTrue(os.path.exists(os.path.join(job, 'log')))

    def test_old_job_publishing_status_during_liveness_check_is_kept(self):
        job = self.make_job('old-finishing', pid_text=self.dead_pid_line(), old=True)
        orig_mtime = os.stat(job).st_mtime
        orig_dead = build_queue.runner_confirmed_dead

        def finish_and_exit(path):
            build_queue.write_atomically(os.path.join(path, 'status'), '0\n')
            # Restore the old directory mtime so the post-liveness status check
            # is exercised independently of the mtime check.
            os.utime(path, (orig_mtime, orig_mtime))
            return True

        build_queue.runner_confirmed_dead = finish_and_exit
        try:
            build_queue.remove_old_jobs(self.tmp)
        finally:
            build_queue.runner_confirmed_dead = orig_dead
        self.assertTrue(os.path.exists(os.path.join(job, 'status')))
        self.assertTrue(os.path.exists(os.path.join(job, 'log')))

    def test_old_job_touched_during_liveness_check_is_kept(self):
        job = self.make_job('old-touched', pid_text=self.dead_pid_line(), old=True)
        orig_dead = build_queue.runner_confirmed_dead

        def touch_dir(path):
            now = time.time()
            os.utime(path, (now, now))
            return True

        build_queue.runner_confirmed_dead = touch_dir
        try:
            build_queue.remove_old_jobs(self.tmp)
        finally:
            build_queue.runner_confirmed_dead = orig_dead
        self.assertTrue(os.path.exists(job))

    def test_old_job_replaced_during_liveness_check_is_kept(self):
        job = self.make_job('old-replaced', pid_text=self.dead_pid_line(), old=True)
        orig_mtime = os.stat(job).st_mtime
        orig_dead = build_queue.runner_confirmed_dead

        def replace_dir(path):
            os.rename(path, path + '.gone')
            os.mkdir(path, 0o700)
            with open(os.path.join(path, 'log'), 'w') as f:
                f.write('another job\n')
            os.utime(path, (orig_mtime, orig_mtime))
            return True

        build_queue.runner_confirmed_dead = replace_dir
        try:
            build_queue.remove_old_jobs(self.tmp)
        finally:
            build_queue.runner_confirmed_dead = orig_dead
        self.assertTrue(os.path.exists(os.path.join(job, 'log')))

    def test_old_job_with_live_runner_and_no_status_is_kept(self):
        job = self.make_job('old-live', pid_text=self.live_pid_line(), old=True)
        build_queue.remove_old_jobs(self.tmp)
        self.assertTrue(os.path.exists(job))

    def test_recent_job_with_dead_runner_and_no_status_is_kept(self):
        job = self.make_job('recent-dead', pid_text=self.dead_pid_line(), old=False)
        build_queue.remove_old_jobs(self.tmp)
        self.assertTrue(os.path.exists(job))

    def test_recent_finished_job_with_status_is_kept(self):
        job = self.make_job('recent-done', pid_text=self.live_pid_line(), status_text='0\n', old=False)
        build_queue.remove_old_jobs(self.tmp)
        self.assertTrue(os.path.exists(job))

    def test_old_finished_job_with_status_is_removed(self):
        job = self.make_job('old-done', pid_text=self.live_pid_line(), status_text='0\n', old=True)
        build_queue.remove_old_jobs(self.tmp)
        self.assertFalse(os.path.exists(job))


if __name__ == '__main__':
    unittest.main()
