#!/usr/bin/env python3
"""The ledger of the closing checks' results, shared by every checkout of
this repository on the machine.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
lifecycle.md section 5, the closing checks). The owner, 2026-12-13, after a
night that spent 1 h 50 min repeating closing checks a day session had
already passed on the same code, because the only record of what was owed
was prose in claims.md: “Do all six.” This ledger serves three of those six
proposals: never redo a check that already passed on the same code; let a
night skip its starting baseline whole suite when the code already passed
one; and let the closing checks run after the session, unattended
(closing_checks.py), with the next session reading the result.

Usage:
  closing_ledger.py [--ledger FILE] [--root DIR] status [REV] [--json] [--limit N]
  closing_ledger.py [--ledger FILE] [--root DIR] baseline-on-record [REV]
  closing_ledger.py [--ledger FILE] [--root DIR] record --check CHECK
        (--verdict VERDICT | --exit-status N) --log FILE --rev REV
        [--rev-range A..B] [--started TIME] [--ended TIME]
        [--tests-executed N] [--outside-baseline N] [--tests-verdict pass|fail]
        [--run-dir DIR] [--note TEXT] [--worktree CODE]
  closing_ledger.py [--ledger FILE] [--root DIR] worktree-code
  closing_ledger.py [--ledger FILE] path

The ledger. One append-only file of JSON lines, outside every checkout, so
that the owner's checkout and the nightly clone (different checkouts of the
same history) and their lanes share it: a check passed in one counts in the
others. Default: ~/.local/state/iterm2-swift-migration/closing-ledger.jsonl,
its directory created with mode 0700. SWIFT_MIGRATION_CLOSING_LEDGER names
another file, and --ledger overrides both (the tests use them). A ledger
inside a git work tree is refused, so that a checkout's own files never
hold it. Each record is written with one write(2) to a file opened for
appending, under an exclusive flock(2) on the file, so two writers never
interleave; when the file does not end with a newline (a write cut short),
the record starts with one, so it is never joined to the torn line. A line
that does not parse is skipped with a warning and never rewritten; nothing
is ever removed. Records are never seeded by hand for
past runs: a record is a check that ran, by closing_checks.py or by a person
who names its log with --log.

A record: v (the format, 1), check, verdict, commit (the commit checked; for
a range check its last commit), tree (that commit's tree, or null for a
whole suite recorded by an index that is no commit's tree), code (the code
fingerprint, below), suite_code (the suite fingerprint, below; absent in
records made before 2026-12-28), subject (the commit's subject), rev_range (range checks
only: "A..B", A excluded), counts (whatever the check reports:
tests_executed, outside_baseline, tests_verdict for a suite, warnings for a
build), started and ended (local ISO 8601 times), ended_epoch (the same
moment in seconds since the epoch, by which records are ordered, since the
text of a time sorts wrongly the night the clocks go back), seconds,
checkout (the
checkout that ran it), log (the evidence), run_dir (a sanitizer run's
directory), source ("closing_checks.py" or "by hand"), note, host.

The checks:
  Tree-wide, judged by the code they ran on:
    combined      sanitizer_tests.sh combined --parallel; it is also a plain
                  whole suite (counts.tests_verdict says whether its tests
                  passed)
    thread        sanitizer_tests.sh thread
    x86_64        the x86_64 build, with no compiler warning
    refresh       codedb/refresh.sh
    whole_suite   whole_suite.sh, the whole suite with the nullability
                  sanitizer (the starting baseline and the gate's whole
                  suite, each recorded by the run itself; not a closing
                  check)
  Per commit, for kind=port commits only, judged by the commit's hash or,
  failing that, by its patch-id (git patch-id --stable of the commit's own
  change, stored in the record), so that a port rebased, reworded or
  cherry-picked with the same change keeps its results. A rebase keeps the
  patch-id but can change what swift_ast_lints, which reads types from the
  surrounding code, would find; such a port is not linted again, and the
  build at the gate covers the rest:
    swift_lints, swift_ast_lints
  Over a range, information for a person, never part of a verdict:
    warning_survey, swift_interface (differences are for a person to explain)

Which commits owe lints. Every kind=port commit on HEAD's first-parent
line, within its newest LINT_WINDOW (2000) commits, authored on or after
LINTS_SINCE (2026-12-13, when this ledger began), and not reverted by a
later commit on the line, owes swift_lints and swift_ast_lints: each needs
its own passing or waived result, by hash or patch-id. Nothing else owes a
lint (phase0.md section 6), and nothing is forgiven for being pushed: a
failed result stays failed, and a lint that never ran stays owed, wherever
the commit now is.

The closing checks are combined, thread, x86_64, refresh and those lints;
all of them must pass for a commit to be clear.

Verdicts: pass, fail, stalled (a suite's watchdog stopped it, exit 124),
error (the check could not give a verdict: a tool error, a refresh that saw
a file change, a checkout that changed while the check ran), waived (only a
per-commit lint, swift_lints or swift_ast_lints, whose findings a person
judged not the commit's, with --note saying why; counts as passed and is
listed; a tree-wide check is never waived), and
review (an informational check found something for a person to read). For
each check the latest pass, fail or waived record on the code decides;
stalled and error records decide nothing and show only when nothing else is
on record.

What "the same code" means. A tree-wide check that passed on a commit counts
for every commit with the same code fingerprint: the SHA-256 of the commit's
`git ls-tree -r` entries (mode, type, object and path) other than the
documents. A document is a file whose path starts with docs/ or .claude/
(qualify_unit.py's DOCUMENT_PREFIXES, the same split refresh.sh uses for the
files the build and the classification read) and ends in .md or .txt, except
the three documents qualify_unit.py reads (refresh.sh's READ_DOCUMENTS:
reflective-sites.md, hot-paths.md, reserved.md; ModernTests' BindingCheckers
also reads reflective-sites.md). So two commits with the same tree have the
same code, and so do two commits that differ only in such documents (claims
.md, bugs/, release notes), but a change to a baseline (*.tsv under docs/,
which the sanitizer verdicts read), to a tool, a test, a submodule commit or
anything else is a change of code. The comparison needs no git object from
the checkout that wrote the record, so a pass in the nightly clone counts in
the owner's checkout even before its commits arrive there. The build machine
(Xcode, macOS) is not part of the key: every checkout here is on one
machine.

The suite fingerprint, by which only baseline-on-record judges, is the code
fingerprint without the iOS companion app's own files as well
(SUITE_IGNORED_PREFIXES: Companion/iTerm2Companion/, its .xcodeproj/, its
Tests/, Companion/tools/ and Companion/docs/). The Mac app's project names none of them and
the tests read none of them; the rest of Companion/ counts (the Mac app
builds the CompanionCore package, and ModernTests compiles and reads files
under Companion/Android/). Should the Mac app's project
(iTerm2.xcodeproj/project.pbxproj) ever name iTerm2Companion,
Companion/tools or Companion/docs, those files count again. The owner, 2026-12-28: the night's
baseline ran because an upstream commit had changed only the companion
app's version.

status [REV] (default HEAD) prints, for REV's code, each closing check as
passed, FAILED, not run, stalled or error, with the commit it ran on (and
"same code" when that commit is not REV), then the lints, then the commits
owed: those on REV's first-parent line newer than the latest commit that is
clear (every tree-wide check passed on its code, and no commit at or
before it in the window owes a lint, as "Which commits owe lints" says). A
lint that ended in error is owed, never failed. It walks back at most
--limit commits (default 500) for the owed list and says so when no commit
within them is clear.

Remarks on reverts. A port counts as reverted only when a later commit on
the line carries the line git revert writes, "This reverts commit <full
hash>.", at the start of a line, and that reverting commit was not itself
reverted. So: a message that merely quotes such a line marks the port
reverted (unlikely, since migration messages cite no hashes); a revert of a
revert brings the port back and it owes its lints again; beyond two levels
(a revert of that) the port stays owed though its change is gone, and its
swift_ast_lints ends in error with no migration file left, until a person
waives it.

Exit status: 0 every closing check passed for REV; 1 a check failed on REV's
code or a lint failed on an owed commit; 3 checks are owed (not run,
stalled or error); 2 usage or environment error.

baseline-on-record [REV] exits 0 when a whole suite passed on REV's code
with no nullability report outside the baseline, printing the record, and
1 when none did, so a night may skip its starting baseline (proposal 3). 2
on error. A record is on REV's code when its suite fingerprint is REV's or
its code fingerprint is (a record made before the suite fingerprint has
only the latter). The latest whole run on the code decides: a whole_suite or
combined record that ended with a verdict (pass or fail; never stalled or
error, which neither count nor cancel), which counts only when the verdict
is pass. A combined run whose
tests passed but whose nullability verdict failed does not count: since
2026-12-15 the gate's whole suite fails on such a report, so a night that
skipped its baseline would fail its first gate on a report it inherited.
A later failure cancels an earlier pass.

record appends one record for a check run by hand, with its log as
evidence (--log must name an existing file) and --rev naming the commit it
ran on. --exit-status maps a script's status to a verdict: 0 pass, 124
stalled, 2 and 75 error (a usage error, or whole_suite.sh --no-wait finding
the lock held: not test results), anything else fail. The four tree-wide checks are refused: a log
cannot show that a whole run covered a clean checkout (a targeted sanitizer
run exits 0 too), so they are run with closing_checks.py --only CHECK. A
whole_suite record (the starting baseline) is refused unless --rev is the
checkout's HEAD and the checkout (--root, the one that ran it) has no
change a build or test would see: no changed tracked file and no untracked
file in ModernTests/, PerformanceTests/ or sources/. A per-commit lint
(swift_lints, swift_ast_lints) is recorded by hand only as waived, with
--note; its pass or fail comes only from closing_checks.py, and the range
checks (warning_survey, swift_interface) are never recorded by
hand. Exit status 0 when written, 2 for a
usage error or a refusal.

record --check whole_suite --worktree CODE is the record a whole suite run
through whole_suite.sh makes of itself (sanitizer_tests.sh, asked by
SWIFT_MIGRATION_RECORD_WHOLE_SUITE=1), not one a person makes: the record's
code fingerprints are those of the checkout's index (the same as a commit's
with the same files), so that the gate's whole suite on its assembled tree,
staged in the full-suite lane and not yet committed, counts for the commits
that land that tree. CODE is what worktree-code printed when the run
started; when the index no longer has that code, or the files are no
longer the index, the verdict is error. commit is the checkout's HEAD
(--rev, default HEAD), for a person to read.

worktree-code prints the code fingerprint of the checkout's index, or
fails (2) naming why the files are not the index: a tracked file changed
and not staged, an untracked file in ModernTests/, PerformanceTests/ or
sources/, or an unmerged entry.

path prints the ledger's path.

Python 3 standard library only.
"""

import argparse
import datetime
import errno
import fcntl
import hashlib
import json
import os
import re
import socket
import subprocess
import sys

LEDGER_ENV = 'SWIFT_MIGRATION_CLOSING_LEDGER'
DEFAULT_LEDGER = os.path.join('~', '.local', 'state', 'iterm2-swift-migration', 'closing-ledger.jsonl')
FORMAT = 1

EXIT_PASSED = 0
EXIT_FAILED = 1
EXIT_USAGE = 2
EXIT_OWED = 3
# The owed commits status prints as text; --json gives them all.
OWED_SHOWN = 30

# The documents: paths under these prefixes (qualify_unit.py's
# DOCUMENT_PREFIXES) with these extensions, apart from READ_DOCUMENTS.
DOCUMENT_PREFIXES = ('docs/', '.claude/')
DOCUMENT_EXTENSIONS = ('.md', '.txt')
# The documents that qualify_unit.py, and so the code database's
# classification, reads (refresh.sh's READ_DOCUMENTS); ModernTests reads the
# first one as well.
READ_DOCUMENTS = ('docs/swift-migration/reflective-sites.md', 'docs/swift-migration/hot-paths.md',
                  'docs/swift-migration/reserved.md')
# The iOS companion app's own Xcode project, sources, tests, tools and
# release notes. The
# Mac app's project names none of them, and the tests read none of them, so
# the suite fingerprint (the baseline's) leaves them out. The rest of
# Companion/ counts: the Mac app builds the CompanionCore package, and
# ModernTests compiles a file from Companion/Android/tools and reads the
# Android golden files.
SUITE_IGNORED_PREFIXES = ('Companion/iTerm2Companion/', 'Companion/iTerm2Companion.xcodeproj/',
                          'Companion/iTerm2CompanionTests/', 'Companion/tools/', 'Companion/docs/')
# If the Mac app's project ever names one of these, the paths above count
# again, because the build could then read them.
MAC_PROJECT = 'iTerm2.xcodeproj/project.pbxproj'
SUITE_IGNORED_NAMES = (b'iTerm2Companion', b'Companion/tools', b'Companion/docs')

TREE_CHECKS = ('combined', 'thread', 'x86_64', 'refresh')
COMMIT_CHECKS = ('swift_lints', 'swift_ast_lints')
RANGE_CHECKS = ('warning_survey', 'swift_interface')
# The per-commit lints are owed by kind=port commits authored at or after
# this local time, the day this ledger began: the night sessions had run the
# lints by hand over every earlier port (the night report of 2026-12-13).
LINTS_SINCE = '2026-12-13T00:00:00'
# How many commits of HEAD's first-parent line are searched for ports that
# owe lints: about six weeks at this tree's 40 to 50 commits a day, and a few
# seconds to read. A port older than that is no longer reported.
LINT_WINDOW = 2000
CHECKS = TREE_CHECKS + ('whole_suite',) + COMMIT_CHECKS + RANGE_CHECKS
VERDICTS = ('pass', 'fail', 'stalled', 'error', 'waived', 'review')
CONCLUSIVE = ('pass', 'fail', 'waived')
PASSING = ('pass', 'waived')


class LedgerError(Exception):
    pass


# --- Paths and documents --------------------------------------------------------

def ledger_path(explicit):
    if explicit:
        return explicit
    return os.environ.get(LEDGER_ENV) or os.path.expanduser(DEFAULT_LEDGER)


def is_document(path):
    """Whether a repository path is a document no build, test or check reads.
    A path git printed quoted (it holds an unusual character) is code, the
    safe direction."""
    if path in READ_DOCUMENTS:
        return False
    return path.startswith(DOCUMENT_PREFIXES) and path.endswith(DOCUMENT_EXTENSIONS)


def inside_work_tree(directory):
    """Whether directory, or the nearest existing ancestor, is inside a git
    work tree."""
    probe = os.path.abspath(directory)
    while not os.path.isdir(probe):
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent
    proc = subprocess.run(['git', '-C', probe, 'rev-parse', '--is-inside-work-tree'], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, universal_newlines=True,
                          env=dict(os.environ, GIT_OPTIONAL_LOCKS='0'))
    return proc.returncode == 0 and proc.stdout.strip() == 'true'


# --- Git ------------------------------------------------------------------------

def git(root, *args):
    env = dict(os.environ, GIT_OPTIONAL_LOCKS='0')
    proc = subprocess.run(['git', '-C', root] + list(args), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          universal_newlines=True, env=env)
    if proc.returncode != 0:
        raise LedgerError('git %s failed in %s: %s' % (' '.join(args), root, proc.stderr.strip()))
    return proc.stdout


def resolve(root, rev):
    """The full hash of the commit rev names, or None when the checkout has
    no such commit."""
    proc = subprocess.run(['git', '-C', root, 'rev-parse', '--verify', '--quiet', '%s^{commit}' % rev],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True,
                          env=dict(os.environ, GIT_OPTIONAL_LOCKS='0'))
    return proc.stdout.strip() if proc.returncode == 0 else None


def code_fingerprint(root, rev):
    """The SHA-256 of rev's tree entries other than the documents, read as a
    stream from git ls-tree."""
    return digest_entries(['git', '-C', root, 'ls-tree', '-r', '-z', '--full-tree', rev], root, False,
                          lambda entry: entry)[0]


def fingerprints(root, rev):
    """(code, suite code) of rev: the code fingerprint, and the suite
    fingerprint, which also leaves out the companion app's own files unless
    the Mac app's project names them."""
    ignore = not mentions(root, '%s:%s' % (rev, MAC_PROJECT), SUITE_IGNORED_NAMES)
    return digest_entries(['git', '-C', root, 'ls-tree', '-r', '-z', '--full-tree', rev], root, ignore,
                          lambda entry: entry)


def worktree_fingerprints(root):
    """(code, suite code) of the checkout's index, which are those of a commit
    with the same files, for a run that tested files not yet committed.
    Raises LedgerError when the index is not what a build or a test sees:
    a tracked file changed and not staged, an untracked file where the build
    compiles every file, or an unmerged entry."""
    top = git(root, 'rev-parse', '--show-toplevel').strip()
    problems = ['changed and not staged %s' % path
                for path in git(top, 'diff', '--name-only', '-z').split('\0') if path]
    problems += [p for p in dirty(top) if p.startswith('untracked ')]
    if problems:
        raise LedgerError('the files in %s are not its index: %s' % (top, ', '.join(problems[:10])))

    def as_tree_entry(entry):
        # git ls-files -s prints "mode object stage\tpath"; git ls-tree
        # prints "mode type object\tpath", the form the fingerprint hashes.
        meta, tab, path = entry.partition(b'\t')
        mode, obj, stage = meta.split(b' ')
        if stage != b'0':
            raise LedgerError('%s has an unmerged entry: %s' % (top, path.decode('utf-8', 'replace')))
        kind = b'commit' if mode == b'160000' else b'blob'
        return b'%s %s %s\t%s' % (mode, kind, obj, path)
    ignore = not mentions(top, ':%s' % MAC_PROJECT, SUITE_IGNORED_NAMES)
    return digest_entries(['git', '-C', top, 'ls-files', '-s', '-z'], top, ignore, as_tree_entry)


def mentions(root, blob, names):
    """Whether the blob git names by blob (absent counts as not) holds any
    of names, read as a stream."""
    env = dict(os.environ, GIT_OPTIONAL_LOCKS='0')
    longest = max(len(n) for n in names)
    with subprocess.Popen(['git', '-C', root, 'cat-file', 'blob', blob], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, env=env) as proc:
        tail = b''
        found = False
        while not found:
            chunk = proc.stdout.read(1 << 16)
            if not chunk:
                break
            window = tail + chunk
            found = any(n in window for n in names)
            tail = window[-longest:]
        proc.stdout.close()
    return found


def digest_entries(argv, root, ignore_companion, to_tree_entry):
    """(code, suite code): the SHA-256 of the tree entries argv prints, other
    than the documents, and the same without the companion app's own files
    when ignore_companion. Read as a stream."""
    code, suite = hashlib.sha256(), hashlib.sha256()
    env = dict(os.environ, GIT_OPTIONAL_LOCKS='0')
    with subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env) as proc:
        pending = b''
        while True:
            chunk = proc.stdout.read(1 << 16)
            if not chunk:
                break
            pending += chunk
            entries = pending.split(b'\0')
            pending = entries.pop()
            for entry in entries:
                entry = to_tree_entry(entry)
                _, _, raw = entry.partition(b'\t')
                path = raw.decode('utf-8', 'surrogateescape')
                if is_document(path):
                    continue
                code.update(entry + b'\0')
                if not (ignore_companion and path.startswith(SUITE_IGNORED_PREFIXES)):
                    suite.update(entry + b'\0')
        err = proc.stderr.read()
    if proc.returncode != 0:
        raise LedgerError('%s failed in %s: %s' % (' '.join(argv[3:]), root, err.decode(errors='replace').strip()))
    if pending:
        raise LedgerError('%s ended in the middle of an entry' % ' '.join(argv[3:]))
    return code.hexdigest(), suite.hexdigest()


# The directories where Xcode compiles every file, tracked or not
# (refresh.sh's SYNCED), and the app's sources.
COMPILED_DIRECTORIES = ('ModernTests/', 'PerformanceTests/', 'sources/')


def dirty(root):
    """Why the checkout's files are not its HEAD commit, as far as a build
    or a test sees them: each changed tracked file, and each untracked file
    where the build compiles every file. Empty when they are."""
    out = git(root, 'status', '--porcelain=v1', '-z', '--untracked-files=all')
    problems = []
    for entry in out.split('\0'):
        if not entry:
            continue
        code, path = entry[:2], entry[3:]
        if code == '??':
            if path.startswith(COMPILED_DIRECTORIES):
                problems.append('untracked %s' % path)
        elif path:
            problems.append('changed %s' % path)
    return problems


# --- Records --------------------------------------------------------------------

def now_iso():
    return datetime.datetime.now().astimezone().replace(microsecond=0).isoformat()


def moment(text):
    """Seconds since the epoch of an ISO 8601 time (local time when it has
    no offset), so that records compare by when they happened: as text, a
    time after the clocks go back sorts before one just before."""
    try:
        return datetime.datetime.fromisoformat(text).astimezone().timestamp()
    except (TypeError, ValueError):
        return 0.0


def record_moment(record):
    epoch = record.get('ended_epoch')
    if isinstance(epoch, (int, float)):
        return float(epoch)
    return moment(record.get('ended'))


def make_record(root, check, verdict, rev='HEAD', rev_range=None, counts=None, started=None, ended=None,
                log=None, run_dir=None, source='closing_checks.py', note=None, seconds=None, worktree=None):
    """A record of check on rev, or, with worktree (a whole suite only), on
    the checkout's index: worktree is the code worktree-code printed when
    the run started, and when the index no longer has that code the verdict
    becomes error."""
    if check not in CHECKS:
        raise LedgerError('unknown check %r; the checks are %s' % (check, ', '.join(CHECKS)))
    if verdict not in VERDICTS:
        raise LedgerError('unknown verdict %r; the verdicts are %s' % (verdict, ', '.join(VERDICTS)))
    if verdict == 'waived' and check not in COMMIT_CHECKS:
        raise LedgerError('only a per-commit lint (%s) can be waived; a tree-wide check that failed is '
                          'fixed or reverted, never waived' % ', '.join(COMMIT_CHECKS))
    if verdict == 'waived' and not note:
        raise LedgerError('a waived verdict needs a note saying why')
    commit = resolve(root, rev)
    if commit is None:
        raise LedgerError('%s names no commit in %s' % (rev, root))
    if rev_range is not None:
        first, sep, last = rev_range.partition('..')
        if not sep:
            raise LedgerError('a range is written A..B: %r' % rev_range)
        a, b = resolve(root, first or 'HEAD'), resolve(root, last or 'HEAD')
        if a is None or b is None:
            raise LedgerError('the range %s names no commit in %s' % (rev_range, root))
        rev_range = '%s..%s' % (a, b)
        commit = b
    ended = ended or now_iso()
    tree = git(root, 'rev-parse', '%s^{tree}' % commit).strip()
    if worktree is None:
        code, suite_code = fingerprints(root, commit)
    else:
        if check != 'whole_suite':
            raise LedgerError('only a whole suite is recorded by the content of a checkout\'s index')
        try:
            code, suite_code = worktree_fingerprints(root)
        except LedgerError as e:
            code, suite_code = worktree, None
            verdict, note = 'error', 'the checkout changed while the suite ran: %s' % e
        if code != worktree:
            code, suite_code = worktree, None
            verdict, note = 'error', 'the checkout\'s index changed while the suite ran'
        if verdict != 'error' and code != fingerprints(root, commit)[0]:
            # The files tested are not a commit's tree.
            tree = None
            note = note or 'the checkout\'s index, with changes not committed on top of the commit'
    record = {'ended_epoch': moment(ended), 'v': FORMAT, 'check': check, 'verdict': verdict, 'commit': commit,
              'tree': tree, 'code': code, 'suite_code': suite_code,
              'subject': git(root, 'log', '-1', '--format=%s', commit).strip(),
              'rev_range': rev_range, 'counts': dict(counts or {}), 'started': started or ended, 'ended': ended,
              'seconds': seconds, 'checkout': os.path.realpath(root), 'log': log, 'run_dir': run_dir,
              'source': source, 'note': note, 'host': socket.gethostname()}
    if check in COMMIT_CHECKS:
        record['patch_id'] = patch_id(root, commit)
    return record


def patch_id(root, sha):
    """git patch-id --stable of the commit's own change, or None when it
    changes nothing: the same change has the same patch-id after a rebase,
    a reword or a cherry-pick, though the commit's hash differs."""
    env = dict(os.environ, GIT_OPTIONAL_LOCKS='0')
    with subprocess.Popen(['git', '-C', root, 'show', '--format=', '--no-color', '--no-ext-diff', sha],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env) as show:
        proc = subprocess.run(['git', '-C', root, 'patch-id', '--stable'], stdin=show.stdout,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
    if show.returncode != 0 or proc.returncode != 0:
        raise LedgerError('git patch-id of %s failed in %s' % (sha, root))
    fields = proc.stdout.decode().split()
    return fields[0] if fields else None


def append(path, record):
    """Appends one record: one write(2) under an exclusive lock."""
    directory = os.path.dirname(os.path.abspath(path))
    if inside_work_tree(directory):
        raise LedgerError('the ledger %s would be inside a git work tree; it belongs outside every checkout' % path)
    os.makedirs(directory, mode=0o700, exist_ok=True)
    line = (json.dumps(record, sort_keys=True) + '\n').encode('utf-8')
    fd = os.open(path, os.O_RDWR | os.O_APPEND | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        # A write cut short leaves a last line with no newline; start a new
        # line so that this record is not joined to it and lost with it.
        size = os.fstat(fd).st_size
        if size and os.pread(fd, 1, size - 1) != b'\n':
            line = b'\n' + line
        written = 0
        while written < len(line):
            written += os.write(fd, line[written:])
    finally:
        os.close(fd)


def read_records(path, bad=None):
    """The ledger's records in order, read line by line under a shared lock.
    A line that does not parse is skipped, and appended to bad when given."""
    try:
        f = open(path, 'rb')
    except FileNotFoundError:
        return
    with f:
        fcntl.flock(f.fileno(), fcntl.LOCK_SH)
        for number, raw in enumerate(f, 1):
            try:
                record = json.loads(raw.decode('utf-8'))
                if not isinstance(record, dict) or 'check' not in record or 'verdict' not in record:
                    raise ValueError('not a record')
            except ValueError:
                if bad is not None:
                    bad.append(number)
                continue
            yield record


# --- History --------------------------------------------------------------------

class Commit:
    def __init__(self, sha, tree, subject, trailers, root=None, author_epoch=0):
        self.sha = sha
        self.author_epoch = author_epoch
        self.tree = tree
        self.subject = subject
        self.trailers = trailers
        self.root = root
        self.touches_code = False
        self.code = None
        # Set when a later commit on the line reverted this one (see
        # mark_reverts).
        self.reverted_by = None
        self._patch_id = False

    @property
    def patch_id(self):
        if self._patch_id is False:
            self._patch_id = patch_id(self.root, self.sha)
        return self._patch_id

    @property
    def kinds(self):
        return [m.group(1) for t in self.trailers for m in [re.search(r'\bkind=(\S+)', t)] if m]

    @property
    def needs_lints(self):
        # phase0.md section 6: the closing lints run over port commits only.
        # A fix commit's findings on lines it did not change are not the
        # fix's (bugs.md, 2026-12-13), and the other kinds are not ports.
        # A port that a later commit on the line reverted is no longer in
        # the code, so its lints are not owed; nor are those of a port from
        # before the ledger began.
        return ('port' in self.kinds and self.reverted_by is None
                and self.author_epoch >= moment(LINTS_SINCE))

    @property
    def needs_ast_lints(self):
        return self.needs_lints


def first_parent_history(root, rev, limit):
    """REV and its first-parent ancestors, newest first, at most limit, each
    with its Swift-Port trailers and whether it changed a file that is not a
    document."""
    fmt = '%x1e%H%x1f%T%x1f%at%x1f%s%x1f%(trailers:key=Swift-Port,valueonly,separator=%x1d)'
    env = dict(os.environ, GIT_OPTIONAL_LOCKS='0')
    commits = []
    with subprocess.Popen(['git', '-C', root, 'log', '--first-parent', '--diff-merges=first-parent',
                           '--name-only', '-n', str(limit), '--format=' + fmt, rev, '--'],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True, env=env) as proc:
        for line in proc.stdout:
            line = line.rstrip('\n')
            if line.startswith('\x1e'):
                sha, tree, author, subject, trailers = line[1:].split('\x1f', 4)
                commits.append(Commit(sha, tree, subject,
                                      [t.strip() for t in trailers.split('\x1d') if t.strip()], root=root,
                                      author_epoch=int(author)))
            elif line and commits and not is_document(line):
                commits[-1].touches_code = True
        err = proc.stderr.read()
    if proc.returncode != 0:
        raise LedgerError('git log %s failed in %s: %s' % (rev, root, err.strip()))
    mark_reverts(root, rev, limit, commits)
    return commits


REVERT_LINE = re.compile(r'^This reverts commit ([0-9a-f]{40})\.', re.MULTILINE)


def mark_reverts(root, rev, limit, commits):
    """Sets reverted_by on each commit that a newer commit on the line
    reverted, read conservatively: only from the line git revert writes,
    "This reverts commit <full hash>.", and not when the reverting commit was
    itself reverted (the change is back), so a doubtful case stays owed."""
    out = git(root, 'log', '--first-parent', '-n', str(limit), '-E', '--grep=^This reverts commit [0-9a-f]{40}',
              '--format=%x1e%H%n%B', rev, '--')
    reverts = {}
    for chunk in out.split('\x1e'):
        if not chunk.strip():
            continue
        sha, _, body = chunk.partition('\n')
        reverts[sha.strip()] = REVERT_LINE.findall(body)
    undone = {target for targets in reverts.values() for target in targets}
    by_sha = {c.sha: c for c in commits}
    for reverter, targets in reverts.items():
        if reverter in undone:
            continue
        for target in targets:
            if target in by_sha:
                by_sha[target].reverted_by = reverter


def fill_code(root, commits, upto):
    """Computes the code fingerprint of commits[0..upto], reusing a newer
    commit's when the commits between changed only documents."""
    for i in range(upto + 1):
        if commits[i].code is not None:
            continue
        if i > 0 and not commits[i - 1].touches_code and commits[i - 1].code is not None:
            commits[i].code = commits[i - 1].code
        else:
            commits[i].code = code_fingerprint(root, commits[i].sha)


# --- Judging --------------------------------------------------------------------

class Index:
    """The ledger read once: tree-wide records by code, per-commit records by
    (check, commit), and range records by their last commit."""

    def __init__(self, records):
        self.by_code = {}
        self.by_commit = {}
        self.by_patch = {}
        self.by_suite_code = {}
        for r in records:
            check = r.get('check')
            if check in TREE_CHECKS or check == 'whole_suite':
                self.by_code.setdefault((check, r.get('code')), []).append(r)
                if r.get('suite_code'):
                    self.by_suite_code.setdefault((check, r['suite_code']), []).append(r)
            elif check in COMMIT_CHECKS:
                self.by_commit.setdefault((check, r.get('commit')), []).append(r)
                if r.get('patch_id'):
                    self.by_patch.setdefault((check, r['patch_id']), []).append(r)

    @staticmethod
    def decide(records):
        """(verdict, record): the latest conclusive record, else the latest
        record, else (None, None)."""
        if not records:
            return None, None
        ordered = sorted(enumerate(records), key=lambda p: (record_moment(p[1]), p[0]))
        conclusive = [r for _, r in ordered if r.get('verdict') in CONCLUSIVE]
        chosen = conclusive[-1] if conclusive else ordered[-1][1]
        return chosen.get('verdict'), chosen

    def tree_verdict(self, check, code):
        return self.decide(self.by_code.get((check, code), []))

    def commit_verdict(self, check, commit):
        """The verdict on a commit (a Commit, or a hash): its own records
        and, for a Commit, those of the same change under another hash (the
        same patch-id: a rebase, a reword or a cherry-pick)."""
        if isinstance(commit, str):
            return self.decide(self.by_commit.get((check, commit), []))
        records = list(self.by_commit.get((check, commit.sha), []))
        if self.by_patch:
            pid = commit.patch_id
            if pid:
                records += [r for r in self.by_patch.get((check, pid), []) if r.get('commit') != commit.sha]
        return self.decide(records)

    def baseline(self, code, suite_code=None):
        """The record showing a whole suite passed on the same code with no nullability report outside the
        baseline, or None. A record is on the same code when its suite code is suite_code or its code is code (the
        same code always has the same suite code, and a record made before the suite fingerprint has only its
        code). The latest whole_suite or combined
        record that ended with a verdict (pass or fail, never stalled or error) decides, and counts only when its
        verdict is pass: a combined run whose tests passed but whose nullability verdict failed would leave the
        next gate's whole suite failing on what it inherited. A later failure cancels an earlier pass."""
        runs = []
        for check in ('whole_suite', 'combined'):
            same = list(self.by_code.get((check, code), []))
            same += [r for r in self.by_suite_code.get((check, suite_code), []) if r.get('code') != code]
            for i, r in enumerate(same):
                if r.get('verdict') not in ('pass', 'fail'):
                    continue
                passed = r.get('verdict') == 'pass'
                runs.append((record_moment(r), i, passed, r))
        if not runs:
            return None
        runs.sort(key=lambda run: (run[0], run[1]))
        _, _, passed, record = runs[-1]
        return record if passed else None


def lint_needs(commit):
    """The per-commit lints a commit needs: swift_lints and swift_ast_lints
    for a kind=port commit, nothing for any other commit (fix, improve,
    tool, dossier, test and the rest, and commits with no trailer)."""
    needed = []
    if commit.needs_lints:
        needed.append('swift_lints')
    if commit.needs_ast_lints:
        needed.append('swift_ast_lints')
    return needed


def lint_problems(index, commit):
    """[(check, 'fail' or 'owed')] for each lint the commit needs that has
    not passed or been waived."""
    problems = []
    for check in lint_needs(commit):
        verdict, _ = index.commit_verdict(check, commit)
        if verdict not in PASSING:
            problems.append((check, 'fail' if verdict == 'fail' else 'owed'))
    return problems


def lint_state(index, commit):
    """None when every lint the commit needs has passed or been waived;
    otherwise 'fail' if one failed, else 'owed'."""
    problems = lint_problems(index, commit)
    if not problems:
        return None
    return 'fail' if any(state == 'fail' for _, state in problems) else 'owed'


def lints_clear(index, commits):
    """For each position i of commits (newest first), whether the lints are
    clear through commits[i]: no commit from i to the oldest in the list owes
    a lint. Returns a list of booleans."""
    clear = [False] * len(commits)
    below = True
    for i in range(len(commits) - 1, -1, -1):
        below = below and lint_state(index, commits[i]) is None
        clear[i] = below
    return clear


def evaluate(root, index, rev, limit):
    """What status prints, as a dict."""
    head = resolve(root, rev)
    if head is None:
        raise LedgerError('%s names no commit in %s' % (rev, root))
    commits = first_parent_history(root, head, max(limit, LINT_WINDOW))
    fill_code(root, commits, 0)
    code = commits[0].code
    checks = []
    failed = False
    for check in TREE_CHECKS:
        verdict, record = index.tree_verdict(check, code)
        entry = {'check': check, 'verdict': verdict or 'not run'}
        if record:
            entry.update(commit=record['commit'], subject=record.get('subject'), ended=record.get('ended'),
                         checkout=record.get('checkout'), log=record.get('log'),
                         same_code=record['commit'] != head, counts=record.get('counts'))
        checks.append(entry)
        if verdict == 'fail':
            failed = True
    clear_lints = lints_clear(index, commits)
    # The newest commit at which every check is clear, within limit.
    clear_at = None
    for i, c in enumerate(commits[:limit]):
        if not clear_lints[i]:
            continue
        fill_code(root, commits, i)
        if all(index.tree_verdict(check, c.code)[0] in PASSING for check in TREE_CHECKS):
            clear_at = i
            break
    owed_commits = commits[:clear_at] if clear_at is not None else commits[:limit]
    unclear = []
    for c in commits:
        problems = lint_problems(index, c)
        if problems:
            state = 'fail' if any(s == 'fail' for _, s in problems) else 'owed'
            unclear.append({'commit': c.sha, 'subject': c.subject, 'state': state, 'trailers': c.trailers,
                            'checks': ['%s %s' % (check, s) for check, s in problems]})
            if state == 'fail':
                failed = True
    lints = {'clear': clear_lints[0] if commits else False, 'commits': unclear}
    result = {'rev': head, 'code': code, 'checks': checks, 'lints': lints,
              'clear_at': commits[clear_at].sha if clear_at is not None else None,
              'owed': [{'commit': c.sha, 'subject': c.subject, 'trailers': c.trailers} for c in owed_commits],
              'owed_complete': clear_at is not None, 'limit': limit}
    if failed:
        result['exit'] = EXIT_FAILED
    elif clear_at == 0:
        result['exit'] = EXIT_PASSED
    else:
        result['exit'] = EXIT_OWED
    return result


def print_status(result, out):
    names = {'pass': 'passed', 'waived': 'passed (waived)', 'fail': 'FAILED', 'not run': 'not run',
             'stalled': 'stalled', 'error': 'error'}
    out.write('Closing checks for %s:\n' % result['rev'][:10])
    for entry in result['checks']:
        line = '  %s: %s' % (entry['check'], names.get(entry['verdict'], entry['verdict']))
        if entry.get('commit'):
            line += ' on %s (%s), %s' % (entry['commit'][:10], entry.get('subject') or '', entry.get('ended') or '')
            if entry.get('same_code'):
                line += ', same code'
            if entry.get('log'):
                line += '; log %s' % entry['log']
        out.write(line + '\n')
    lints = result['lints']
    if lints['clear']:
        out.write('  lints: every port commit since %s has passed (or was waived)\n' % LINTS_SINCE[:10])
    else:
        any_failed = any(p['state'] == 'fail' for p in lints['commits'])
        out.write('  lints: %s\n' % ('FAILED' if any_failed else 'owed'))
        for p in lints['commits'][:OWED_SHOWN]:
            out.write('    %s %s: %s [%s]\n'
                      % (p['commit'][:10], p['subject'], ', '.join(p['checks']), '; '.join(p['trailers'])))
        if len(lints['commits']) > OWED_SHOWN:
            out.write('    ... and %d more commits owing lints (--json lists them all)\n'
                      % (len(lints['commits']) - OWED_SHOWN))
    if not result['owed']:
        out.write('owed: none\n')
    else:
        if result['owed_complete']:
            out.write('owed: %d commit(s) since %s, the last commit at which every check passed:\n'
                      % (len(result['owed']), result['clear_at'][:10]))
        else:
            out.write('owed: no commit within the last %d passed every check; all of them are owed:\n'
                      % result['limit'])
        for c in result['owed'][:OWED_SHOWN]:
            trailer = (' [%s]' % '; '.join(c['trailers'])) if c['trailers'] else ''
            out.write('  %s %s%s\n' % (c['commit'][:10], c['subject'], trailer))
        if len(result['owed']) > OWED_SHOWN:
            out.write('  ... and %d more (--json lists them all)\n' % (len(result['owed']) - OWED_SHOWN))
    verdict = {EXIT_PASSED: 'PASSED', EXIT_FAILED: 'FAILED', EXIT_OWED: 'OWED'}[result['exit']]
    out.write('Verdict: %s\n' % verdict)


# --- Command line ---------------------------------------------------------------

def parse_time(text):
    if text is None:
        return None
    try:
        return datetime.datetime.fromisoformat(text).astimezone().replace(microsecond=0).isoformat()
    except ValueError:
        raise LedgerError('not an ISO 8601 time: %r' % text)


def main(argv):
    parser = argparse.ArgumentParser(description='The ledger of the closing checks (see the header).')
    parser.add_argument('--ledger', help='the ledger file (default: $%s or %s)' % (LEDGER_ENV, DEFAULT_LEDGER))
    parser.add_argument('--root', default=os.getcwd(), help='the checkout (default: the current directory)')
    sub = parser.add_subparsers(dest='command')
    sp = sub.add_parser('status')
    sp.add_argument('rev', nargs='?', default='HEAD')
    sp.add_argument('--json', action='store_true')
    sp.add_argument('--limit', type=int, default=500)
    sp = sub.add_parser('baseline-on-record')
    sp.add_argument('rev', nargs='?', default='HEAD')
    sp = sub.add_parser('record')
    sp.add_argument('--check', required=True, choices=CHECKS)
    group = sp.add_mutually_exclusive_group(required=True)
    group.add_argument('--verdict', choices=VERDICTS)
    group.add_argument('--exit-status', type=int)
    sp.add_argument('--log', required=True)
    sp.add_argument('--rev', help='the commit the check ran on (required)')
    sp.add_argument('--rev-range')
    sp.add_argument('--started')
    sp.add_argument('--ended')
    sp.add_argument('--tests-executed', type=int)
    sp.add_argument('--outside-baseline', type=int)
    sp.add_argument('--tests-verdict', choices=('pass', 'fail'))
    sp.add_argument('--run-dir')
    sp.add_argument('--note')
    sp.add_argument('--worktree', metavar='CODE', help='a whole suite run on the checkout\'s index, whose code '
                    'worktree-code printed when the run started')
    sub.add_parser('worktree-code')
    sub.add_parser('path')
    try:
        args = parser.parse_args(argv)
    except SystemExit as e:
        return EXIT_USAGE if e.code else 0
    if args.command is None:
        parser.print_usage(sys.stderr)
        return EXIT_USAGE
    path = ledger_path(args.ledger)
    root = os.path.abspath(args.root)
    try:
        if args.command == 'path':
            print(path)
            return 0
        if args.command == 'record':
            if args.check in RANGE_CHECKS:
                print('error: %s is recorded only by closing_checks.py, which runs the lints of the range'
                      % args.check, file=sys.stderr)
                return EXIT_USAGE
            if args.check in TREE_CHECKS:
                print('error: %s is not recorded by hand: a log cannot show that a whole run covered a clean '
                      'checkout; run closing_checks.py --only %s, which checks that and records the result'
                      % (args.check, args.check), file=sys.stderr)
                return EXIT_USAGE
            if args.worktree is not None and args.check != 'whole_suite':
                print('error: --worktree records a whole suite only', file=sys.stderr)
                return EXIT_USAGE
            if args.worktree is not None:
                # The run's own record (sanitizer_tests.sh): the code is the
                # index's, checked against the code at the run's start.
                args.rev = args.rev or 'HEAD'
            elif args.rev is None:
                print('error: --rev must name the commit the check ran on', file=sys.stderr)
                return EXIT_USAGE
            if args.check == 'whole_suite' and args.worktree is None:
                head = resolve(root, 'HEAD')
                if resolve(root, args.rev) != head:
                    print('error: a whole_suite record is made in the checkout that ran it, right after it '
                          'ran: --rev %s is not HEAD (%s) of %s' % (args.rev, (head or '')[:10], root),
                          file=sys.stderr)
                    return EXIT_USAGE
                problems = dirty(root)
                if problems:
                    print('error: %s has changes the suite would have tested instead of HEAD: %s'
                          % (root, ', '.join(problems[:10])), file=sys.stderr)
                    return EXIT_USAGE
            if not os.path.isfile(args.log):
                print('error: --log must name the run\'s log, an existing file: %s' % args.log, file=sys.stderr)
                return EXIT_USAGE
            verdict = args.verdict
            if verdict is None:
                status = args.exit_status
                # 2 (usage) and 75 (the whole-suite lock held, with
                # --no-wait) are not test results.
                verdict = 'pass' if status == 0 else 'stalled' if status == 124 else \
                    'error' if status in (2, 75) else 'fail'
            if args.check in COMMIT_CHECKS and verdict != 'waived':
                print('error: a per-commit lint is recorded by hand only as waived, with --note saying why its '
                      'findings are not the commit\'s; closing_checks.py runs the lints and records their results',
                      file=sys.stderr)
                return EXIT_USAGE
            counts = {}
            for key in ('tests_executed', 'outside_baseline', 'tests_verdict'):
                if getattr(args, key) is not None:
                    counts[key] = getattr(args, key)
            if args.exit_status is not None:
                counts['exit_status'] = args.exit_status
            record = make_record(root, args.check, verdict, rev=args.rev, rev_range=args.rev_range, counts=counts,
                                 started=parse_time(args.started), ended=parse_time(args.ended),
                                 log=os.path.abspath(args.log), run_dir=args.run_dir,
                                 source='by hand' if args.worktree is None else 'whole_suite.sh', note=args.note,
                                 worktree=args.worktree)
            append(path, record)
            print('recorded %s %s on %s in %s%s' % (args.check, record['verdict'], record['commit'][:10], path,
                                                    ' (%s)' % record['note'] if record.get('note') else ''))
            return 0
        if args.command == 'worktree-code':
            print(worktree_fingerprints(root)[0])
            return 0
        bad = []
        index = Index(read_records(path, bad=bad))
        if bad:
            print('warning: %d line(s) of %s do not parse and were skipped (lines %s)'
                  % (len(bad), path, ', '.join(map(str, bad[:10]))), file=sys.stderr)
        if args.command == 'baseline-on-record':
            head = resolve(root, args.rev)
            if head is None:
                print('error: %s names no commit' % args.rev, file=sys.stderr)
                return EXIT_USAGE
            found = index.baseline(*fingerprints(root, head))
            if found is None:
                print('no plain whole suite has passed on the code of %s: run the baseline' % head[:10])
                return 1
            print('a plain whole suite passed on the code of %s: %s on %s (%s), %s; log %s'
                  % (head[:10], found['check'], found['commit'][:10], found.get('subject') or '',
                     found.get('ended') or '', found.get('log')))
            return 0
        result = evaluate(root, index, args.rev, args.limit)
        if args.json:
            json.dump(result, sys.stdout, indent=1)
            sys.stdout.write('\n')
        else:
            print_status(result, sys.stdout)
        return result['exit']
    except LedgerError as e:
        print('error: %s' % e, file=sys.stderr)
        return EXIT_USAGE
    except OSError as e:
        if e.errno == errno.EPIPE:
            # The reader went away (status | head); say nothing more.
            sys.stdout = open(os.devnull, 'w')
            return EXIT_USAGE
        print('error: %s' % e, file=sys.stderr)
        return EXIT_USAGE


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
