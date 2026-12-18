"""Tests for tools/swift_migration/erased_generics.py: the lint that keeps
the type arguments of a lightweight generic class that moved to Swift, and
the notice that such a class is due to become a Swift generic again.

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p test_erased_generics.py

The due tests make a git repository in the system's temporary directory.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import erased_generics  # noqa: E402

FOO_HEADER = '''diff --git a/sources/Foo.h b/sources/Foo.h
deleted file mode 100644
--- a/sources/Foo.h
+++ /dev/null
@@ -1,4 +0,0 @@
-#import <Foundation/Foundation.h>
-@interface Foo<T> : NSObject
-- (T)object;
-@end
'''


def change(path, start, removed, added):
    """A -U0 diff of one hunk of path that replaces the removed lines with the added ones at line start."""
    return ('diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -%d,%d +%d,%d @@\n' %
            (path, path, path, path, start, len(removed), start, len(added)) +
            ''.join('-%s\n' % line for line in removed) + ''.join('+%s\n' % line for line in added))


class LintTests(unittest.TestCase):
    def lint(self, *hunks, listed=('Foo',), header=FOO_HEADER):
        return erased_generics.lint(header + ''.join(hunks), list(listed))

    def test_a_dropped_objective_c_argument_is_found(self):
        findings = self.lint(change('sources/User.m', 12, ['    Foo<NSNumber *> *x;'], ['    Foo *x;']))
        self.assertEqual(len(findings), 1, findings)
        self.assertTrue(findings[0].startswith('sources/User.m:12: erased-generic: '), findings)
        self.assertIn('iTermSwiftErasedGeneric(Foo', findings[0])

    def test_the_macro_keeps_the_argument(self):
        self.assertEqual(self.lint(change('sources/User.m', 12, ['    Foo<NSNumber *> *x;'],
                                          ['    iTermSwiftErasedGeneric(Foo, NSNumber *) *x;'])), [])
        # A comment that names the bare type is not a use of it.
        self.assertEqual(self.lint(change('sources/User.m', 12, ['    Foo<NSNumber *> *x;'],
                                          ['    id x;  // was a Foo *'])), [])

    def test_nested_arguments_and_message_sends(self):
        # The type argument inside another generic is found; a class message to Foo is not a type.
        findings = self.lint(change('sources/User.m', 3, ['- (void)f:(Cb<id, Foo<NSNumber *> *> *)c {'],
                                    ['- (void)f:(Cb<id, Foo *> *)c {']))
        self.assertEqual(len(findings), 1, findings)
        self.assertEqual(self.lint(change('sources/User.m', 3, ['    Foo<X *, Y *> *a = [Foo make];'],
                                          ['    iTermSwiftErasedGeneric(Foo, X *, Y *) *a = [Foo make];'])), [])

    def test_a_swift_use_needs_the_marker(self):
        findings = self.lint(change('ModernTests/UserTests.swift', 7, ['        let f = Foo<NSNumber>()'],
                                    ['        let f = Foo()']))
        self.assertEqual(len(findings), 1, findings)
        self.assertIn('SWIFT-MIGRATION-GENERIC: Foo<...>', findings[0])
        self.assertEqual(self.lint(change('ModernTests/UserTests.swift', 7, ['        let f = Foo<NSNumber>()'],
                                          ['        let f = Foo()  // SWIFT-MIGRATION-GENERIC: Foo<NSNumber>'])), [])

    def test_a_block_comment_that_names_the_bare_type_is_not_a_use(self):
        self.assertEqual(self.lint(change('sources/User.m', 12, ['    Foo<NSNumber *> *x;'],
                                          ['    id x;  /* was a Foo * */'])), [])

    def test_a_generic_interface_removed_from_a_header_that_stays_is_erased(self):
        # The class moves to Swift but its header keeps other declarations, so the header is not deleted.
        kept = change('sources/Foo.h', 2, ['@interface Foo<T> : NSObject', '- (T)object;', '@end'], [])
        findings = self.lint(kept, change('sources/User.m', 12, ['    Foo<NSNumber *> *x;'], ['    Foo *x;']),
                             header='')
        self.assertEqual(len(findings), 1, findings)
        self.assertTrue(findings[0].startswith('sources/User.m:12:'), findings)
        self.assertEqual(len(self.lint(kept, listed=(), header='')), 1)

    def test_a_private_generic_class_in_an_implementation_file_is_erased(self):
        private = change('sources/Foo.m', 5, ['@interface Foo<T> : NSObject', '@end'], [])
        findings = self.lint(private, change('sources/Foo.m', 30, ['    Foo<NSNumber *> *x;'], ['    Foo *x;']),
                             header='')
        self.assertEqual(len(findings), 1, findings)

    def test_a_generic_interface_the_change_adds_back_is_not_erased(self):
        # Moving a generic class from one header to another keeps it generic.
        moved = (change('sources/Old.h', 2, ['@interface Foo<T> : NSObject'], []) +
                 change('sources/New.h', 2, [], ['@interface Foo<T> : NSObject']))
        self.assertEqual(self.lint(moved, change('sources/User.m', 12, ['    Foo<NSNumber *> *x;'],
                                                 ['    Foo *x;']), listed=(), header=''), [])

    def test_a_class_missing_from_the_list_is_found(self):
        findings = self.lint(listed=())
        self.assertEqual(len(findings), 1, findings)
        self.assertTrue(findings[0].startswith('sources/Foo.h:2: erased-generic: Foo was a lightweight generic'),
                        findings)

    def test_a_generic_category_declares_no_class(self):
        header = FOO_HEADER.replace('@@ -1,4 +0,0 @@', '@@ -1,5 +0,0 @@') + '-@interface NSMutableArray<T>(Foo)\n'
        self.assertEqual(self.lint(header=header), [])

    def test_a_macro_use_replaced_by_the_bare_class_is_found(self):
        # No header is deleted here: the macro alone says that Foo's arguments were erased.
        findings = self.lint(change('sources/User.m', 5, ['    iTermSwiftErasedGeneric(Foo, NSNumber *) *x;'],
                                    ['    Foo *x;']), header='')
        self.assertEqual(len(findings), 1, findings)


class DueTests(unittest.TestCase):
    def setUp(self):
        self.root = os.path.realpath(tempfile.mkdtemp(prefix='erased_generics_test.'))
        self.addCleanup(shutil.rmtree, self.root, True)
        self.git('init', '-q')
        self.write(erased_generics.LIST, '# Stage two\n\n### Erased generics\n\n- `Foo<T>` (Foo.swift)\n'
                   '- `Bar<T>` (Bar.swift)\n\n## Next\n\n- `NotListed<T>`\n')
        self.write(erased_generics.MACRO_HOME, '#define iTermSwiftErasedGeneric(cls, ...) cls\n')
        self.write('sources/FooUser.m', 'iTermSwiftErasedGeneric(Foo, NSNumber *) *x;\n')
        self.write('sources/BarUser.m', 'Bar *y;\n')
        # Tests in Objective-C name a class for as long as it exists, so they never count as users.
        self.write('ModernTests/FooTests.m', '@interface Foo : NSObject\n@end\n')
        self.git('add', '-A')

    def git(self, *args):
        subprocess.run(['git'] + list(args), cwd=self.root, check=True, stdout=subprocess.DEVNULL)

    def write(self, path, text):
        os.makedirs(os.path.dirname(os.path.join(self.root, path)), exist_ok=True)
        with open(os.path.join(self.root, path), 'w') as f:
            f.write(text)

    def due(self):
        return erased_generics.due(self.root, erased_generics.listed_classes(self.root))

    def test_the_list_is_read_from_its_section(self):
        self.assertEqual(erased_generics.listed_classes(self.root), ['Foo', 'Bar'])

    def test_nothing_is_due_while_objective_c_uses_each_class(self):
        self.assertEqual(self.due(), [])

    def test_a_class_whose_last_objective_c_user_is_gone_is_due(self):
        self.git('rm', '-q', '-f', 'sources/FooUser.m')
        notices = self.due()
        self.assertEqual(len(notices), 1, notices)
        self.assertTrue(notices[0].startswith('due: make Foo generic again'), notices)

    def assertFooIsDueWith(self, path, text):
        self.write(path, text)
        self.git('add', path)
        self.git('rm', '-q', '-f', 'sources/FooUser.m')
        notices = self.due()
        self.assertEqual(len(notices), 1, notices)
        self.assertTrue(notices[0].startswith('due: make Foo generic again'), notices)

    def test_a_comment_that_names_the_class_is_not_a_use(self):
        self.assertFooIsDueWith('sources/Notes.m', '// Foo was once used here.\n/* So was Foo. */\n'
                                '/*\n * Foo, in a block comment.\n */\n')

    def test_a_forward_declaration_is_not_a_use(self):
        self.assertFooIsDueWith('sources/Stale.h', '@class Foo;\n@class Bar, Foo;\n')

    def test_the_macro_home_is_not_a_use(self):
        self.assertFooIsDueWith(erased_generics.MACRO_HOME, '// iTermSwiftErasedGeneric(Foo, NSNumber *) *x\n'
                                '#define iTermSwiftErasedGeneric(cls, ...) cls\n')

    def test_a_comment_that_names_the_macro_is_not_a_use(self):
        self.write('sources/Notes.m', '// Write iTermSwiftErasedGeneric(Bar, id) for an erased argument.\n')
        self.git('add', 'sources/Notes.m')
        self.git('rm', '-q', '-f', 'sources/FooUser.m', 'sources/BarUser.m')
        self.assertEqual(len(self.due()), 3, self.due())

    def test_the_macro_is_due_when_no_class_has_users_and_nothing_uses_it(self):
        self.git('rm', '-q', '-f', 'sources/FooUser.m', 'sources/BarUser.m')
        notices = self.due()
        self.assertEqual(len(notices), 3, notices)
        self.assertTrue(notices[2].startswith('due: delete the iTermSwiftErasedGeneric macro'), notices)


if __name__ == '__main__':
    unittest.main()
