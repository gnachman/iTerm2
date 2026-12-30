"""Tests for tools/swift_migration/gate_lints.py: the two Swift lints on a
staged change, as the gate and the authors run them.

Run from the repository root:
    python3 -B -m unittest tools/swift_migration/tests/test_gate_lints.py

SWIFT_MIGRATION_GATE_LINTS_TOOLS names a directory of stand-ins for
swift_lints.py and swift_ast_lints.py, which record their arguments and
print what the test gives them. Nothing is compiled.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(os.path.dirname(HERE), 'gate_lints.py')

STUB = '''import json, os, sys
name = os.path.basename(sys.argv[0])
with open(os.path.join(os.environ['STUB_DIR'], name + '.args'), 'w') as f:
    json.dump(sys.argv[1:], f)
if '--message' in sys.argv:
    with open(sys.argv[sys.argv.index('--message') + 1]) as m, \\
            open(os.path.join(os.environ['STUB_DIR'], name + '.message'), 'w') as f:
        f.write(m.read())
key = 'STUB_TOKEN' if name == 'swift_lints.py' else 'STUB_AST'
sys.stdout.write(os.environ.get(key + '_OUT', ''))
sys.exit(int(os.environ.get(key + '_STATUS', '0')))
'''


def ast_report(findings=(), ported=(), incomplete=()):
    def finding(path, line):
        return {'path': path, 'line': line, 'column': 3, 'lint': 'integer-init-nonliteral', 'message': 'Int32(Int)'}
    return json.dumps({'findings': [finding(*f) for f in findings],
                       'ported_lines': [{'path': p, 'findings': [finding(p, n)]} for p, n in ported],
                       'incomplete': [{'path': p, 'reason': r} for p, r in incomplete],
                       'capture_root_note': 'The capture is somewhere.'})


class GateLintsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='gate_lints_test.'))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.tools = os.path.join(self.tmp, 'tools')
        os.makedirs(self.tools)
        for name in ('swift_lints.py', 'swift_ast_lints.py'):
            with open(os.path.join(self.tools, name), 'w') as f:
                f.write(STUB)
        # The main checkout, with a capture, and a lane: a worktree of it, which has none.
        self.main = os.path.join(self.tmp, 'main')
        os.makedirs(os.path.join(self.main, 'tmp', 'codedb', 'cdb-fragments', 'swift'))
        self.git(self.main, 'init', '-q')
        self.git(self.main, 'commit', '-q', '--allow-empty', '-m', 'start')
        self.lane = os.path.join(self.tmp, 'lane')
        self.git(self.main, 'worktree', 'add', '-q', '--detach', self.lane)
        self.env = dict(os.environ, SWIFT_MIGRATION_GATE_LINTS_TOOLS=self.tools, STUB_DIR=self.tmp,
                        STUB_AST_OUT=ast_report())

    def git(self, cwd, *args):
        subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@t'] + list(args), cwd=cwd, check=True,
                       stdout=subprocess.DEVNULL)

    def message(self, name, text):
        path = os.path.join(self.tmp, name)
        with open(path, 'w') as f:
            f.write(text)
        return path

    def run_script(self, *args, cwd=None, bare=False, **env):
        # Every run names its change: a port's message unless the test gives its own arguments or asks for none.
        if not bare and '--message' not in args and '--not-a-port' not in args:
            args = ('--message', self.message('port.txt', 'Port Foo to Swift\n\nSwift-Port: Foo kind=port\n')) + args
        e = dict(self.env)
        e.update(env)
        p = subprocess.run([sys.executable, '-B', SCRIPT] + list(args), cwd=cwd or self.lane, env=e,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, timeout=60)
        return p.returncode, p.stdout

    def args(self, name):
        with open(os.path.join(self.tmp, name + '.args')) as f:
            return json.load(f)

    def test_both_lints_pass(self):
        status, out = self.run_script('--message', self.message('a.txt', 'Port Foo\n\nSwift-Port: Foo kind=port\n'))
        self.assertEqual(status, 0, out)
        self.assertTrue(out.rstrip().endswith('Gate lints: PASS'), out)
        self.assertNotIn('--not-a-port', self.args('swift_lints.py'))

    def test_no_message_is_refused(self):
        # Without its message a port's new files are not linted as migration files, so a run without one could
        # pass without looking for what the gate looks for.
        status, out = self.run_script(bare=True)
        self.assertEqual(status, 2, out)
        self.assertIn('--message', out)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, 'swift_lints.py.args')), out)

    def test_an_explicit_not_a_port_lints_with_no_migration_files(self):
        status, out = self.run_script('--not-a-port')
        self.assertEqual(status, 0, out)
        self.assertIn('--not-a-port', self.args('swift_lints.py'))
        self.assertIn('--not-a-port', self.args('swift_ast_lints.py'))

    def write(self, path, text):
        os.makedirs(os.path.dirname(os.path.join(self.lane, path)) or self.lane, exist_ok=True)
        with open(os.path.join(self.lane, path), 'w') as f:
            f.write(text)

    def build_dir(self):
        return os.path.join(self.lane, 'tmp', 'sanitizers', 'nullability', 'Build')

    def record_build(self, change_during_build=None):
        """Records the lane's tree in its nullability build as sanitizer_tests.sh does around a build that
        succeeds; change_during_build, when given, runs between the two steps. Returns end's output."""
        tool = os.path.join(os.path.dirname(HERE), 'built_tree.py')
        for step in ('begin', 'end'):
            p = subprocess.run([sys.executable, '-B', tool, step, '--root', self.lane, self.build_dir()],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
            self.assertEqual(p.returncode, 0, p.stdout)
            if step == 'begin' and change_during_build:
                change_during_build()
        return p.stdout

    def assert_stale_build_error(self, out, status, *named):
        """The run ends in ERROR, without running the type-aware lint, naming why and what to run first."""
        self.assertEqual(status, 2, out)
        self.assertTrue(out.rstrip().endswith('Gate lints: ERROR'), out)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, 'swift_ast_lints.py.args')), out)
        self.assertTrue(os.path.exists(os.path.join(self.tmp, 'swift_lints.py.args')), out)
        self.assertIn('tools/run_tests.expect -nullability', out)
        self.assertIn('swift_ast_lints.py: not run', out)
        for text in named:
            self.assertIn(text, out)

    def test_a_build_made_before_the_change_is_an_error_and_its_lint_does_not_run(self):
        # The night of 2026-12-28: the gate lane's build predated the port, so the type-aware lint, reading the
        # ported class's Objective-C declaration from that build, gave findings that were not there.
        self.record_build()
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        findings = ast_report(findings=[('New.swift', 1)])
        status, out = self.run_script(STUB_AST_STATUS='1', STUB_AST_OUT=findings)
        self.assert_stale_build_error(out, status, self.build_dir(), 'New.swift')
        self.assertNotIn('integer-init-nonliteral', out)

    def test_a_build_of_a_tree_without_a_header_is_an_error(self):
        # A reviewer's lane of the same night: its build was made while another port had deleted a header, which
        # the lane's tree has again, so the lint's compile could not find it.
        self.write('sources/Foo.h', '@interface Foo : NSObject\n@end\n')
        self.git(self.lane, 'add', 'sources/Foo.h')
        self.git(self.lane, 'commit', '-q', '-m', 'Foo')
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        os.remove(os.path.join(self.lane, 'sources', 'Foo.h'))
        self.record_build()
        self.git(self.lane, 'checkout', '--', 'sources/Foo.h')
        status, out = self.run_script()
        self.assert_stale_build_error(out, status, 'sources/Foo.h')

    def test_a_header_changed_since_the_build_is_an_error(self):
        self.write('New.swift', 'let x = 1\n')
        self.write('sources/Foo.h', '@interface Foo : NSObject\n@end\n')
        self.git(self.lane, 'add', 'New.swift', 'sources/Foo.h')
        self.record_build()
        self.write('sources/Foo.h', '@interface Foo : NSObject\n@property (nonatomic) int x;\n@end\n')
        status, out = self.run_script()
        self.assert_stale_build_error(out, status, 'sources/Foo.h')

    def test_a_commit_since_the_build_that_changes_a_header_is_an_error(self):
        # A gate retried after master moved: the lane keeps its ignored build, and its record, across the reset,
        # but the new HEAD changed a header that build compiled.
        self.write('sources/Foo.h', '@interface Foo : NSObject\n@end\n')
        self.git(self.lane, 'add', 'sources/Foo.h')
        self.git(self.lane, 'commit', '-q', '-m', 'Foo')
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        self.record_build()
        self.write('sources/Foo.h', '@interface Foo : NSObject\n@property (nonatomic) int x;\n@end\n')
        self.git(self.lane, 'commit', '-q', '-m', 'Foo gains x', '--', 'sources/Foo.h')
        status, out = self.run_script()
        self.assert_stale_build_error(out, status, 'sources/Foo.h')

    def test_a_build_of_this_tree_is_used_whatever_the_times(self):
        # Which tree a build compiled is decided by content: the build directory's times and the staged files'
        # times play no part.
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        self.record_build()
        for entry in [self.build_dir()] + [e.path for e in os.scandir(self.build_dir())]:
            os.utime(entry, (1000000000, 1000000000))
        os.utime(os.path.join(self.lane, 'New.swift'), (4000000000, 4000000000))
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertNotIn('warning:', out)
        args = self.args('swift_ast_lints.py')
        self.assertEqual(args[args.index('--build-dir') + 1], self.build_dir())
        self.assertTrue(out.rstrip().endswith('Gate lints: PASS'), out)

    def test_a_change_to_a_file_the_build_does_not_read_keeps_the_build(self):
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        self.record_build()
        self.write('docs/swift-migration/units/New.md', '# New\n')
        self.git(self.lane, 'add', 'docs/swift-migration/units/New.md')
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertTrue(out.rstrip().endswith('Gate lints: PASS'), out)

    def test_a_build_with_no_record_is_an_error(self):
        # A build made before records existed, or one whose last build failed or was interrupted.
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        os.makedirs(self.build_dir())
        status, out = self.run_script()
        self.assert_stale_build_error(out, status, 'no record')

    def test_a_lane_without_a_build_is_an_error_when_swift_is_staged(self):
        # The type-aware lint would read the main checkout's build, which is of another tree.
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        status, out = self.run_script()
        self.assert_stale_build_error(out, status, 'has no nullability build of its own')

    def test_a_tree_changed_during_the_build_leaves_no_record(self):
        self.write('New.swift', 'let x = 1\n')
        self.git(self.lane, 'add', 'New.swift')
        out = self.record_build(change_during_build=lambda: self.write('New.swift', 'let x = 2\n'))
        self.assertIn('the tree changed during the build', out)
        self.assertFalse(os.path.exists(os.path.join(self.build_dir(), 'built-tree.json')))
        status, out = self.run_script()
        self.assert_stale_build_error(out, status, 'no record')

    def test_a_record_survives_a_commit_of_the_tree_it_was_made_from(self):
        # A lane whose HEAD moved to a commit holding part of the built change still has the content the build
        # compiled, so the build still fits; a file added since does not.
        self.write('Old.swift', 'let y = 1\n')
        self.git(self.lane, 'add', 'Old.swift')
        self.git(self.lane, 'commit', '-q', '-m', 'Old')
        self.write('New.swift', 'let x = 1\n')
        self.write('Old.swift', 'let y = 2\n')
        self.git(self.lane, 'add', 'New.swift', 'Old.swift')
        self.record_build()
        self.git(self.lane, 'commit', '-q', '-m', 'New', '--', 'New.swift')
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        for name in ('swift_lints.py.args', 'swift_ast_lints.py.args'):
            os.remove(os.path.join(self.tmp, name))
        self.write('Other.swift', 'let z = 1\n')
        self.git(self.lane, 'add', 'Other.swift')
        status, out = self.run_script()
        self.assert_stale_build_error(out, status, 'Other.swift')

    def test_the_trailers_of_every_message_make_one_message(self):
        first = self.message('a.txt', 'Port Foo to Swift\n\nBody.\n\nSwift-Port: Foo kind=port\n')
        second = self.message('b.txt', 'Fix a bug\n\nSwift-Port: 2-wrong-behavior-x kind=fix\n')
        status, out = self.run_script('--message', first, '--message', second)
        self.assertEqual(status, 0, out)
        for name in ('swift_lints.py', 'swift_ast_lints.py'):
            with open(os.path.join(self.tmp, name + '.message')) as f:
                text = f.read()
            self.assertEqual(text.split('\n\n', 1)[1],
                             'Swift-Port: Foo kind=port\nSwift-Port: 2-wrong-behavior-x kind=fix\n')
            self.assertIn('--staged', self.args(name))

    def test_no_trailer_is_not_a_port(self):
        status, out = self.run_script('--message', self.message('a.txt', 'Tidy a tool\n'))
        self.assertEqual(status, 0, out)
        self.assertIn('--not-a-port', self.args('swift_lints.py'))
        self.assertIn('--not-a-port', self.args('swift_ast_lints.py'))

    def test_a_lane_uses_the_main_capture_and_its_own_nullability_build(self):
        build = os.path.join(self.lane, 'tmp', 'sanitizers', 'nullability', 'Build')
        os.makedirs(build)
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        args = self.args('swift_ast_lints.py')
        self.assertEqual(args[args.index('--capture-root') + 1], os.path.realpath(self.main))
        self.assertEqual(args[args.index('--build-dir') + 1], build)

    def test_without_a_build_the_lane_still_uses_the_main_capture(self):
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertNotIn('--build-dir', self.args('swift_ast_lints.py'))
        self.assertIn('--capture-root', self.args('swift_ast_lints.py'))

    def test_the_main_checkout_lints_with_its_own_capture(self):
        status, out = self.run_script(cwd=self.main)
        self.assertEqual(status, 0, out)
        self.assertNotIn('--capture-root', self.args('swift_ast_lints.py'))

    def test_token_lint_findings_fail(self):
        status, out = self.run_script(STUB_TOKEN_STATUS='1', STUB_TOKEN_OUT='a.swift:1:1: c-string-function: x\n')
        self.assertEqual(status, 1, out)
        self.assertIn('a.swift:1:1: c-string-function: x', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: FAIL (findings)'), out)

    def test_type_aware_findings_fail_even_when_a_file_was_not_checked(self):
        # swift_ast_lints.py exits 3 when any file is incomplete, even if others had findings.
        report = ast_report(findings=[('ModernTests/FooTests.swift', 39)],
                            incomplete=[('sources/Foo.swift', 'the compiler exited with status 1')])
        status, out = self.run_script(STUB_AST_STATUS='3', STUB_AST_OUT=report)
        self.assertEqual(status, 1, out)
        self.assertIn('ModernTests/FooTests.swift:39:3: integer-init-nonliteral: Int32(Int)', out)
        self.assertIn('not checked: sources/Foo.swift: the compiler exited with status 1', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: FAIL (findings)'), out)

    def test_findings_on_ported_lines_fail(self):
        report = ast_report(ported=[('sources/Old.swift', 12)])
        status, out = self.run_script(STUB_AST_STATUS='1', STUB_AST_OUT=report)
        self.assertEqual(status, 1, out)
        self.assertIn('sources/Old.swift:12:3', out)

    def test_a_file_not_checked_is_said_plainly(self):
        report = ast_report(incomplete=[('ModernTests/FooTests.swift', 'the compiler exited with status 1')])
        status, out = self.run_script(STUB_AST_STATUS='3', STUB_AST_OUT=report)
        self.assertEqual(status, 3, out)
        self.assertIn('not checked: ModernTests/FooTests.swift: the compiler exited with status 1', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: NOT CHECKED (1 file(s)), no findings'), out)
        self.assertNotIn('Gate lints: PASS', out)

    def test_a_lint_error_is_an_error(self):
        status, out = self.run_script(STUB_AST_STATUS='2', STUB_AST_OUT='')
        self.assertEqual(status, 2, out)
        self.assertTrue(out.rstrip().endswith('Gate lints: ERROR'), out)
        status, out = self.run_script(STUB_TOKEN_STATUS='2')
        self.assertEqual(status, 2, out)

    def test_a_dropped_type_argument_fails_and_a_due_class_is_a_notice(self):
        def write(path, text):
            os.makedirs(os.path.dirname(os.path.join(self.lane, path)), exist_ok=True)
            with open(os.path.join(self.lane, path), 'w') as f:
                f.write(text)
        write('docs/swift-migration/stage-two.md', '### Erased generics\n\n- `Foo<T>`\n')
        write('sources/Foo.h', '@interface Foo<T> : NSObject\n@end\n')
        write('sources/User.m', '#import "Foo.h"\nFoo<NSNumber *> *x;\n')
        self.git(self.lane, 'add', '-A')
        self.git(self.lane, 'commit', '-q', '-m', 'Foo')
        # The port deletes the header and drops the type argument from its user.
        self.git(self.lane, 'rm', '-q', 'sources/Foo.h')
        write('sources/User.m', '#import "Foo.h"\nFoo *x;\n')
        self.git(self.lane, 'add', 'sources/User.m')
        status, out = self.run_script()
        self.assertEqual(status, 1, out)
        self.assertIn('sources/User.m:2: erased-generic:', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: FAIL (findings)'), out)
        # The macro keeps it, and Foo still has an Objective-C user, so nothing is due.
        write('sources/User.m', '#import "Foo.h"\niTermSwiftErasedGeneric(Foo, NSNumber *) *x;\n')
        self.git(self.lane, 'add', 'sources/User.m')
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertNotIn('due:', out)
        # With its last Objective-C user gone, Foo is due, which the run reports without failing.
        self.git(self.lane, 'rm', '-q', '-f', 'sources/User.m')
        status, out = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertIn('notice, not a failure: due: make Foo generic again', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: PASS'), out)

    def stage_port_of(self, *classes):
        """Commits an Objective-C file implementing the classes (and a category of another), then stages its
        deletion, as a port does."""
        path = os.path.join(self.lane, 'Ported.m')
        with open(path, 'w') as f:
            f.write('#import "Ported.h"\n' + ''.join('@implementation %s\n- (void)dealloc {}\n@end\n' % c
                                                     for c in classes) +
                    '@implementation Other (Category)\n+ (void)load {}\n@end\n')
        self.git(self.lane, 'add', 'Ported.m')
        self.git(self.lane, 'commit', '-q', '-m', 'Ported')
        self.git(self.lane, 'rm', '-q', 'Ported.m')

    def dropped(self, *lines):
        # The lines go in a paragraph of their own, before the trailer's.
        return self.message('port.txt', 'Port Foo to Swift\n\n' + ''.join(l + '\n' for l in lines) +
                            '\nSwift-Port: Foo kind=port\n')

    def test_well_formed_dropped_lines_for_a_ported_class_pass(self):
        self.stage_port_of('Foo')
        status, out = self.run_script('--message', self.dropped(
            'Swift-Port-Dropped: -[Foo dealloc]: nothing left to do',
            'Swift-Port-Dropped: +[Foo initialize]: a static let',
            'Swift-Port-Dropped: +[Foo load]:  an explicit call at startup  '))
        self.assertEqual(status, 0, out)
        self.assertIn('Swift-Port-Dropped lines: 0 finding(s)', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: PASS'), out)

    def assert_dropped_finding(self, line, text):
        status, out = self.run_script('--message', self.dropped(line))
        self.assertEqual(status, 1, out)
        self.assertIn(text, out)
        self.assertIn('Swift-Port-Dropped lines: 1 finding(s)', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: FAIL (findings)'), out)

    def test_a_dropped_line_for_another_method_is_a_finding(self):
        self.stage_port_of('Foo')
        self.assert_dropped_finding('Swift-Port-Dropped: -[Foo description]: not needed',
                                    'message line 3 names -[Foo description], but only -dealloc, +initialize and '
                                    '+load can be recorded as dropped')
        self.assert_dropped_finding('Swift-Port-Dropped: +[Foo dealloc]: nothing left to do',
                                    'names +[Foo dealloc], but only')

    def test_a_malformed_dropped_line_is_a_finding(self):
        self.stage_port_of('Foo')
        for line in ['Swift-Port-Dropped: -[Foo dealloc] nothing left to do',
                     'Swift-Port-Dropped -[Foo dealloc]: nothing left to do',
                     'swift-port-dropped: -[Foo dealloc]: nothing left to do',
                     'Swift-Port-Dropped: [Foo dealloc]: nothing left to do',
                     'Swift-Port-Dropped: -[Foo  dealloc]: nothing left to do',
                     'Swift-Port-Dropped: -[dealloc]: nothing left to do']:
            self.assert_dropped_finding(line, 'is not of the form Swift-Port-Dropped: -[Class dealloc]: <reason>')

    def test_a_wrapped_reason_in_the_trailer_paragraph_hides_the_trailer(self):
        # The first reviewer's message: git reads the last paragraph as trailers only when every line in it is
        # one, so the wrapped reason makes git read no trailer at all, although each line still looks right.
        self.stage_port_of('Foo')
        status, out = self.run_script('--message', self.message('wrapped.txt', (
            'Port Foo\n\nBody.\n\nSwift-Port-Dropped: +[Foo initialize]: a static let read by each class\n'
            'method before first use\nSwift-Port: Foo kind=port\n')))
        self.assertEqual(status, 1, out)
        self.assertIn("wrapped.txt: git does not read 'Swift-Port: Foo kind=port' as a trailer", out)
        self.assertIn('Swift-Port trailers git does not read: 1 finding(s)', out)
        self.assertIn('Swift-Port-Dropped lines: 0 finding(s)', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: FAIL (findings)'), out)

    def test_a_wrapped_reason_in_its_own_paragraph_is_fine(self):
        # The reason is the first line only; the next line, at the margin, is prose and not a malformed line.
        self.stage_port_of('Foo')
        status, out = self.run_script('--message', self.dropped(
            'Swift-Port-Dropped: +[Foo initialize]: a static let read by each class',
            'method before first use',
            'Swift-Port-Dropped: -[Foo dealloc]: nothing left to do'))
        self.assertEqual(status, 0, out)
        self.assertIn('Swift-Port-Dropped lines: 0 finding(s)', out)
        self.assertIn('Swift-Port trailers git does not read: 0 finding(s)', out)
        self.assertTrue(out.rstrip().endswith('Gate lints: PASS'), out)

    def test_an_indented_dropped_line_is_not_read(self):
        # A message describing the form, such as the commit that added it, quotes it indented.
        status, out = self.run_script('--message', self.dropped(
            '  Swift-Port-Dropped: -[Class dealloc]: nothing left to do',
            '\tSwift-Port-Dropped: -[Class description]: an example'))
        self.assertEqual(status, 0, out)
        self.assertIn('Swift-Port-Dropped lines: 0 finding(s)', out)

    def test_a_dropped_line_with_no_reason_is_a_finding(self):
        self.stage_port_of('Foo')
        for line in ['Swift-Port-Dropped: -[Foo dealloc]:', 'Swift-Port-Dropped: -[Foo dealloc]: \t ']:
            self.assert_dropped_finding(line, 'names -[Foo dealloc] with no reason')

    def test_a_repeated_dropped_line_is_a_finding(self):
        self.stage_port_of('Foo')
        status, out = self.run_script('--message', self.dropped(
            'Swift-Port-Dropped: -[Foo dealloc]: nothing left to do',
            'Swift-Port-Dropped: -[Foo dealloc]: nothing at all'))
        self.assertEqual(status, 1, out)
        self.assertIn('message line 4 names -[Foo dealloc] a second time', out)

    def test_a_dropped_line_for_a_class_the_change_does_not_port_is_a_finding(self):
        # Bar is not deleted, and Other's @implementation is a category's, which ports no class, nor any class
        # whose name begins its name (Othe).
        self.stage_port_of('Foo')
        self.assert_dropped_finding('Swift-Port-Dropped: -[Bar dealloc]: nothing left to do',
                                    'names -[Bar dealloc], but the staged change deletes no @implementation Bar')
        self.assert_dropped_finding('Swift-Port-Dropped: +[Other load]: an explicit call',
                                    'deletes no @implementation Other')
        self.assert_dropped_finding('Swift-Port-Dropped: +[Othe load]: an explicit call',
                                    'deletes no @implementation Othe,')

    def test_type_aware_output_that_is_not_json_is_an_error(self):
        status, out = self.run_script(STUB_AST_STATUS='0', STUB_AST_OUT='not json')
        self.assertEqual(status, 2, out)


if __name__ == '__main__':
    unittest.main()
