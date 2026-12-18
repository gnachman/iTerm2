#!/usr/bin/env python3
"""Keep the type arguments of Objective-C lightweight generic classes that
moved to Swift, and say when such a class can be generic again.

Part of the Objective-C to Swift migration tooling
(docs/swift-migration/translation-rules.md section 10; decisions.md,
2026-12-18). Swift cannot give Objective-C a generic class, so a port of
`@interface X<T>` erases X's type arguments from its users. The rule keeps
them: Objective-C writes `iTermSwiftErasedGeneric(X, NSNumber *) *`, Swift
writes `// SWIFT-MIGRATION-GENERIC: X<NSNumber>`, and the class is listed
in stage-two.md under "Erased generics" until no Objective-C uses it.

  erased_generics.py lint   Reads the staged diff. A class is erased when
                            the change removes its generic @interface
                            X<...> from any .h, .m or .mm file without
                            adding one back, or removes a use of the macro
                            naming it. A finding for each hunk that removes
                            a type argument of an erased class and adds a
                            bare X in its place, and for each erased class
                            the staged list does not name. Exit status 1 on
                            findings.
  erased_generics.py due    For each listed class, counts the lines of
                            Objective-C outside the tests, in the index,
                            that use it in code (not in a comment, not in a
                            @class forward declaration), and prints a
                            notice for each with none; when no class has a
                            use and the macro has none either, a notice
                            that the macro can go. Never fails.

gate_lints.py runs both at every gate. Python 3 standard library only.
"""

import os
import re
import subprocess
import sys

MACRO = 'iTermSwiftErasedGeneric'
MACRO_HOME = 'sources/Logging/DebugLogging.h'
LIST = 'docs/swift-migration/stage-two.md'
LIST_HEADING = '### Erased generics'
MARKER = 'SWIFT-MIGRATION-GENERIC:'
SOURCES = ('.h', '.m', '.mm', '.swift')
OBJECTIVE_C = ('.h', '.m', '.mm')
OBJC = ['*.h', '*.m', '*.mm']
NOT_TESTS = [':(exclude)ModernTests/**', ':(exclude)*Tests/**']


def git(root, *args):
    return subprocess.run(['git'] + list(args), cwd=root, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True).stdout


def listed_classes(root):
    """The classes named by the staged list: lines "- `X`" under LIST_HEADING, up to the next heading."""
    names, inside = [], False
    for line in git(root, 'show', ':' + LIST).splitlines():
        if line.startswith('#'):
            inside = line.strip() == LIST_HEADING
        elif inside:
            m = re.match(r'- `(\w+)', line)
            if m:
                names.append(m.group(1))
    return names


def _code(line):
    """The line without its comments: /* */ on the line, a // comment, and a line that continues a block
    comment (one that begins with *). A marker in a comment is read before this is called."""
    if re.match(r'\s*\*', line):
        return ''
    line = re.sub(r'/\*.*?(\*/|$)', ' ', line)
    i = line.find('//')
    return line if i < 0 else line[:i]


def _uses(grep_output, word):
    """The lines of git grep output whose code, comments removed, names the word other than in a @class
    forward declaration."""
    lines = []
    for line in grep_output.splitlines():
        code = _code(line.split(':', 1)[-1])
        if re.search(r'\b%s\b' % word, code) and not re.match(r'\s*@class\b[^;]*;\s*$', code):
            lines.append(line)
    return lines


def _counts(lines, cls, swift):
    """(type-argument uses, bare type uses) of cls in the lines."""
    generic = bare = 0
    for line in lines:
        generic += len(re.findall(r'%s\s+%s<' % (re.escape(MARKER), cls), line))
        code = _code(line)
        generic += len(re.findall(r'\b%s\s*<' % cls, code))
        generic += len(re.findall(r'\b%s\(\s*%s\s*,' % (MACRO, cls), code))
        pattern = r'\b%s\b(?!\s*<)' % cls if swift else r'\b%s\s*\*' % cls
        bare += len(re.findall(pattern, code))
    return generic, bare


def _files(diff):
    """[(path, deleted, [(new line of the hunk, removed lines, added lines, old line of the hunk)])] from a -U0
    diff."""
    files = []
    for line in diff.split('\n'):
        if line.startswith('diff --git '):
            files.append([line.split(' b/', 1)[-1], False, []])
        elif line.startswith('deleted file mode') and files:
            files[-1][1] = True
        elif line.startswith('@@') and files:
            m = re.match(r'@@ -(\d+)\S* \+(\d+)', line)
            files[-1][2].append((int(m.group(2)), [], [], int(m.group(1))))
        # The ---/+++ lines of a file come before its first hunk, so a line here is a hunk's.
        elif files and files[-1][2] and line[:1] in ('-', '+'):
            files[-1][2][-1][1 if line[0] == '-' else 2].append(line[1:])
    return files


def lint(diff, listed):
    """Findings, each "path:line: erased-generic: message", for a unified diff with no context lines."""
    files = _files(diff)
    findings, erased = [], set()
    # Generic classes whose @interface the change removes, and those it adds (a class moved between files).
    declared = {'-': {}, '+': set()}
    for path, deleted, hunks in files:
        for _, removed, added, old_start in hunks:
            if not path.endswith(OBJECTIVE_C):
                continue
            for sign, lines in (('-', removed), ('+', added)):
                for offset, line in enumerate(lines):
                    m = re.match(r'\s*@interface\s+(\w+)\s*<', line)
                    # A category, such as @interface NSMutableArray<ObjectType>(WeakBox), declares no class.
                    if m and not re.match(r'\s*@interface\s+\w+\s*<[^()]*>\s*\(', line):
                        if sign == '-':
                            declared['-'].setdefault(m.group(1), '%s:%d' % (path, old_start + offset))
                        else:
                            declared['+'].add(m.group(1))
            for line in removed:
                erased.update(re.findall(r'\b%s\(\s*(\w+)\s*,' % MACRO, line))
    for cls, where in sorted(declared['-'].items()):
        if cls in declared['+']:
            continue
        erased.add(cls)
        if cls not in listed:
            findings.append('%s: erased-generic: %s was a lightweight generic; list it under "%s" in %s'
                            % (where, cls, LIST_HEADING[4:], LIST))
    for path, deleted, hunks in files:
        if deleted or not path.endswith(SOURCES):
            continue
        swift = path.endswith('.swift')
        for start, removed, added, _ in hunks:
            for cls in sorted(erased):
                generic_removed, bare_removed = _counts(removed, cls, swift)
                generic_added, bare_added = _counts(added, cls, swift)
                if min(generic_removed - generic_added, bare_added - bare_removed) > 0:
                    offset = next(i for i, line in enumerate(added) if _counts([line], cls, swift)[1])
                    how = ('add "// %s %s<...>" to the line' % (MARKER, cls) if swift else
                           'write %s(%s, <the type arguments>)' % (MACRO, cls))
                    findings.append('%s:%d: erased-generic: a type argument of %s was dropped; %s'
                                    % (path, start + offset, cls, how))
    return findings


def due(root, listed):
    """Notices for the listed classes no Objective-C outside the tests names, and for the macro when unused."""
    notices, users = [], 0
    for cls in listed:
        count = len(_uses(git(root, 'grep', '--cached', '-w', cls, '--', *(OBJC + NOT_TESTS)), cls))
        users += count
        if count == 0:
            notices.append('due: make %s generic again: no Objective-C uses it (translation-rules.md section 10)'
                           % cls)
    uses = _uses(git(root, 'grep', '--cached', '-w', MACRO, '--', *(OBJC + [':(exclude)' + MACRO_HOME])), MACRO)
    if users == 0 and not uses:
        notices.append('due: delete the %s macro from %s: nothing uses it (translation-rules.md section 10)'
                       % (MACRO, MACRO_HOME))
    return notices


def main(argv):
    if len(argv) != 2 or argv[1] not in ('lint', 'due'):
        print('usage: erased_generics.py lint|due', file=sys.stderr)
        return 2
    root = git(os.getcwd(), 'rev-parse', '--show-toplevel').strip()
    listed = listed_classes(root)
    if argv[1] == 'due':
        for line in due(root, listed):
            print(line)
        return 0
    findings = lint(git(root, 'diff', '--cached', '--no-renames', '--no-color', '--no-ext-diff', '-U0'), listed)
    for line in findings:
        print(line)
    return 1 if findings else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
