#!/usr/bin/env python3
"""Run builds and test commands in turn per checkout: the build queue.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
orchestration.md section 3, "Heavy jobs and the machine"). macOS only.

Usage:
  build_queue.py start [--shared] [--label TEXT] -- COMMAND [ARG...]
  build_queue.py wait JOB [--seconds N]
  build_queue.py stop JOB
  build_queue.py [--shared] [--label TEXT] -- COMMAND [ARG...]
  build_queue.py status
  build_queue.py lock-path

A job is exclusive unless started with --shared. An exclusive job runs
alone in a checkout and its lanes: the owner, 2026-12-10, after the night
of 2026-12-09, when three authors and the gate built at once and the load
average reached 88 to 177. A shared job may run beside other shared jobs,
up to a limit: 2 when SWIFT_MIGRATION_NIGHTLY is 1 (set by nightly_start.sh
for the night session and everything it starts), otherwise 1, so by day
--shared changes nothing (the constants SHARED_LIMIT_BY_NIGHT and
SHARED_LIMIT_BY_DAY are the one place this is set; proposed by the
orchestrator and approved by the owner on 2026-12-16, after jobs of the
night of 2026-12-16 waited up to an hour; decisions.md, 2026-12-17). Two shared
jobs of one checkout (one lane) never run together, because they would
build into the same products; the checkout is the working tree of the
directory the job was started in.

--shared is only for a job that builds or tests in its own lane and
nowhere else: tools/build.sh, a targeted tools/run_tests.expect run (with
-nullability), runtime_snapshot.sh, or a script that runs only those (a
mutation run). Each lane has its own Build/ and Xcode DerivedData folder
(named by the project's path), and its sanitizer builds under its own
tmp/, and test hosts keep their state in a folder of their own per
process (iTermTestHostIsolation), so two lanes' jobs share no build
state; Xcode's module cache, shared by every project, is made for builds
that run at once. Everything else stays exclusive, the default: a whole
suite, the gate's commands, a closing check, a database refresh, an
x86_64 build. The command of a shared job gets
SWIFT_MIGRATION_BUILD_QUEUE_SHARED=1 in its environment, and the
migration's suite scripts, which take the whole-suite lock through
suite_guard.py, refuse to run a whole suite under it. A bare
tools/run_tests.expect run with no test names takes no such lock and is
not refused, so it must never be started shared.

How an agent runs a build or a test (the only form agents use):

  build_queue.py start --shared -- tools/build.sh
      starts a job in the background and returns at once, printing its
      JOB id and log file (--shared only as described above). The job
      waits for the queue, runs the command
      with its output in the log, and records the command's exit status.
  build_queue.py wait JOB
      waits in the foreground until the job ends or WAIT_SECONDS (170)
      pass (--seconds N). When the job has ended it prints the log's last 40
      lines and the line `build_queue: job JOB finished with exit status
      S`, and exits with S, the command's own status. When it has not, it
      prints `build_queue: job JOB is still running ...`, saying whether it
      is still waiting for the queue, and exits 86: run the same wait
      again. No script in tools/ exits 86, so the status alone tells a
      job still running from a command that ended. A subagent's Bash tool
      moves a command still running after 180 seconds to the background,
      whatever timeout it was given (119 times on the run of 2026-12-16),
      where its end arrives only as a notification that a waiting agent
      may never see; a wait returns before that. A session's own Bash
      tool allows 600 seconds, so the orchestrator may pass --seconds 540.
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
holds nothing: the kernel releases the lock when the process ends. An
exclusive job holds it exclusively and records itself (pid, directory,
command, label, start time) in it, for the messages of those who wait and
for status. A shared job holds it shared, which only an exclusive holder
refuses, together with an exclusive flock on one of the places
build-queue.lock.shared-1 to -N beside it (N the limit), in which it
records itself, and on its checkout's file in build-queue-checkouts/.
The command does not inherit the lock:
if the process holding it is killed with SIGKILL, the lock is free again
while the command may still be running. The same holds for a shared job's
place and its checkout's lock: once its runner is killed, another job of
the same lane may start while the orphaned command still builds there.

First come, first served. The lock decides who holds the queue; the line
decides who tries for it. A waiter takes a ticket on arrival: a file in
build-queue-tickets/ beside the lock, named by a sequence number and its
pid, the number one more than the highest ticket present, given out
under a flock on that directory, so two arrivals in the same instant are
still ordered and no clock is involved. The ticket records the waiter's
pid with the process's start time, its command and label, and when it
arrived. A waiter tries for the lock only when no older ticket belongs to
a live process (so a shared job queued behind a waiting exclusive one
waits for it even while a shared place is free, and the exclusive one
cannot starve), and removes its ticket when it gets the lock or stops
waiting. The one exception: a shared waiter does not count an older
shared ticket of another checkout whose checkout lock is held, since that
job waits only for a job of its own lane and a place would otherwise
stay empty (an author's test run queued behind its own build must not
hold back another lane's build). It never passes an exclusive ticket, and
the passed ticket is passed only while its lane's job runs. A ticket counts as live only while its pid names a process with
the recorded start time, so the ticket of a waiter that died (SIGKILL
included) holds nothing, even when its pid has been reused, and is
removed by the next waiter that looks. Every waiter looks at the line
and refreshes its ticket's modification time once a second (or every
--poll seconds when that is less), and only the head tries for the lock,
so a handover costs about a second. A ticket not refreshed for its
recorded interval plus two minutes, or whose modification time lies that
far in the future (the wall clock stepped back), belongs to a waiter that
is suspended (SIGSTOP or Ctrl-Z): it is skipped,
not removed, so that it cannot stall the line while the lock is free,
and the waiter keeps its place once it runs again. A copy of this script
from before the line (a lane not yet updated) takes no ticket: it still
never holds the lock with anyone else, but it may take the lock ahead of
the line, and the line does not wait for it.

Nesting. The command gets SWIFT_MIGRATION_BUILD_QUEUE_HELD=<pid>:<lock
path> in its environment; a build_queue.py started below it with the same
lock runs its command at once instead of waiting for itself.

Signals. On INT, TERM or HUP while waiting for the queue, nothing is run.
Once the queue is held, the signal is passed on to the command, which has
120 seconds to end and is then killed with SIGKILL, and the lock is
released when it has ended. SWIFT_MIGRATION_BUILD_QUEUE_GRACE changes the
120 (the tests use it); a value that is not a whole number of seconds is
ignored with a warning.

status prints each holder, marking the shared ones, and exits 0, or
prints `free` and exits 1; either way it then says how many shared jobs
run at a time and lists the waiters in the order they will get the
queue, each with how long it has waited, whether it is shared, and its
label or command.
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
import hashlib
import json
import os
import re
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
# Set to 1 for the command of a shared job, and removed for the command of
# an exclusive one, so that a whole-suite run inside a shared job can
# refuse to start (suite_guard.py).
SHARED_ENV = 'SWIFT_MIGRATION_BUILD_QUEUE_SHARED'
# nightly_start.sh sets this to 1 for the unattended night session and
# everything it starts; nightly_done.sh reads it the same way.
NIGHTLY_ENV = 'SWIFT_MIGRATION_NIGHTLY'
# The most shared jobs that run at once: the one setting of the queue's
# concurrency. By day the owner uses the machine and the rule is one heavy
# job at a time (orchestration.md section 3), so shared jobs run one at a
# time then. At night, authors' builds and targeted test runs in their own
# lanes run two at a time (approved by the owner on 2026-12-16, after jobs
# of the night of 2026-12-16 waited up to an hour behind each other).
SHARED_LIMIT_BY_NIGHT = 2
SHARED_LIMIT_BY_DAY = 1
LOCK_NAME = 'build-queue.lock'
JOBS_NAME = 'build-queue-jobs'
TICKETS_NAME = 'build-queue-tickets'
CHECKOUTS_NAME = 'build-queue-checkouts'
TICKET_NAME = re.compile(r'^[0-9]+-[0-9]+$')
# A ticket being written by write_atomically; the group is the writer's pid.
TICKET_TEMPORARY_NAME = re.compile(r'^[0-9]+-[0-9]+\.([0-9]+)\.tmp$')
# How often, at most, a waiter looks at the line and refreshes its ticket.
LOOK_SECONDS = 1
# How long past its interval a ticket may go unrefreshed before its waiter
# counts as suspended. Generous, so that a waiter that is merely slow on a
# loaded machine keeps its place.
STALE_SECONDS = 120
# Not used as an exit status by any script in tools/ (checked by search),
# so a wait's status alone says the job is still running.
EXIT_STILL_RUNNING = 86
# How long `wait` waits by default: under the 180 seconds after which a
# subagent's Bash tool moves a foreground command to the background.
WAIT_SECONDS = 170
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


def shared_limit():
    return SHARED_LIMIT_BY_NIGHT if os.environ.get(NIGHTLY_ENV) == '1' else SHARED_LIMIT_BY_DAY


def slot_path(path, number):
    """A shared holder's place: an flock on this file, held with a shared
    flock on the queue's lock."""
    return '%s.shared-%d' % (path, number)


def slot_paths(path):
    """Every shared holder's place present beside the lock, whatever limit
    made it."""
    directory, base = os.path.split(path)
    pattern = re.compile(r'^%s\.shared-([0-9]+)$' % re.escape(base))
    try:
        names = os.listdir(directory)
    except OSError:
        return []
    numbers = sorted(int(m.group(1)) for m in map(pattern.match, names) if m)
    return [slot_path(path, n) for n in numbers]


def checkout_of(directory):
    """The top of the working tree that directory is in (a lane, or the
    orchestrator's checkout), or directory itself outside any."""
    proc = subprocess.run(['git', '-C', directory, 'rev-parse', '--show-toplevel'],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    if proc.returncode != 0 or not proc.stdout.strip():
        return os.path.realpath(directory)
    return os.path.realpath(proc.stdout.strip())


def checkout_lock_path(path, checkout):
    """The lock that keeps two shared jobs of one checkout apart, because
    they would build into the same build products."""
    name = hashlib.sha1(checkout.encode()).hexdigest()[:16] + '.lock'
    return os.path.join(os.path.dirname(path), CHECKOUTS_NAME, name)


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


def tickets_dir(path):
    return os.path.join(os.path.dirname(path), TICKETS_NAME)


def is_locked(path, mode):
    """True when another holder's flock keeps this process from taking
    path's lock in mode (fcntl.LOCK_SH or LOCK_EX); false when path does
    not exist."""
    try:
        fd = os.open(path, os.O_RDONLY)
    except OSError:
        return False
    try:
        fcntl.flock(fd, mode | fcntl.LOCK_NB)
    except OSError:
        return True
    finally:
        os.close(fd)
    return False


def holders(path):
    """(shared, record) for each holder of the queue: the shared holders,
    found by their places, and the exclusive holder, whose flock on the
    lock itself refuses even a shared one. A record is None when the
    holder wrote none (a copy of this script from before shared jobs
    writes its record in the lock file, which is read for an exclusive
    holder)."""
    found = [(True, read_holder(slot)) for slot in slot_paths(path) if is_locked(slot, fcntl.LOCK_EX)]
    if is_locked(path, fcntl.LOCK_SH):
        found.append((False, read_holder(path)))
    return found


def describe_holders(path):
    return '; '.join('%s%s' % (describe(record, path), ' (shared)' if shared else '')
                     for shared, record in holders(path)) or 'a holder that has just ended'


def take_ticket(path, command, label, interval, shared, checkout):
    """The path of a new ticket, younger than every ticket present."""
    directory = tickets_dir(path)
    os.makedirs(directory, mode=0o700, exist_ok=True)
    directory_fd = os.open(directory, os.O_RDONLY)
    try:
        # Held until the ticket exists, so that two arrivals never get the
        # same number; closing the descriptor releases the lock.
        fcntl.flock(directory_fd, fcntl.LOCK_EX)
        numbers = [int(n.partition('-')[0]) for n in os.listdir(directory) if TICKET_NAME.match(n)]
        ticket = os.path.join(directory, '%012d-%d' % (max(numbers, default=0) + 1, os.getpid()))
        write_atomically(ticket, json.dumps({
            'pid': os.getpid(), 'start': process_start(os.getpid()), 'arrived': time.time(),
            'command': command, 'label': label, 'poll': interval, 'shared': shared,
            'checkout': checkout}) + '\n')
        return ticket
    finally:
        os.close(directory_fd)


def live_tickets(path):
    """(name, record, suspended) of each ticket whose waiter is still
    alive, oldest first; suspended is true when the waiter has not
    refreshed its ticket in time. The tickets of waiters that have ended,
    and temporary files left by writers that have ended, are removed."""
    directory = tickets_dir(path)
    try:
        all_names = os.listdir(directory)
    except OSError:
        return []
    for name in all_names:
        writer = TICKET_TEMPORARY_NAME.match(name)
        if writer and process_start(int(writer.group(1))) is None:
            try:
                os.unlink(os.path.join(directory, name))
            except OSError:
                pass
    live = []
    for name in sorted(n for n in all_names if TICKET_NAME.match(n)):
        record = read_holder(os.path.join(directory, name))
        pid, start = (record.get('pid'), record.get('start')) if record else (None, None)
        if isinstance(pid, int) and pid > 0 and start is not None and process_start(pid) == start:
            try:
                age = time.time() - os.stat(os.path.join(directory, name)).st_mtime
            except OSError:
                continue
            interval = record.get('poll')
            if not isinstance(interval, (int, float)):
                interval = LOOK_SECONDS
            # The absolute age is compared because a step back of the wall
            # clock puts a suspended waiter's ticket in the future, where a
            # negative age would make it look fresh for as long as the step.
            live.append((name, record, abs(age) > interval + STALE_SECONDS))
        else:
            try:
                os.unlink(os.path.join(directory, name))
            except OSError:
                pass
    return live


class Hold:
    """The flocks a holder of the queue keeps: for an exclusive holder, an
    exclusive flock on the lock; for a shared holder, its checkout's lock,
    a place and a shared flock on the lock. The holder's record is written
    in record_fd, the lock for an exclusive holder and the place for a
    shared one."""

    def __init__(self):
        self.fds = []
        self.record_fd = None

    def take(self, path, mode):
        """True when path's flock is taken in mode without waiting."""
        fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
        try:
            fcntl.flock(fd, mode | fcntl.LOCK_NB)
        except OSError as e:
            os.close(fd)
            if e.errno not in (errno.EWOULDBLOCK, errno.EAGAIN):
                raise
            return False
        self.fds.append(fd)
        return True

    def release(self):
        # The record is emptied while still held, so that a later holder's
        # record is never erased. The flocks are released in the order they
        # were taken, the checkout's lock first: while the place is still
        # held, the next waiter of the same lane already counts as free to
        # run, so a shared job of another lane cannot pass it and take the
        # place this job leaves.
        try:
            if self.record_fd is not None:
                os.ftruncate(self.record_fd, 0)
        finally:
            for fd in self.fds:
                try:
                    fcntl.flock(fd, fcntl.LOCK_UN)
                finally:
                    os.close(fd)
            self.fds = []
            self.record_fd = None


def try_take(path, shared, checkout):
    """(Hold, None) when the queue is taken now, or (None, why not).

    An exclusive holder takes an exclusive flock on the lock, which no
    other holder of either kind can share. A shared holder takes, without
    waiting for any of them: the lock of its checkout (two shared jobs of
    one checkout would build into the same products), a free place among
    the first shared_limit() places, and a shared flock on the lock, which
    only an exclusive holder refuses. An exclusive holder therefore runs
    alone, and at most shared_limit() shared holders run together."""
    hold = Hold()
    try:
        if not shared:
            if hold.take(path, fcntl.LOCK_EX):
                hold.record_fd = hold.fds[-1]
                return hold, None
            return None, 'held by %s' % describe_holders(path)
        checkout_lock = checkout_lock_path(path, checkout)
        os.makedirs(os.path.dirname(checkout_lock), mode=0o700, exist_ok=True)
        if not hold.take(checkout_lock, fcntl.LOCK_EX):
            hold.release()
            return None, 'another shared job of the same checkout (%s) is running' % checkout
        for number in range(1, shared_limit() + 1):
            if hold.take(slot_path(path, number), fcntl.LOCK_EX):
                hold.record_fd = hold.fds[-1]
                break
        else:
            hold.release()
            return None, 'held by %s' % describe_holders(path)
        if hold.take(path, fcntl.LOCK_SH):
            return hold, None
        hold.release()
        return None, 'held by %s' % describe_holders(path)
    except BaseException:
        hold.release()
        raise


def blocked_by_its_own_lane(path, record, checkout):
    """True for the ticket of a shared job of a checkout other than
    checkout whose checkout lock is held: that job cannot run until the
    shared job of its own lane that holds the lock ends, so a shared job of
    another lane may pass it instead of leaving a place empty. It keeps its
    place: once its lane's job ends, nobody passes it again. An exclusive
    ticket is never passed, so that no shared job overtakes one."""
    other = record.get('checkout')
    return (bool(record.get('shared')) and isinstance(other, str) and other != checkout
            and is_locked(checkout_lock_path(path, other), fcntl.LOCK_EX))


def acquire(path, poll, command, label, shared=False):
    """A Hold on the queue, after waiting as long as it takes for it and
    for every waiter that arrived earlier. Only the head of the line tries,
    so a shared job behind a waiting exclusive one waits for it even when
    a shared place is free. The one exception: a shared waiter passes the
    shared waiters of other lanes that wait only for a job of their own
    lane (blocked_by_its_own_lane)."""
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    checkout = checkout_of(os.getcwd()) if shared else None
    began = time.monotonic()
    shown = None
    ticket = None
    interval = min(poll, LOOK_SECONDS)
    try:
        ticket = take_ticket(path, command, label, interval, shared, checkout)
        mine = os.path.basename(ticket)
        while True:
            # The refresh shows that this waiter is not suspended. A waiter
            # that was suspended long enough to be skipped is counted again
            # from here on, in its old place.
            try:
                os.utime(ticket)
            except OSError:
                pass
            ahead = [n for n, record, suspended in live_tickets(path)
                     if n < mine and not suspended
                     and not (shared and blocked_by_its_own_lane(path, record, checkout))]
            if not ahead:
                hold, why_not = try_take(path, shared, checkout)
                if hold is not None:
                    if shown is not None:
                        say('got the build queue after %d seconds' % (time.monotonic() - began))
                    return hold
            if ahead:
                message = 'behind %d earlier waiter(s)' % len(ahead)
            else:
                message = why_not
            if message != shown:
                say('waiting for the build queue (%s), %s' % (path, message))
                shown = message
            time.sleep(interval)
    finally:
        if ticket is not None:
            try:
                os.unlink(ticket)
            except OSError:
                pass


def record_holder(hold, command, label, shared):
    record = {'pid': os.getpid(), 'cwd': os.getcwd(), 'command': command, 'label': label,
              'shared': shared, 'started': time.strftime('%Y-%m-%d %H:%M:%S %Z')}
    os.ftruncate(hold.record_fd, 0)
    os.pwrite(hold.record_fd, (json.dumps(record) + '\n').encode(), 0)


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


def run_in_queue(command, label, poll, on_held=None, shared=False):
    """Waits for the queue, runs command holding it, and returns its exit
    status; on_held is called once the queue is held. With shared, the
    command may run beside other shared commands (try_take)."""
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
        # written, and the job would end with no status recorded. They are
        # ignored by a Python function rather than SIG_IGN: a signal that
        # has already arrived but whose handler has not run yet is then
        # handled by that function, where with SIG_IGN Python would print
        # a traceback saying that the signal was ignored due to a race
        # condition.
        for other in Forwarder.SIGNALS:
            signal.signal(other, lambda _signum, _frame: None)
        interrupted.append(signum)
        raise Interrupted()

    for signum in Forwarder.SIGNALS:
        signal.signal(signum, stop_waiting)
    hold = None
    try:
        hold = acquire(path, poll, command, label, shared)
        # From here on a signal is passed to the command instead of
        # stopping the wait.
        forwarder = Forwarder()
    except Interrupted:
        if hold is not None:
            hold.release()
        say('interrupted while waiting for the build queue; nothing was run')
        return 128 + interrupted[0]
    try:
        record_holder(hold, command, label, shared)
        if on_held:
            on_held()
        env = dict(os.environ)
        env[HELD_ENV] = '%d:%s' % (os.getpid(), path)
        if shared:
            env[SHARED_ENV] = '1'
        else:
            env.pop(SHARED_ENV, None)
        return forwarder.run(command, env)
    finally:
        hold.release()


def strip_separator(command):
    if command and command[0] == '--':
        command = command[1:]
    if not command:
        print('error: no command given; usage: build_queue.py [start] [options] -- COMMAND [ARG...]',
              file=sys.stderr)
    return command


# --- Jobs ---------------------------------------------------------------------

# Maximum value representable by deadline_run.proc_info's sec*1_000_000 + usec
# from two unsigned 64-bit fields ('QQ').
MAX_PROCESS_START = ((1 << 64) - 1) * 1000001


def read_pid_record(job):
    """Parse job/pid into (pid, recorded_start) or None if missing, unreadable,
    or malformed. recorded_start is an integer timestamp in 0..MAX_PROCESS_START
    when recorded, or None only for PID-only or literal '<pid> None' records."""
    try:
        with open(os.path.join(job, 'pid'), 'rb') as f:
            raw = f.read(257)
    except OSError:
        return None
    if len(raw) > 256:
        return None
    try:
        fields = raw.decode('ascii').split()
    except UnicodeDecodeError:
        return None
    if not fields or len(fields) > 2 or not fields[0].isdigit():
        return None
    pid = int(fields[0])
    if pid <= 0 or pid > 0x7fffffff:
        return None
    recorded = None
    if len(fields) == 2 and fields[1] != 'None':
        if not fields[1].isdigit():
            return None
        recorded = int(fields[1])
        if recorded > MAX_PROCESS_START:
            return None
    return pid, recorded


def runner_confirmed_dead(job):
    """True only when job/pid names a runner confirmed dead or replaced by a
    different process with a valid comparable start time. Missing, unreadable,
    malformed, or live/uncertain PIDs return False so cleanup never removes a
    live or uncertain job."""
    record = read_pid_record(job)
    if record is None:
        return False
    pid, recorded = record
    current = process_start(pid)
    if current is not None:
        return recorded is not None and current != recorded
    return not pid_alive(pid)


def remove_old_jobs(directory):
    try:
        names = os.listdir(directory)
    except OSError:
        return
    now = time.time()
    for name in names:
        job = os.path.join(directory, name)
        status_path = os.path.join(job, 'status')
        # Check for status before stat(job) so a finished job's age is always
        # measured after status existed (never using a stale pre-status mtime).
        has_status = os.path.exists(status_path)
        try:
            st = os.stat(job)
        except OSError:
            continue
        if now - st.st_mtime <= JOB_KEEP_SECONDS:
            continue
        if has_status:
            shutil.rmtree(job, ignore_errors=True)
            continue
        if runner_confirmed_dead(job):
            # Re-verify directory identity, age, and absence of status after
            # observing the runner dead so a long-running job that finished and
            # published status during cleanup is not removed.
            try:
                st2 = os.stat(job)
            except OSError:
                continue
            if (st2.st_ino == st.st_ino and st2.st_dev == st.st_dev
                    and time.time() - st2.st_mtime > JOB_KEEP_SECONDS
                    and not os.path.exists(status_path)):
                shutil.rmtree(job, ignore_errors=True)


def start(command, label, poll, shared):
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
             '--label', label, '--poll', str(poll)] + (['--shared'] if shared else []) + ['--'] + command,
            stdin=devnull, stdout=out, stderr=subprocess.STDOUT, start_new_session=True)
    write_atomically(os.path.join(job, 'pid'), '%d %s\n' % (runner.pid, process_start(runner.pid)))
    say('job %s started (log: %s)' % (job_id, log))
    say('wait for it with: %s wait %s' % (os.path.abspath(__file__), job_id))
    return 0


def run_job(job, command, label, poll, shared):
    """The background half of start: writes the job's state and, when the
    command ends, its exit status."""
    state = os.path.join(job, 'state')
    write_atomically(state, 'waiting for the build queue\n')
    say('command: %s%s' % (' '.join(command), ' (shared)' if shared else ''))
    status = run_in_queue(command, label, poll, shared=shared,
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
    found = holders(path)
    for shared, record in found:
        print('held%s by %s' % (' (shared)' if shared else '', describe(record, path)))
    if not found:
        print('free (%s)' % path)
    print('shared jobs run %d at a time (%s)' % (
        shared_limit(), 'by night: %s=1' % NIGHTLY_ENV if os.environ.get(NIGHTLY_ENV) == '1'
        else 'by day'))
    for place, (_name, record, suspended) in enumerate(live_tickets(path), 1):
        waited = max(0, int(time.time() - (record.get('arrived') or time.time())))
        print('waiting %d: pid %d for %dm%02ds%s%s: %s' % (
            place, record['pid'], waited // 60, waited % 60,
            ' (shared)' if record.get('shared') else '',
            ' (suspended, skipped)' if suspended else '',
            record.get('label') or ' '.join(record.get('command') or [])))
    return 0 if found else 1


def command_parser(prog, job=False):
    parser = argparse.ArgumentParser(prog=prog)
    if job:
        parser.add_argument('--job', required=True)
    parser.add_argument('--label', default='', help='what to call this run in messages')
    parser.add_argument('--poll', type=float, default=LOOK_SECONDS,
                        help='seconds between looks at the line, at most %d' % LOOK_SECONDS)
    parser.add_argument('--shared', action='store_true',
                        help='a build or targeted test run in its own lane, which may run beside '
                             'other shared jobs (see the header)')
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
        parser.add_argument('--seconds', type=float, default=WAIT_SECONDS)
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
        return start(command, args.label, args.poll, args.shared)
    if verb == '_job':
        return run_job(args.job, command, args.label, args.poll, args.shared)
    if not args.no_pid_line:
        say('pid %d' % os.getpid())
    return run_in_queue(command, args.label, args.poll, shared=args.shared)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
