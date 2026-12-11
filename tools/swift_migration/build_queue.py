#!/usr/bin/env python3
"""Run one build or test command at a time per checkout: the build queue.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
orchestration.md section 3, "Heavy jobs and the machine"). macOS only.

Usage:
  build_queue.py start [--label TEXT] -- COMMAND [ARG...]
  build_queue.py wait JOB [--seconds N]
  build_queue.py stop JOB
  build_queue.py [--label TEXT] -- COMMAND [ARG...]
  build_queue.py status
  build_queue.py lock-path

Only one command holding the queue runs at a time in a checkout and its
lanes. The owner, 2026-12-10, after the night of 2026-12-09, when three
authors and the gate built at once and the load average reached 88 to 177.

How an agent runs a build or a test (the only form agents use):

  build_queue.py start -- tools/build.sh
      starts a job in the background and returns at once, printing its
      JOB id and log file. The job waits for the queue, runs the command
      with its output in the log, and records the command's exit status.
  build_queue.py wait JOB
      waits in the foreground until the job ends or 540 seconds pass
      (--seconds N). When the job has ended it prints the log's last 40
      lines and the line `build_queue: job JOB finished with exit status
      S`, and exits with S, the command's own status. When it has not, it
      prints `build_queue: job JOB is still running ...`, saying whether it
      is still waiting for the queue, and exits 86: run the same wait
      again. No script in tools/ exits 86, so the status alone tells a
      job still running from a command that ended. An agent's Bash tool
      allows at most 600 seconds and moves a command still running then
      to the background, where its end arrives only as a notification
      that a waiting agent may never see; a wait always returns before
      that.
  build_queue.py stop JOB
      stops a job, whether it still waits for the queue or runs its
      command: SIGTERM to the job, which passes it to the command; after
      the grace below, SIGKILL to the job's whole process group. A later
      wait reports the job as stopped, with a nonzero status. For a
      mutation run at its timeout, and for any job still running when an
      agent is about to hand back. It reaches only the job's process
      group: a process the command moved to another group or session
      (run_tests.expect spawns xcodebuild in a session of its own) is
      ended only by the command's own signal handling. That is enough for
      what runs in the queue: run_tests.expect's SIGTERM trap kills
      xcodebuild's tree, the suite scripts' traps and suite_guard.py kill
      their groups and the run's test hosts, and tools/build.sh with its
      compilers stays in the job's group.

A command that cannot be started (no such file, not executable) is
reported as such, with status 127 or 126, as a shell gives.

The foreground form (no start) waits for the queue without a bound and
runs the command in this process. The migration's scripts that build or
run tests (whole_suite.sh, sanitizer_tests.sh, fast_tests.sh,
coverage_tests.sh, runtime_snapshot.sh) put themselves through it, by
build_queue_take.sh, so they hold the queue however they are started.

Where the lock lives. One lock per checkout and its lanes: the file
build-queue.lock in the lanes directory of the repository that this copy
of the script belongs to (not the current directory). A lane is a `git
worktree` of the orchestrator's checkout, and the lanes directory is that
checkout's path with `.lanes` appended (lane_clone.py's default), so a
lane and its checkout share one lock, while the nightly clone (its own
repository, with its own lanes) and the owner's checkout do not block each
other. Jobs are kept beside the lock, in build-queue-jobs/, and those
older than two days are removed when a job starts.
SWIFT_MIGRATION_BUILD_QUEUE_LOCK names another lock file (the tests use
it); the jobs directory is then beside that file.

The lock is flock(2) on that file, so a holder that died, even by SIGKILL,
holds nothing: the kernel releases the lock when the process ends. The
file records the holder (pid, directory, command, label, start time) for
the messages of those who wait, who try again every --poll seconds
(default 15). The command does not inherit the lock: if the process
holding it is killed with SIGKILL, the lock is free again while the
command may still be running. The queue is not fair: whoever tries first
after the lock is released gets it.

Nesting. The command gets SWIFT_MIGRATION_BUILD_QUEUE_HELD=<pid>:<lock
path> in its environment; a build_queue.py started below it with the same
lock runs its command at once instead of waiting for itself.

Signals. On INT, TERM or HUP while waiting for the queue, nothing is run.
Once the queue is held, the signal is passed on to the command, which has
120 seconds to end and is then killed with SIGKILL, and the lock is
released when it has ended. SWIFT_MIGRATION_BUILD_QUEUE_GRACE changes the
120 (the tests use it); a value that is not a whole number of seconds is
ignored with a warning.

status prints the holder and exits 0, or prints `free` and exits 1.
lock-path prints the path of this checkout's lock (build_queue_take.sh
uses it to tell whether a held queue is this checkout's).

Exit status: start, 0 once the job is started; wait, the command's status
(128 plus the signal number if a signal ended it), 86 while the job is
still running, 1 when the job ended without recording a status (it was
killed), and for a stopped job its status or 1 if that was 0; stop, 0
once the job has ended, 1 when the job has no recorded process yet (try
again); the foreground form, the command's status, 127 or
126 when it could not be started, or 128 plus the signal when interrupted
while waiting; 2 for a usage error.
"""

import argparse
import errno
import fcntl
import json
import os
import shutil
import signal
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import deadline_run as dr  # noqa: E402

LOCK_ENV = 'SWIFT_MIGRATION_BUILD_QUEUE_LOCK'
HELD_ENV = 'SWIFT_MIGRATION_BUILD_QUEUE_HELD'
LOCK_NAME = 'build-queue.lock'
JOBS_NAME = 'build-queue-jobs'
# Not used as an exit status by any script in tools/ (checked by search),
# so a wait's status alone says the job is still running.
EXIT_STILL_RUNNING = 86
EXIT_USAGE = 2
# The command's time to end after a signal before it is killed. The longest
# grace of anything run in the queue is suite_guard.py's: it gives its own
# command (run_tests.expect, xcodebuild) 30 seconds (--term-grace) and then
# kills what is left and the run's test hosts. 120 seconds lets that
# cleanup finish before this script would kill suite_guard.py itself.
DEFAULT_TERM_GRACE_SECONDS = 120


def configured_grace():
    text = os.environ.get('SWIFT_MIGRATION_BUILD_QUEUE_GRACE')
    if text is None:
        return DEFAULT_TERM_GRACE_SECONDS
    try:
        value = int(text)
        if value >= 0:
            return value
    except ValueError:
        pass
    print('build_queue: warning: SWIFT_MIGRATION_BUILD_QUEUE_GRACE=%r is not a whole number of '
          'seconds; using %d' % (text, DEFAULT_TERM_GRACE_SECONDS), file=sys.stderr)
    return DEFAULT_TERM_GRACE_SECONDS


TERM_GRACE_SECONDS = configured_grace()
JOB_KEEP_SECONDS = 2 * 86400
TAIL_LINES = 40


def say(text):
    print('build_queue: %s' % text, flush=True)


def main_checkout(root):
    """The orchestrator's checkout for root: root itself, or for a lane
    (a worktree), the repository whose worktree it is."""
    proc = subprocess.run(['git', '-C', root, 'rev-parse', '--path-format=absolute',
                           '--git-common-dir'], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, universal_newlines=True)
    if proc.returncode != 0 or not proc.stdout.strip():
        return os.path.realpath(root)
    return os.path.dirname(os.path.realpath(proc.stdout.strip()))


def lock_path(root=ROOT):
    configured = os.environ.get(LOCK_ENV)
    if configured:
        return os.path.abspath(configured)
    return os.path.join(main_checkout(root) + '.lanes', LOCK_NAME)


def jobs_dir(path):
    return os.path.join(os.path.dirname(path), JOBS_NAME)


def process_start(pid):
    info = dr.proc_info(pid) if pid else None
    if info is None or info.status == dr.SZOMB:
        return None
    return info.start


def pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def read_text(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return None


def write_atomically(path, text):
    temporary = '%s.%d.tmp' % (path, os.getpid())
    with open(temporary, 'w') as f:
        f.write(text)
    os.rename(temporary, path)


def read_holder(path):
    text = read_text(path)
    try:
        info = json.loads(text) if text and text.strip() else None
    except ValueError:
        return None
    return info if isinstance(info, dict) else None


def describe(info, path):
    if not info or not isinstance(info.get('pid'), int):
        return 'an unknown process (the lock file names none; find it with: lsof %s)' % path
    state = 'running' if pid_alive(info['pid']) else 'gone'
    return 'pid %d (%s) since %s in %s: %s' % (
        info['pid'], state, info.get('started', '?'), info.get('cwd', '?'),
        info.get('label') or ' '.join(info.get('command') or []))


def held_by_ancestor(path):
    pid_text, _, held_path = os.environ.get(HELD_ENV, '').partition(':')
    return pid_text.isdigit() and held_path == path and pid_alive(int(pid_text))


def acquire(path, poll):
    """An open file descriptor holding the lock, after waiting as long as
    it takes."""
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
    began = time.monotonic()
    shown = None
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            if shown is not None:
                say('got the build queue after %d seconds' % (time.monotonic() - began))
            return fd
        except OSError as e:
            if e.errno not in (errno.EWOULDBLOCK, errno.EAGAIN):
                os.close(fd)
                raise
        holder = describe(read_holder(path), path)
        if holder != shown:
            say('waiting for the build queue (%s), held by %s' % (path, holder))
            shown = holder
        time.sleep(poll)


def record_holder(fd, command, label):
    record = {'pid': os.getpid(), 'cwd': os.getcwd(), 'command': command, 'label': label,
              'started': time.strftime('%Y-%m-%d %H:%M:%S %Z')}
    os.ftruncate(fd, 0)
    os.pwrite(fd, (json.dumps(record) + '\n').encode(), 0)


def release(fd):
    # Emptied while still held, so that a later holder's record is never
    # erased.
    try:
        os.ftruncate(fd, 0)
        fcntl.flock(fd, fcntl.LOCK_UN)
    finally:
        os.close(fd)


class Forwarder:
    """Signal handlers that pass INT, TERM and HUP on to the command. They
    are installed before the command starts, so that a signal arriving in
    between is remembered and passed on as soon as the command exists."""

    SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)

    def __init__(self):
        self.child = None
        self.received = []
        for signum in self.SIGNALS:
            signal.signal(signum, self.handle)

    def handle(self, signum, _frame):
        self.received.append(signum)
        self.send(signum)

    def send(self, signum):
        if self.child is not None:
            try:
                self.child.send_signal(signum)
            except ProcessLookupError:
                pass

    def run(self, command, env):
        """The command's exit status, or 128 plus the first signal
        received."""
        if self.received:
            return 128 + self.received[0]
        try:
            self.child = subprocess.Popen(command, env=env)
        except OSError as e:
            # A shell's statuses: 127 when the command is not found, 126
            # when it is found but cannot be run.
            say('could not start the command %s: %s' % (command[0], e.strerror or e))
            return 127 if isinstance(e, FileNotFoundError) else 126
        if self.received:
            self.send(self.received[0])
        deadline = None
        while True:
            try:
                status = self.child.wait(timeout=1)
                break
            except subprocess.TimeoutExpired:
                pass
            if self.received and deadline is None:
                deadline = time.monotonic() + TERM_GRACE_SECONDS
            if deadline is not None and time.monotonic() > deadline:
                say('the command did not end %d seconds after the signal; killing it'
                    % TERM_GRACE_SECONDS)
                self.child.kill()
        if self.received:
            return 128 + self.received[0]
        return 128 - status if status < 0 else status


class Interrupted(Exception):
    pass


def run_in_queue(command, label, poll, on_held=None):
    """Waits for the queue, runs command holding it, and returns its exit
    status; on_held is called once the queue is held."""
    path = lock_path()
    if held_by_ancestor(path):
        say('the build queue is already held for this run by pid %s; running at once'
            % os.environ[HELD_ENV].partition(':')[0])
        if on_held:
            on_held()
        return Forwarder().run(command, dict(os.environ))
    interrupted = []

    def stop_waiting(signum, _frame):
        # Ignore further signals first: a second one (two stops of one
        # job, say) would otherwise raise again while the status is being
        # written, and the job would end with no status recorded.
        for other in Forwarder.SIGNALS:
            signal.signal(other, signal.SIG_IGN)
        interrupted.append(signum)
        raise Interrupted()

    for signum in Forwarder.SIGNALS:
        signal.signal(signum, stop_waiting)
    fd = None
    try:
        fd = acquire(path, poll)
        # From here on a signal is passed to the command instead of
        # stopping the wait.
        forwarder = Forwarder()
    except Interrupted:
        if fd is not None:
            release(fd)
        say('interrupted while waiting for the build queue; nothing was run')
        return 128 + interrupted[0]
    try:
        record_holder(fd, command, label)
        if on_held:
            on_held()
        env = dict(os.environ)
        env[HELD_ENV] = '%d:%s' % (os.getpid(), path)
        return forwarder.run(command, env)
    finally:
        release(fd)


def strip_separator(command):
    if command and command[0] == '--':
        command = command[1:]
    if not command:
        print('error: no command given; usage: build_queue.py [start] [options] -- COMMAND [ARG...]',
              file=sys.stderr)
    return command


# --- Jobs ---------------------------------------------------------------------

def remove_old_jobs(directory):
    try:
        names = os.listdir(directory)
    except OSError:
        return
    now = time.time()
    for name in names:
        job = os.path.join(directory, name)
        try:
            old = now - os.stat(job).st_mtime > JOB_KEEP_SECONDS
        except OSError:
            continue
        if old and os.path.exists(os.path.join(job, 'status')):
            shutil.rmtree(job, ignore_errors=True)


def start(command, label, poll):
    directory = jobs_dir(lock_path())
    os.makedirs(directory, mode=0o700, exist_ok=True)
    remove_old_jobs(directory)
    stamp = time.strftime('%Y%m%d-%H%M%S')
    for suffix in range(1000):
        job_id = '%s-%d-%d' % (stamp, os.getpid(), suffix)
        job = os.path.join(directory, job_id)
        try:
            os.mkdir(job, 0o700)
            break
        except FileExistsError:
            continue
    write_atomically(os.path.join(job, 'command'), json.dumps(command) + '\n')
    log = os.path.join(job, 'log')
    with open(log, 'w') as out, open(os.devnull) as devnull:
        runner = subprocess.Popen(
            [sys.executable, '-B', os.path.abspath(__file__), '_job', '--job', job,
             '--label', label, '--poll', str(poll), '--'] + command,
            stdin=devnull, stdout=out, stderr=subprocess.STDOUT, start_new_session=True)
    write_atomically(os.path.join(job, 'pid'), '%d %s\n' % (runner.pid, process_start(runner.pid)))
    say('job %s started (log: %s)' % (job_id, log))
    say('wait for it with: %s wait %s' % (os.path.abspath(__file__), job_id))
    return 0


def run_job(job, command, label, poll):
    """The background half of start: writes the job's state and, when the
    command ends, its exit status."""
    state = os.path.join(job, 'state')
    write_atomically(state, 'waiting for the build queue\n')
    say('command: %s' % ' '.join(command))
    status = run_in_queue(command, label, poll,
                          on_held=lambda: write_atomically(state, 'running the command\n'))
    say('the command exited with status %d' % status)
    write_atomically(os.path.join(job, 'status'), '%d\n' % status)
    return status


def tail(path, lines):
    text = read_text(path) or ''
    return '\n'.join(text.splitlines()[-lines:])


def job_alive(job):
    fields = (read_text(os.path.join(job, 'pid')) or '').split()
    if not fields or not fields[0].isdigit():
        return True  # start has not recorded it yet
    recorded = fields[1] if len(fields) > 1 else 'None'
    current = process_start(int(fields[0]))
    return current is not None and str(current) == recorded


def job_path(job_arg):
    """The job's directory, or None (with a message) when there is none."""
    job = job_arg if os.sep in job_arg else os.path.join(jobs_dir(lock_path()), job_arg)
    if not os.path.isdir(job):
        print('error: no such job: %s' % job, file=sys.stderr)
        return None
    return job


def job_runner(job):
    """The runner's pid, or None when start has not recorded it yet."""
    fields = (read_text(os.path.join(job, 'pid')) or '').split()
    return int(fields[0]) if fields and fields[0].isdigit() else None


def finished(job, job_id, status):
    log = os.path.join(job, 'log')
    print(tail(log, TAIL_LINES))
    if os.path.exists(os.path.join(job, 'stopped')):
        say('job %s was stopped with build_queue.py stop; exit status %d (log: %s)'
            % (job_id, status, log))
        return status or 1
    say('job %s finished with exit status %d (log: %s)' % (job_id, status, log))
    return status


def wait(job_arg, seconds):
    job = job_path(job_arg)
    if job is None:
        return EXIT_USAGE
    job_id = os.path.basename(job.rstrip(os.sep))
    log = os.path.join(job, 'log')
    end = time.monotonic() + seconds
    while True:
        status_text = read_text(os.path.join(job, 'status'))
        if status_text is None and not job_alive(job):
            status_text = read_text(os.path.join(job, 'status'))
            if status_text is None:
                print(tail(log, TAIL_LINES))
                stopped = os.path.exists(os.path.join(job, 'stopped'))
                say('job %s ended without recording an exit status (%s); log: %s'
                    % (job_id, 'it was stopped with build_queue.py stop' if stopped else 'it was killed',
                       log))
                return 1
        if status_text is not None:
            return finished(job, job_id, int(status_text.strip()))
        if time.monotonic() >= end:
            break
        time.sleep(1)
    state = (read_text(os.path.join(job, 'state')) or 'starting\n').strip()
    print(tail(log, 5))
    say('job %s is still running after %d seconds (%s); run the same wait again: %s wait %s'
        % (job_id, seconds, state, os.path.abspath(__file__), job_id))
    return EXIT_STILL_RUNNING


def stop(job_arg):
    """Stops a job: SIGTERM to its runner, which stops waiting for the
    queue or passes the signal to the command and records a status; after
    the runner's own grace and a little more, SIGKILL to the job's process
    group, of which the runner is the leader (start gives it a session of
    its own)."""
    job = job_path(job_arg)
    if job is None:
        return EXIT_USAGE
    job_id = os.path.basename(job.rstrip(os.sep))
    if os.path.exists(os.path.join(job, 'status')) or not job_alive(job):
        say('job %s has already ended' % job_id)
        return 0
    runner = job_runner(job)
    if runner is None:
        print('error: job %s has no recorded process yet; try again' % job_id, file=sys.stderr)
        return 1
    write_atomically(os.path.join(job, 'stopped'), time.strftime('%Y-%m-%d %H:%M:%S %Z\n'))
    say('stopping job %s (process group %d)' % (job_id, runner))
    try:
        os.kill(runner, signal.SIGTERM)
    except ProcessLookupError:
        pass
    deadline = time.monotonic() + TERM_GRACE_SECONDS + 15
    while job_alive(job) and time.monotonic() < deadline:
        time.sleep(0.2)
    if job_alive(job):
        say('job %s did not end %d seconds after SIGTERM; killing its process group'
            % (job_id, TERM_GRACE_SECONDS + 15))
    # Also whatever the command left behind in the job's process group.
    try:
        os.killpg(runner, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass
    while job_alive(job):
        time.sleep(0.2)
    say('job %s stopped' % job_id)
    return 0


def status():
    path = lock_path()
    try:
        fd = os.open(path, os.O_RDONLY)
    except OSError:
        print('free (%s)' % path)
        return 1
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except OSError:
            print('held by %s' % describe(read_holder(path), path))
            return 0
        fcntl.flock(fd, fcntl.LOCK_UN)
        print('free (%s)' % path)
        return 1
    finally:
        os.close(fd)


def command_parser(prog, job=False):
    parser = argparse.ArgumentParser(prog=prog)
    if job:
        parser.add_argument('--job', required=True)
    parser.add_argument('--label', default='', help='what to call this run in messages')
    parser.add_argument('--poll', type=float, default=15, help='seconds between tries for the queue')
    if not job and prog == 'build_queue.py':
        parser.add_argument('--no-pid-line', action='store_true',
                            help='do not print the pid first (build_queue_take.sh prints its own)')
    parser.add_argument('command', nargs=argparse.REMAINDER)
    return parser


def main(argv):
    verb = argv[0] if argv else ''
    if verb == 'status':
        if len(argv) != 1:
            print('error: status takes no arguments', file=sys.stderr)
            return EXIT_USAGE
        return status()
    if verb == 'lock-path':
        print(lock_path())
        return 0
    if verb == 'stop':
        parser = argparse.ArgumentParser(prog='build_queue.py stop')
        parser.add_argument('job')
        return stop(parser.parse_args(argv[1:]).job)
    if verb == 'wait':
        parser = argparse.ArgumentParser(prog='build_queue.py wait')
        parser.add_argument('job')
        parser.add_argument('--seconds', type=float, default=540)
        args = parser.parse_args(argv[1:])
        if args.seconds < 0:
            print('error: --seconds must be at least 0', file=sys.stderr)
            return EXIT_USAGE
        return wait(args.job, args.seconds)
    if verb in ('start', '_job'):
        args = command_parser('build_queue.py ' + verb, job=verb == '_job').parse_args(argv[1:])
    else:
        args = command_parser('build_queue.py').parse_args(argv)
    command = strip_separator(args.command)
    if not command:
        return EXIT_USAGE
    if args.poll <= 0:
        print('error: --poll must be above 0', file=sys.stderr)
        return EXIT_USAGE
    if verb == 'start':
        return start(command, args.label, args.poll)
    if verb == '_job':
        return run_job(args.job, command, args.label, args.poll)
    if not args.no_pid_line:
        say('pid %d' % os.getpid())
    return run_in_queue(command, args.label, args.poll)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
