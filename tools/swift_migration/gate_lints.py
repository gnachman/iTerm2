#!/usr/bin/env python3
"""Run the migration's two Swift lints on a staged change, as the gate and
the authors do (docs/swift-migration/README.md section 5, gate step 4;
orchestration.md section 3, "Gating reviewed units in batches").

Part of the Objective-C to Swift migration tooling. The closing checks of
2026-12-15 failed on lint findings in ports that had passed their gates,
because no gate ran the lints and the authors' type-aware lint could not
compile their test files in a lane, which nobody noticed (decisions.md,
2026-12-15). This script runs, in the checkout it is started in (a lane,
with the change to check staged):

  swift_lints.py --staged --message M
  swift_ast_lints.py --staged --message M --capture-root MAIN [--build-dir B]

M is a message made of every Swift-Port trailer line of the --message
files (the commit messages of the units in the change: a batch at the
gate has one per unit), so that a port's new Swift files are migration
files; with no trailer in any of them, --not-a-port is passed instead. At
least one --message is required, or an explicit --not-a-port for a change
that is no unit's (a tool or document change): without its message a
port's new files would not be linted as migration files, and the run
would pass without having looked for what the gate looks for.
MAIN is the checkout whose capture of compile commands the type-aware
lint reads: --capture-root, or by default this checkout when it has a
capture, or else the repository a lane belongs to (its common git
directory's parent). B is a ModernTests build of this checkout's staged
tree in a directory of its own, whose header maps and Swift modules
replace the capture's (swift_ast_lints.py --build-dir): --build-dir, or
by default tmp/sanitizers/nullability/Build when it exists, which
`tools/run_tests.expect -nullability <tests>` has just built when it is
run first, as the gate and the authors do.

A build of another tree gives findings that are not there: on the night
of 2026-12-28 a gate lane's build, made before the port was applied, still
declared the ported class in Objective-C, and the type-aware lint reported
five implicitly unwrapped values. So when Swift files are staged and MAIN
is another checkout, the type-aware lint runs only when B records, by
content (built_tree.py, which sanitizer_tests.sh calls around its build),
that it was built from this checkout's tree as it is now: every Swift
file, header, module map, project file and build settings file the same,
staged or not. Otherwise (no B, so MAIN's own build would be read; no
record, after a build that failed or one made before records; or a file
that differs) it is not run, the reason and the command to run first are
printed, and the run ends in ERROR. The other checks run either way.

swift_lints.py's report is printed; swift_ast_lints.py's is read as JSON
(its exit status 3, a file it could not check, takes precedence over 1, so
its findings are counted here) and its findings and each file it could not
check, with the reason, are printed. Both reports are kept in
tmp/gate-lints/. Then erased_generics.py's two checks run on the staged
tree (translation-rules.md section 10): its findings, a type argument of
a class that moved to Swift dropped from a user, fail the run like the
lints' findings; its notices, a listed class that no Objective-C uses
any more and so is due to become a Swift generic again, are printed and
fail nothing. The Swift-Port-Dropped lines of the --message files, each
recording a -dealloc, +initialize or +load that a port dropped and where
its work went (phase0.md section 9; the owner, 2026-12-19), are checked
too: a line not of the form compare_runtime_snapshots.sh reads, one naming
another method, one with no reason, one repeated, and one naming a class
whose `@implementation` the staged change does not delete (so the change
does not port it) are findings. So is a Swift-Port trailer line of a
message that `git interpret-trailers --parse` does not read as a trailer:
git reads the last paragraph as trailers only when every line in it is
one, so a Swift-Port-Dropped reason wrapped onto a second line in the
trailer's paragraph hides the unit's trailer from git (the reason the
lines go in a paragraph of their own). The run ends with one line per lint and a
last line,
which is exactly one of
  Gate lints: PASS
  Gate lints: FAIL (findings)
  Gate lints: NOT CHECKED (N file(s)), no findings
  Gate lints: ERROR
Only the first is a pass. NOT CHECKED names each file above it with the
reason.

Usage:
  gate_lints.py --message FILE [--message FILE]... [--capture-root DIR] [--build-dir DIR]
  gate_lints.py --not-a-port [--capture-root DIR] [--build-dir DIR]

Exit status: 0 both lints passed; 1 findings (in any lint); 3 no
findings, but the type-aware lint could not check some file (the gate
records the files and the reason, and the closing checks lint them after
the next database refresh); 2 an error (a lint could not run, the build
is not of this tree, or a usage error). SWIFT_MIGRATION_GATE_LINTS_TOOLS
names a directory of stand-ins for the two lints, for the tests only.
Python 3 standard library only.
"""

import argparse
import json
import os
import re
import subprocess
import sys

import built_tree
import erased_generics

HERE = os.path.dirname(os.path.abspath(__file__))
# For the tests only: a directory holding stand-ins for swift_lints.py and swift_ast_lints.py.
TOOLS = os.environ.get('SWIFT_MIGRATION_GATE_LINTS_TOOLS') or HERE
EXIT_PASS, EXIT_FINDINGS, EXIT_ERROR, EXIT_NOT_CHECKED = 0, 1, 2, 3
TRAILER = re.compile(r'^Swift-Port:[ \t]*\S.*$')
DEFAULT_BUILD = os.path.join('tmp', 'sanitizers', 'nullability', 'Build')
CAPTURE = os.path.join('tmp', 'codedb', 'cdb-fragments', 'swift')
# The line a port's commit message carries for each method Swift cannot carry that the port dropped, in the
# form ModernTests/RuntimeSnapshotComparison.swift (RuntimeSnapshotDroppedMethodLines) reads.
DROPPED_PREFIX = 'Swift-Port-Dropped: '
DROPPED_LINE = re.compile(r'^Swift-Port-Dropped: ([-+])\[([^\]]*)\]:(.*)$')
DROPPABLE = ('-dealloc', '+initialize', '+load')
REMOVED_IMPLEMENTATION = re.compile(r'^-[ \t]*@implementation[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b(?![ \t]*\()')


def git(root, *args):
    return subprocess.run(['git'] + list(args), cwd=root, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           universal_newlines=True)


def default_capture_root(root):
    """This checkout when it has a capture; else the repository whose common git directory a lane shares."""
    if os.path.isdir(os.path.join(root, CAPTURE)):
        return root
    p = git(root, 'rev-parse', '--path-format=absolute', '--git-common-dir')
    if p.returncode == 0 and p.stdout.strip():
        return os.path.dirname(os.path.realpath(p.stdout.strip()))
    return root


def trailer_message(paths):
    """The text of a message holding every Swift-Port trailer line of the files, or None when there is none."""
    lines = []
    for path in paths:
        with open(path, encoding='utf-8') as f:
            for line in f:
                line = line.rstrip('\n')
                if TRAILER.match(line) and line not in lines:
                    lines.append(line)
    if not lines:
        return None
    return 'Lint the staged change\n\n' + '\n'.join(lines) + '\n'


def dropped_method_findings(paths, staged_diff):
    """Findings for the Swift-Port-Dropped lines of the message files: the same form the comparison reads (a line
    that does not begin with a space or a tab and whose ASCII letters and digits, lowercased, begin with
    swiftportdropped is meant as one), one of the three methods, a reason, no repeat, and a class whose
    @implementation the staged diff removes."""
    ported = set()
    for line in staged_diff.split('\n'):
        m = REMOVED_IMPLEMENTATION.match(line)
        if m:
            ported.add(m.group(1))
    findings = []
    for path in paths:
        with open(path, encoding='utf-8') as f:
            text = f.read()
        seen = set()
        for number, line in enumerate(text.split('\n'), 1):
            line = line.rstrip(' \t\r')
            if line[:1] in (' ', '\t') or \
                    not re.sub(r'[^A-Za-z0-9]', '', line).lower().startswith('swiftportdropped'):
                continue
            where = '%s: message line %d' % (path, number)
            m = DROPPED_LINE.match(line)
            parts = m.group(2).split(' ') if m else []
            if not m or len(parts) != 2 or any(not p or re.search(r'\s', p) for p in parts):
                findings.append('%s is not of the form %s-[Class dealloc]: <reason> (or +[Class initialize], '
                                '+[Class load]): %s' % (where, DROPPED_PREFIX, line))
                continue
            sign, (class_name, method), reason = m.group(1), parts, m.group(3).strip(' \t')
            written = '%s[%s %s]' % (sign, class_name, method)
            if sign + method not in DROPPABLE:
                findings.append('%s names %s, but only -dealloc, +initialize and +load can be recorded as dropped, '
                                'because Swift lists every other method a class implements' % (where, written))
            elif not reason:
                findings.append('%s names %s with no reason; say where its work went (for a -dealloc that only '
                                'released, \u201cnothing left to do\u201d)' % (where, written))
            elif (class_name, sign + method) in seen:
                findings.append('%s names %s a second time' % (where, written))
            elif class_name not in ported:
                findings.append('%s names %s, but the staged change deletes no @implementation %s, so it does not '
                                'port that class' % (where, written, class_name))
            seen.add((class_name, sign + method))
    return findings


def unread_trailer_findings(root, paths):
    """Findings for each Swift-Port line of the message files that git, reading the whole message as a commit
    message, does not take for a trailer."""
    findings = []
    for path in paths:
        with open(path, encoding='utf-8') as f:
            text = f.read()
        wanted = [line.rstrip() for line in text.split('\n') if TRAILER.match(line.rstrip())]
        if not wanted:
            continue
        p = subprocess.run(['git', 'interpret-trailers', '--parse', '--no-divider'], cwd=root, input=text, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE, universal_newlines=True)
        read = set()
        for line in p.stdout.split('\n'):
            key, sep, value = line.partition(':')
            if sep:
                read.add((key.strip().lower(), value.strip()))
        for line in wanted:
            key, _, value = line.partition(':')
            if (key.strip().lower(), value.strip()) not in read:
                findings.append('%s: git does not read %r as a trailer (git interpret-trailers --parse), so the '
                                'commit would not record its unit: git reads the last paragraph as trailers only when '
                                'every line in it is one; move any other line, such as a Swift-Port-Dropped line or '
                                'the second line of its wrapped reason, into a paragraph before the trailer\'s'
                                % (path, line))
    return findings


def staged_swift(root):
    """True when the staged change adds, copies, modifies or renames a Swift file, which the type-aware lint
    then compiles (a failure to ask git counts as true, so that the build is checked)."""
    p = git(root, 'diff', '--cached', '--name-only', '--diff-filter=ACMR', '-z', '--', '*.swift')
    return p.returncode != 0 or bool(p.stdout.strip('\0'))


def build_problem(root, build_dir):
    """Why the type-aware lint cannot use build_dir (None: it has no build of its own) for root's tree, or None
    when the build's record (built_tree.py) shows it was built from root's tree as it is now, by content, for
    every file of a kind it reads through the build. Only called when Swift files are staged."""
    if build_dir is None:
        return ('this checkout has no nullability build of its own (%s), so the type-aware lint would read the '
                'main checkout\'s build, which is of another tree' % DEFAULT_BUILD)
    try:
        record = built_tree.read_record(build_dir)
        if record is None:
            return ('the build %s has no record of the tree it was built from (%s): it predates such records, or '
                    'its last build failed, was interrupted or ran while the tree changed'
                    % (build_dir, built_tree.RECORD))
        changed = built_tree.differences(root, record)
    except built_tree.TreeError as e:
        return 'cannot tell which tree the build %s was built from: %s' % (build_dir, e)
    if not changed:
        return None
    shown = ', '.join(changed[:5]) + (' and %d more' % (len(changed) - 5) if len(changed) > 5 else '')
    return ('the build %s was built from another tree: %d file(s) it reads differ from this tree now: %s'
            % (build_dir, len(changed), shown))


def run_lint(argv, log, echo=True):
    p = subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    with open(log, 'w', encoding='utf-8') as f:
        f.write(p.stdout)
        f.write(p.stderr)
    if echo:
        sys.stdout.write(p.stdout)
    sys.stdout.write(p.stderr)
    return p.returncode, p.stdout


def ast_summary(text):
    """(finding lines, not-checked lines, note) from swift_ast_lints.py --json output, or None when it is not JSON.
    Its exit status 3 (incomplete) takes precedence over 1, so the findings are counted here."""
    try:
        report = json.loads(text)
    except ValueError:
        return None
    findings = list(report.get('findings', []))
    for entry in report.get('ported_lines', []):
        findings.extend(entry.get('findings', []))
    lines = ['%s:%s:%s: %s: %s' % (f['path'], f['line'], f['column'], f['lint'], f['message']) for f in findings]
    missing = ['%s: %s' % (i['path'], i['reason']) for i in report.get('incomplete', [])]
    return lines, missing, report.get('capture_root_note')


def main(argv=None):
    parser = argparse.ArgumentParser(prog='gate_lints.py', description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--message', action='append', default=[], metavar='FILE',
                        help='a commit message of the change (once per unit)')
    parser.add_argument('--not-a-port', action='store_true',
                        help='the change is no unit\'s: lint it with no migration files')
    parser.add_argument('--capture-root', metavar='DIR', help='the checkout whose capture the type-aware lint reads')
    parser.add_argument('--build-dir', metavar='DIR',
                        help='a ModernTests build of the staged tree (default: %s when it exists)' % DEFAULT_BUILD)
    try:
        args = parser.parse_args(argv)
    except SystemExit as e:
        return EXIT_PASS if e.code == 0 else EXIT_ERROR
    if args.message and args.not_a_port:
        print('gate_lints.py: give either --message or --not-a-port, not both', file=sys.stderr)
        return EXIT_ERROR
    if not args.message and not args.not_a_port:
        print('gate_lints.py: give each unit\'s commit message with --message FILE (or --not-a-port for a change '
              'that is no unit\'s): without it a port\'s new files are not linted as migration files',
              file=sys.stderr)
        return EXIT_ERROR
    p = git(os.getcwd(), 'rev-parse', '--show-toplevel')
    if p.returncode != 0:
        print('gate_lints.py: not in a git repository', file=sys.stderr)
        return EXIT_ERROR
    root = os.path.realpath(p.stdout.strip())
    work = os.path.join(root, 'tmp', 'gate-lints')
    os.makedirs(work, exist_ok=True)
    try:
        text = trailer_message(args.message) if args.message else None
    except OSError as e:
        print('gate_lints.py: cannot read a message: %s' % e, file=sys.stderr)
        return EXIT_ERROR
    if text is None:
        which = ['--not-a-port']
    else:
        message = os.path.join(work, 'message.txt')
        with open(message, 'w', encoding='utf-8') as f:
            f.write(text)
        which = ['--message', message]
    capture_root = os.path.realpath(args.capture_root) if args.capture_root else default_capture_root(root)
    build_dir = args.build_dir
    if build_dir is None and capture_root != root and os.path.isdir(os.path.join(root, DEFAULT_BUILD)):
        build_dir = os.path.join(root, DEFAULT_BUILD)
    stale = None
    if capture_root != root and staged_swift(root):
        stale = build_problem(root, build_dir)
    py = [sys.executable, '-B']
    token_status, _ = run_lint(py + [os.path.join(TOOLS, 'swift_lints.py'), '--repo', root, '--staged'] + which,
                               os.path.join(work, 'swift_lints.log'))
    ast_argv = py + [os.path.join(TOOLS, 'swift_ast_lints.py'), '--repo', root, '--staged', '--json'] + which
    if capture_root != root:
        ast_argv += ['--capture-root', capture_root]
        if build_dir:
            ast_argv += ['--build-dir', build_dir]
    if stale:
        # A report left by an earlier run would describe another change.
        try:
            os.remove(os.path.join(work, 'swift_ast_lints.json'))
        except FileNotFoundError:
            pass
        ast_status, ast_text = EXIT_ERROR, ''
    else:
        ast_status, ast_text = run_lint(ast_argv, os.path.join(work, 'swift_ast_lints.json'), echo=False)
    summary = ast_summary(ast_text) if ast_status in (0, 1, 3) else None
    if ast_status in (0, 1, 3) and summary is None:
        ast_status = EXIT_ERROR
    findings, missing, note = summary or ([], [], None)
    listed = erased_generics.listed_classes(root)
    staged_diff = git(root, 'diff', '--cached', '--no-renames', '--no-color', '--no-ext-diff', '-U0').stdout
    erased = erased_generics.lint(staged_diff, listed)
    try:
        dropped = dropped_method_findings(args.message, staged_diff)
        unread = unread_trailer_findings(root, args.message)
    except OSError as e:
        print('gate_lints.py: cannot read a message: %s' % e, file=sys.stderr)
        return EXIT_ERROR
    due = erased_generics.due(root, listed)

    print()
    if stale:
        print('Type-aware lints (swift_ast_lints.py): not run, because %s. Its findings would describe that '
              'tree, not this one. Run the change\'s tests with `tools/run_tests.expect -nullability <tests>` '
              'in this checkout first, which builds this tree, then run gate_lints.py again.' % stale)
    else:
        print('Type-aware lints (swift_ast_lints.py; its full report is in %s):'
              % os.path.join(work, 'swift_ast_lints.json'))
    for line in findings:
        print(line)
    for line in missing:
        print('not checked: %s' % line)
    if note:
        print(note)
    print()
    print('Erased generics (erased_generics.py; translation-rules.md section 10):')
    for line in erased:
        print(line)
    for line in due:
        print('notice, not a failure: %s' % line)
    print()
    print('Dropped methods (Swift-Port-Dropped lines of the messages; phase0.md section 9):')
    for line in dropped:
        print(line)
    print()
    print('Swift-Port trailers git does not read (git interpret-trailers --parse):')
    for line in unread:
        print(line)
    print()
    print('erased_generics.py: %d finding(s), %d notice(s)' % (len(erased), len(due)))
    print('Swift-Port-Dropped lines: %d finding(s)' % len(dropped))
    print('Swift-Port trailers git does not read: %d finding(s)' % len(unread))
    print('swift_lints.py: %s (exit status %d)' % ({0: 'pass', 1: 'findings'}.get(token_status, 'error'),
                                                  token_status))
    if stale:
        print('swift_ast_lints.py: not run (its build is not of this tree; see above)')
    elif ast_status not in (0, 1, 3):
        print('swift_ast_lints.py: error (exit status %d)' % ast_status)
    else:
        print('swift_ast_lints.py: %d finding(s), %d file(s) not checked (exit status %d)'
              % (len(findings), len(missing), ast_status))
    if token_status not in (0, 1) or ast_status not in (0, 1, 3):
        print('Gate lints: ERROR')
        return EXIT_ERROR
    if token_status == 1 or findings or erased or dropped or unread:
        print('Gate lints: FAIL (findings)')
        return EXIT_FINDINGS
    if missing:
        print('Gate lints: NOT CHECKED (%d file(s)), no findings' % len(missing))
        return EXIT_NOT_CHECKED
    print('Gate lints: PASS')
    return EXIT_PASS


if __name__ == '__main__':
    sys.exit(main())
