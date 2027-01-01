#!/usr/bin/env python3
"""Keeps the migration's scratch from filling the disk.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
decisions.md, 2027-01-01). On 2026-12-31 the owner's disk filled and
stopped a night run; about 700 GB of it was scratch that nothing pruned:
lanes' tmp/ folders from finished work, and sanitizer and closing-check
run folders. The owner: “Please clean up some of the 700 gigs of scratch.
I can't have a full disk”.

What uses it, and where the pruning happens (one place each):
  - lane_clone.py clears a lane's tmp/ when the lane is acquired, and
    `lane_clone.py prune` clears every free lane's (clear_except below;
    the paths a lane keeps are listed in lane_clone.py).
  - sanitizer_tests.sh, just before it makes a run folder
    tmp/sanitizers/runs/<mode>-<time>, runs `scratch_prune.py runs`,
    which keeps the newest KEEP (3) earlier run folders of each mode and
    deletes the older ones. For a whole-suite run it then runs
    `scratch_prune.py check-free`, and refuses to start when the check
    fails (exit 28).
  - closing_checks.py, before it makes tmp/closing-checks/<time>, prunes
    those folders the same way (newest 3 earlier ones kept), prunes the
    sanitizer run folders as above, and then checks the free space.
The newest three of each kind are the whole retention rule: a verdict a
later session needs is in the closing checks' ledger, not in a run
folder. A run folder that may still be in progress is never pruned: one
without its marker (summary.txt in a sanitizer run folder, the file its
run starts writing once its tests have finished; result.txt in a closing
checks folder, written at the end) is pruned only once the time in its
name is more than 24 hours old (a build-only run, or one that stopped
before its summary, never writes the file). Files beside the run
folders (tmp/closing-checks/latest-result.txt, runner.lock, Build-x86_64/)
and folders whose names are not of the run form are left alone. When the
folder of run folders cannot be read, nothing in it is pruned (a warning
says why).

Deleting. Nothing is followed through a symbolic link: a link is removed
as a link, wherever it points, and a folder whose path is a link is not
entered. Nothing on another volume is entered or removed: an entry whose
device differs from the top folder's (a mount point) is left alone with a
warning. A folder or file that cannot be removed is reported and skipped;
pruning never fails the command that asked for it.

The free-space floor. check-free compares the space available on the
volume holding ROOT (the checkout's volume, where its tmp/ grows) with
SWIFT_MIGRATION_MIN_FREE_GB (gigabytes of 10^9 bytes, default 50; 0 turns
the check off; a value that is not a finite number of 0 or more is a
usage error). A whole suite writes several gigabytes of result bundles,
and a full disk stops every job on the machine, the owner's included.

Usage:
  scratch_prune.py runs [--root DIR] [--keep N]
                   prune ROOT/tmp/sanitizers/runs
  scratch_prune.py check-free [--root DIR]
                   exit 28 with a message when the volume has less free
                   space than the floor

ROOT defaults to the checkout this script belongs to.

Exit status: 0 done (runs always exits 0 unless its arguments are wrong);
28 check-free found less free space than the floor (the number is ENOSPC,
"no space left on device"); 2 usage error.

Python 3 standard library only.
"""

import argparse
import math
import os
import re
import stat
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))

KEEP = 3
# A run folder without its finished marker is left alone until the time in
# its name is this old, since its run may still be going.
UNFINISHED_SECONDS = 24 * 3600
EXIT_LOW_SPACE = 28
FLOOR_ENV = 'SWIFT_MIGRATION_MIN_FREE_GB'
DEFAULT_FLOOR_GB = 50.0
SANITIZER_RUNS = os.path.join('tmp', 'sanitizers', 'runs')
CLOSING_CHECKS = os.path.join('tmp', 'closing-checks')
# A sanitizer run folder is <mode>-<YYYYmmdd>-<HHMMSS>; a closing checks
# folder is <YYYYmmdd>-<HHMMSS>. The time is local and sorts as text.
SANITIZER_RUN_NAME = re.compile(r'^(?P<kind>[a-z][a-z-]*)-(?P<stamp>\d{8}-\d{6})$')
CLOSING_RUN_NAME = re.compile(r'^(?P<kind>)(?P<stamp>\d{8}-\d{6})$')
# The file that shows a run is past its tests: a sanitizer run starts
# writing summary.txt once its tests have finished, and closing_checks.py
# writes result.txt at its end.
SANITIZER_RUN_DONE = 'summary.txt'
CLOSING_RUN_DONE = 'result.txt'
# os.lstat, through a name the tests can replace to stand in for a mount point.
_lstat = os.lstat


def say(message):
    sys.stderr.write('scratch_prune: %s\n' % message)


def format_bytes(count):
    if count >= 10 ** 9:
        return '%.1f GB' % (count / 1e9)
    return '%.1f MB' % (count / 1e6)


# Deleting without following links.

def _allocated(st):
    """The bytes a file's removal gives back, counted once per file: a file
    with other hard links gives back nothing until its last link goes."""
    if stat.S_ISDIR(st.st_mode) or st.st_nlink <= 1:
        return st.st_blocks * 512
    return 0


def remove_path(path, errors, device):
    """Removes path and everything under it, never following a symbolic
    link and never entering or removing anything whose device is not
    device (another volume mounted inside); returns the bytes given back.
    Problems are appended to errors and skipped."""
    try:
        st = _lstat(path)
    except FileNotFoundError:
        return 0
    except OSError as e:
        errors.append('%s: %s' % (path, e.strerror))
        return 0
    if st.st_dev != device:
        errors.append('%s is on another volume (a mount point); left alone' % path)
        return 0
    freed = 0
    if stat.S_ISDIR(st.st_mode):
        try:
            # A folder its owner cannot write (Xcode leaves some read-only)
            # is made writable, so that its entries can be removed.
            if not os.access(path, os.R_OK | os.W_OK | os.X_OK):
                os.chmod(path, st.st_mode | stat.S_IRWXU)
            with os.scandir(path) as entries:
                children = [entry.path for entry in entries]
        except OSError as e:
            errors.append('%s: %s' % (path, e.strerror))
            return 0
        for child in children:
            freed += remove_path(child, errors, device)
        try:
            os.rmdir(path)
            freed += _allocated(st)
        except OSError as e:
            errors.append('%s: %s' % (path, e.strerror))
        return freed
    try:
        os.unlink(path)
        freed += _allocated(st)
    except OSError as e:
        errors.append('%s: %s' % (path, e.strerror))
    return freed


def clear_except(top, keep, errors):
    """Removes everything in the folder top except the paths in keep
    (relative to top, with / between components; a kept folder is kept
    whole), and the folders that lead to them. Returns the bytes given
    back. top itself is kept. A top that is a symbolic link is left alone
    and noted in errors; a top that is missing, or is not a folder, is left
    alone too."""
    try:
        st = _lstat(top)
    except FileNotFoundError:
        return 0
    except OSError as e:
        errors.append('%s: %s' % (top, e.strerror))
        return 0
    if stat.S_ISLNK(st.st_mode):
        errors.append('%s is a symbolic link; left alone' % top)
        return 0
    if not stat.S_ISDIR(st.st_mode):
        return 0
    device = st.st_dev
    tree = {}
    for relative in keep:
        node = tree
        parts = [p for p in relative.split('/') if p]
        for part in parts[:-1]:
            node = node.setdefault(part, {})
            if node is None:
                break
        else:
            node[parts[-1]] = None  # kept whole
    return _clear(top, tree, errors, device)


def _clear(folder, tree, errors, device):
    freed = 0
    try:
        with os.scandir(folder) as entries:
            names = [entry.name for entry in entries]
    except OSError as e:
        errors.append('%s: %s' % (folder, e.strerror))
        return 0
    for name in names:
        path = os.path.join(folder, name)
        if name in tree:
            below = tree[name]
            if below is None:
                continue
            try:
                st = _lstat(path)
            except FileNotFoundError:
                continue  # Removed since the listing: nothing to do.
            except OSError as e:
                errors.append('%s: %s' % (path, e.strerror))
                continue
            if stat.S_ISDIR(st.st_mode) and st.st_dev == device:
                freed += _clear(path, below, errors, device)
                continue
        freed += remove_path(path, errors, device)
    return freed


# Run folders.

def _finished_or_old(folder, stamp, marker, now):
    """Whether a run folder may be pruned: its run has written marker,
    or the time in its name is more than UNFINISHED_SECONDS old. A name
    whose time does not parse counts as new."""
    if os.path.lexists(os.path.join(folder, marker)):
        return True
    try:
        started = time.mktime(time.strptime(stamp, '%Y%m%d-%H%M%S'))
    except (ValueError, OverflowError):
        return False
    return now - started > UNFINISHED_SECONDS


def prune_run_folders(root, relative, pattern, marker, keep=KEEP):
    """In root/relative, keeps the newest keep folders of each kind whose
    names match pattern and removes the older ones, except any that may
    still be in progress (_finished_or_old). Returns (removed names, bytes
    given back, errors)."""
    parent = os.path.join(root, relative)
    errors = []
    if os.path.islink(parent) or not os.path.isdir(parent):
        return [], 0, errors
    kinds = {}
    try:
        device = _lstat(parent).st_dev
        with os.scandir(parent) as entries:
            for entry in entries:
                match = pattern.match(entry.name)
                if match and entry.is_dir(follow_symlinks=False):
                    kinds.setdefault(match.group('kind'), []).append((match.group('stamp'), entry.name))
    except OSError as e:
        errors.append('nothing pruned in %s: %s' % (parent, e.strerror or e))
        return [], 0, errors
    now = time.time()
    removed, freed = [], 0
    for runs in kinds.values():
        runs.sort()
        for stamp, name in runs[:max(0, len(runs) - keep)]:
            folder = os.path.join(parent, name)
            if not _finished_or_old(folder, stamp, marker, now):
                continue
            freed += remove_path(folder, errors, device)
            removed.append(name)
    return sorted(removed), freed, errors


def prune_sanitizer_runs(root, keep=KEEP):
    return prune_run_folders(root, SANITIZER_RUNS, SANITIZER_RUN_NAME, SANITIZER_RUN_DONE, keep)


def prune_closing_checks(root, keep=KEEP):
    return prune_run_folders(root, CLOSING_CHECKS, CLOSING_RUN_NAME, CLOSING_RUN_DONE, keep)


def report_pruned(where, result):
    removed, freed, errors = result
    if removed:
        say('removed %d old run folder(s) from %s, about %s: %s'
            % (len(removed), where, format_bytes(freed), ' '.join(removed)))
    for error in errors[:10]:
        say('warning: %s' % error)
    if len(errors) > 10:
        say('warning: ... and %d more' % (len(errors) - 10))


# Free space.

def floor_bytes():
    """The floor from SWIFT_MIGRATION_MIN_FREE_GB; raises ValueError when it
    is not a finite number of zero or more."""
    text = os.environ.get(FLOOR_ENV, '').strip()
    try:
        gigabytes = float(text) if text else DEFAULT_FLOOR_GB
    except ValueError:
        gigabytes = float('nan')
    if not math.isfinite(gigabytes) or gigabytes < 0:
        raise ValueError('%s must be a finite number of gigabytes, 0 or more, not %r' % (FLOOR_ENV, text))
    return int(gigabytes * 1e9)


def low_space_message(root):
    """None when the volume holding root has at least the floor free (or
    the floor is 0), else a sentence saying how much is free."""
    floor = floor_bytes()
    if floor == 0:
        return None
    st = os.statvfs(root)
    free = st.f_bavail * st.f_frsize
    if free >= floor:
        return None
    return ('only %s is free on the volume holding %s, below the floor of %s (%s); free some '
            'space (`lane_clone.py prune` clears free lanes\' scratch) or lower %s'
            % (format_bytes(free), root, format_bytes(floor), FLOOR_ENV, FLOOR_ENV))


def main(argv=None):
    parser = argparse.ArgumentParser(description='Prune migration scratch. See the header of this file.')
    sub = parser.add_subparsers(dest='command')
    sub.required = True
    p = sub.add_parser('runs', help='prune tmp/sanitizers/runs')
    p.add_argument('--root', default=os.path.dirname(os.path.dirname(HERE)))
    p.add_argument('--keep', type=int, default=KEEP)
    p = sub.add_parser('check-free', help='exit 28 when the volume is below the free-space floor')
    p.add_argument('--root', default=os.path.dirname(os.path.dirname(HERE)))
    args = parser.parse_args(argv)
    root = os.path.realpath(args.root)
    if args.command == 'runs':
        if args.keep < 1:
            parser.error('--keep must be at least 1')
        report_pruned(os.path.join(root, SANITIZER_RUNS), prune_sanitizer_runs(root, args.keep))
        return 0
    try:
        message = low_space_message(root)
    except (ValueError, OSError) as e:
        say('error: %s' % e)
        return 2
    if message:
        say('refusing to start: %s' % message)
        return EXIT_LOW_SPACE
    return 0


if __name__ == '__main__':
    sys.exit(main())
