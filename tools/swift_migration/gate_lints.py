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
run first, as the gate and the authors do. Without B, a header added since
MAIN was built, or a test file naming a class the change adds, cannot be
compiled, and the files involved are not checked.

swift_lints.py's report is printed; swift_ast_lints.py's is read as JSON
(its exit status 3, a file it could not check, takes precedence over 1, so
its findings are counted here) and its findings and each file it could not
check, with the reason, are printed. Both reports are kept in
tmp/gate-lints/. Then erased_generics.py's two checks run on the staged
tree (translation-rules.md section 10): its findings, a type argument of
a class that moved to Swift dropped from a user, fail the run like the
lints' findings; its notices, a listed class that no Objective-C uses
any more and so is due to become a Swift generic again, are printed and
fail nothing. The run ends with one line per lint and a last line,
which is exactly one of
  Gate lints: PASS
  Gate lints: FAIL (findings)
  Gate lints: NOT CHECKED (N file(s)), no findings
  Gate lints: ERROR
Only the first is a pass. NOT CHECKED names each file above it with the
reason. When the build directory it uses is older than the newest staged
Swift file, a warning says so before the lints run: the build may not
know what the change adds, so build first.

Usage:
  gate_lints.py --message FILE [--message FILE]... [--capture-root DIR] [--build-dir DIR]
  gate_lints.py --not-a-port [--capture-root DIR] [--build-dir DIR]

Exit status: 0 both lints passed; 1 findings (in any lint); 3 no
findings, but the type-aware lint could not check some file (the gate
records the files and the reason, and the closing checks lint them after
the next database refresh); 2 an error (a lint could not run, or a usage
error). SWIFT_MIGRATION_GATE_LINTS_TOOLS names a directory of stand-ins
for the two lints, for the tests only. Python 3 standard library only.
"""

import argparse
import json
import os
import re
import subprocess
import sys

import erased_generics

HERE = os.path.dirname(os.path.abspath(__file__))
# For the tests only: a directory holding stand-ins for swift_lints.py and swift_ast_lints.py.
TOOLS = os.environ.get('SWIFT_MIGRATION_GATE_LINTS_TOOLS') or HERE
EXIT_PASS, EXIT_FINDINGS, EXIT_ERROR, EXIT_NOT_CHECKED = 0, 1, 2, 3
TRAILER = re.compile(r'^Swift-Port:[ \t]*\S.*$')
DEFAULT_BUILD = os.path.join('tmp', 'sanitizers', 'nullability', 'Build')
CAPTURE = os.path.join('tmp', 'codedb', 'cdb-fragments', 'swift')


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


def stale_build_warning(root, build_dir):
    """A one-line warning when the build directory is older than the newest staged Swift file, else None. The
    build's age is the newest modification time of the directory and its immediate entries."""
    p = git(root, 'diff', '--cached', '--name-only', '--diff-filter=ACMR', '-z', '--', '*.swift')
    if p.returncode != 0:
        return None
    newest_path, newest = None, None
    for path in filter(None, p.stdout.split('\0')):
        try:
            mtime = os.path.getmtime(os.path.join(root, path))
        except OSError:
            continue
        if newest is None or mtime > newest:
            newest_path, newest = path, mtime
    if newest is None:
        return None
    try:
        built = max([os.path.getmtime(build_dir)] +
                    [e.stat().st_mtime for e in os.scandir(build_dir)])
    except OSError:
        return None
    if built >= newest:
        return None
    return ('warning: the build directory %s is older than the staged file %s; build first (for example with '
            'tools/run_tests.expect -nullability <tests>), or the type-aware lint may not know what the change '
            'adds' % (build_dir, newest_path))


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
    if build_dir and capture_root != root:
        warning = stale_build_warning(root, build_dir)
        if warning:
            print(warning)
    py = [sys.executable, '-B']
    token_status, _ = run_lint(py + [os.path.join(TOOLS, 'swift_lints.py'), '--repo', root, '--staged'] + which,
                               os.path.join(work, 'swift_lints.log'))
    ast_argv = py + [os.path.join(TOOLS, 'swift_ast_lints.py'), '--repo', root, '--staged', '--json'] + which
    if capture_root != root:
        ast_argv += ['--capture-root', capture_root]
        if build_dir:
            ast_argv += ['--build-dir', build_dir]
    ast_status, ast_text = run_lint(ast_argv, os.path.join(work, 'swift_ast_lints.json'), echo=False)
    summary = ast_summary(ast_text) if ast_status in (0, 1, 3) else None
    if ast_status in (0, 1, 3) and summary is None:
        ast_status = EXIT_ERROR
    findings, missing, note = summary or ([], [], None)
    listed = erased_generics.listed_classes(root)
    erased = erased_generics.lint(git(root, 'diff', '--cached', '--no-renames', '--no-color', '--no-ext-diff',
                                      '-U0').stdout, listed)
    due = erased_generics.due(root, listed)

    print()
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
    print('erased_generics.py: %d finding(s), %d notice(s)' % (len(erased), len(due)))
    print('swift_lints.py: %s (exit status %d)' % ({0: 'pass', 1: 'findings'}.get(token_status, 'error'),
                                                  token_status))
    if ast_status not in (0, 1, 3):
        print('swift_ast_lints.py: error (exit status %d)' % ast_status)
    else:
        print('swift_ast_lints.py: %d finding(s), %d file(s) not checked (exit status %d)'
              % (len(findings), len(missing), ast_status))
    if token_status not in (0, 1) or ast_status not in (0, 1, 3):
        print('Gate lints: ERROR')
        return EXIT_ERROR
    if token_status == 1 or findings or erased:
        print('Gate lints: FAIL (findings)')
        return EXIT_FINDINGS
    if missing:
        print('Gate lints: NOT CHECKED (%d file(s)), no findings' % len(missing))
        return EXIT_NOT_CHECKED
    print('Gate lints: PASS')
    return EXIT_PASS


if __name__ == '__main__':
    sys.exit(main())
