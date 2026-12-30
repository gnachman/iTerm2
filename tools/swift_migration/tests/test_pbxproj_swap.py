"""Tests for tools/swift_migration/pbxproj_swap.py, which replaces a .m and
.h with a .swift in an Xcode project file, adds a .swift beside a .m, moves
a .m from one target's Sources phase to another's, or removes a header-only .h.

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_pbxproj_swap.py'

The fixture is a small project file in the shape Xcode writes: one group,
two targets, a Swift file to model the new entries on, and the .m and .h
being replaced.
"""

import io
import os
import re
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL_DIR = os.path.dirname(HERE)
if TOOL_DIR not in sys.path:
    sys.path.insert(0, TOOL_DIR)

import pbxproj_swap  # noqa: E402

FIXTURE = '''// !$*UTF8*$!
{
\tarchiveVersion = 1;
\tobjects = {

/* Begin PBXBuildFile section */
\t\t111111111111111111111111 /* Foo.h in Headers */ = {isa = PBXBuildFile; fileRef = 222222222222222222222222 /* Foo.h */; };
\t\t333333333333333333333333 /* Foo.m in Sources */ = {isa = PBXBuildFile; fileRef = 444444444444444444444444 /* Foo.m */; };
\t\t555555555555555555555555 /* Bar.swift in Sources */ = {isa = PBXBuildFile; fileRef = 666666666666666666666666 /* Bar.swift */; };
\t\t777777777777777777777777 /* Baz.m in Sources */ = {isa = PBXBuildFile; fileRef = 888888888888888888888888 /* Baz.m */; };
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
\t\t222222222222222222222222 /* Foo.h */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.c.h; path = Foo.h; sourceTree = "<group>"; };
\t\t444444444444444444444444 /* Foo.m */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; };
\t\t666666666666666666666666 /* Bar.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Bar.swift; sourceTree = "<group>"; };
\t\t888888888888888888888888 /* Baz.m */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = Baz.m; sourceTree = "<group>"; };
/* End PBXFileReference section */

/* Begin PBXGroup section */
\t\tAAAAAAAAAAAAAAAAAAAAAAAA /* Things */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t222222222222222222222222 /* Foo.h */,
\t\t\t\t444444444444444444444444 /* Foo.m */,
\t\t\t\t666666666666666666666666 /* Bar.swift */,
\t\t\t\t888888888888888888888888 /* Baz.m */,
\t\t\t);
\t\t\tpath = Things;
\t\t\tsourceTree = "<group>";
\t\t};
/* End PBXGroup section */

/* Begin PBXHeadersBuildPhase section */
\t\tBBBBBBBBBBBBBBBBBBBBBBBB /* Headers */ = {
\t\t\tisa = PBXHeadersBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t111111111111111111111111 /* Foo.h in Headers */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
/* End PBXHeadersBuildPhase section */

/* Begin PBXNativeTarget section */
\t\tCCCCCCCCCCCCCCCCCCCCCCCC /* App */ = {
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildPhases = (
\t\t\t\tBBBBBBBBBBBBBBBBBBBBBBBB /* Headers */,
\t\t\t\tDDDDDDDDDDDDDDDDDDDDDDDD /* Sources */,
\t\t\t);
\t\t\tname = App;
\t\t};
\t\tEEEEEEEEEEEEEEEEEEEEEEEE /* Other */ = {
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildPhases = (
\t\t\t\tFFFFFFFFFFFFFFFFFFFFFFFF /* Sources */,
\t\t\t);
\t\t\tname = Other;
\t\t};
/* End PBXNativeTarget section */

/* Begin PBXSourcesBuildPhase section */
\t\tDDDDDDDDDDDDDDDDDDDDDDDD /* Sources */ = {
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t555555555555555555555555 /* Bar.swift in Sources */,
\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,
\t\t\t\t777777777777777777777777 /* Baz.m in Sources */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
\t\tFFFFFFFFFFFFFFFFFFFFFFFF /* Sources */ = {
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
/* End PBXSourcesBuildPhase section */
\t};
\trootObject = 999999999999999999999999 /* Project object */;
}
'''


def changed_lines(old, new):
    """(removed, added) lines of a line diff, in order."""
    import difflib
    removed, added = [], []
    for line in difflib.ndiff(old.split('\n'), new.split('\n')):
        if line.startswith('- '):
            removed.append(line[2:])
        elif line.startswith('+ '):
            added.append(line[2:])
    return removed, added


class SwapTests(unittest.TestCase):
    def swap(self, text=FIXTURE, h='Things/Foo.h', **kw):
        return pbxproj_swap.swap(text, 'Things/Foo.m', h, 'Things/Foo.swift', **kw)

    def test_replaces_the_m_and_removes_the_h(self):
        new = self.swap()
        self.assertNotIn('Foo.m', new)
        self.assertNotIn('Foo.h', new)
        self.assertNotIn('444444444444444444444444', new)
        self.assertNotIn('333333333333333333333333', new)
        self.assertNotIn('111111111111111111111111', new)
        self.assertNotIn('222222222222222222222222', new)
        removed, added = changed_lines(FIXTURE, new)
        # 4 lines of the .m replaced, 4 lines of the .h removed.
        self.assertEqual(len(removed), 8)
        self.assertEqual(len(added), 4)
        ref = re.search(r'([0-9A-F]{24}) /\* Foo.swift \*/ = \{isa = PBXFileReference; '
                        r'lastKnownFileType = sourcecode.swift; path = Foo.swift; sourceTree = "<group>"; \};', new)
        self.assertIsNotNone(ref)
        bf = re.search(r'([0-9A-F]{24}) /\* Foo.swift in Sources \*/ = \{isa = PBXBuildFile; fileRef = '
                       + ref.group(1) + r' /\* Foo.swift \*/; \};', new)
        self.assertIsNotNone(bf)
        self.assertIn('\t\t\t\t%s /* Foo.swift */,\n\t\t\t\t666666666666666666666666' % ref.group(1), new)
        self.assertIn('555555555555555555555555 /* Bar.swift in Sources */,\n\t\t\t\t%s /* Foo.swift in Sources */,\n'
                      % bf.group(1), new)
        for ident in (ref.group(1), bf.group(1)):
            self.assertNotIn(ident, FIXTURE)
        self.assertNotEqual(ref.group(1), bf.group(1))

    def test_other_bytes_unchanged(self):
        new = self.swap()
        removed, added = changed_lines(FIXTURE, new)
        for line in removed:
            self.assertTrue('Foo.m' in line or 'Foo.h' in line, line)
        for line in added:
            self.assertIn('Foo.swift', line)
        self.assertTrue(new.endswith('}\n'))

    def test_without_h(self):
        new = self.swap(h=None)
        self.assertIn('Foo.h', new)
        self.assertNotIn('Foo.m', new)

    def test_refuses_m_in_two_targets_unless_told(self):
        text = FIXTURE.replace(
            '\t\t\tfiles = (\n\t\t\t);',
            '\t\t\tfiles = (\n\t\t\t\t123412341234123412341234 /* Foo.m in Sources */,\n\t\t\t);')
        text = text.replace(
            '/* End PBXBuildFile section */',
            '\t\t123412341234123412341234 /* Foo.m in Sources */ = {isa = PBXBuildFile; fileRef = '
            '444444444444444444444444 /* Foo.m */; };\n/* End PBXBuildFile section */')
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.swap(text)
        self.assertIn('2 targets', str(cm.exception))
        self.assertIn('App', str(cm.exception))
        self.assertIn('Other', str(cm.exception))
        new = self.swap(text, all_targets=True)
        self.assertNotIn('Foo.m', new)
        self.assertEqual(len(re.findall(r'/\* Foo.swift in Sources \*/ = ', new)), 2)

    def test_refuses_build_settings(self):
        text = FIXTURE.replace('fileRef = 444444444444444444444444 /* Foo.m */; };',
                               'fileRef = 444444444444444444444444 /* Foo.m */; settings = {COMPILER_FLAGS = "-fno-objc-arc"; }; };')
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.swap(text)
        self.assertIn('settings', str(cm.exception))

    def test_refuses_duplicate_group_child(self):
        text = FIXTURE.replace('\t\t\t\t444444444444444444444444 /* Foo.m */,\n',
                               '\t\t\t\t444444444444444444444444 /* Foo.m */,\n' * 2)
        with self.assertRaises(pbxproj_swap.Refusal):
            self.swap(text)

    def test_refuses_unexplained_reference(self):
        text = FIXTURE.replace('\trootObject', '\tstray = 444444444444444444444444;\n\trootObject')
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.swap(text)
        self.assertIn('occurs', str(cm.exception))

    def test_refuses_missing_file(self):
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.swap(FIXTURE, 'Things/Nope.m', None, 'Things/Nope.swift')

    def test_refuses_existing_swift(self):
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.swap(FIXTURE, 'Things/Baz.m', None, 'Things/Bar.swift')

    def test_refuses_other_directory(self):
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.swap(FIXTURE, 'Things/Foo.m', None, 'Elsewhere/Foo.swift')

    def test_refuses_phase_of_wrong_kind(self):
        # The .m's build file listed in the Headers phase instead.
        text = FIXTURE.replace('\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,\n', '')
        text = text.replace('\t\t\t\t111111111111111111111111 /* Foo.h in Headers */,\n',
                            '\t\t\t\t111111111111111111111111 /* Foo.h in Headers */,\n'
                            '\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,\n')
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.swap(text)
        self.assertIn('PBXHeadersBuildPhase', str(cm.exception))

    def test_refuses_attribute_set_no_swift_file_has(self):
        text = FIXTURE.replace('lastKnownFileType = sourcecode.c.objc; path = Foo.m;',
                               'lastKnownFileType = sourcecode.c.objc; usesTabs = 1; path = Foo.m;')
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.swap(text)
        self.assertIn('attributes', str(cm.exception))

    def test_keeps_file_encoding_when_a_swift_file_has_it(self):
        text = FIXTURE.replace('lastKnownFileType = sourcecode.c.objc; path = Foo.m;',
                               'fileEncoding = 4; lastKnownFileType = sourcecode.c.objc; path = Foo.m;')
        text = text.replace('lastKnownFileType = sourcecode.swift; path = Bar.swift;',
                            'fileEncoding = 4; lastKnownFileType = sourcecode.swift; path = Bar.swift;')
        new = self.swap(text)
        self.assertRegex(new, r'/\* Foo.swift \*/ = \{isa = PBXFileReference; fileEncoding = 4; '
                              r'lastKnownFileType = sourcecode.swift; path = Foo.swift;')


def with_editor_attributes(text=FIXTURE, extra=''):
    """The fixture with Foo.m's file reference carrying the per-file indentation
    settings Xcode's editor writes, in the position Xcode writes them, plus any
    extra attributes given."""
    text = text.replace('\t\t444444444444444444444444 /* Foo.m */ = {isa = PBXFileReference; '
                        'lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; };',
                        '\t\t444444444444444444444444 /* Foo.m */ = {isa = PBXFileReference; %sindentWidth = 4; '
                        'lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; tabWidth = 4; };'
                        % extra)
    assert 'tabWidth = 4' in text
    return text


class EditorAttributeTests(unittest.TestCase):
    """indentWidth and tabWidth on a file reference are settings of Xcode's editor
    that the build does not read. No Swift file in the project has them, so the
    swap leaves them off the new reference and says so."""

    def swap(self, text, notes=None, **kw):
        if notes is not None:
            kw['notes'] = notes
        return pbxproj_swap.swap(text, 'Things/Foo.m', 'Things/Foo.h', 'Things/Foo.swift', **kw)

    def swift_ref(self, new):
        lines = [l for l in new.split('\n') if '/* Foo.swift */ = {isa = PBXFileReference;' in l]
        self.assertEqual(len(lines), 1)
        return lines[0]

    def test_drops_indent_and_tab_width_and_says_so(self):
        text = with_editor_attributes()
        notes = []
        new = self.swap(text, notes=notes)
        ref = self.swift_ref(new)
        self.assertNotIn('indentWidth', ref)
        self.assertNotIn('tabWidth', ref)
        self.assertRegex(ref, r'^\t\t[0-9A-F]{24} /\* Foo.swift \*/ = \{isa = PBXFileReference; '
                              r'lastKnownFileType = sourcecode.swift; path = Foo.swift; sourceTree = "<group>"; \};$')
        bar = [l for l in new.split('\n') if '/* Bar.swift */ = {isa = PBXFileReference;' in l][0]
        self.assertEqual(pbxproj_swap.shape(ref), pbxproj_swap.shape(bar))
        # Everything else is the same as the swap of a reference without the settings.
        self.assertEqual(new, self.swap(FIXTURE))
        self.assertEqual(len(notes), 1)
        self.assertIn('Foo.m', notes[0])
        self.assertIn('indentWidth', notes[0])
        self.assertIn('tabWidth', notes[0])

    def test_drops_them_in_every_target(self):
        text = with_other_files(with_editor_attributes(), '\t\t\t\t123412341234123412341234 /* Foo.m in Sources */,')
        text = with_build_file(text, '\t\t123412341234123412341234 /* Foo.m in Sources */ = {isa = PBXBuildFile; '
                                     'fileRef = 444444444444444444444444 /* Foo.m */; };')
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.swap(text)
        self.assertIn('2 targets', str(cm.exception))
        notes = []
        new = self.swap(text, notes=notes, all_targets=True)
        self.assertNotIn('Foo.m', new)
        self.assertNotIn('indentWidth', new)
        self.assertNotIn('tabWidth', new)
        self.assertEqual(len(re.findall(r'/\* Foo.swift in Sources \*/ = ', new)), 2)
        self.assertEqual(len(notes), 1)
        self.assertIn('indentWidth', notes[0])

    def test_one_of_the_two_alone_is_dropped(self):
        text = with_editor_attributes().replace(' tabWidth = 4;', '')
        notes = []
        ref = self.swift_ref(self.swap(text, notes=notes))
        self.assertNotIn('indentWidth', ref)
        self.assertIn('indentWidth', notes[0])
        self.assertNotIn('tabWidth', notes[0])

    def test_no_note_without_them(self):
        notes = []
        self.swap(FIXTURE, notes=notes)
        self.assertEqual(notes, [])

    def test_still_refuses_any_other_attribute_no_swift_file_has(self):
        for extra in ('lineEnding = 0; ', 'xcLanguageSpecificationIdentifier = xcode.lang.objc; ',
                      'explicitFileType = sourcecode.c.objc; ', 'fileEncoding = 30; ', 'usesTabs = 1; '):
            text = with_editor_attributes(extra=extra)
            for all_targets in (False, True):
                notes = []
                with self.assertRaises(pbxproj_swap.Refusal) as cm:
                    self.swap(text, notes=notes, all_targets=all_targets)
                message = str(cm.exception)
                self.assertIn('attributes no Swift file in the project has', message, extra)
                self.assertIn(extra.strip(), message)
                # The message shows the reference as derived from the .m's, editor settings included.
                self.assertIn('indentWidth = 4;', message)
                self.assertIn('tabWidth = 4;', message)
                self.assertEqual(notes, [], extra)

    def test_drops_other_values_in_other_positions(self):
        text = FIXTURE.replace('\t\t444444444444444444444444 /* Foo.m */ = {isa = PBXFileReference; '
                               'lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; };',
                               '\t\t444444444444444444444444 /* Foo.m */ = {isa = PBXFileReference; tabWidth = 8; '
                               'indentWidth = 2; lastKnownFileType = sourcecode.c.objc; path = Foo.m; '
                               'sourceTree = "<group>"; };')
        self.assertIn('indentWidth = 2;', text)
        notes = []
        new = self.swap(text, notes=notes)
        ref = self.swift_ref(new)
        self.assertNotIn('indentWidth', ref)
        self.assertNotIn('tabWidth', ref)
        self.assertEqual(new, self.swap(FIXTURE))
        self.assertEqual(len(notes), 1)
        self.assertIn('indentWidth', notes[0])
        self.assertIn('tabWidth', notes[0])


FOO_H_BUILD_FILE = ('\t\t111111111111111111111111 /* Foo.h in Headers */ = {isa = PBXBuildFile; '
                    'fileRef = 222222222222222222222222 /* Foo.h */; };')
FOO_H_ENTRY = '\t\t\t\t111111111111111111111111 /* Foo.h in Headers */,'
FOO_H_SOURCES_ENTRY = '\t\t\t\t111111111111111111111111 /* Foo.h in Sources */,'


def with_h_in_sources(text=FIXTURE, phase='DDDDDDDDDDDDDDDDDDDDDDDD'):
    """The fixture with Foo.h's build file listed in the Sources phase called phase
    instead of the Headers phase, as Xcode does when a header is added to a target's
    sources by mistake."""
    text = text.replace(FOO_H_BUILD_FILE, FOO_H_BUILD_FILE.replace('Foo.h in Headers', 'Foo.h in Sources'))
    text = text.replace(FOO_H_ENTRY + '\n', '')
    opening = '\t\t%s /* Sources */ = {\n\t\t\tisa = PBXSourcesBuildPhase;\n' \
              '\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n' % phase
    assert opening in text
    return text.replace(opening, opening + FOO_H_SOURCES_ENTRY + '\n')


class HeaderInSourcesTests(unittest.TestCase):
    """A header whose build file is listed in a Sources phase compiles nothing there;
    the swap removes it as it removes a header's build file from a Headers phase."""

    def swap(self, text, notes=None, **kw):
        if notes is not None:
            kw['notes'] = notes
        return pbxproj_swap.swap(text, 'Things/Foo.m', 'Things/Foo.h', 'Things/Foo.swift', **kw)

    def refusal(self, text, **kw):
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.swap(text, **kw)
        return str(cm.exception)

    def test_removes_the_header_and_reports_it(self):
        text = with_h_in_sources()
        notes = []
        new = self.swap(text, notes=notes)
        for gone in ('Foo.h', 'Foo.m', '111111111111111111111111', '222222222222222222222222',
                     '333333333333333333333333', '444444444444444444444444'):
            self.assertNotIn(gone, new)
        removed, added = changed_lines(text, new)
        # 4 lines of the .m replaced; the .h's file reference, group child, build file and
        # Sources phase entry removed.
        self.assertEqual(len(removed), 8)
        self.assertEqual(len(added), 4)
        for line in removed:
            self.assertTrue('Foo.m' in line or 'Foo.h' in line, line)
        for line in added:
            self.assertIn('Foo.swift', line)
        self.assertRegex(new, r'\t\t\tfiles = \(\n\t\t\t\t555555555555555555555555 /\* Bar.swift in Sources \*/,\n'
                              r'\t\t\t\t[0-9A-F]{24} /\* Foo.swift in Sources \*/,\n'
                              r'\t\t\t\t777777777777777777777777 /\* Baz.m in Sources \*/,\n\t\t\t\);')
        # The Headers phase is left as it was, now with no entry removed from it.
        self.assertIn('\t\t\tisa = PBXHeadersBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n'
                      '\t\t\tfiles = (\n\t\t\t);', new)
        self.assertEqual(len(notes), 1)
        self.assertIn('Foo.h', notes[0])
        self.assertIn('Sources phase', notes[0])
        self.assertIn('App', notes[0])
        self.assertIn('this swap removes its build file and phase entry', notes[0])

    def test_notes_are_optional(self):
        new = self.swap(with_h_in_sources())
        self.assertNotIn('Foo.h', new)

    def test_header_in_a_headers_phase_gives_no_note(self):
        notes = []
        self.swap(FIXTURE, notes=notes)
        self.assertEqual(notes, [])

    def test_removes_the_header_from_every_target_the_swap_covers(self):
        # The Other target's files are added first: once Foo.h leaves the Headers phase, its
        # empty files list looks the same as the Other target's.
        text = with_h_in_sources(with_other_files(FIXTURE,
                                                  '\t\t\t\t123412341234123412341234 /* Foo.m in Sources */,',
                                                  '\t\t\t\t565656565656565656565656 /* Foo.h in Sources */,'))
        text = with_build_file(text, '\t\t123412341234123412341234 /* Foo.m in Sources */ = {isa = PBXBuildFile; '
                                     'fileRef = 444444444444444444444444 /* Foo.m */; };')
        text = with_build_file(text, '\t\t565656565656565656565656 /* Foo.h in Sources */ = {isa = PBXBuildFile; '
                                     'fileRef = 222222222222222222222222 /* Foo.h */; };')
        notes = []
        new = self.swap(text, notes=notes, all_targets=True)
        self.assertNotIn('Foo.h', new)
        self.assertNotIn('Foo.m', new)
        self.assertEqual(len(re.findall(r'/\* Foo.swift in Sources \*/,', new)), 2)
        self.assertEqual(len(notes), 2)
        self.assertTrue(any('App' in n for n in notes))
        self.assertTrue(any('Other' in n for n in notes))

    def test_refuses_header_in_sources_phase_of_a_target_without_the_m(self):
        message = self.refusal(with_h_in_sources(phase='FFFFFFFFFFFFFFFFFFFFFFFF'))
        self.assertIn('Foo.h', message)
        self.assertIn('Other', message)

    def test_refuses_sources_build_file_listed_in_a_headers_phase(self):
        # The build file says Sources but its entry is in the Headers phase.
        text = FIXTURE.replace(FOO_H_BUILD_FILE, FOO_H_BUILD_FILE.replace('Foo.h in Headers', 'Foo.h in Sources'))
        text = text.replace(FOO_H_ENTRY, FOO_H_SOURCES_ENTRY)
        self.assertIn('PBXHeadersBuildPhase', self.refusal(text))

    def test_refuses_header_in_a_phase_other_than_headers_or_sources(self):
        text = FIXTURE.replace(FOO_H_BUILD_FILE, FOO_H_BUILD_FILE.replace('Foo.h in Headers', 'Foo.h in Resources'))
        text = text.replace(FOO_H_ENTRY, '\t\t\t\t111111111111111111111111 /* Foo.h in Resources */,')
        self.assertIn('expected Headers', self.refusal(text))

    def test_refuses_public_or_private_header(self):
        for attribute in ('Public', 'Private'):
            text = FIXTURE.replace(FOO_H_BUILD_FILE, FOO_H_BUILD_FILE.replace(
                '/* Foo.h */; };', '/* Foo.h */; settings = {ATTRIBUTES = (%s, ); }; };' % attribute))
            message = self.refusal(text)
            self.assertIn('Foo.h', message)
            self.assertIn(attribute, message)
            self.assertIn('does not remove a header with settings', message)

    def test_refuses_header_in_sources_with_settings(self):
        text = with_h_in_sources()
        text = text.replace('fileRef = 222222222222222222222222 /* Foo.h */; };',
                            'fileRef = 222222222222222222222222 /* Foo.h */; settings = {COMPILER_FLAGS = "-w"; }; };')
        message = self.refusal(text)
        self.assertIn('-w', message)
        self.assertIn('does not remove a header with settings', message)

    def test_refuses_unexplained_header_build_file_reference(self):
        text = with_h_in_sources().replace('\trootObject', '\tstray = 111111111111111111111111;\n\trootObject')
        self.assertIn('occurs', self.refusal(text))

    def test_refuses_header_entry_listed_twice(self):
        text = with_h_in_sources().replace(FOO_H_SOURCES_ENTRY + '\n', (FOO_H_SOURCES_ENTRY + '\n') * 2)
        self.assertIn('exactly one', self.refusal(text))


FOO_M_ENTRY = '\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,'
FOO_M_BUILD_FILE = ('\t\t333333333333333333333333 /* Foo.m in Sources */ = {isa = PBXBuildFile; '
                    'fileRef = 444444444444444444444444 /* Foo.m */; };')
EMPTY_OTHER_FILES = '\t\t\tfiles = (\n\t\t\t);'


def with_other_files(text, *entries):
    """The fixture with entries listed in the Other target's Sources phase."""
    return text.replace(EMPTY_OTHER_FILES, '\t\t\tfiles = (\n' + ''.join(e + '\n' for e in entries) + '\t\t\t);')


def with_build_file(text, line):
    return text.replace('/* End PBXBuildFile section */', line + '\n/* End PBXBuildFile section */')


class MoveTests(unittest.TestCase):
    def move(self, text=FIXTURE, m='Things/Foo.m', from_target='App', to_target='Other'):
        return pbxproj_swap.move_to_target(text, m, from_target, to_target)

    def refusal(self, text=FIXTURE, **kw):
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.move(text, **kw)
        return str(cm.exception)

    def test_moves_the_sources_entry_and_nothing_else(self):
        new = self.move()
        removed, added = changed_lines(FIXTURE, new)
        self.assertEqual(removed, [FOO_M_ENTRY])
        self.assertEqual(added, [FOO_M_ENTRY])
        # The PBXBuildFile is kept: it now belongs to the Other target's phase.
        self.assertIn(FOO_M_BUILD_FILE, new)
        self.assertIn('\t\tFFFFFFFFFFFFFFFFFFFFFFFF /* Sources */ = {\n\t\t\tisa = PBXSourcesBuildPhase;\n'
                      '\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n' + FOO_M_ENTRY + '\n\t\t\t);', new)
        self.assertIn('555555555555555555555555 /* Bar.swift in Sources */,\n'
                      '\t\t\t\t777777777777777777777777 /* Baz.m in Sources */,\n\t\t\t);', new)
        # The .h is left alone.
        self.assertIn('111111111111111111111111 /* Foo.h in Headers */,', new)
        self.assertTrue(new.endswith('}\n'))

    def test_appends_after_existing_entries(self):
        text = with_other_files(FIXTURE, '\t\t\t\t121212121212121212121212 /* Qux.m in Sources */,')
        new = self.move(text)
        self.assertIn('\t\t\t\t121212121212121212121212 /* Qux.m in Sources */,\n' + FOO_M_ENTRY + '\n\t\t\t);', new)

    def test_moves_from_a_phase_later_in_the_file(self):
        # Other's Sources phase comes after App's, as iTerm2Shared's comes after iTerm2SharedARC's.
        text = with_other_files(FIXTURE.replace(FOO_M_ENTRY + '\n', ''), FOO_M_ENTRY,
                                '\t\t\t\t121212121212121212121212 /* Qux.m in Sources */,')
        new = self.move(text, from_target='Other', to_target='App')
        self.assertEqual(changed_lines(text, new), ([FOO_M_ENTRY], [FOO_M_ENTRY]))
        self.assertIn('\t\t\t\t555555555555555555555555 /* Bar.swift in Sources */,\n'
                      '\t\t\t\t777777777777777777777777 /* Baz.m in Sources */,\n' + FOO_M_ENTRY + '\n\t\t\t);', new)
        self.assertIn('\t\t\tfiles = (\n\t\t\t\t121212121212121212121212 /* Qux.m in Sources */,\n\t\t\t);', new)
        self.assertEqual(new.count('333333333333333333333333'), 2)

    def test_refuses_to_phase_without_files_list(self):
        text = FIXTURE.replace(EMPTY_OTHER_FILES + '\n', '')
        self.assertIn('no files list', self.refusal(text))

    def test_refuses_unclosed_files_list(self):
        text = FIXTURE.replace(EMPTY_OTHER_FILES, '\t\t\tfiles = (')
        self.assertIn('not closed', self.refusal(text))

    def test_refuses_missing_group_child(self):
        # The group lists the reference under another name, so the counts still add up.
        text = FIXTURE.replace('\t\t\t\t444444444444444444444444 /* Foo.m */,',
                               '\t\t\t\t444444444444444444444444 /* Renamed.m */,')
        self.assertIn('group child', self.refusal(text))

    def test_refuses_build_file_in_a_phase_other_than_sources(self):
        text = with_build_file(FIXTURE, '\t\t565656565656565656565656 /* Foo.m in Headers */ = {isa = PBXBuildFile; '
                                        'fileRef = 444444444444444444444444 /* Foo.m */; };')
        text = text.replace('\t\t\t\t111111111111111111111111 /* Foo.h in Headers */,\n',
                            '\t\t\t\t111111111111111111111111 /* Foo.h in Headers */,\n'
                            '\t\t\t\t565656565656565656565656 /* Foo.m in Headers */,\n')
        self.assertIn('expected Sources', self.refusal(text))

    def test_refuses_two_file_references_of_the_same_name(self):
        text = FIXTURE.replace('/* End PBXFileReference section */',
                               '\t\t787878787878787878787878 /* Foo.m */ = {isa = PBXFileReference; '
                               'lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; };\n'
                               '/* End PBXFileReference section */')
        self.assertIn('PBXFileReference of Foo.m', self.refusal(text))

    def test_quoted_target_name_with_escaped_quotes(self):
        text = FIXTURE.replace('\t\t\tname = Other;', '\t\t\tname = "Other \\"X\\"";')
        new = self.move(text, to_target='Other "X"')
        self.assertEqual(changed_lines(text, new), ([FOO_M_ENTRY], [FOO_M_ENTRY]))

    def test_composes_with_swap(self):
        new = pbxproj_swap.swap(self.move(), 'Things/Foo.m', 'Things/Foo.h', 'Things/Foo.swift')
        self.assertRegex(new, r'FFFFFFFFFFFFFFFFFFFFFFFF /\* Sources \*/ = \{\n\t\t\tisa = PBXSourcesBuildPhase;\n'
                              r'\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = \(\n'
                              r'\t\t\t\t[0-9A-F]{24} /\* Foo.swift in Sources \*/,\n\t\t\t\);')

    def test_refuses_m_not_in_from_target(self):
        # A third target, so that Baz.m (in App) is in neither the from- nor the to-target.
        text = FIXTURE.replace('/* End PBXNativeTarget section */',
                               '\t\tABABABABABABABABABABABAB /* Third */ = {\n\t\t\tisa = PBXNativeTarget;\n'
                               '\t\t\tbuildPhases = (\n\t\t\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Sources */,\n\t\t\t);\n'
                               '\t\t\tname = Third;\n\t\t};\n/* End PBXNativeTarget section */')
        text = text.replace('/* End PBXSourcesBuildPhase section */',
                            '\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Sources */ = {\n\t\t\tisa = PBXSourcesBuildPhase;\n'
                            '\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n'
                            '\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n'
                            '/* End PBXSourcesBuildPhase section */')
        self.move(text, m='Things/Baz.m', from_target='App', to_target='Third')  # the fixture is sound
        message = self.refusal(text, m='Things/Baz.m', from_target='Other', to_target='Third')
        self.assertIn('not in', message)
        self.assertIn('Other', message)

    def test_refuses_m_in_no_target(self):
        text = FIXTURE.replace(FOO_M_ENTRY + '\n', '').replace(FOO_M_BUILD_FILE + '\n', '')
        self.assertIn('not in', self.refusal(text))

    def test_refuses_m_already_in_to_target(self):
        text = with_other_files(FIXTURE, '\t\t\t\t123412341234123412341234 /* Foo.m in Sources */,')
        text = with_build_file(text, '\t\t123412341234123412341234 /* Foo.m in Sources */ = {isa = PBXBuildFile; '
                                     'fileRef = 444444444444444444444444 /* Foo.m */; };')
        message = self.refusal(text)
        self.assertIn('already', message)
        self.assertIn('Other', message)

    def test_refuses_m_twice_in_from_target(self):
        text = FIXTURE.replace(FOO_M_ENTRY + '\n', FOO_M_ENTRY + '\n'
                               '\t\t\t\t123412341234123412341234 /* Foo.m in Sources */,\n')
        text = with_build_file(text, '\t\t123412341234123412341234 /* Foo.m in Sources */ = {isa = PBXBuildFile; '
                                     'fileRef = 444444444444444444444444 /* Foo.m */; };')
        message = self.refusal(text)
        self.assertIn('2 times', message)
        self.assertIn('App', message)

    def test_refuses_target_with_two_sources_phases(self):
        text = FIXTURE.replace('\t\t\t\tFFFFFFFFFFFFFFFFFFFFFFFF /* Sources */,\n',
                               '\t\t\t\tFFFFFFFFFFFFFFFFFFFFFFFF /* Sources */,\n'
                               '\t\t\t\tABABABABABABABABABABABAB /* Sources */,\n')
        text = text.replace('/* End PBXSourcesBuildPhase section */',
                            '\t\tABABABABABABABABABABABAB /* Sources */ = {\n\t\t\tisa = PBXSourcesBuildPhase;\n'
                            '\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n'
                            '\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n'
                            '/* End PBXSourcesBuildPhase section */')
        message = self.refusal(text)
        self.assertIn('2 Sources phases', message)
        self.assertIn('Other', message)

    def test_refuses_build_settings_and_names_them(self):
        for flag in ('-fno-objc-arc', '-fobjc-arc'):
            text = FIXTURE.replace(FOO_M_BUILD_FILE, FOO_M_BUILD_FILE.replace(
                '/* Foo.m */; };', '/* Foo.m */; settings = {COMPILER_FLAGS = "%s"; }; };' % flag))
            message = self.refusal(text)
            self.assertIn('settings', message)
            self.assertIn(flag, message)

    def test_refuses_unknown_target(self):
        self.assertIn('Nope', self.refusal(to_target='Nope'))
        self.assertIn('Nope', self.refusal(from_target='Nope'))

    def test_refuses_ambiguous_target(self):
        text = FIXTURE.replace('\t\t\tname = Other;', '\t\t\tname = App;')
        message = self.refusal(text, from_target='App', to_target='Other')
        self.assertIn('2 native targets', message)

    def test_refuses_same_target(self):
        self.assertIn('same', self.refusal(to_target='App'))

    def test_refuses_unexplained_build_file_reference(self):
        text = FIXTURE.replace('\trootObject', '\tstray = 333333333333333333333333;\n\trootObject')
        self.assertIn('occurs', self.refusal(text))

    def test_refuses_unexplained_file_reference(self):
        text = FIXTURE.replace('\trootObject', '\tstray = 444444444444444444444444;\n\trootObject')
        self.assertIn('occurs', self.refusal(text))

    def test_refuses_shared_sources_phase(self):
        # The Other target lists the App target's Sources phase too.
        text = FIXTURE.replace('\t\t\t\tFFFFFFFFFFFFFFFFFFFFFFFF /* Sources */,\n',
                               '\t\t\t\tDDDDDDDDDDDDDDDDDDDDDDDD /* Sources */,\n')
        self.assertIn('occurs', self.refusal(text))

    def test_refuses_not_a_dot_m(self):
        self.refusal(m='Things/Bar.swift')

    def test_quoted_target_name(self):
        text = FIXTURE.replace('\t\t\tname = Other;', '\t\t\tname = "Other Thing";')
        new = self.move(text, to_target='Other Thing')
        self.assertEqual(changed_lines(text, new), ([FOO_M_ENTRY], [FOO_M_ENTRY]))


class AddTests(unittest.TestCase):
    """The add mode puts a new .swift beside a .m that stays, as a port that
    moves only some of a file's code to Swift needs: a file reference, a group
    child in the .m's group, and a build file in each target that compiles the
    .m. Nothing of the .m changes."""

    def add(self, text=FIXTURE, m='Things/Foo.m', swift='Things/FooPart.swift', **kw):
        return pbxproj_swap.add_beside(text, m, swift, **kw)

    def refusal(self, text=FIXTURE, **kw):
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            self.add(text, **kw)
        return str(cm.exception)

    def test_adds_reference_group_child_and_build_file_and_keeps_the_m(self):
        new = self.add()
        removed, added = changed_lines(FIXTURE, new)
        self.assertEqual(removed, [])
        self.assertEqual(len(added), 4)
        ref = re.search(r'\t\t([0-9A-F]{24}) /\* FooPart.swift \*/ = \{isa = PBXFileReference; '
                        r'lastKnownFileType = sourcecode.swift; path = FooPart.swift; sourceTree = "<group>"; \};\n',
                        new)
        self.assertIsNotNone(ref)
        bf = re.search(r'\t\t([0-9A-F]{24}) /\* FooPart.swift in Sources \*/ = \{isa = PBXBuildFile; fileRef = '
                       + ref.group(1) + r' /\* FooPart.swift \*/; \};\n', new)
        self.assertIsNotNone(bf)
        # Each new line follows the .m's line of the same kind.
        self.assertIn('444444444444444444444444 /* Foo.m */,\n\t\t\t\t%s /* FooPart.swift */,\n' % ref.group(1), new)
        self.assertIn(FOO_M_ENTRY + '\n\t\t\t\t%s /* FooPart.swift in Sources */,\n' % bf.group(1), new)
        self.assertIn(FOO_M_BUILD_FILE + '\n' + bf.group(0), new)
        for ident in (ref.group(1), bf.group(1)):
            self.assertNotIn(ident, FIXTURE)
        self.assertNotEqual(ref.group(1), bf.group(1))
        # The .m and the .h are still there, unchanged.
        self.assertIn(FOO_M_BUILD_FILE, new)
        self.assertIn(FOO_H_ENTRY, new)
        self.assertTrue(new.endswith('}\n'))

    def test_reference_leaves_out_the_m_s_other_attributes(self):
        # The .m's own settings (encoding, line ending, language, editor settings) are not copied:
        # the new reference has the attributes Xcode gives a new Swift file.
        text = FIXTURE.replace(
            '{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; };',
            '{isa = PBXFileReference; fileEncoding = 30; indentWidth = 4; lastKnownFileType = sourcecode.c.objc; '
            'lineEnding = 0; path = Foo.m; sourceTree = "<group>"; tabWidth = 4; '
            'xcLanguageSpecificationIdentifier = xcode.lang.objc; };')
        new = self.add(text)
        self.assertRegex(new, r'/\* FooPart.swift \*/ = \{isa = PBXFileReference; '
                              r'lastKnownFileType = sourcecode.swift; path = FooPart.swift; sourceTree = "<group>"; \};')

    def test_keeps_name_path_and_source_tree_of_the_m(self):
        text = FIXTURE.replace(
            '{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; };',
            '{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; name = Foo.m; '
            'path = sources/Things/Foo.m; sourceTree = SOURCE_ROOT; };')
        text = text.replace(
            '{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Bar.swift; sourceTree = "<group>"; };',
            '{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = Bar.swift; '
            'path = sources/Things/Bar.swift; sourceTree = SOURCE_ROOT; };')
        new = self.add(text)
        self.assertRegex(new, r'/\* FooPart.swift \*/ = \{isa = PBXFileReference; lastKnownFileType = '
                              r'sourcecode.swift; name = FooPart.swift; path = sources/Things/FooPart.swift; '
                              r'sourceTree = SOURCE_ROOT; \};')

    def test_refuses_a_reference_shape_no_swift_file_has(self):
        text = FIXTURE.replace(
            '{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = "<group>"; };',
            '{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = Foo.m; sourceTree = BUILT_PRODUCTS_DIR; };')
        self.assertIn('attributes', self.refusal(text))

    def test_m_in_two_targets_needs_all_targets(self):
        text = with_other_files(FIXTURE, '\t\t\t\t121212121212121212121212 /* Qux.swift in Sources */,',
                                '\t\t\t\t123412341234123412341234 /* Foo.m in Sources */,')
        text = with_build_file(text, '\t\t123412341234123412341234 /* Foo.m in Sources */ = {isa = PBXBuildFile; '
                                     'fileRef = 444444444444444444444444 /* Foo.m */; };')
        message = self.refusal(text)
        self.assertIn('2 targets', message)
        self.assertIn('App', message)
        self.assertIn('Other', message)
        new = self.add(text, all_targets=True)
        self.assertEqual(len(re.findall(r'/\* FooPart.swift in Sources \*/ = ', new)), 2)
        self.assertEqual(len(re.findall(r'/\* FooPart.swift in Sources \*/,', new)), 2)
        self.assertIn('Foo.m', new)

    def test_compiler_flags_of_the_m_are_not_copied(self):
        text = FIXTURE.replace('fileRef = 444444444444444444444444 /* Foo.m */; };',
                               'fileRef = 444444444444444444444444 /* Foo.m */; settings = {COMPILER_FLAGS = "-w"; }; };')
        new = self.add(text)
        self.assertRegex(new, r'/\* FooPart.swift in Sources \*/ = \{isa = PBXBuildFile; fileRef = [0-9A-F]{24} '
                              r'/\* FooPart.swift \*/; \};')
        self.assertIn('COMPILER_FLAGS = "-w"', new)

    def test_refuses_a_swift_already_named(self):
        self.assertIn('already', self.refusal(m='Things/Baz.m', swift='Things/Bar.swift'))

    def test_refuses_other_directory(self):
        self.assertIn('same directory', self.refusal(swift='Elsewhere/FooPart.swift'))

    def test_refuses_not_a_dot_m_and_a_dot_swift(self):
        self.refusal(m='Things/Foo.h')
        self.refusal(swift='Things/FooPart.m')

    def test_refuses_m_in_no_target(self):
        text = FIXTURE.replace(FOO_M_ENTRY + '\n', '').replace(FOO_M_BUILD_FILE + '\n', '')
        self.assertIn('no target', self.refusal(text))

    def test_refuses_missing_m(self):
        self.refusal(m='Things/Nope.m', swift='Things/Nope.swift')

    def test_refuses_duplicate_group_child(self):
        text = FIXTURE.replace('\t\t\t\t444444444444444444444444 /* Foo.m */,\n',
                               '\t\t\t\t444444444444444444444444 /* Foo.m */,\n' * 2)
        self.refusal(text)

    def test_refuses_unexplained_reference(self):
        text = FIXTURE.replace('\trootObject', '\tstray = 444444444444444444444444;\n\trootObject')
        self.assertIn('occurs', self.refusal(text))

    def test_refuses_build_file_in_a_phase_of_the_wrong_kind(self):
        text = FIXTURE.replace(FOO_M_ENTRY + '\n', '')
        text = text.replace(FOO_H_ENTRY + '\n', FOO_H_ENTRY + '\n' + FOO_M_ENTRY + '\n')
        self.assertIn('PBXHeadersBuildPhase', self.refusal(text))

    def test_refuses_a_target_that_compiles_no_swift(self):
        # The .m's only target compiles no Swift file, as iTerm2Shared, the target of files built
        # without ARC, does not: a Swift file almost certainly belongs in another target.
        text = FIXTURE.replace('\t\t\t\t555555555555555555555555 /* Bar.swift in Sources */,\n', '')
        text = text.replace('\t\t555555555555555555555555 /* Bar.swift in Sources */ = {isa = PBXBuildFile; '
                            'fileRef = 666666666666666666666666 /* Bar.swift */; };\n', '')
        message = self.refusal(text)
        self.assertIn('compiles no Swift', message)
        self.assertIn('App', message)
        self.assertIn('--target', message)

    def test_named_target_that_does_not_compile_the_m(self):
        # The Swift goes to the named target, at the end of its Sources phase; the .m's own target
        # gets nothing, and the build file is added at the end of the build file section.
        text = with_other_files(FIXTURE, '\t\t\t\t121212121212121212121212 /* Qux.swift in Sources */,')
        new = self.add(text, targets=['Other'])
        removed, added = changed_lines(text, new)
        self.assertEqual(removed, [])
        self.assertEqual(len(added), 4)
        bf = re.search(r'\t\t([0-9A-F]{24}) /\* FooPart.swift in Sources \*/ = \{isa = PBXBuildFile; fileRef = '
                       r'[0-9A-F]{24} /\* FooPart.swift \*/; \};\n/\* End PBXBuildFile section \*/', new)
        self.assertIsNotNone(bf)
        self.assertIn('121212121212121212121212 /* Qux.swift in Sources */,\n\t\t\t\t%s /* FooPart.swift in Sources */,'
                      '\n\t\t\t);' % bf.group(1), new)
        self.assertIn(FOO_M_ENTRY + '\n\t\t\t\t777777777777777777777777 /* Baz.m in Sources */,', new)
        self.assertIn('444444444444444444444444 /* Foo.m */,\n\t\t\t\t', new)

    def test_named_target_that_compiles_the_m_puts_the_entry_after_the_m(self):
        new = self.add(targets=['App'])
        self.assertIn(FOO_M_ENTRY + '\n\t\t\t\t', new)
        self.assertRegex(new, re.escape(FOO_M_ENTRY) + r'\n\t\t\t\t[0-9A-F]{24} /\* FooPart.swift in Sources \*/,')

    def test_two_named_targets(self):
        text = with_other_files(FIXTURE, '\t\t\t\t121212121212121212121212 /* Qux.swift in Sources */,')
        new = self.add(text, targets=['App', 'Other'])
        self.assertEqual(len(re.findall(r'/\* FooPart.swift in Sources \*/ = ', new)), 2)
        self.assertEqual(len(re.findall(r'/\* FooPart.swift in Sources \*/,', new)), 2)

    def test_refuses_named_target_that_compiles_no_swift_or_does_not_exist(self):
        self.assertIn('compiles no Swift', self.refusal(targets=['Other']))
        self.assertIn('Nope', self.refusal(targets=['Nope']))

    def test_refuses_a_target_named_twice(self):
        self.assertIn('more than once', self.refusal(targets=['App', 'App']))

    def test_m_in_no_target_is_allowed_with_a_named_target(self):
        text = FIXTURE.replace(FOO_M_ENTRY + '\n', '').replace(FOO_M_BUILD_FILE + '\n', '')
        new = self.add(text, targets=['App'])
        self.assertRegex(new, r'/\* Bar.swift in Sources \*/,\n\t\t\t\t777777777777777777777777 /\* Baz.m in Sources \*/,'
                              r'\n\t\t\t\t[0-9A-F]{24} /\* FooPart.swift in Sources \*/,\n')

    def test_composes_with_swap_of_another_file(self):
        new = self.add()
        new = pbxproj_swap.swap(new, 'Things/Baz.m', None, 'Things/Baz.swift')
        self.assertIn('FooPart.swift in Sources', new)
        self.assertIn('Baz.swift in Sources', new)


def new_ids(old, new):
    """The 24-hex identifiers in new that are not in old, in order of first appearance."""
    seen = []
    for ident in re.findall(r'\b[0-9A-F]{24}\b', new):
        if ident not in old and ident not in seen:
            seen.append(ident)
    return seen


class DeterministicIdTests(unittest.TestCase):
    """The same change made to the same project text gives the same bytes on every run and on
    every machine, so that a swap made again (in another checkout, or when a batch of units is
    assembled again) gives a project file identical to the first."""

    def swap(self, text=FIXTURE, m='Things/Foo.m', h='Things/Foo.h', swift='Things/Foo.swift', **kw):
        return pbxproj_swap.swap(text, m, h, swift, **kw)

    def add(self, text=FIXTURE, **kw):
        return pbxproj_swap.add_beside(text, 'Things/Foo.m', 'Things/FooPart.swift', **kw)

    def test_same_swap_twice_gives_identical_text(self):
        self.assertEqual(self.swap(), self.swap())
        self.assertEqual(self.swap(h=None), self.swap(h=None))

    def test_ids_do_not_depend_on_the_process(self):
        # The identifiers are pinned, so a change to how they are derived (or a derivation that
        # depends on something other than the change, such as Python's per-process string hash)
        # shows up here rather than as a project file that differs between two machines.
        # The build file's identifier is the first 24 hex digits, in upper case, of the SHA-256 of
        # PBXBuildFile, Foo.swift and DDDDDDDDDDDDDDDDDDDDDDDD (the App target's Sources phase) joined
        # by NUL bytes, and the file reference's is that of PBXFileReference and Foo.swift, as
        # `printf 'PBXFileReference\0Foo.swift' | shasum -a 256` gives them.
        new = self.swap()
        self.assertEqual(new_ids(FIXTURE, new), ['88450519E9AA1D13B063A43E', 'BA4C74DE6CD61946A8514E9D'])

    def test_ids_do_not_depend_on_how_the_paths_are_spelled(self):
        self.assertEqual(self.swap(m='./Things/Foo.m', h='./Things/Foo.h', swift='./Things/Foo.swift'), self.swap())
        self.assertEqual(self.swap(m='/elsewhere/Things/Foo.m', h=None, swift='/elsewhere/Things/Foo.swift'),
                         self.swap(h=None))

    def test_same_swap_in_every_target_twice_gives_identical_text(self):
        text = with_other_files(FIXTURE, '\t\t\t\t123412341234123412341234 /* Foo.m in Sources */,')
        text = with_build_file(text, '\t\t123412341234123412341234 /* Foo.m in Sources */ = {isa = PBXBuildFile; '
                                     'fileRef = 444444444444444444444444 /* Foo.m */; };')
        first = self.swap(text, all_targets=True)
        self.assertEqual(first, self.swap(text, all_targets=True))
        # One file reference and two build files, all different.
        self.assertEqual(len(new_ids(text, first)), 3)

    def test_an_id_already_in_the_project_is_not_reused(self):
        # A file ported, reverted by hand and ported again may leave the identifier the first port
        # derived somewhere in the project. The swap then derives another, the same on every run.
        first = self.swap()
        taken = new_ids(FIXTURE, first)
        text = FIXTURE.replace('\trootObject', '\tstray = (%s);\n\trootObject' % ', '.join(taken))
        again = self.swap(text)
        self.assertEqual(again, self.swap(text))
        fresh = new_ids(text, again)
        self.assertEqual(len(fresh), 2)
        for ident in fresh:
            self.assertNotIn(ident, taken)
        # Apart from the identifiers and the stray line, the change is the same.
        self.assertEqual(changed_lines(text, again)[1], [
            line.replace(taken[0], fresh[0]).replace(taken[1], fresh[1]) for line in changed_lines(FIXTURE, first)[1]])

    def test_two_files_get_different_ids_whichever_is_swapped_first(self):
        foo_then_baz = self.swap(self.swap(), m='Things/Baz.m', h=None, swift='Things/Baz.swift')
        baz_alone = self.swap(m='Things/Baz.m', h=None, swift='Things/Baz.swift')
        baz_then_foo = self.swap(baz_alone)
        foo_ids = new_ids(FIXTURE, self.swap())
        baz_ids = new_ids(FIXTURE, baz_alone)
        self.assertEqual(len(set(foo_ids + baz_ids)), 4)
        # Each file's identifiers are the same whether or not the other was swapped first, so a
        # unit's swap made again on top of other units' gives the identifiers its author's had.
        self.assertEqual(foo_then_baz, baz_then_foo)
        self.assertEqual(set(new_ids(FIXTURE, baz_then_foo)), set(baz_ids + foo_ids))

    def test_add_beside_twice_gives_identical_text(self):
        self.assertEqual(self.add(), self.add())
        text = with_other_files(FIXTURE, '\t\t\t\t121212121212121212121212 /* Qux.swift in Sources */,')
        both = self.add(text, targets=['App', 'Other'])
        self.assertEqual(both, self.add(text, targets=['Other', 'App']))
        self.assertEqual(len(new_ids(text, both)), 3)

    def test_add_beside_to_two_appended_targets_ignores_their_order(self):
        # Neither Other nor Third compiles Foo.m, so both build files are appended to the end of
        # the PBXBuildFile section, in an order that must not depend on the order of the targets.
        text = with_other_files(FIXTURE, '\t\t\t\t121212121212121212121212 /* Qux.swift in Sources */,')
        text = text.replace('/* End PBXNativeTarget section */',
                            '\t\tABABABABABABABABABABABAB /* Third */ = {\n\t\t\tisa = PBXNativeTarget;\n'
                            '\t\t\tbuildPhases = (\n\t\t\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Sources */,\n\t\t\t);\n'
                            '\t\t\tname = Third;\n\t\t};\n/* End PBXNativeTarget section */')
        text = text.replace('/* End PBXSourcesBuildPhase section */',
                            '\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Sources */ = {\n\t\t\tisa = PBXSourcesBuildPhase;\n'
                            '\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n'
                            '\t\t\t\t131313131313131313131313 /* Quux.swift in Sources */,\n\t\t\t);\n'
                            '\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n'
                            '/* End PBXSourcesBuildPhase section */')
        both = self.add(text, targets=['Other', 'Third'])
        self.assertEqual(len(new_ids(text, both)), 3)
        self.assertEqual(both, self.add(text, targets=['Third', 'Other']))

    def test_move_then_swap_twice_gives_identical_text(self):
        moved = pbxproj_swap.move_to_target(FIXTURE, 'Things/Foo.m', 'App', 'Other')
        self.assertEqual(moved, pbxproj_swap.move_to_target(FIXTURE, 'Things/Foo.m', 'App', 'Other'))
        self.assertEqual(self.swap(moved), self.swap(moved))

    def test_main_writes_identical_files(self):
        outputs = []
        for _ in range(2):
            with tempfile.TemporaryDirectory() as d:
                path = os.path.join(d, 'project.pbxproj')
                with open(path, 'w') as f:
                    f.write(FIXTURE)
                with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
                    status = pbxproj_swap.main(['--project', path, '--m', 'Things/Foo.m', '--h', 'Things/Foo.h',
                                                '--swift', 'Things/Foo.swift'])
                self.assertEqual(status, 0)
                with open(path) as f:
                    outputs.append(f.read())
        self.assertEqual(outputs[0], outputs[1])


class MainTests(unittest.TestCase):
    def run_main(self, args):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            status = pbxproj_swap.main(args)
        return status, out.getvalue(), err.getvalue()

    def test_check_writes_nothing_and_apply_writes(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            args = ['--project', path, '--m', 'Things/Foo.m', '--h', 'Things/Foo.h', '--swift', 'Things/Foo.swift']
            status, out, _ = self.run_main(args + ['--check'])
            self.assertEqual(status, 0)
            self.assertIn('-\t\t444444444444444444444444 /* Foo.m */', out)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)
            status, _, _ = self.run_main(args)
            self.assertEqual(status, 0)
            with open(path) as f:
                self.assertNotIn('Foo.m', f.read())

    def test_refusal_exit_status(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            status, _, err = self.run_main(['--project', path, '--m', 'Things/Nope.m', '--swift', 'Things/Nope.swift'])
            self.assertEqual(status, 1)
            self.assertIn('refused', err)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)

    def test_reports_a_header_listed_in_sources(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            text = with_h_in_sources()
            with open(path, 'w') as f:
                f.write(text)
            status, out, err = self.run_main(['--project', path, '--m', 'Things/Foo.m', '--h', 'Things/Foo.h',
                                              '--swift', 'Things/Foo.swift', '--check'])
            self.assertEqual(status, 0)
            self.assertIn('-' + FOO_H_SOURCES_ENTRY, out)
            self.assertIn('Foo.h', err)
            self.assertIn('Sources phase', err)
            self.assertIn('App', err)
            with open(path) as f:
                self.assertEqual(f.read(), text)

    def test_reports_dropped_editor_attributes(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            text = with_editor_attributes()
            with open(path, 'w') as f:
                f.write(text)
            args = ['--project', path, '--m', 'Things/Foo.m', '--h', 'Things/Foo.h', '--swift', 'Things/Foo.swift']
            status, out, err = self.run_main(args + ['--check'])
            self.assertEqual(status, 0)
            self.assertIn('-\t\t444444444444444444444444 /* Foo.m */', out)
            self.assertIn('note: ', err)
            self.assertIn('indentWidth', err)
            self.assertIn('tabWidth', err)
            with open(path) as f:
                self.assertEqual(f.read(), text)
            status, _, _ = self.run_main(args)
            self.assertEqual(status, 0)
            with open(path) as f:
                written = f.read()
            self.assertNotIn('Foo.m', written)
            self.assertNotIn('indentWidth', written)

    def test_move_check_writes_nothing_and_apply_writes(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            args = ['--project', path, '--m', 'Things/Foo.m', '--from-target', 'App', '--to-target', 'Other']
            status, out, _ = self.run_main(args + ['--check'])
            self.assertEqual(status, 0)
            self.assertIn('-' + FOO_M_ENTRY, out)
            self.assertIn('+' + FOO_M_ENTRY, out)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)
            status, _, _ = self.run_main(['--project', path, '--m', 'Things/Foo.m', '--from-target', 'App',
                                          '--move-to-target', 'Other'])
            self.assertEqual(status, 0)
            with open(path) as f:
                self.assertEqual(f.read(), pbxproj_swap.move_to_target(FIXTURE, 'Things/Foo.m', 'App', 'Other'))

    def test_move_refusal_exit_status(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            status, _, err = self.run_main(['--project', path, '--m', 'Things/Foo.m', '--from-target', 'App',
                                            '--to-target', 'Nope'])
            self.assertEqual(status, 1)
            self.assertIn('refused', err)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)

    def test_move_usage_errors(self):
        base = ['--project', '/nonexistent/project.pbxproj', '--m', 'Things/Foo.m']
        for extra in (['--to-target', 'Other'],
                      ['--from-target', 'App'],
                      ['--from-target', 'App', '--to-target', 'Other', '--swift', 'Things/Foo.swift'],
                      ['--from-target', 'App', '--to-target', 'Other', '--h', 'Things/Foo.h'],
                      ['--from-target', 'App', '--to-target', 'Other', '--all-targets'],
                      []):
            with self.assertRaises(SystemExit) as cm:
                self.run_main(base + extra)
            self.assertEqual(cm.exception.code, 2, extra)

    def test_add_check_writes_nothing_and_apply_writes(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            args = ['--project', path, '--m', 'Things/Foo.m', '--add-swift', 'Things/FooPart.swift']
            status, out, _ = self.run_main(args + ['--check'])
            self.assertEqual(status, 0)
            self.assertIn('/* FooPart.swift in Sources */', out)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)
            status, _, _ = self.run_main(args)
            self.assertEqual(status, 0)
            with open(path) as f:
                written = f.read()
            self.assertIn('FooPart.swift', written)
            self.assertIn(FOO_M_ENTRY, written)

    def test_add_refusal_exit_status(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            status, _, err = self.run_main(['--project', path, '--m', 'Things/Foo.m',
                                            '--add-swift', 'Elsewhere/FooPart.swift'])
            self.assertEqual(status, 1)
            self.assertIn('refused', err)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)

    def test_add_usage_errors(self):
        base = ['--project', '/nonexistent/project.pbxproj', '--m', 'Things/Foo.m', '--add-swift', 'Things/X.swift']
        for extra in (['--swift', 'Things/Foo.swift'],
                      ['--h', 'Things/Foo.h'],
                      ['--from-target', 'App', '--to-target', 'Other'],
                      ['--target', 'App', '--all-targets']):
            with self.assertRaises(SystemExit) as cm:
                self.run_main(base + extra)
            self.assertEqual(cm.exception.code, 2, extra)
        # --target applies only to --add-swift.
        with self.assertRaises(SystemExit) as cm:
            self.run_main(['--project', '/nonexistent/project.pbxproj', '--m', 'Things/Foo.m',
                           '--swift', 'Things/Foo.swift', '--target', 'App'])
        self.assertEqual(cm.exception.code, 2)

    def test_add_to_named_target(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            text = with_other_files(FIXTURE, '\t\t\t\t121212121212121212121212 /* Qux.swift in Sources */,')
            with open(path, 'w') as f:
                f.write(text)
            status, out, _ = self.run_main(['--project', path, '--m', 'Things/Foo.m', '--add-swift',
                                            'Things/FooPart.swift', '--target', 'Other', '--check'])
            self.assertEqual(status, 0)
            self.assertRegex(out, r'\+\t\t\t\t[0-9A-F]{24} /\* FooPart.swift in Sources \*/,\n \t\t\t\);')

    def test_remove_header_check_writes_nothing_and_apply_writes(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            args = ['--project', path, '--remove-header', 'Things/Foo.h']
            status, out, err = self.run_main(args + ['--check'])
            self.assertEqual(status, 0)
            self.assertEqual(err, '')
            self.assertIn('-		222222222222222222222222 /* Foo.h */', out)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)
            status, _, err = self.run_main(args)
            self.assertEqual(status, 0)
            self.assertEqual(err, '')
            with open(path) as f:
                written = f.read()
            self.assertNotIn('Foo.h', written)
            self.assertIn('Foo.m', written)

    def test_remove_header_refusal_exit_status(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'project.pbxproj')
            with open(path, 'w') as f:
                f.write(FIXTURE)
            status, _, err = self.run_main(['--project', path, '--remove-header', 'Things/Missing.h'])
            self.assertEqual(status, 1)
            self.assertIn('refused', err)
            with open(path) as f:
                self.assertEqual(f.read(), FIXTURE)

    def test_remove_header_usage_errors(self):
        base = ['--project', '/nonexistent/project.pbxproj', '--remove-header', 'Things/Foo.h']
        for extra in (['--m', 'Things/Foo.m'],
                      ['--m', ''],
                      ['--h', 'Things/Other.h'],
                      ['--h', ''],
                      ['--swift', 'Things/Foo.swift'],
                      ['--swift', ''],
                      ['--add-swift', 'Things/FooPart.swift'],
                      ['--add-swift', ''],
                      ['--from-target', 'App', '--to-target', 'Other'],
                      ['--from-target', ''],
                      ['--to-target', ''],
                      ['--target', 'App'],
                      ['--all-targets']):
            err = io.StringIO()
            with redirect_stderr(err), self.assertRaises(SystemExit) as cm:
                pbxproj_swap.main(base + extra)
            self.assertEqual(cm.exception.code, 2, extra)
            self.assertIn('--remove-header does not go with', err.getvalue(), extra)
        # Missing --m without --remove-header is still a usage error.
        for bad in (['--project', '/nonexistent/project.pbxproj', '--swift', 'Things/Foo.swift'],
                    ['--project', '/nonexistent/project.pbxproj']):
            err = io.StringIO()
            with redirect_stderr(err), self.assertRaises(SystemExit) as cm:
                pbxproj_swap.main(bad)
            self.assertEqual(cm.exception.code, 2, bad)
            self.assertIn('--m is required', err.getvalue(), bad)


HEADER_ONLY_REF = (
    '\t\tABABABABABABABABABABABAB /* Foo+Tests.h */ = '
    '{isa = PBXFileReference; lastKnownFileType = sourcecode.c.h; path = "Foo+Tests.h"; sourceTree = "<group>"; };'
)
HEADER_ONLY_CHILD = '\t\t\t\tABABABABABABABABABABABAB /* Foo+Tests.h */,'


def with_header_only(text=FIXTURE):
    text = text.replace(
        '/* End PBXFileReference section */',
        HEADER_ONLY_REF + '\n/* End PBXFileReference section */',
        1)
    text = text.replace(
        '\t\t\t\t888888888888888888888888 /* Baz.m */,',
        '\t\t\t\t888888888888888888888888 /* Baz.m */,\n' + HEADER_ONLY_CHILD,
        1)
    return text


class RemoveHeaderTests(unittest.TestCase):
    def test_removes_header_only_reference_and_group_child_leaving_other_lines_unchanged(self):
        text = with_header_only()
        new = pbxproj_swap.remove_header(text, 'Things/Foo+Tests.h')
        removed, added = changed_lines(text, new)
        self.assertEqual(added, [])
        self.assertEqual(removed, [HEADER_ONLY_REF, HEADER_ONLY_CHILD])
        self.assertEqual(new, FIXTURE)

    def test_removes_header_with_headers_build_file_and_phase_entry(self):
        new = pbxproj_swap.remove_header(FIXTURE, 'Things/Foo.h')
        removed, added = changed_lines(FIXTURE, new)
        self.assertEqual(added, [])
        self.assertEqual(len(removed), 4, removed)
        self.assertNotIn('Foo.h', new)
        self.assertNotIn('111111111111111111111111', new)
        self.assertNotIn('222222222222222222222222', new)
        self.assertIn('Foo.m', new)

    def test_removes_header_listed_in_multiple_headers_phases(self):
        extra_bf = (
            '\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Foo.h in Headers */ = '
            '{isa = PBXBuildFile; fileRef = 222222222222222222222222 /* Foo.h */; };'
        )
        extra_phase = (
            '\t\tEFEFEFEFEFEFEFEFEFEFEFEF /* Headers */ = {\n'
            '\t\t\tisa = PBXHeadersBuildPhase;\n'
            '\t\t\tbuildActionMask = 2147483647;\n'
            '\t\t\tfiles = (\n'
            '\t\t\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Foo.h in Headers */,\n'
            '\t\t\t);\n'
            '\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
            '\t\t};'
        )
        text = FIXTURE.replace(
            '/* End PBXBuildFile section */',
            extra_bf + '\n/* End PBXBuildFile section */',
            1).replace(
            '/* End PBXHeadersBuildPhase section */',
            extra_phase + '\n/* End PBXHeadersBuildPhase section */',
            1)
        new = pbxproj_swap.remove_header(text, 'Things/Foo.h')
        removed, added = changed_lines(text, new)
        self.assertEqual(added, [])
        self.assertEqual(len(removed), 6, removed)
        self.assertNotIn('Foo.h', new)
        self.assertNotIn('CDCDCDCDCDCDCDCDCDCDCDCD', new)

    def test_composes_with_swap(self):
        text = with_header_only()
        after_swap = pbxproj_swap.swap(text, 'Things/Foo.m', 'Things/Foo.h', 'Things/Foo.swift')
        self.assertIn('Foo+Tests.h', after_swap)
        after_remove = pbxproj_swap.remove_header(after_swap, 'Things/Foo+Tests.h')
        self.assertNotIn('Foo+Tests.h', after_remove)
        self.assertIn('Foo.swift', after_remove)

    def test_refuses_not_a_dot_h(self):
        for bad in ('Things/Foo.m', 'Things/Bar.swift', '.h', 'Things/.h', '', 'Things/Foo.h/'):
            with self.assertRaises(pbxproj_swap.Refusal, msg=bad) as cm:
                pbxproj_swap.remove_header(FIXTURE, bad)
            self.assertIn('expected a .h file', str(cm.exception), bad)

    def test_refuses_missing_or_duplicate_file_reference(self):
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.remove_header(FIXTURE, 'Things/NoSuch.h')
        dup = with_header_only().replace(
            '/* End PBXFileReference section */',
            HEADER_ONLY_REF.replace('ABABABABABABABABABABABAB', 'BCBCBCBCBCBCBCBCBCBCBCBC')
            + '\n/* End PBXFileReference section */',
            1)
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.remove_header(dup, 'Things/Foo+Tests.h')

    def test_refuses_wrong_file_type(self):
        def mod(old, new):
            return with_header_only().replace(HEADER_ONLY_REF, HEADER_ONLY_REF.replace(old, new, 1), 1)

        cases = [
            ('direct wrong type',
             mod('sourcecode.c.h', 'sourcecode.c.objc'), 'sourcecode.c.h'),
            ('spoofed in block comment',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'lastKnownFileType = sourcecode.c.objc; /* lastKnownFileType = sourcecode.c.h; */'),
             'sourcecode.c.h'),
            ('spoofed in attached block comment',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'lastKnownFileType = sourcecode.c.objc/* lastKnownFileType = sourcecode.c.h; */;'),
             'sourcecode.c.h'),
            ('spoofed after quote inside comment',
             mod('lastKnownFileType = sourcecode.c.h;',
                 '/* " */ lastKnownFileType = sourcecode.c.objc; /* " lastKnownFileType = sourcecode.c.h; */'),
             'sourcecode.c.h'),
            ('spoofed inside quoted string',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'name = "lastKnownFileType = sourcecode.c.h;"; lastKnownFileType = sourcecode.c.objc;'),
             'sourcecode.c.h'),
            ('spoofed inside quoted string with escaped quotes',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'name = "a\\" lastKnownFileType = sourcecode.c.h; \\"b"; lastKnownFileType = sourcecode.c.objc;'),
             'sourcecode.c.h'),
            ('escaped backslash before closing quote',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'name = "x\\\\"; lastKnownFileType = sourcecode.c.objc; /* "; lastKnownFileType = sourcecode.c.h; */'),
             'sourcecode.c.h'),
            ('comment starter inside quoted string before wrong type',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'name = "/*"; lastKnownFileType = sourcecode.c.objc; /* */'),
             'sourcecode.c.h'),
            ('missing lastKnownFileType',
             mod('lastKnownFileType = sourcecode.c.h; ', ''), 'sourcecode.c.h'),
            ('duplicate lastKnownFileType conflicting',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'lastKnownFileType = sourcecode.c.h; lastKnownFileType = sourcecode.c.objc;'),
             'duplicate key lastKnownFileType'),
            ('duplicate lastKnownFileType identical',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'lastKnownFileType = sourcecode.c.h; lastKnownFileType = sourcecode.c.h;'),
             'duplicate key lastKnownFileType'),
            ('duplicate quoted and unquoted lastKnownFileType',
             mod('lastKnownFileType = sourcecode.c.h;',
                 '"lastKnownFileType" = sourcecode.c.h; lastKnownFileType = sourcecode.c.objc;'),
             'duplicate key lastKnownFileType'),
            ('missing isa',
             mod('isa = PBXFileReference; ', ''),
             'PBXFileReference of Foo+Tests.h'),
            ('wrong isa',
             mod('isa = PBXFileReference;', 'isa = PBXGroup;'),
             'PBXFileReference of Foo+Tests.h'),
            ('duplicate isa',
             mod('isa = PBXFileReference;', 'isa = PBXFileReference; isa = PBXGroup;'),
             'duplicate key isa'),
            ('explicitFileType override',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'explicitFileType = sourcecode.c.objc; lastKnownFileType = sourcecode.c.h;'),
             'sourcecode.c.h'),
            ('quoted explicitFileType override',
             mod('lastKnownFileType = sourcecode.c.h;',
                 '"explicitFileType" = sourcecode.c.objc; lastKnownFileType = sourcecode.c.h;'),
             'sourcecode.c.h'),
            ('unicode escaped explicitFileType key',
             mod('lastKnownFileType = sourcecode.c.h;',
                 '"\\U0065xplicitFileType" = sourcecode.c.objc; lastKnownFileType = sourcecode.c.h;'),
             'unsupported escape'),
            ('octal escaped explicitFileType key',
             mod('lastKnownFileType = sourcecode.c.h;',
                 '"\\145xplicitFileType" = sourcecode.c.objc; lastKnownFileType = sourcecode.c.h;'),
             'unsupported escape'),
            ('unknown backslash escape in key',
             mod('lastKnownFileType = sourcecode.c.h;',
                 '"\\explicitFileType" = sourcecode.c.objc; lastKnownFileType = sourcecode.c.h;'),
             'unsupported escape'),
            ('unsupported backslash escape in value',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'lastKnownFileType = "sourcecode.c.\\h";'),
             'unsupported escape'),
            ('unquoted plus in path',
             mod('path = "Foo+Tests.h";', 'path = Foo+Tests.h;'),
             'expected ;'),
            ('spoofed path inside comment',
             mod('path = "Foo+Tests.h";',
                 'path = "Other.m"; /* path = "Foo+Tests.h"; */'),
             'sourcecode.c.h'),
            ('missing equals delimiter',
             mod('sourceTree = "<group>";', 'sourceTree "<group>";'),
             'expected ='),
            ('wrong delimiter instead of equals',
             mod('sourceTree = "<group>";', 'sourceTree : "<group>";'),
             'expected ='),
            ('eof after key without equals',
             mod('sourceTree = "<group>"; };', 'sourceTree };'),
             'expected ='),
            ('missing value after equals',
             mod('sourceTree = "<group>";', 'sourceTree = ;'),
             'unexpected token'),
            ('missing semicolon at end of body',
             mod('sourceTree = "<group>"; };', 'sourceTree = "<group>" };'),
             'expected ;'),
            ('wrong delimiter instead of semicolon',
             mod('sourceTree = "<group>";', 'sourceTree = "<group>", name = x;'),
             'expected ;'),
            ('line comment in body',
             mod('sourceTree = "<group>"; };',
                 'sourceTree = "<group>"; // comment };'),
             'line comment'),
            ('trailing text after closing brace',
             mod('sourceTree = "<group>"; };',
                 'sourceTree = "<group>"; }; /* trailing */'),
             'unexpected PBXFileReference'),
            ('unclosed block comment',
             mod('sourceTree = "<group>"; };',
                 'sourceTree = "<group>"; /* unclosed };'),
             'unclosed comment'),
            ('unclosed quoted string',
             mod('sourceTree = "<group>"; };',
                 'sourceTree = "<group>"; name = "unclosed };'),
             'unclosed quoted string'),
            ('double object injection',
             mod('lastKnownFileType = sourcecode.c.h;',
                 'lastKnownFileType = sourcecode.c.objc; }; /* x */ = { lastKnownFileType = sourcecode.c.h;'),
             'unexpected token'),
        ]
        for label, text, expected in cases:
            with self.assertRaises(pbxproj_swap.Refusal, msg=label) as cm:
                pbxproj_swap.remove_header(text, 'Things/Foo+Tests.h')
            self.assertIn(expected, str(cm.exception), label)

        # Legitimate block comment, unquoted colon, and quoted key/value still pass.
        commented = mod('lastKnownFileType = sourcecode.c.h;',
                        '/* header */ "lastKnownFileType" = "sourcecode.c.h"/* ok */; note = a:b;')
        self.assertEqual(pbxproj_swap.remove_header(commented, 'Things/Foo+Tests.h'), FIXTURE)

        # Direct parser check verifying escaped quotes, escaped backslashes, unquoted colons, and quoted keys/values.
        escaped_line = HEADER_ONLY_REF.replace(
            'lastKnownFileType = sourcecode.c.h;',
            '"lastKnownFileType" = "sourcecode.c.h"; name = "a\\"b\\\\c"; note = x:y;',
            1)
        self.assertEqual(
            pbxproj_swap._parse_file_ref_fields(escaped_line, 'Foo+Tests.h'),
            {
                'isa': 'PBXFileReference',
                'lastKnownFileType': 'sourcecode.c.h',
                'name': 'a"b\\c',
                'note': 'x:y',
                'path': 'Foo+Tests.h',
                'sourceTree': '<group>',
            })

    def test_refuses_mixed_valid_and_invalid_multi_phase_build_files(self):
        # One valid settings-free Headers build file plus a second Sources build file -> refused.
        extra_src_bf = (
            '\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Foo.h in Sources */ = '
            '{isa = PBXBuildFile; fileRef = 222222222222222222222222 /* Foo.h */; };'
        )
        mixed_sources = FIXTURE.replace(
            '/* End PBXBuildFile section */',
            extra_src_bf + '\n/* End PBXBuildFile section */',
            1).replace(
            '\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,',
            '\t\t\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Foo.h in Sources */,\n'
            '\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,',
            1)
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            pbxproj_swap.remove_header(mixed_sources, 'Things/Foo.h')
        self.assertIn('expected Headers', str(cm.exception))

        # One valid settings-free Headers build file plus a second Public Headers build file -> refused.
        extra_pub_bf = (
            '\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Foo.h in Headers */ = '
            '{isa = PBXBuildFile; fileRef = 222222222222222222222222 /* Foo.h */; '
            'settings = {ATTRIBUTES = (Public, ); }; };'
        )
        extra_phase = (
            '\t\tEFEFEFEFEFEFEFEFEFEFEFEF /* Headers */ = {\n'
            '\t\t\tisa = PBXHeadersBuildPhase;\n'
            '\t\t\tbuildActionMask = 2147483647;\n'
            '\t\t\tfiles = (\n'
            '\t\t\t\tCDCDCDCDCDCDCDCDCDCDCDCD /* Foo.h in Headers */,\n'
            '\t\t\t);\n'
            '\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
            '\t\t};'
        )
        mixed_settings = FIXTURE.replace(
            '/* End PBXBuildFile section */',
            extra_pub_bf + '\n/* End PBXBuildFile section */',
            1).replace(
            '/* End PBXHeadersBuildPhase section */',
            extra_phase + '\n/* End PBXHeadersBuildPhase section */',
            1)
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            pbxproj_swap.remove_header(mixed_settings, 'Things/Foo.h')
        self.assertIn('settings', str(cm.exception))

    def test_refuses_header_with_build_settings(self):
        for attr in ('Public', 'Private'):
            text = FIXTURE.replace(
                'fileRef = 222222222222222222222222 /* Foo.h */; };',
                'fileRef = 222222222222222222222222 /* Foo.h */; settings = {ATTRIBUTES = (%s, ); }; };' % attr)
            with self.assertRaises(pbxproj_swap.Refusal) as cm:
                pbxproj_swap.remove_header(text, 'Things/Foo.h')
            self.assertIn('settings', str(cm.exception))

    def test_refuses_header_in_sources_or_other_non_headers_phase(self):
        in_sources = FIXTURE.replace(
            '/* Foo.h in Headers */', '/* Foo.h in Sources */',
        ).replace(
            '\t\t\t\t111111111111111111111111 /* Foo.h in Sources */,\n', '', 1,
        ).replace(
            '\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,',
            '\t\t\t\t111111111111111111111111 /* Foo.h in Sources */,\n'
            '\t\t\t\t333333333333333333333333 /* Foo.m in Sources */,',
            1,
        )
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            pbxproj_swap.remove_header(in_sources, 'Things/Foo.h')
        self.assertIn('expected Headers', str(cm.exception))

        in_resources = FIXTURE.replace('/* Foo.h in Headers */', '/* Foo.h in Resources */')
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            pbxproj_swap.remove_header(in_resources, 'Things/Foo.h')
        self.assertIn('expected Headers', str(cm.exception))

    def test_refuses_unexplained_file_ref_or_build_file_reference(self):
        extra_ref = with_header_only().replace(
            'rootObject =', '// stray ABABABABABABABABABABABAB\n\trootObject =', 1)
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.remove_header(extra_ref, 'Things/Foo+Tests.h')
        extra_bf = FIXTURE.replace(
            'rootObject =', '// stray 111111111111111111111111\n\trootObject =', 1)
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.remove_header(extra_bf, 'Things/Foo.h')

    def test_refuses_missing_duplicate_or_non_group_child(self):
        no_child = with_header_only().replace(HEADER_ONLY_CHILD + '\n', '', 1)
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.remove_header(no_child, 'Things/Foo+Tests.h')
        dup_child = with_header_only().replace(
            HEADER_ONLY_CHILD, HEADER_ONLY_CHILD + '\n' + HEADER_ONLY_CHILD, 1)
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.remove_header(dup_child, 'Things/Foo+Tests.h')
        wrong_group = with_header_only().replace('isa = PBXGroup;', 'isa = PBXVariantGroup;', 1)
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            pbxproj_swap.remove_header(wrong_group, 'Things/Foo+Tests.h')
        self.assertIn('PBXGroup', str(cm.exception))

    def test_refuses_wrong_phase_isa_for_headers_entry(self):
        wrong_phase = FIXTURE.replace('isa = PBXHeadersBuildPhase;', 'isa = PBXSourcesBuildPhase;', 1)
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            pbxproj_swap.remove_header(wrong_phase, 'Things/Foo.h')
        self.assertIn('PBXHeadersBuildPhase', str(cm.exception))

    def test_refuses_unexpected_build_file_or_missing_phase_entry(self):
        odd_bf = with_header_only().replace(
            '/* End PBXBuildFile section */',
            '\t\tDEADBEEFDEADBEEFDEADBEEF /* Foo+Tests.h odd */ = '
            '{isa = PBXBuildFile; fileRef = ABABABABABABABABABABABAB /* Foo+Tests.h */; };\n'
            '/* End PBXBuildFile section */',
            1)
        with self.assertRaises(pbxproj_swap.Refusal) as cm:
            pbxproj_swap.remove_header(odd_bf, 'Things/Foo+Tests.h')
        self.assertIn('unexpected build file', str(cm.exception))

        no_entry = FIXTURE.replace('\t\t\t\t111111111111111111111111 /* Foo.h in Headers */,\n', '', 1)
        with self.assertRaises(pbxproj_swap.Refusal):
            pbxproj_swap.remove_header(no_entry, 'Things/Foo.h')


if __name__ == '__main__':
    unittest.main()
