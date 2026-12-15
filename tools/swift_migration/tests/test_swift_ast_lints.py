"""Tests for tools/swift_migration/swift_ast_lints.py and its reader,
tools/swift_migration/codedb/swiftreader/swift_ast_facts.cpp.

Run from the repository root:
    python3 -B -m unittest tools/swift_migration/tests/test_swift_ast_lints.py

The fixtures in fixtures/swift_ast_lints/ are compiled with the Swift
compiler xcrun finds (one compiler process at a time: the tests run
serially). Expectations are literal: line and column numbers are written by
hand. The tests are skipped when the compiler is not the version the reader
was written against (swift_ast_lints.WRITTEN_AGAINST), since the dump format
is not stable across versions. The reader is built once per run into a
temporary directory; the compiler's module cache is kept under
tmp/swift_ast_lints/test-modcache so that later runs are fast.

The command-line tests build temporary git repositories and a capture of
compile commands in the shape codedb.py keeps (drivers.jsonl and a file
list), so they never depend on the real tree or its capture.
"""

import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL_DIR = os.path.dirname(HERE)
REPO = os.path.dirname(os.path.dirname(TOOL_DIR))
FIXTURES = os.path.join(HERE, 'fixtures', 'swift_ast_lints')
SCRIPT = os.path.join(TOOL_DIR, 'swift_ast_lints.py')
if TOOL_DIR not in sys.path:
    sys.path.insert(0, TOOL_DIR)
sys.dont_write_bytecode = True

import swift_ast_lints as al  # noqa: E402
import swift_lints as sl  # noqa: E402

TEMP_DIRS = []
READER = None
MODULE_CACHE = os.path.join(REPO, 'tmp', 'swift_ast_lints', 'test-modcache')
SKIP_REASON = None


def setUpModule():
    global READER, SKIP_REASON
    version = al.compiler_version()
    if version is None or al.major_minor(version) != al.WRITTEN_AGAINST:
        SKIP_REASON = 'the Swift compiler is %r, not Swift %s' % (version, al.WRITTEN_AGAINST)
        return
    d = make_temp()
    READER = al.ensure_reader(os.path.join(d, 'swift_ast_facts'), log=lambda m: None)
    os.makedirs(MODULE_CACHE, exist_ok=True)


def tearDownModule():
    for d in TEMP_DIRS:
        shutil.rmtree(d, ignore_errors=True)


def make_temp():
    d = os.path.realpath(tempfile.mkdtemp(prefix='swift-ast-lints-test-'))
    TEMP_DIRS.append(d)
    return d


def fixture(name):
    return os.path.join(FIXTURES, name)


def standalone(names, header=None):
    """Lints fixture files compiled together as one module. Returns the result of lint_standalone."""
    files = [fixture(n) for n in names]
    return al.lint_standalone(READER, files, header=fixture(header) if header else None,
                              module_cache=MODULE_CACHE)


def triples(result, name):
    findings, _ = result.files[fixture(name)]
    return [(f.line, f.col, f.lint) for f in findings]


class CompilerTestCase(unittest.TestCase):
    def setUp(self):
        if SKIP_REASON:
            self.skipTest(SKIP_REASON)


# ---------------------------------------------------------------------------
# The lints, on fixtures compiled with the compiler

class PointerConversionTests(CompilerTestCase):
    @classmethod
    def setUpClass(cls):
        cls.result = None if SKIP_REASON else standalone(['Pointers.swift'], header='Pointers.h')

    def test_exact_findings(self):
        # Line 11 passes &x to an inout parameter: no conversion. Lines 23, 25 and 30 carry a marker on the line
        # above. Line 28's marker is two lines up; line 29's trailing marker covers line 30, not line 29, as in
        # swift_lints.py.
        self.assertEqual(triples(self.result, 'Pointers.swift'), [
            (10, 18, 'unsafe-pointer-arg-unmarked'),
            (13, 16, 'unsafe-pointer-arg-unmarked'),
            (15, 18, 'unsafe-pointer-arg-unmarked'),
            (16, 14, 'unsafe-pointer-arg-unmarked'),
            (17, 24, 'unsafe-pointer-arg-unmarked'),
            (18, 21, 'unsafe-pointer-arg-unmarked'),
            (19, 25, 'unsafe-pointer-arg-unmarked'),
            (21, 18, 'unsafe-pointer-arg-unmarked'),
            (28, 18, 'unsafe-pointer-arg-unmarked'),
            (29, 18, 'unsafe-pointer-arg-unmarked'),
            (32, 21, 'unsafe-pointer-arg-unmarked'),
        ])

    def test_messages_name_the_conversion_and_pointer_type(self):
        findings, _ = self.result.files[fixture('Pointers.swift')]
        by_line = dict((f.line, f.message) for f in findings)
        self.assertIn('&x converted to UnsafeMutablePointer<Int32>', by_line[10])
        self.assertIn('array converted to UnsafePointer<Int32>', by_line[13])
        self.assertIn('&array converted to UnsafeMutablePointer<Int32>', by_line[15])
        self.assertIn('&x converted to UnsafeRawPointer', by_line[16])
        self.assertIn('string converted to UnsafePointer<Int8>', by_line[18])
        self.assertIn('&x converted to AutoreleasingUnsafeMutablePointer<NSError?>', by_line[21])

    def test_marked_sites_are_listed(self):
        _, notes = self.result.files[fixture('Pointers.swift')]
        marked = [(n['line'], n['marker']) for n in notes if n['kind'] == 'marked-pointer-arg']
        # Line 34 carries SWIFT-MIGRATION-UNSAFE(system), the marker for a system or C API (translation-rules.md
        # section 8), which exempts a conversion as the other two do.
        self.assertEqual(marked, [(23, 'SWIFT-MIGRATION-UNSAFE(hot)'), (25, 'SWIFT-MIGRATION-SHIM'),
                                  (30, 'SWIFT-MIGRATION-SHIM'), (34, 'SWIFT-MIGRATION-UNSAFE(system)')])

    def test_complete(self):
        self.assertEqual(self.result.incomplete, [])


class ArithmeticTests(CompilerTestCase):
    @classmethod
    def setUpClass(cls):
        cls.result = None if SKIP_REASON else standalone(['Arithmetic.swift'])

    def test_exact_findings(self):
        # Not reported: Double, CGFloat, String and Array operators (19 to 22), &+ (23), two literals (24), a
        # helper call (25), a bounded-by-type comment at the end of the line (26) or alone on the line above
        # (28), division, comparison and floating-point negation (32 to 34), an operator this module
        # declares (36), and a bounded-by-guard comment at the end of the line (37) or alone on the line above
        # (39). A bounded-by-guard comment with no reason after the colon covers nothing (41). A subtraction on
        # Int (9) is not reported either: Arithmetic64Tests covers the 64-bit rule.
        self.assertEqual(triples(self.result, 'Arithmetic.swift'), [
            (8, 11, 'integer-arithmetic'),
            (10, 11, 'integer-arithmetic'),
            (11, 9, 'integer-arithmetic'),
            (12, 11, 'integer-arithmetic'),
            (13, 11, 'integer-arithmetic'),
            (15, 7, 'integer-arithmetic'),
            (16, 7, 'integer-arithmetic'),
            (17, 7, 'integer-arithmetic'),
            (18, 7, 'integer-arithmetic'),
            (31, 11, 'integer-arithmetic'),
            (41, 11, 'integer-arithmetic'),
        ])

    def test_messages_name_operator_and_type(self):
        findings, _ = self.result.files[fixture('Arithmetic.swift')]
        by_line = dict((f.line, f.message) for f in findings)
        self.assertIn('"+" on Int32', by_line[8])
        self.assertIn('"*" on Int32', by_line[10])  # a typealias of Int32
        self.assertIn('unary "-" on Int32', by_line[11])
        self.assertIn('"<<" on Int32', by_line[12])
        self.assertIn('"+" on UInt8', by_line[13])
        self.assertIn('"+=" on Int32', by_line[15])
        self.assertIn('"// bounded-by-guard: <reason>"', by_line[41])


class Arithmetic64Tests(CompilerTestCase):
    """translation-rules.md section 1 (the owner, 2026-12-09): a plain + or - on a 64-bit integer, and their compound
    forms, is not reported, except a subtraction on an unsigned type, which can wrap below zero. Multiplication,
    shifts, negation and arithmetic on narrower types are still reported."""

    @classmethod
    def setUpClass(cls):
        cls.result = None if SKIP_REASON else standalone(['Arithmetic64.swift'])

    def test_exact_findings(self):
        # Not reported: + and - on Int and Int64 (4, 5, 6, 7, 12), + on UInt and UInt64 (8, 9), += on Int and UInt
        # (11, 14), an unsigned subtraction covered by a bounded-by-guard comment (26), -= on Int64 (28) and += on
        # UInt64 (30).
        self.assertEqual(triples(self.result, 'Arithmetic64.swift'), [
            (15, 11, 'integer-arithmetic'),
            (16, 11, 'integer-arithmetic'),
            (17, 7, 'integer-arithmetic'),
            (18, 11, 'integer-arithmetic'),
            (19, 11, 'integer-arithmetic'),
            (20, 9, 'integer-arithmetic'),
            (21, 7, 'integer-arithmetic'),
            (22, 11, 'integer-arithmetic'),
            (23, 11, 'integer-arithmetic'),
            (24, 11, 'integer-arithmetic'),
            (25, 11, 'integer-arithmetic'),
        ])

    def test_unsigned_subtraction_is_named(self):
        findings, _ = self.result.files[fixture('Arithmetic64.swift')]
        by_line = dict((f.line, f.message) for f in findings)
        self.assertIn('"-" on UInt', by_line[15])
        self.assertIn('unsigned subtraction', by_line[15])
        self.assertIn('"-" on UInt64', by_line[16])
        self.assertIn('"-=" on UInt', by_line[17])
        self.assertNotIn('unsigned subtraction', by_line[18])


class ArithmeticInTestCodeTests(CompilerTestCase):
    """translation-rules.md section 1 (the owner, 2026-12-09): arithmetic in test code is never reported, because a
    trap in a test is a failed test. The other lints still apply there."""

    NAME = os.path.join('ModernTests', 'ArithmeticInTests.swift')

    def test_test_code_reports_no_arithmetic(self):
        path = fixture(self.NAME)
        result = al.lint_standalone(READER, [path], module_cache=MODULE_CACHE, test_code={path})
        self.assertEqual(triples(result, self.NAME), [(12, 9, 'integer-init-nonliteral')])

    def test_the_same_file_as_app_code_reports_its_arithmetic(self):
        result = standalone([self.NAME])
        self.assertEqual([line for line, _, lint in triples(result, self.NAME) if lint == 'integer-arithmetic'],
                         [6, 7, 8, 9, 10])

    def test_test_paths(self):
        for path in ('ModernTests/iTermBlockCancellerTests.swift', 'ModernTests/Sub/X.swift',
                     'ColorPicker/ColorPickerTests/X.swift', 'Companion/iTerm2CompanionTests/X.swift',
                     'it2cli/Tests/it2coreTests/X.swift', 'PerformanceTests/X.swift', 'AILiveHarness/X.swift',
                     'WebExtensionsFramework/WebExtensionsFrameworkTests/X.swift'):
            self.assertTrue(al.is_test_path(path), path)
        for path in ('sources/iTermBlockCanceller.swift', 'sources/Tests.swift', 'sources/FooTests.swift',
                     'tools/swift_migration/tests/X.swift', 'ColorPicker/ColorPicker/X.swift',
                     'sources/Testsuite/X.swift'):
            self.assertFalse(al.is_test_path(path), path)


class ConversionTests(CompilerTestCase):
    @classmethod
    def setUpClass(cls):
        cls.result = None if SKIP_REASON else standalone(['Conversions.swift'])

    def test_exact_findings(self):
        # Not reported: labeled initializers (11 to 14), Int(String) (15), literal arguments (16, 20),
        # floating-point results (17, 18), numericCast (19).
        self.assertEqual(triples(self.result, 'Conversions.swift'), [
            (4, 9, 'integer-init-nonliteral'),
            (5, 9, 'integer-init-nonliteral'),
            (6, 9, 'integer-init-nonliteral'),
            (7, 9, 'integer-init-nonliteral'),
            (8, 9, 'integer-init-nonliteral'),
            (9, 9, 'integer-init-nonliteral'),
            (10, 20, 'integer-init-nonliteral'),
        ])

    def test_messages_name_source_and_result_types(self):
        findings, _ = self.result.files[fixture('Conversions.swift')]
        by_line = dict((f.line, f.message) for f in findings)
        self.assertIn('Int(Double)', by_line[4])
        self.assertIn('Int32(Int)', by_line[5])
        self.assertIn('Int(CGFloat)', by_line[8])
        self.assertIn('Int16(Int)', by_line[10])


class ImplicitUnwrapTests(CompilerTestCase):
    @classmethod
    def setUpClass(cls):
        cls.result = None if SKIP_REASON else standalone(['IUO.swift'], header='IUO.h')

    def test_exact_findings(self):
        # Each is reported at the name of the declaration whose value is unwrapped, so that the two unwraps of
        # the chain on lines 16 to 19 are two findings on their own lines. Not reported: if let (12), an optional
        # chain (13), an assignment to an optional (14), and the implicitly unwrapped Swift properties on lines 15
        # and 20, which are notes (the one on line 20 is @objc, with a Clang-style USR), and the explicit force
        # unwrap on line 21, which is the token lint force-unwrap's.
        self.assertEqual(triples(self.result, 'IUO.swift'), [
            (8, 21, 'iuo-objc-implicit-unwrap'),
            (9, 33, 'iuo-objc-implicit-unwrap'),
            (10, 27, 'iuo-objc-implicit-unwrap'),
            (11, 23, 'iuo-objc-implicit-unwrap'),
            (17, 10, 'iuo-objc-implicit-unwrap'),
            (18, 10, 'iuo-objc-implicit-unwrap'),
        ])

    def test_messages_name_the_declaration(self):
        findings, _ = self.result.files[fixture('IUO.swift')]
        by_line = dict((f.line, f.message) for f in findings)
        self.assertIn('name', by_line[8])
        self.assertIn('c:objc(cs)FixOld(py)name', by_line[8])
        self.assertIn('describe', by_line[9])
        self.assertIn('shared', by_line[10])
        self.assertIn('FixOldFunction', by_line[11])
        self.assertIn('items', by_line[18])

    def test_swift_declared_unwrap_is_a_note(self):
        _, notes = self.result.files[fixture('IUO.swift')]
        swift = [(n['line'], n['column'], n['name']) for n in notes if n['kind'] == 'implicit-unwrap-swift']
        self.assertEqual(swift, [(15, 26, 'prop'), (20, 31, 'outlet')])


class MarkerPlacementSharedWithTokenToolTests(CompilerTestCase):
    def test_same_lines_as_swift_lints(self):
        path = fixture('Markers.swift')
        with open(path, encoding='utf-8') as f:
            text = f.read()
        token_findings, _ = sl.lint_source(path, text)
        token_lines = sorted(set(f.line for f in token_findings if f.lint == 'unsafe-pointer-unmarked'))
        result = standalone(['Markers.swift'])
        ast_lines = sorted(set(f.line for f in result.files[path][0]))
        # The function on line 3 names UnsafeMutablePointer in its signature; it has no conversion.
        self.assertEqual(token_lines, [3, 9, 14, 15, 18, 20])
        self.assertEqual(ast_lines, [9, 14, 15, 18, 20])
        # Line 16 is covered by the trailing marker on line 15; line 20's marker has no reason, which the token
        # tool reports as marker-format, and it covers nothing.
        self.assertIn((19, 'marker-format'), [(f.line, f.lint) for f in token_findings])


class IncompleteTests(CompilerTestCase):
    def test_compiler_error_makes_the_file_incomplete(self):
        result = standalone(['Broken.swift'])
        self.assertEqual([p for p, _ in result.incomplete], [fixture('Broken.swift')])
        self.assertIn('compiler', result.incomplete[0][1])
        self.assertNotIn(fixture('Broken.swift'), result.files)

    def test_one_broken_file_spoils_the_module(self):
        # The compiler writes no trustworthy AST for a module with an error, so every file of the job is
        # incomplete, not only the broken one.
        result = standalone(['Arithmetic.swift', 'Broken.swift'])
        self.assertEqual(sorted(p for p, _ in result.incomplete),
                         sorted([fixture('Arithmetic.swift'), fixture('Broken.swift')]))
        self.assertEqual(result.files, {})


# ---------------------------------------------------------------------------
# The reader, without the compiler

def document(filename, items_json):
    return ('{"_kind":"source_file","filename":%s,"compiler_version":{"_kind":"compiler_version","major":"6",'
            '"minor":"4","full":"Apple Swift version 6.4 (test)"},"items":[%s]}' % (json.dumps(filename), items_json))


POINTER_NODE = ('{"_kind":"inout_to_pointer","implicit":true,"type":"$sSpys5Int32VGD","range":{"start":%d,"end":%d},'
                '"sub_expr":{"_kind":"inout_expr","type":"$ss5Int32VzD","range":{"start":%d,"end":%d}}}')


class ReaderTests(CompilerTestCase):
    def run_reader(self, data, extra=()):
        p = subprocess.run([READER] + list(extra), input=data.encode('utf-8'), stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE, timeout=60)
        return p.returncode, p.stdout.decode('utf-8'), p.stderr.decode('utf-8')

    def test_two_documents(self):
        data = document('/a/One.swift', POINTER_NODE % (5, 6, 5, 6)) + '\n' + document('/a/Two.swift', '')
        status, out, err = self.run_reader(data)
        self.assertEqual(status, 0, err)
        docs, summary = al.read_facts(out.splitlines())
        self.assertEqual(sorted(docs), ['/a/One.swift', '/a/Two.swift'])
        self.assertEqual([(f.kind, f.start) for f in docs['/a/One.swift']], [('P', 5)])
        self.assertEqual(summary['documents'], 2)

    def test_truncated_dump_fails(self):
        data = document('/a/One.swift', POINTER_NODE % (5, 6, 5, 6))[:-10]
        status, _, err = self.run_reader(data)
        self.assertEqual(status, 1)
        self.assertIn('truncated', err)

    def test_other_compiler_version_is_refused(self):
        data = document('/a/One.swift', '').replace('"minor":"4"', '"minor":"9"')
        status, _, err = self.run_reader(data)
        self.assertEqual(status, 1)
        self.assertIn('6.9', err)

    def test_skipped_subtree_is_not_reported(self):
        # original_init holds a copy made before type checking (dump_format.h kSkipKeys).
        node = '{"_kind":"pattern_entry","original_init":%s}' % (POINTER_NODE % (5, 6, 5, 6))
        status, out, err = self.run_reader(document('/a/One.swift', node))
        self.assertEqual(status, 0, err)
        docs, _ = al.read_facts(out.splitlines())
        self.assertEqual(docs['/a/One.swift'], [])

    def test_macro_expansion_is_flagged(self):
        node = ('{"_kind":"macro_expansion_expr","range":{"start":40,"end":50},"rewritten":%s}'
                % (POINTER_NODE % (900, 901, 900, 901)))
        status, out, err = self.run_reader(document('/a/One.swift', node))
        self.assertEqual(status, 0, err)
        docs, _ = al.read_facts(out.splitlines())
        self.assertEqual([(f.kind, f.start, f.in_macro) for f in docs['/a/One.swift']], [('P', 40, True)])

    def test_missing_document_makes_its_file_incomplete(self):
        # A "compiler" that writes the document of one of the two primary files.
        d = make_temp()
        dump = os.path.join(d, 'dump.json')
        with open(dump, 'w') as f:
            f.write(document('/a/One.swift', POINTER_NODE % (5, 6, 5, 6)))
        docs, incomplete, info = al.run_job(READER, ['/bin/cat', dump], ['/a/One.swift', '/a/Two.swift'], d,
                                            al.DEFAULT_LIMIT_KB, 60)
        self.assertEqual(list(docs), ['/a/One.swift'])
        self.assertEqual([p for p, _ in incomplete], ['/a/Two.swift'])
        self.assertIn('no complete document', incomplete[0][1])

    def test_large_dump_streams_in_bounded_memory(self):
        # About 200 MB of dump, generated as it is written, with one conversion at the end: the reader's peak
        # resident memory stays far below the size of the dump.
        filler = ('{"_kind":"call_expr","type":"$sytD","range":{"start":1,"end":2},"args":{"_kind":"argument_list",'
                  '"args":[{"_kind":"argument","expr":{"_kind":"string_literal_expr","type":"$sSSD","value":"%s"}}]}}'
                  % ('x' * 400))
        chunk = ','.join([filler] * 1000)
        repeats = 400
        head, tail = document('/a/Big.swift', '@@').split('@@')
        p = subprocess.Popen([READER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        written = 0
        p.stdin.write(head.encode())
        for _ in range(repeats):
            data = (chunk + ',').encode()
            p.stdin.write(data)
            written += len(data)
        p.stdin.write((POINTER_NODE % (7, 8, 7, 8) + tail).encode())
        p.stdin.close()
        out = p.stdout.read().decode()
        err = p.stderr.read().decode()
        p.stdout.close()
        p.stderr.close()
        self.assertEqual(p.wait(), 0, err)
        self.assertGreater(written, 180 * 1024 * 1024)
        docs, summary = al.read_facts(out.splitlines())
        self.assertEqual([(f.kind, f.start) for f in docs['/a/Big.swift']], [('P', 7)])
        self.assertLess(summary['reader_peak_kb'], 32 * 1024)

    def test_deep_nesting(self):
        depth = 5000
        node = POINTER_NODE % (3, 4, 3, 4)
        for _ in range(depth):
            node = '{"_kind":"paren_expr","sub_expr":%s}' % node
        status, out, err = self.run_reader(document('/a/Deep.swift', node))
        self.assertEqual(status, 0, err)
        docs, _ = al.read_facts(out.splitlines())
        self.assertEqual([(f.kind, f.start) for f in docs['/a/Deep.swift']], [('P', 3)])


# ---------------------------------------------------------------------------
# Offsets, markers and comments, without the compiler

class OffsetTests(unittest.TestCase):
    def test_columns_count_code_points(self):
        text = 'let é = 1\nlet x = é + 1\n'
        data = text.encode('utf-8')
        off = data.index(b'+')
        self.assertEqual(al.LineIndex(data).line_col(off), (2, 11))

    def test_bounded_by_type_comment_placement(self):
        text = ('a + b // bounded-by-type: why\n'
                '// bounded-by-type: why\n'
                'a + b\n'
                '// bounded-by-type:\n'
                'a + b\n'
                '/* bounded-by-type: why */\n'
                'a + b\n')
        self.assertEqual(sorted(al.bounded_comment_lines(sl.lex(text))), [1, 3])

    def test_bounded_by_guard_comment_placement(self):
        # The same placement rules as bounded-by-type: at the end of a line of code it covers that line, alone on
        # a line it covers the next line, and it needs text after the colon and the form of a line comment.
        text = ('a - 2 // bounded-by-guard: length < 2 returned above\n'
                '// bounded-by-guard: length < 2 returned above\n'
                'a - 2\n'
                '// bounded-by-guard:\n'
                'a - 2\n'
                '/* bounded-by-guard: why */\n'
                'a - 2\n'
                '// bounded-by-guard why\n'
                'a - 2\n'
                '/// bounded-by-guard: a doc comment is not the marker\n'
                'a - 2\n'
                '/// bounded-by-type: a doc comment is not the marker\n'
                'a - 2\n'
                'f("// bounded-by-guard: inside a string literal")\n'
                'f("// bounded-by-type: inside a string literal")\n')
        self.assertEqual(sorted(al.bounded_comment_lines(sl.lex(text))), [1, 3])


class PrintJobsTests(unittest.TestCase):
    def test_fast_parse_gives_the_same_job_as_swiftdb(self):
        files = ['/r/A.swift', '/r/with space/B.swift', '/r/C.swift']
        common = ' '.join(shlex.quote(f) for f in files)
        # The real driver passes -dump-ast-format to the precompiled-header job too.
        lines = ['/bin/swift-frontend -frontend -emit-pch -dump-ast-format json -o /tmp/h.pch /r/Bridge.h']
        for f in files:
            lines.append('/bin/swift-frontend -frontend -dump-ast %s -primary-file %s -import-objc-header /tmp/h.pch '
                         '-dump-ast-format json -o %s' % (common, shlex.quote(f), shlex.quote(f + '.ast')))
        text = '\n'.join(lines) + '\n'
        slow = al.swiftdb.frontend_dump_job(al.swiftdb.parse_print_jobs(text), files, '/tmp/list')
        fast = al.swiftdb.frontend_dump_job(al.parse_print_jobs_fast(text), files, '/tmp/list')
        self.assertEqual(fast, slow)
        self.assertIn('/r/Bridge.h', fast)

    def test_restrict_primaries(self):
        job = ['fe', '-filelist', 'L', '-primary-file', 'a', '-primary-file', 'b', '-primary-file', 'c',
               '-o', '-', '-o', '-', '-o', '-', '-Xllvm', '-assert-continue']
        out, kept = al.restrict_primaries(job, {'c', 'a'})
        self.assertEqual(kept, ['a', 'c'])
        self.assertEqual(out, ['fe', '-filelist', 'L', '-primary-file', 'a', '-primary-file', 'c', '-Xllvm',
                               '-assert-continue', '-o', '-', '-o', '-'])


# ---------------------------------------------------------------------------
# The command line, on temporary repositories with a capture

def git(repo, *args):
    subprocess.run(['git', '-c', 'user.name=T', '-c', 'user.email=t@example.com', '-c', 'commit.gpgsign=false']
                   + list(args), cwd=repo, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def make_repo(files, message='Add\n\nSwift-Port: Fix kind=port\n'):
    repo = make_temp()
    git(repo, 'init', '-q', '-b', 'main')
    for rel, src in files.items():
        dest = os.path.join(repo, rel)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        shutil.copyfile(src, dest)
    git(repo, 'add', '-A')
    git(repo, 'commit', '-q', '-m', message)
    return repo


def make_capture(repo, module_files, outside=(), extra_args='', fragments=None):
    """A capture in codedb.py's shape for one module, Fix, holding module_files (paths relative to repo) and the
    absolute paths outside, with extra_args appended to the driver command. It is written in fragments, by default
    repo/tmp/capture."""
    fragments = fragments or os.path.join(repo, 'tmp', 'capture')
    os.makedirs(os.path.join(fragments, 'swift', 'filelists'))
    file_list = os.path.join(fragments, 'swift', 'filelists', 'Fix.SwiftFileList')
    with open(file_list, 'w') as f:
        for rel in module_files:
            f.write(os.path.join(repo, rel) + '\n')
        for path in outside:
            f.write(path + '\n')
    swiftc = al.find_tool('swiftc')
    sdk = al.sdk_path()
    command = ('builtin-SwiftDriver -- %s -module-name Fix -Onone -sdk %s -target arm64-apple-macos13.0 @%s %s'
               % (swiftc, sdk, file_list, extra_args)).rstrip()
    with open(os.path.join(fragments, 'swift', 'drivers.jsonl'), 'w') as f:
        f.write(json.dumps({'target': 'Fix', 'header': 'SwiftDriver Fix normal arm64', 'command': command,
                            'file_list': file_list}) + '\n')
    return fragments


def write_project(repo, files_by_target):
    """Write repo's iTerm2.xcodeproj/project.pbxproj with a native target for each name in files_by_target,
    whose Sources phase compiles those paths (relative to the repository)."""
    objects = ['ROOT = {isa = PBXGroup; children = (); sourceTree = "<group>"; };']
    n = 0
    for target in sorted(files_by_target):
        build_files = []
        for path in sorted(files_by_target[target]):
            n += 1
            objects.append('F%d = {isa = PBXFileReference; path = "%s"; sourceTree = SOURCE_ROOT; };' % (n, path))
            objects.append('B%d = {isa = PBXBuildFile; fileRef = F%d; };' % (n, n))
            build_files.append('B%d' % n)
        objects.append('P_%s = {isa = PBXSourcesBuildPhase; files = (%s); };' % (target, ', '.join(build_files)))
        objects.append('T_%s = {isa = PBXNativeTarget; name = %s; buildPhases = (P_%s); };' % (target, target, target))
    os.makedirs(os.path.join(repo, 'iTerm2.xcodeproj'), exist_ok=True)
    with open(os.path.join(repo, 'iTerm2.xcodeproj', 'project.pbxproj'), 'w') as f:
        f.write('// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tobjects = {\n\t\t%s\n\t};\n\trootObject = ROOT;\n}\n'
                % '\n\t\t'.join(objects))


def run_cli(repo, fragments, *args, json_output=True):
    work = os.path.join(repo, 'tmp', 'work')
    p = subprocess.run([sys.executable, '-B', SCRIPT, '--repo', repo] +
                       (['--fragments', fragments] if fragments is not None else []) +
                       ['--work', work, '--reader', READER, '--module-cache', MODULE_CACHE] +
                       (['--json'] if json_output else []) + list(args),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=600)
    out = p.stdout.decode('utf-8')
    return p.returncode, (json.loads(out) if out.strip().startswith('{') else out), p.stderr.decode('utf-8')


class CaptureFromAnotherCheckoutTests(CompilerTestCase):
    """A lane has no capture of its own. --capture-root names the checkout
    whose capture --fragments reads, and the capture's paths in that
    checkout are taken as the same paths in this repository, except build
    products under its Build/, which only that checkout has."""

    BRIDGE = '#import <Foundation/Foundation.h>\n'
    LANE_BRIDGE = BRIDGE + 'static inline int FixLaneValue(void) { return 2; }\n'

    def make_main_and_lane(self):
        main = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')})
        with open(os.path.join(main, 'sources', 'Bridge.h'), 'w') as f:
            f.write(self.BRIDGE)
        git(main, 'add', '-A')
        git(main, 'commit', '-q', '-m', 'Bridge\n\nSwift-Port: Fix kind=port\n')
        fragments = make_capture(main, ['sources/Arithmetic.swift'],
                                 extra_args='-import-objc-header %s' % os.path.join(main, 'sources', 'Bridge.h'))
        lane = os.path.join(make_temp(), 'lane')
        git(os.path.dirname(lane), 'clone', '-q', main, lane)
        # The lane's change: one more subtraction, on a value only the lane's bridging header declares.
        with open(os.path.join(lane, 'sources', 'Bridge.h'), 'w') as f:
            f.write(self.LANE_BRIDGE)
        path = os.path.join(lane, 'sources', 'Arithmetic.swift')
        with open(path) as f:
            lines = f.read().split('\n')
        lines.insert(35, '    _ = b - FixLaneValue()')  # becomes line 36, inside the function
        with open(path, 'w') as f:
            f.write('\n'.join(lines))
        return main, lane, fragments

    def test_without_capture_root_the_lane_s_files_are_not_found(self):
        main, lane, fragments = self.make_main_and_lane()
        status, report, err = run_cli(lane, fragments)
        self.assertEqual(status, al.EXIT_INCOMPLETE, err)
        self.assertIn('not in the file list of any captured module', report['incomplete'][0]['reason'])

    def test_lane_is_linted_complete_from_the_main_capture(self):
        main, lane, fragments = self.make_main_and_lane()
        status, report, err = run_cli(lane, fragments, '--capture-root', main)
        self.assertEqual(report['incomplete'], [], err)
        self.assertEqual(status, 1, err)
        lines = [(f['path'], f['line'], f['lint']) for f in report['findings']]
        # The lane's file, with its added line, compiled against the lane's bridging header: one finding more
        # than the main checkout's own copy of the file has.
        self.assertIn(('sources/Arithmetic.swift', 36, 'integer-arithmetic'), lines)
        main_status, main_report, main_err = run_cli(main, fragments)
        self.assertEqual(main_report['incomplete'], [], main_err)
        self.assertEqual(report['counts']['integer-arithmetic'], main_report['counts']['integer-arithmetic'] + 1)
        # The report says where the headers found through the build's header maps come from.
        self.assertEqual(report['capture_root'], main)
        self.assertIn('header maps', report['capture_root_note'])
        status, text, err = run_cli(lane, fragments, '--capture-root', main, json_output=False)
        self.assertIn('header maps', text)
        self.assertIn(main, text)

    def add_lane_file(self, lane, project_files):
        """Add sources/Conversions.swift to the lane, commit it as a port, and write the lane's project file
        with target Fix compiling project_files."""
        shutil.copyfile(fixture('Conversions.swift'), os.path.join(lane, 'sources', 'Conversions.swift'))
        write_project(lane, {'Fix': project_files})
        git(lane, 'add', '-A')
        git(lane, 'commit', '-q', '-m', 'Add\n\nSwift-Port: Fix kind=port\n')

    def test_a_swift_file_the_lane_adds_to_the_module_s_target_is_linted(self):
        main, lane, fragments = self.make_main_and_lane()
        self.add_lane_file(lane, ['sources/Arithmetic.swift', 'sources/Conversions.swift'])
        status, report, err = run_cli(lane, fragments, '--capture-root', main)
        self.assertEqual(report['incomplete'], [], err)
        self.assertIn('sources/Conversions.swift', [f['path'] for f in report['findings']])
        self.assertIn('sources/Arithmetic.swift', [f['path'] for f in report['findings']])

    def test_a_swift_file_the_lane_adds_to_no_target_is_still_incomplete(self):
        main, lane, fragments = self.make_main_and_lane()
        self.add_lane_file(lane, ['sources/Arithmetic.swift'])
        status, report, err = run_cli(lane, fragments, '--capture-root', main)
        self.assertEqual(status, al.EXIT_INCOMPLETE, err)
        self.assertEqual([i['path'] for i in report['incomplete']], ['sources/Conversions.swift'])
        self.assertIn('not in the file list of any captured module', report['incomplete'][0]['reason'])
        self.assertIn('sources/Arithmetic.swift', [f['path'] for f in report['findings']])

    def test_a_listed_file_the_lane_deleted_is_left_out_of_the_module(self):
        main = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift'),
                          'sources/Conversions.swift': fixture('Conversions.swift')})
        fragments = make_capture(main, ['sources/Arithmetic.swift', 'sources/Conversions.swift'])
        lane = os.path.join(make_temp(), 'lane')
        git(os.path.dirname(lane), 'clone', '-q', main, lane)
        git(lane, 'rm', '-q', 'sources/Conversions.swift')
        write_project(lane, {'Fix': ['sources/Arithmetic.swift']})
        git(lane, 'add', '-A')
        git(lane, 'commit', '-q', '-m', 'Delete\n\nSwift-Port: Fix kind=port\n')
        status, report, err = run_cli(lane, fragments, '--capture-root', main)
        self.assertEqual(report['incomplete'], [], err)
        self.assertIn('sources/Arithmetic.swift', [f['path'] for f in report['findings']])

    def test_capture_root_s_own_capture_is_the_default(self):
        main, lane, _ = self.make_main_and_lane()
        make_capture(main, ['sources/Arithmetic.swift'],
                     extra_args='-import-objc-header %s' % os.path.join(main, 'sources', 'Bridge.h'),
                     fragments=os.path.join(main, 'tmp', 'codedb', 'cdb-fragments'))
        status, report, err = run_cli(lane, None, '--capture-root', main)
        self.assertEqual(report['incomplete'], [], err)
        self.assertIn(('sources/Arithmetic.swift', 36, 'integer-arithmetic'),
                      [(f['path'], f['line'], f['lint']) for f in report['findings']])

    def test_a_listed_file_the_lane_no_longer_compiles_in_the_target_is_left_out(self):
        # The file stays on disk, but the lane's project no longer compiles it in Fix, so it is not compiled with
        # Fix: it is in no captured module's file list.
        main = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift'),
                          'sources/Conversions.swift': fixture('Conversions.swift')})
        fragments = make_capture(main, ['sources/Arithmetic.swift', 'sources/Conversions.swift'])
        lane = os.path.join(make_temp(), 'lane')
        git(os.path.dirname(lane), 'clone', '-q', main, lane)
        write_project(lane, {'Fix': ['sources/Arithmetic.swift'], 'Other': ['sources/Conversions.swift']})
        git(lane, 'add', '-A')
        git(lane, 'commit', '-q', '-m', 'Move\n\nSwift-Port: Fix kind=port\n')
        status, report, err = run_cli(lane, fragments, '--capture-root', main)
        self.assertEqual(status, al.EXIT_INCOMPLETE, err)
        self.assertEqual([i['path'] for i in report['incomplete']], ['sources/Conversions.swift'])
        self.assertIn('not in the file list of any captured module', report['incomplete'][0]['reason'])
        self.assertIn('sources/Arithmetic.swift', [f['path'] for f in report['findings']])

    def test_capture_root_must_be_a_directory(self):
        main, lane, fragments = self.make_main_and_lane()
        status, report, err = run_cli(lane, fragments, '--capture-root', os.path.join(main, 'nope'))
        self.assertEqual(status, al.EXIT_ERROR)
        self.assertIn('--capture-root', err)


class CaptureRootMappingTests(unittest.TestCase):
    def test_source_paths_map_and_build_products_do_not(self):
        module = al.swiftdb.Module('Fix', 'Fix', [
            '/usr/bin/swiftc', '-module-name', 'Fix', '-import-objc-header', '/main/sources/Bridge.h',
            '-I/main/sources', '-Xcc', '-iquote', '-Xcc', '/main/Build/x/Fix-project-headers.hmap',
            '-I', '/main/Build/Development/include', '-F', '/main/build/Development', '-working-directory', '/main',
            '/mainly/other.swift', '@/main/Build/Fix.SwiftFileList'],
            '/main/tmp/capture/swift/filelists/Fix.SwiftFileList',
            ['/main/sources/A.swift', '/main/Build/DerivedSources/Gen.swift'], [])
        work = make_temp()
        mapped = al.map_capture_module(module, '/main', '/lane', work)
        self.assertEqual(mapped.driver_args, [
            '/usr/bin/swiftc', '-module-name', 'Fix', '-import-objc-header', '/lane/sources/Bridge.h',
            '-I/lane/sources', '-Xcc', '-iquote', '-Xcc', '/main/Build/x/Fix-project-headers.hmap',
            '-I', '/main/Build/Development/include', '-F', '/main/build/Development', '-working-directory', '/lane',
            '/mainly/other.swift', '@/main/Build/Fix.SwiftFileList'])
        self.assertEqual(mapped.files, ['/lane/sources/A.swift', '/main/Build/DerivedSources/Gen.swift'])
        self.assertTrue(mapped.file_list.startswith(work + os.sep))
        with open(mapped.file_list) as f:
            self.assertEqual(f.read(), '/lane/sources/A.swift\n/main/Build/DerivedSources/Gen.swift\n')
        self.assertEqual((mapped.name, mapped.target), ('Fix', 'Fix'))

    def test_build_dir_replaces_the_capture_root_s_build_products(self):
        # A lane's own ModernTests build in a directory of its own has no variant level under
        # Intermediates.noindex, so that level is dropped; every other path under Build/ keeps its place.
        hmap = 'iTerm2.build/Development/Fix.build/Fix.hmap'
        overlay = 'Intermediates.noindex/iTerm2.build/all-product-headers.yaml'
        module = al.swiftdb.Module('Fix', 'Fix', [
            '/usr/bin/swiftc', '-import-objc-header', '/main/sources/Bridge.h',
            '-Xcc', '-iquote', '-Xcc', '/main/Build/Intermediates.noindex/Variant-NoSanitizers/' + hmap,
            '-I', '/main/Build/Development', '-F', '/main/build/Development',
            '-Xcc', '-ivfsoverlay', '-Xcc', '/main/Build/' + overlay,
            '-working-directory', '/main', '/mainly/other.swift'],
            '/main/tmp/capture/swift/filelists/Fix.SwiftFileList',
            ['/main/sources/A.swift',
             '/main/Build/Intermediates.noindex/Variant-NoSanitizers/iTerm2.build/DerivedSources/Gen.swift'], [])
        build = '/lane/tmp/san/Build'
        mapped = al.map_capture_module(module, '/main', '/lane', make_temp(), build_dir=build)
        self.assertEqual(mapped.driver_args, [
            '/usr/bin/swiftc', '-import-objc-header', '/lane/sources/Bridge.h',
            '-Xcc', '-iquote', '-Xcc', build + '/Intermediates.noindex/' + hmap,
            '-I', build + '/Development', '-F', build + '/Development',
            '-Xcc', '-ivfsoverlay', '-Xcc', build + '/' + overlay,
            '-working-directory', '/lane', '/mainly/other.swift'])
        self.assertEqual(mapped.files, ['/lane/sources/A.swift',
                                        build + '/Intermediates.noindex/iTerm2.build/DerivedSources/Gen.swift'])

    def test_build_dir_needs_another_checkout_s_capture(self):
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')})
        status, report, err = run_cli(repo, None, '--build-dir', make_temp())
        self.assertEqual(status, al.EXIT_ERROR)
        self.assertIn('--build-dir needs --capture-root', err)


class CommandLineTests(CompilerTestCase):
    def test_tree_mode_reports_findings(self):
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')})
        fragments = make_capture(repo, ['sources/Arithmetic.swift'])
        status, report, err = run_cli(repo, fragments)
        self.assertEqual(status, 1, err)
        self.assertEqual(report['incomplete'], [])
        lines = [(f['path'], f['line'], f['lint']) for f in report['findings']]
        self.assertEqual(len(lines), 11)
        self.assertIn(('sources/Arithmetic.swift', 8, 'integer-arithmetic'), lines)
        self.assertEqual(report['counts']['integer-arithmetic'], 11)

    def test_tree_mode_reports_no_arithmetic_in_test_code(self):
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift'),
                          'ModernTests/ArithmeticInTests.swift': fixture('ModernTests/ArithmeticInTests.swift')})
        fragments = make_capture(repo, ['sources/Arithmetic.swift', 'ModernTests/ArithmeticInTests.swift'])
        status, report, err = run_cli(repo, fragments)
        self.assertEqual(status, 1, err)
        self.assertEqual(report['incomplete'], [])
        lines = [(f['path'], f['line'], f['lint']) for f in report['findings']]
        self.assertEqual([x for x in lines if x[0].startswith('ModernTests/')],
                         [('ModernTests/ArithmeticInTests.swift', 12, 'integer-init-nonliteral')])
        self.assertEqual(report['counts']['integer-arithmetic'], 11)

    def test_file_missing_from_capture_is_incomplete(self):
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift'),
                          'sources/Conversions.swift': fixture('Conversions.swift')})
        fragments = make_capture(repo, ['sources/Arithmetic.swift'])
        status, report, err = run_cli(repo, fragments)
        self.assertEqual(status, al.EXIT_INCOMPLETE, err)
        self.assertEqual([i['path'] for i in report['incomplete']], ['sources/Conversions.swift'])
        self.assertIn('not in the file list of any captured module', report['incomplete'][0]['reason'])
        # The file that was captured is still linted.
        self.assertIn('sources/Arithmetic.swift', [f['path'] for f in report['findings']])

    def test_module_with_a_file_outside_the_repository_is_used(self):
        # The code database excludes such a module (a Swift package checkout); its files are still linted here.
        elsewhere = make_temp()
        outside = os.path.join(elsewhere, 'Package.swift')
        with open(outside, 'w') as f:
            f.write('public let fixPackageValue: Int32 = 1\n')
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')})
        fragments = make_capture(repo, ['sources/Arithmetic.swift'], outside=[outside])
        status, report, err = run_cli(repo, fragments)
        self.assertEqual(status, 1, err)
        self.assertEqual(report['incomplete'], [])
        self.assertEqual(report['counts']['integer-arithmetic'], 11)

    def test_no_capture_is_incomplete(self):
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')})
        status, report, err = run_cli(repo, os.path.join(repo, 'no-such-capture'))
        self.assertEqual(status, al.EXIT_INCOMPLETE, err)
        self.assertEqual([i['path'] for i in report['incomplete']], ['sources/Arithmetic.swift'])

    def test_no_migration_files_is_clean_without_a_compiler(self):
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')}, message='Add\n')
        status, report, err = run_cli(repo, os.path.join(repo, 'no-such-capture'))
        self.assertEqual(status, 0, err)
        self.assertEqual(report['selection']['files_linted'], 0)
        self.assertEqual(report['modules'], [])

    def test_staged_content_that_differs_from_the_working_tree_is_incomplete(self):
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')})
        fragments = make_capture(repo, ['sources/Arithmetic.swift'])
        path = os.path.join(repo, 'sources', 'Arithmetic.swift')
        with open(path, 'a') as f:
            f.write('// staged\n')
        git(repo, 'add', 'sources/Arithmetic.swift')
        with open(path, 'a') as f:
            f.write('// not staged\n')
        status, report, err = run_cli(repo, fragments, '--staged', '--not-a-port')
        self.assertEqual(status, al.EXIT_INCOMPLETE, err)
        self.assertEqual([i['path'] for i in report['incomplete']], ['sources/Arithmetic.swift'])
        self.assertIn('working tree', report['incomplete'][0]['reason'])

    def test_ported_lines_only(self):
        # A port commit that adds lines to a Swift file that is not a migration file: only its lines count.
        repo = make_repo({'sources/Arithmetic.swift': fixture('Arithmetic.swift')}, message='Add\n')
        fragments = make_capture(repo, ['sources/Arithmetic.swift'])
        path = os.path.join(repo, 'sources', 'Arithmetic.swift')
        with open(path) as f:
            lines = f.read().split('\n')
        lines.insert(35, '    _ = b * b')  # becomes line 36, inside the function
        with open(path, 'w') as f:
            f.write('\n'.join(lines))
        git(repo, 'add', '-A')
        git(repo, 'commit', '-q', '-m', 'Port\n\nSwift-Port: Fix kind=port\n')
        status, report, err = run_cli(repo, fragments, 'HEAD')
        self.assertEqual(status, 1, err)
        self.assertEqual(report['findings'], [])
        self.assertEqual([(f['line'], f['lint']) for e in report['ported_lines'] for f in e['findings']],
                         [(36, 'integer-arithmetic')])

    def test_help_names_every_lint(self):
        p = subprocess.run([sys.executable, '-B', SCRIPT, '--help'], stdout=subprocess.PIPE, timeout=60)
        out = p.stdout.decode()
        for lint in al.LINTS:
            self.assertIn(lint, out)


if __name__ == '__main__':
    unittest.main()
