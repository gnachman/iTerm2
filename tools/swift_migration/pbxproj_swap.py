#!/usr/bin/env python3
"""Replace an Objective-C .m (and optionally its .h) with a .swift file in an
Xcode project file, in place; add a new .swift beside a .m that stays; move a
.m from one target to another; or remove a header-only .h reference.

Part of the Objective-C to Swift migration (docs/swift-migration/lifecycle.md
section 3, "The project file"). A whole-class port deletes Foo.h and Foo.m
and adds Foo.swift beside them. This tool makes the matching project file
change, and nothing else:

  - the .m's PBXFileReference becomes a PBXFileReference for the .swift, in
    the same position, with the same attributes except lastKnownFileType
    (sourcecode.swift) and the file name in its comment, name and path.
    indentWidth and tabWidth are left out: they are settings of Xcode's
    editor, which the build does not read, and no Swift file reference in
    the project has them. When the .m's reference has either, the tool
    prints a note on standard error naming what it left out;
  - the .m's group child line becomes the .swift's, in the same group and
    position;
  - each PBXBuildFile of the .m (one per target) becomes a PBXBuildFile of
    the .swift, and its entry in that target's Sources phase is replaced in
    place;
  - the .h's PBXFileReference, group child, PBXBuildFile lines and their
    phase entries are removed. A header's build file is normally in a
    Headers phase. Some headers are listed in a Sources phase instead,
    where they compile nothing; such a build file and its entry are removed
    the same way, and the tool prints a note on standard error naming the
    header and the target.

New 24-hex identifiers are derived from a hash of what each new object is
(file reference or build file), the .swift's file name (which no other file
in the project may have) and, for a build file, the Sources phase it joins,
so the same change made to the same project file gives the same bytes on
every run and machine, however the paths are spelled, and one file's
identifiers do not depend on whether another file was swapped first. An
identifier already in the file is passed over for the next one the hash
gives. Every old
line must match exactly once where it is expected, and every identifier must
occur exactly as often as those lines account for, or the tool refuses and
changes nothing. A .m in more than one target is refused unless
--all-targets is given. A PBXBuildFile of the .m with settings (compiler
flags) is refused: they would not apply to Swift. The new file reference's
attribute set, after the editor settings are left out, must already be
used by some Swift file in the project; any other attribute no Swift file
has, such as lineEnding, a language override or an unusual fileEncoding,
is refused.
A PBXBuildFile of the .h is refused when it has settings (such as the
Public or Private attribute, which make the header part of a framework's
interface), when it is in a phase other than Headers or Sources, and when it
is in the Sources phase of a target that does not compile the .m. A .h in
the Headers phase of any target is removed whichever targets compile the
.m, since a header without the Public or Private attribute is copied
nowhere and compiles nothing.

A second mode moves a .m from one native target to another, as an `arc`
commit does when it moves a file from iTerm2Shared (compiled without ARC) to
iTerm2SharedARC (docs/swift-migration/arc.md, step 9). It changes one thing:

  - the .m's entry in the from-target's Sources phase is removed, and the
    same line is appended to the end of the to-target's Sources phase, which
    is where Xcode adds a new member. The PBXBuildFile itself is kept,
    unchanged: each PBXBuildFile is listed by exactly one phase (one per
    target membership), so moving its one entry moves the membership.

The .h is left alone: its Headers phase entries do not affect how anything
is compiled here. Other targets that compile the .m are left alone. The move
refuses, changing nothing, when either target name names no native target
or more than one, when the two are the same, when either target has other
than one Sources phase or shares it with another target, when the .m is not
in the from-target's Sources phase, is in it more than once, or is already
in the to-target's, when the .m has a build file in a phase other than
Sources, when the .m's file name matches no PBXFileReference or more than
one (two files of the same name in different directories), when the moving
PBXBuildFile has settings (compiler flags such as -fno-objc-arc; the
refusal names them), when the to-target's Sources phase has no closed files
list, and when an identifier involved, or the .m's group child line, does
not occur exactly as often as expected.

A third mode adds a new .swift beside a .m that stays, for a port that moves
only part of a file to Swift (the .m keeps code that cannot move yet, such as
an #include of another implementation file). It adds, and changes nothing:

  - a PBXFileReference for the .swift, after the .m's. It has the attributes
    Xcode gives a new Swift file: of the .m's attributes it keeps only name,
    path and sourceTree, with the file name changed, because the .m's
    encoding, line ending, language and editor settings describe the .m
    alone. That attribute set must already be used by some Swift file;
  - a group child after the .m's, in the .m's group;
  - in each target, a PBXBuildFile (with no settings: the .m's compiler
    flags are its own) and its Sources phase entry. The targets are those
    named with --target, which may be repeated, or else those that compile
    the .m (more than one needs --all-targets). In a target that compiles
    the .m both lines follow the .m's; in another, the build file goes at the
    end of the PBXBuildFile section and the entry at the end of the target's
    Sources phase, where Xcode adds a new member.

The add refuses, changing nothing, when the .swift is not in the .m's
directory or is already named in the project file, when the .m's file name
matches no PBXFileReference or more than one, when the .m has a build file
outside a Sources phase, when an identifier involved or the .m's group child
does not occur exactly as often as expected, when a named target names no
native target or more than one or is named twice, and when a target the
.swift would join compiles no Swift file yet. The last catches a .m in
iTerm2Shared, the target of files built without ARC, which compiles no Swift:
name the target the Swift belongs in (normally iTerm2SharedARC) with --target.

A fourth mode removes a header with no implementation file (such as a
+Tests.h or extracted header deleted during a port). It removes the .h's
PBXFileReference, group child, and any Headers-phase PBXBuildFile lines and
phase entries, leaving every other line unchanged. It refuses, changing
nothing, when the path is not a .h, when the file name matches no
PBXFileReference or more than one, when the reference is not sourcecode.c.h,
when any build file has settings (such as Public or Private) or is in a phase
other than Headers, or when an identifier involved or the group child does not
occur exactly as often as expected.

Usage:
  pbxproj_swap.py [--project PATH] [--check] [--all-targets]
                  --m sources/Dir/Foo.m [--h sources/Dir/Foo.h]
                  --swift sources/Dir/Foo.swift
  pbxproj_swap.py [--project PATH] [--check]
                  [--all-targets | --target NAME [--target NAME ...]]
                  --m sources/Dir/Foo.m --add-swift sources/Dir/FooPart.swift
  pbxproj_swap.py [--project PATH] [--check]
                  --m sources/Dir/Foo.m --from-target iTerm2Shared
                  --to-target iTerm2SharedARC
  pbxproj_swap.py [--project PATH] [--check]
                  --remove-header sources/Dir/Foo+Tests.h

--move-to-target is a synonym of --to-target. The modes compose: after a
move, a swap of the same .m replaces it in the target it moved to.

Paths are relative to the repository root (the project file's grandparent
directory). The .swift must be in the same directory as the .m, since it
goes in the .m's group: in the .m's place for a swap, after it for an add.
--check prints the unified diff and writes nothing. Exit 0 on success, 1 on
refusal, 2 on usage error.
"""

import argparse
import difflib
import hashlib
import os
import re
import sys

ID = r'[0-9A-F]{24}'

# File reference attributes that hold settings of Xcode's source editor (the
# Indent Width and Tab Width of the File inspector's Text Settings). The build
# does not read them, and no Swift file reference in the project has them.
EDITOR_ONLY_KEYS = ('indentWidth', 'tabWidth')


class Refusal(Exception):
    pass


def object_isa(lines, index):
    """The isa of the object whose body contains lines[index]."""
    for i in range(index, -1, -1):
        if re.match(r'^\t\t' + ID + r'( /\*.*\*/)? = \{$', lines[i]):
            for j in range(i + 1, min(i + 4, len(lines))):
                m = re.match(r'^\t\t\tisa = (\w+);$', lines[j])
                if m:
                    return lines[i].split()[0].strip(), m.group(1)
            break
    return None, None


def target_names(lines, phase_id):
    """Names of native targets whose buildPhases list phase_id."""
    names = []
    current = None
    in_phases = False
    for line in lines:
        m = re.match(r'^\t\t' + ID + r' /\* (.*) \*/ = \{$', line)
        if m:
            current = m.group(1)
            continue
        if re.match(r'^\t\t\tbuildPhases = \($', line):
            in_phases = True
            continue
        if in_phases:
            if line.strip() == ');':
                in_phases = False
            elif line.strip().startswith(phase_id):
                names.append(current)
    return names


def find_exact(lines, regex, what):
    hits = [i for i, l in enumerate(lines) if re.match(regex, l)]
    if len(hits) != 1:
        raise Refusal('%s: expected exactly one line, found %d%s' % (
            what, len(hits), ''.join('\n  line %d: %s' % (i + 1, lines[i].strip()) for i in hits[:5])))
    return hits[0]


def file_ref_index(lines, name):
    esc = re.escape(name)
    return find_exact(
        lines,
        r'^\t\t' + ID + r' /\* ' + esc + r' \*/ = \{isa = PBXFileReference;.*\bpath = ("?)([^;"]*/)?' + esc + r'\1;',
        'PBXFileReference of %s' % name)


def count_id(text, ident):
    return len(re.findall(r'\b' + ident + r'\b', text))


def build_files(lines, ref_id, name):
    esc = re.escape(name)
    out = []
    for i, l in enumerate(lines):
        m = re.match(r'^\t\t(' + ID + r') /\* ' + esc + r' in (\w+) \*/ = \{isa = PBXBuildFile; fileRef = '
                     + ref_id + r' /\* ' + esc + r' \*/;(.*)\};$', l)
        if m:
            out.append((i, m.group(1), m.group(2), m.group(3).strip()))
        elif re.search(r'fileRef = ' + ref_id + r'\b', l):
            raise Refusal('unexpected build file line for %s at line %d: %s' % (name, i + 1, l.strip()))
    return out


def phase_entry(lines, bf_id, name, phase):
    i = find_exact(lines, r'^\t\t\t\t' + bf_id + r' /\* ' + re.escape(name) + ' in ' + phase + r' \*/,$',
                   'build phase entry %s of %s' % (bf_id, name))
    phase_id, isa = object_isa(lines, i)
    expected = 'PBX%sBuildPhase' % phase
    if isa != expected:
        raise Refusal('build phase entry of %s at line %d is in a %s, expected %s' % (name, i + 1, isa, expected))
    return i, phase_id


def fresh_id(text, taken, *parts):
    """A 24-hex identifier derived from parts, which name the new object (its kind, the
    .swift's file name, and the build phase it joins), that occurs nowhere in text and is not
    in taken; it is added to taken. The identifier is the first 24 hex digits, in upper case
    as Xcode writes them, of the SHA-256 of the parts joined by NUL bytes. The same parts and
    text always give the same identifier, so the same change made again, in another checkout
    or on top of other files' swaps, writes the same bytes. When the derived identifier is
    already used, as when a file is ported again after a revert that left its old identifier
    behind, a counter is appended to the parts and the hash taken again."""
    counter = 0
    while True:
        key = '\0'.join(parts + ((str(counter),) if counter else ()))
        ident = hashlib.sha256(key.encode('utf-8')).hexdigest()[:24].upper()
        if ident not in text and ident not in taken:
            taken.add(ident)
            return ident
        counter += 1


def shape(line):
    """A file reference line reduced to its attribute set, for comparison."""
    body = line.split('= {', 1)[1]
    body = re.sub(r'path = [^;]*;', 'path = P;', body)
    body = re.sub(r'name = [^;]*;', 'name = N;', body)
    return body


_PBX_SKIP = re.compile(r'(?:\s+|/\*[\s\S]*?\*/)*')
_PBX_ATOM = re.compile(r'"(?:\\["\\]|[^"\\])*"|(?:(?!/[/*])[A-Za-z0-9_./$:-])+')


def _parse_file_ref_fields(line, h_name):
    """Parse key = value; pairs of a single-line PBXFileReference, skipping
    /* ... */ comments and keeping quoted strings intact."""
    m = re.match(r'^\t\t' + ID + r' /\* ' + re.escape(h_name) + r' \*/ = \{(.*)\};$', line)
    if not m:
        raise Refusal('unexpected PBXFileReference line for %s: %s' % (h_name, line.strip()))
    body, i, fields = m.group(1), 0, {}

    def atom(pos):
        pos = _PBX_SKIP.match(body, pos).end()
        if body.startswith('/*', pos):
            raise Refusal('unclosed comment in PBXFileReference of %s' % h_name)
        if body.startswith('//', pos):
            raise Refusal('unexpected line comment in PBXFileReference of %s' % h_name)
        tok = _PBX_ATOM.match(body, pos)
        if not tok:
            why = 'unsupported escape or unclosed quoted string' if pos < len(body) and body[pos] == '"' else 'unexpected token'
            raise Refusal('%s in PBXFileReference of %s' % (why, h_name))
        text = tok.group(0)
        val = re.sub(r'\\(["\\])', r'\1', text[1:-1]) if text[0] == '"' else text
        return val, tok.end()

    while True:
        i = _PBX_SKIP.match(body, i).end()
        if i >= len(body):
            return fields
        key, i = atom(i)
        i = _PBX_SKIP.match(body, i).end()
        if i >= len(body) or body[i] != '=':
            raise Refusal('expected = in PBXFileReference of %s' % h_name)
        val, i = atom(i + 1)
        i = _PBX_SKIP.match(body, i).end()
        if i >= len(body) or body[i] != ';':
            raise Refusal('expected ; in PBXFileReference of %s' % h_name)
        if key in fields:
            raise Refusal('duplicate key %s in PBXFileReference of %s' % (key, h_name))
        fields[key], i = val, i + 1


def _remove_header_changes(lines, text, h_path, changes, allowed_sources_phases=None, m_name=None, notes=None):
    h_name = os.path.basename(h_path)
    hi = file_ref_index(lines, h_name)
    h_ref = lines[hi].split()[0].strip()
    if allowed_sources_phases is None:
        fields = _parse_file_ref_fields(lines[hi], h_name)
        if ('explicitFileType' in fields
                or fields.get('lastKnownFileType') != 'sourcecode.c.h'
                or os.path.basename(fields.get('path', '')) != h_name):
            raise Refusal('the .h file reference is not sourcecode.c.h: %s' % lines[hi].strip())
    h_bfs = build_files(lines, h_ref, h_name)
    hgi = find_exact(lines, r'^\t\t\t\t' + h_ref + r' /\* ' + re.escape(h_name) + r' \*/,$',
                     'group child of %s' % h_name)
    if allowed_sources_phases is None:
        _, group_isa = object_isa(lines, hgi)
        if group_isa != 'PBXGroup':
            raise Refusal('group child of %s at line %d is in a %s, expected PBXGroup'
                          % (h_name, hgi + 1, group_isa))
    if count_id(text, h_ref) != 2 + len(h_bfs):
        raise Refusal('file reference %s of %s occurs %d times, expected %d'
                      % (h_ref, h_name, count_id(text, h_ref), 2 + len(h_bfs)))
    changes[hi] = None
    changes[hgi] = None
    for i, bf, phase, settings in h_bfs:
        if allowed_sources_phases is None:
            if phase != 'Headers':
                raise Refusal('%s has a build file in %s, expected Headers' % (h_name, phase))
        elif phase not in ('Headers', 'Sources'):
            raise Refusal('%s has a build file in %s, expected Headers or Sources' % (h_name, phase))
        if settings:
            raise Refusal('%s has build settings in a target (%s); this tool does not remove a header with '
                          'settings, such as the Public or Private attribute, which makes it part of the '
                          'target\'s interface' % (h_name, settings))
        pi, phase_id = phase_entry(lines, bf, h_name, phase)
        if phase == 'Sources':
            # A header listed in a Sources phase compiles nothing there. The tool removes it only
            # from a target that compiles the .m being replaced, and refuses otherwise, because
            # such a listing in an unrelated target suggests a setup this tool does not understand.
            names = ', '.join(target_names(lines, phase_id))
            if phase_id not in allowed_sources_phases:
                raise Refusal('%s is listed in the Sources phase of %s, which does not compile %s'
                              % (h_name, names, m_name))
            if notes is not None:
                notes.append('%s was listed in the Sources phase of %s; this swap removes its build file '
                             'and phase entry' % (h_name, names))
        if count_id(text, bf) != 2:
            raise Refusal('build file %s of %s occurs %d times, expected 2' % (bf, h_name, count_id(text, bf)))
        changes[i] = None
        changes[pi] = None


def remove_header(text, h_path):
    """The project text with a header-only .h removed: its PBXFileReference,
    group child, and any settings-free Headers build files and phase entries."""
    h_name = os.path.basename(h_path) if h_path else ''
    if not h_path or not h_name.endswith('.h') or h_name == '.h':
        raise Refusal('expected a .h file')
    lines = text.split('\n')
    changes = {}
    _remove_header_changes(lines, text, h_path, changes)
    return '\n'.join(l for i, l in enumerate(lines) if i not in changes)


def swap(text, m_path, h_path, swift_path, all_targets=False, notes=None):
    """The project text with the swap made. When notes is a list, a sentence is appended
    to it for each change the caller should be told about beyond the usual ones."""
    if os.path.dirname(m_path) != os.path.dirname(swift_path):
        raise Refusal('the .swift must be in the same directory as the .m')
    if not m_path.endswith('.m') or not swift_path.endswith('.swift') or (h_path and not h_path.endswith('.h')):
        raise Refusal('expected a .m, an optional .h and a .swift')
    lines = text.split('\n')
    m_name, swift_name = os.path.basename(m_path), os.path.basename(swift_path)
    if re.search(r'[ /]' + re.escape(swift_name) + r'[ ;"]', text):
        raise Refusal('%s is already named in the project file' % swift_name)

    changes = {}  # index -> new line, or None to delete
    taken = set()

    # The .m.
    mi = file_ref_index(lines, m_name)
    m_ref = lines[mi].split()[0].strip()
    if 'lastKnownFileType = sourcecode.c.objc;' not in lines[mi]:
        raise Refusal('the .m file reference is not sourcecode.c.objc: %s' % lines[mi].strip())
    m_bfs = build_files(lines, m_ref, m_name)
    if not m_bfs:
        raise Refusal('%s is in no target' % m_name)
    phases = []
    for i, bf, phase, settings in m_bfs:
        if phase != 'Sources':
            raise Refusal('%s has a build file in %s, expected Sources' % (m_name, phase))
        if settings:
            raise Refusal('%s has build settings in a target (%s); they would not apply to Swift' % (m_name, settings))
        pi, phase_id = phase_entry(lines, bf, m_name, 'Sources')
        if count_id(text, bf) != 2:
            raise Refusal('build file %s of %s occurs %d times, expected 2' % (bf, m_name, count_id(text, bf)))
        phases.append((i, bf, pi, phase_id))
    if len(m_bfs) > 1 and not all_targets:
        names = [n for _, _, _, p in phases for n in target_names(lines, p)]
        raise Refusal('%s is in %d targets (%s); pass --all-targets to replace it in every one'
                      % (m_name, len(m_bfs), ', '.join(names)))
    gi = find_exact(lines, r'^\t\t\t\t' + m_ref + r' /\* ' + re.escape(m_name) + r' \*/,$',
                    'group child of %s' % m_name)
    if count_id(text, m_ref) != 2 + len(m_bfs):
        raise Refusal('file reference %s of %s occurs %d times, expected %d'
                      % (m_ref, m_name, count_id(text, m_ref), 2 + len(m_bfs)))

    new_ref = fresh_id(text, taken, 'PBXFileReference', swift_name)
    new_line = lines[mi].replace(m_ref, new_ref, 1)
    new_line = new_line.replace('/* %s */' % m_name, '/* %s */' % swift_name, 1)
    new_line = new_line.replace('lastKnownFileType = sourcecode.c.objc;', 'lastKnownFileType = sourcecode.swift;')
    new_line = re.sub(r'(\b(?:path|name) = "?(?:[^;"]*/)?)' + re.escape(m_name) + r'("?;)',
                      lambda mm: mm.group(1) + swift_name + mm.group(2), new_line)
    derived_line = new_line
    dropped = [key for key in EDITOR_ONLY_KEYS if re.search(r' %s = [^;]*;' % key, new_line)]
    for key in dropped:
        new_line = re.sub(r' %s = [^;]*;' % key, '', new_line, count=1)
    swift_shapes = {shape(l) for l in lines if 'isa = PBXFileReference;' in l and 'sourcecode.swift;' in l}
    if shape(new_line) not in swift_shapes:
        # The message shows the reference as derived from the .m's, with any editor settings
        # still in it, so that it matches the .m's line the reader will look up.
        raise Refusal('the new file reference has attributes no Swift file in the project has: %s'
                      % derived_line.strip())
    if dropped and notes is not None:
        notes.append('the file reference of %s had %s, which only Xcode\'s editor reads; the file reference '
                     'of %s leaves %s out' % (m_name, ' and '.join(dropped), swift_name,
                                              'it' if len(dropped) == 1 else 'them'))
    changes[mi] = new_line
    changes[gi] = '\t\t\t\t%s /* %s */,' % (new_ref, swift_name)
    for i, bf, pi, phase_id in phases:
        new_bf = fresh_id(text, taken, 'PBXBuildFile', swift_name, phase_id)
        changes[i] = '\t\t%s /* %s in Sources */ = {isa = PBXBuildFile; fileRef = %s /* %s */; };' % (
            new_bf, swift_name, new_ref, swift_name)
        changes[pi] = '\t\t\t\t%s /* %s in Sources */,' % (new_bf, swift_name)

    # The .h.
    if h_path:
        m_phase_ids = {phase_id for _, _, _, phase_id in phases}
        _remove_header_changes(lines, text, h_path, changes,
                               allowed_sources_phases=m_phase_ids, m_name=m_name, notes=notes)

    out = [changes.get(i, l) if i in changes else l for i, l in enumerate(lines)]
    return '\n'.join(l for l in out if l is not None)


def phase_compiles_swift(lines, di):
    """Whether the build phase defined at lines[di] lists a .swift file."""
    i = di + 1
    while i < len(lines) and lines[i] != '\t\t};':
        if re.match(r'^\t\t\t\t' + ID + r' /\* [^*]*\.swift in Sources \*/,$', lines[i]):
            return True
        i += 1
    return False


def add_beside(text, m_path, swift_path, targets=None, all_targets=False):
    """The project text with a new .swift added beside a .m that stays, as a port that moves part
    of a file to Swift needs: a file reference after the .m's and a child after the .m's in the
    .m's group, and a build file and Sources phase entry in each target. The targets are the
    ones named, or else the ones that compile the .m. In a target that compiles the .m the
    entry follows the .m's; in another it is appended, as Xcode appends a new member. Every
    target must already compile a Swift file. Nothing of the .m changes."""
    if os.path.dirname(m_path) != os.path.dirname(swift_path):
        raise Refusal('the .swift must be in the same directory as the .m')
    if not m_path.endswith('.m') or not swift_path.endswith('.swift'):
        raise Refusal('expected a .m and a .swift')
    if targets and len(set(targets)) != len(targets):
        raise Refusal('a target is named more than once: %s' % ', '.join(targets))
    lines = text.split('\n')
    m_name, swift_name = os.path.basename(m_path), os.path.basename(swift_path)
    if re.search(r'[ /]' + re.escape(swift_name) + r'[ ;"]', text):
        raise Refusal('%s is already named in the project file' % swift_name)

    mi = file_ref_index(lines, m_name)
    m_ref = lines[mi].split()[0].strip()
    if 'lastKnownFileType = sourcecode.c.objc;' not in lines[mi]:
        raise Refusal('the .m file reference is not sourcecode.c.objc: %s' % lines[mi].strip())
    m_bfs = build_files(lines, m_ref, m_name)
    m_phases = {}  # Sources phase id -> (build file index, phase entry index)
    for i, bf, phase, _ in m_bfs:
        # The .m's build settings, such as compiler flags, are its own and are not copied.
        if phase != 'Sources':
            raise Refusal('%s has a build file in %s, expected Sources' % (m_name, phase))
        pi, phase_id = phase_entry(lines, bf, m_name, 'Sources')
        if count_id(text, bf) != 2:
            raise Refusal('build file %s of %s occurs %d times, expected 2' % (bf, m_name, count_id(text, bf)))
        m_phases[phase_id] = (i, pi)
    gi = find_exact(lines, r'^\t\t\t\t' + m_ref + r' /\* ' + re.escape(m_name) + r' \*/,$',
                    'group child of %s' % m_name)
    if count_id(text, m_ref) != 2 + len(m_bfs):
        raise Refusal('file reference %s of %s occurs %d times, expected %d'
                      % (m_ref, m_name, count_id(text, m_ref), 2 + len(m_bfs)))

    # The (name, Sources phase id, phase definition index) of each target the .swift joins.
    chosen = []
    if targets:
        natives = native_targets(lines)
        for name in targets:
            phase_id, di = sources_phase(lines, text, natives, name)
            chosen.append((name, phase_id, di))
    else:
        if not m_bfs:
            raise Refusal('%s is in no target; name one with --target' % m_name)
        for phase_id in m_phases:
            names = target_names(lines, phase_id)
            di = find_exact(lines, r'^\t\t' + phase_id + r'( /\*.*\*/)? = \{$', 'build phase %s' % phase_id)
            chosen.append((', '.join(names), phase_id, di))
        if len(chosen) > 1 and not all_targets:
            raise Refusal('%s is in %d targets (%s); pass --all-targets to add %s to every one, or name '
                          'the targets with --target' % (m_name, len(chosen), ', '.join(n for n, _, _ in chosen),
                                                        swift_name))
    for name, _, di in chosen:
        if not phase_compiles_swift(lines, di):
            raise Refusal('target %s compiles no Swift file; name the target the .swift belongs in with --target'
                          % name)

    # The new reference has the attributes Xcode gives a new Swift file. Of the .m's attributes
    # it keeps only where the file is (name, path and sourceTree, with the file name changed);
    # the .m's encoding, line ending, language and editor settings describe the .m alone.
    def attribute(key):
        found = re.search(r' %s = ((?:"(?:[^"\\]|\\.)*"|[^;])*);' % key, lines[mi])
        return found.group(1) if found else None

    def renamed(value):
        return re.sub(r'^("?(?:[^;"]*/)?)' + re.escape(m_name) + r'("?)$',
                      lambda mm: mm.group(1) + swift_name + mm.group(2), value)

    taken = set()
    new_ref = fresh_id(text, taken, 'PBXFileReference', swift_name)
    body = 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift;'
    for key in ('name', 'path'):
        value = attribute(key)
        if value is not None:
            body += ' %s = %s;' % (key, renamed(value))
    body += ' sourceTree = %s;' % attribute('sourceTree')
    new_line = '\t\t%s /* %s */ = {%s };' % (new_ref, swift_name, body)
    swift_shapes = {shape(l) for l in lines if 'isa = PBXFileReference;' in l and 'sourcecode.swift;' in l}
    if shape(new_line) not in swift_shapes:
        raise Refusal('the new file reference has attributes no Swift file in the project has: %s'
                      % new_line.strip())

    # Lines to insert after the line at each index.
    after = {mi: [new_line], gi: ['\t\t\t\t%s /* %s */,' % (new_ref, swift_name)]}
    build_file_end = None
    # The targets are visited in the order of their Sources phase identifiers, so that build
    # files appended to the end of the section, and any identifier the collision fallback picks,
    # do not depend on the order the targets were named in.
    for name, phase_id, di in sorted(chosen, key=lambda target: target[1]):
        new_bf = fresh_id(text, taken, 'PBXBuildFile', swift_name, phase_id)
        bf_line = '\t\t%s /* %s in Sources */ = {isa = PBXBuildFile; fileRef = %s /* %s */; };' % (
            new_bf, swift_name, new_ref, swift_name)
        entry = '\t\t\t\t%s /* %s in Sources */,' % (new_bf, swift_name)
        if phase_id in m_phases:
            bi, pi = m_phases[phase_id]
            after.setdefault(bi, []).append(bf_line)
            after.setdefault(pi, []).append(entry)
        else:
            if build_file_end is None:
                build_file_end = find_exact(lines, r'^/\* End PBXBuildFile section \*/$', 'end of PBXBuildFile section')
            after.setdefault(build_file_end - 1, []).append(bf_line)
            after.setdefault(files_end(lines, di, name) - 1, []).append(entry)
    out = []
    for i, line in enumerate(lines):
        out.append(line)
        out.extend(after.get(i, []))
    return '\n'.join(out)

def unquote(value):
    if len(value) >= 2 and value[0] == '"' and value[-1] == '"':
        return re.sub(r'\\(.)', r'\1', value[1:-1])
    return value


def native_targets(lines):
    """(name, [build phase ids]) of every PBXNativeTarget."""
    out = []
    i = 0
    while i < len(lines):
        if (re.match(r'^\t\t' + ID + r'( /\*.*\*/)? = \{$', lines[i]) and i + 1 < len(lines)
                and lines[i + 1] == '\t\t\tisa = PBXNativeTarget;'):
            name, phases, in_phases = None, [], False
            i += 1
            while i < len(lines) and lines[i] != '\t\t};':
                line = lines[i]
                if line == '\t\t\tbuildPhases = (':
                    in_phases = True
                elif in_phases:
                    if line == '\t\t\t);':
                        in_phases = False
                    else:
                        phases.append(line.split()[0].rstrip(','))
                else:
                    m = re.match(r'^\t\t\tname = (.*);$', line)
                    if m:
                        name = unquote(m.group(1))
                i += 1
            out.append((name, phases))
        i += 1
    return out


def sources_phase(lines, text, targets, name):
    """The id and definition index of the one Sources phase of the native target called name."""
    matches = [phases for n, phases in targets if n == name]
    if len(matches) != 1:
        raise Refusal('%d native targets are named %s, expected 1' % (len(matches), name))
    found = []
    for phase_id in matches[0]:
        di = find_exact(lines, r'^\t\t' + phase_id + r'( /\*.*\*/)? = \{$', 'build phase %s of %s' % (phase_id, name))
        _, isa = object_isa(lines, di + 1)
        if isa == 'PBXSourcesBuildPhase':
            found.append((phase_id, di))
    if len(found) != 1:
        raise Refusal('target %s has %d Sources phases, expected 1' % (name, len(found)))
    phase_id, di = found[0]
    if count_id(text, phase_id) != 2:
        raise Refusal('Sources phase %s of %s occurs %d times, expected 2'
                      % (phase_id, name, count_id(text, phase_id)))
    return phase_id, di


def files_end(lines, di, name):
    """The index of the line closing the files list of the phase defined at di."""
    i = di + 1
    while i < len(lines) and lines[i] not in ('\t\t\tfiles = (', '\t\t};'):
        i += 1
    if i >= len(lines) or lines[i] != '\t\t\tfiles = (':
        raise Refusal('the Sources phase of %s has no files list' % name)
    while i < len(lines) and lines[i] not in ('\t\t\t);', '\t\t};'):
        i += 1
    if i >= len(lines) or lines[i] != '\t\t\t);':
        raise Refusal('the files list of the Sources phase of %s is not closed' % name)
    return i


def move_to_target(text, m_path, from_target, to_target):
    if not m_path.endswith('.m'):
        raise Refusal('expected a .m')
    if from_target == to_target:
        raise Refusal('the from-target and the to-target are the same (%s)' % from_target)
    lines = text.split('\n')
    m_name = os.path.basename(m_path)
    targets = native_targets(lines)
    from_phase, _ = sources_phase(lines, text, targets, from_target)
    to_phase, to_di = sources_phase(lines, text, targets, to_target)

    mi = file_ref_index(lines, m_name)
    m_ref = lines[mi].split()[0].strip()
    m_bfs = build_files(lines, m_ref, m_name)
    in_from, in_to = [], []
    for i, bf, phase, settings in m_bfs:
        if phase != 'Sources':
            raise Refusal('%s has a build file in %s, expected Sources' % (m_name, phase))
        pi, phase_id = phase_entry(lines, bf, m_name, 'Sources')
        if count_id(text, bf) != 2:
            raise Refusal('build file %s of %s occurs %d times, expected 2' % (bf, m_name, count_id(text, bf)))
        if phase_id == from_phase:
            in_from.append((bf, pi, settings))
        elif phase_id == to_phase:
            in_to.append(bf)
    if in_to:
        raise Refusal('%s is already in the Sources phase of %s' % (m_name, to_target))
    if not in_from:
        raise Refusal('%s is not in the Sources phase of %s' % (m_name, from_target))
    if len(in_from) > 1:
        raise Refusal('%s is in the Sources phase of %s %d times, expected once'
                      % (m_name, from_target, len(in_from)))
    bf, pi, settings = in_from[0]
    if settings:
        raise Refusal('the build file of %s in %s has settings (%s); move it by hand or not at all'
                      % (m_name, from_target, settings))
    find_exact(lines, r'^\t\t\t\t' + m_ref + r' /\* ' + re.escape(m_name) + r' \*/,$', 'group child of %s' % m_name)
    if count_id(text, m_ref) != 2 + len(m_bfs):
        raise Refusal('file reference %s of %s occurs %d times, expected %d'
                      % (m_ref, m_name, count_id(text, m_ref), 2 + len(m_bfs)))

    end = files_end(lines, to_di, to_target)
    entry = lines[pi]
    out = lines[:end] + [entry] + lines[end:]
    del out[pi if pi < end else pi + 1]
    return '\n'.join(out)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--project', default=None)
    ap.add_argument('--m')
    ap.add_argument('--h')
    ap.add_argument('--swift')
    ap.add_argument('--add-swift')
    ap.add_argument('--remove-header')
    ap.add_argument('--target', action='append')
    ap.add_argument('--check', action='store_true')
    ap.add_argument('--all-targets', action='store_true')
    ap.add_argument('--from-target')
    ap.add_argument('--to-target', '--move-to-target', dest='to_target')
    a = ap.parse_args(argv)
    moving = a.from_target is not None or a.to_target is not None
    adding = a.add_swift is not None
    removing_header = a.remove_header is not None
    if removing_header:
        if (a.m is not None or a.h is not None or a.swift is not None or adding or moving
                or a.target or a.all_targets):
            ap.error('--remove-header does not go with other mode or target options')
    elif a.m is None:
        ap.error('--m is required unless --remove-header is given')
    elif adding:
        if a.swift or a.h or moving:
            ap.error('--swift, --h, --from-target and --to-target do not apply to --add-swift')
        if a.target and a.all_targets:
            ap.error('--target and --all-targets do not go together')
    elif a.target:
        ap.error('--target applies only to --add-swift')
    elif moving:
        if a.from_target is None or a.to_target is None:
            ap.error('a move needs both --from-target and --to-target')
        if a.swift or a.h or a.all_targets:
            ap.error('--swift, --h and --all-targets do not apply to a move')
    elif not a.swift:
        ap.error('--swift is required, or --from-target and --to-target for a move')
    project = a.project or os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(
        os.path.abspath(__file__)))), 'iTerm2.xcodeproj', 'project.pbxproj')
    try:
        with open(project, encoding='utf-8') as f:
            text = f.read()
    except OSError as e:
        print('cannot read %s: %s' % (project, e), file=sys.stderr)
        return 2
    notes = []
    try:
        if removing_header:
            new = remove_header(text, a.remove_header)
        elif adding:
            new = add_beside(text, a.m, a.add_swift, targets=a.target, all_targets=a.all_targets)
        elif moving:
            new = move_to_target(text, a.m, a.from_target, a.to_target)
        else:
            new = swap(text, a.m, a.h, a.swift, all_targets=a.all_targets, notes=notes)
    except Refusal as e:
        print('refused: %s' % e, file=sys.stderr)
        return 1
    for note in notes:
        print('note: %s' % note, file=sys.stderr)
    diff = difflib.unified_diff(text.splitlines(True), new.splitlines(True), project, project)
    sys.stdout.writelines(diff)
    if not a.check:
        tmp = project + '.pbxproj_swap.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            f.write(new)
        os.replace(tmp, project)
    return 0


if __name__ == '__main__':
    sys.exit(main())
