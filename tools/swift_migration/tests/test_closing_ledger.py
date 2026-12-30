"""Tests for tools/swift_migration/closing_ledger.py, the ledger of the
closing checks' results.

Run from the repository root:
    python3 -B -m unittest tools/swift_migration/tests/test_closing_ledger.py

Every repository here is a throwaway one made in the system's temporary
directory with the owner's git configuration ignored, and every ledger is a
file in the test's own temporary directory, never the real one. Nothing is
built or tested.
"""

import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
SCRIPT = os.path.join(TOOLS, 'closing_ledger.py')
if TOOLS not in sys.path:
    sys.path.insert(0, TOOLS)

import closing_ledger as cl  # noqa: E402

GIT_ENV = {'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1',
           'GIT_AUTHOR_NAME': 'Test', 'GIT_AUTHOR_EMAIL': 'test@example.invalid',
           'GIT_COMMITTER_NAME': 'Test', 'GIT_COMMITTER_EMAIL': 'test@example.invalid',
           'GIT_AUTHOR_DATE': '2026-12-13T00:00:00', 'GIT_COMMITTER_DATE': '2026-12-13T00:00:00'}


def git(root, *args):
    env = dict(os.environ, **GIT_ENV)
    proc = subprocess.run(['git', '-C', root] + list(args), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          universal_newlines=True, env=env)
    if proc.returncode != 0:
        raise AssertionError('git %s failed: %s' % (' '.join(args), proc.stderr))
    return proc.stdout.strip()


class Repo:
    """A throwaway repository with a source file and a document."""

    def __init__(self, parent, name='repo'):
        self.root = os.path.join(parent, name)
        os.makedirs(self.root)
        git(self.root, 'init', '-q', '-b', 'master')
        self.write('sources/A.m', 'int a;\n')
        self.write('docs/swift-migration/claims.md', 'claims\n')
        self.commit('Start')

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w') as f:
            f.write(text)

    def commit(self, message, date=None):
        git(self.root, 'add', '-A')
        if date:
            env = dict(os.environ, **GIT_ENV)
            env.update(GIT_AUTHOR_DATE=date, GIT_COMMITTER_DATE=date)
            subprocess.run(['git', '-C', self.root, 'commit', '-q', '--allow-empty', '-m', message], env=env,
                           check=True, stdout=subprocess.DEVNULL)
        else:
            git(self.root, 'commit', '-q', '--allow-empty', '-m', message)
        return git(self.root, 'rev-parse', 'HEAD')


class LedgerTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='closing-ledger-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.ledger = os.path.join(self.tmp, 'state', 'ledger.jsonl')
        self.repo = Repo(self.tmp)
        self.log = os.path.join(self.tmp, 'evidence.log')
        with open(self.log, 'w') as f:
            f.write('evidence\n')

    def record(self, check, verdict, rev='HEAD', root=None, **fields):
        rec = cl.make_record(root or self.repo.root, check, verdict, rev=rev, log=self.log, **fields)
        cl.append(self.ledger, rec)
        return rec

    def record_all(self, rev='HEAD', root=None):
        for check in cl.TREE_CHECKS:
            self.record(check, 'pass', rev=rev, root=root)

    def cli(self, *args, root=None):
        proc = subprocess.run([sys.executable, '-B', SCRIPT, '--ledger', self.ledger,
                               '--root', root or self.repo.root] + list(args),
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
        return proc.returncode, proc.stdout


class DocumentTests(unittest.TestCase):
    def test_documents_are_markdown_and_text_under_docs_and_claude(self):
        self.assertTrue(cl.is_document('docs/swift-migration/claims.md'))
        self.assertTrue(cl.is_document('docs/notes-3.7.txt'))
        self.assertTrue(cl.is_document('.claude/skills/swift-migration-unit/SKILL.md'))

    def test_files_a_check_or_a_test_reads_are_code(self):
        # The registry is read by ModernTests' BindingCheckers and by
        # qualify_unit.py; the baselines decide the sanitizer verdicts.
        for path in ('docs/swift-migration/reflective-sites.md', 'docs/swift-migration/hot-paths.md',
                     'docs/swift-migration/reserved.md', 'docs/swift-migration/nullability-baseline.tsv',
                     'docs/swift-migration/thread-baseline.tsv', 'sources/A.m', 'tools/build.sh',
                     'docs', 'docsfoo.md', '"docs/quoted\\tname.md"'):
            self.assertFalse(cl.is_document(path), path)

    def test_document_prefixes_agree_with_qualify_unit_and_refresh(self):
        import qualify_unit
        for prefix in cl.DOCUMENT_PREFIXES:
            self.assertIn(prefix, qualify_unit.DOCUMENT_PREFIXES)
        with open(os.path.join(TOOLS, 'codedb', 'refresh.sh')) as f:
            text = f.read()
        for path in cl.READ_DOCUMENTS:
            self.assertIn("'%s'" % path, text)


class FingerprintTests(LedgerTestCase):
    def test_a_document_only_commit_keeps_the_fingerprint(self):
        before = cl.code_fingerprint(self.repo.root, 'HEAD')
        self.repo.write('docs/swift-migration/claims.md', 'changed\n')
        self.repo.commit('Docs')
        self.assertEqual(before, cl.code_fingerprint(self.repo.root, 'HEAD'))

    def test_a_source_change_changes_the_fingerprint(self):
        before = cl.code_fingerprint(self.repo.root, 'HEAD')
        self.repo.write('sources/A.m', 'int b;\n')
        self.repo.commit('Code')
        self.assertNotEqual(before, cl.code_fingerprint(self.repo.root, 'HEAD'))

    def test_a_document_that_tests_read_changes_the_fingerprint(self):
        before = cl.code_fingerprint(self.repo.root, 'HEAD')
        self.repo.write('docs/swift-migration/reflective-sites.md', 'registry\n')
        self.repo.commit('Registry')
        self.assertNotEqual(before, cl.code_fingerprint(self.repo.root, 'HEAD'))

    def test_a_baseline_change_changes_the_fingerprint(self):
        before = cl.code_fingerprint(self.repo.root, 'HEAD')
        self.repo.write('docs/swift-migration/nullability-baseline.tsv', 'x\n')
        self.repo.commit('Baseline')
        self.assertNotEqual(before, cl.code_fingerprint(self.repo.root, 'HEAD'))

    def test_two_repositories_with_the_same_code_agree(self):
        other = Repo(self.tmp, 'other')
        other.write('docs/elsewhere.md', 'a different document\n')
        other.commit('Other docs')
        self.assertEqual(cl.code_fingerprint(self.repo.root, 'HEAD'), cl.code_fingerprint(other.root, 'HEAD'))


class AppendTests(LedgerTestCase):
    def test_the_ledger_directory_is_private(self):
        self.record('combined', 'pass')
        mode = stat.S_IMODE(os.stat(os.path.dirname(self.ledger)).st_mode)
        self.assertEqual(mode, 0o700)

    def test_a_record_holds_what_was_checked(self):
        rec = self.record('combined', 'pass', counts={'tests_executed': 12, 'outside_baseline': 0},
                          started='2026-12-13T01:00:00', ended='2026-12-13T01:30:00')
        (back,) = list(cl.read_records(self.ledger))
        self.assertEqual(back, rec)
        self.assertEqual(back['commit'], git(self.repo.root, 'rev-parse', 'HEAD'))
        self.assertEqual(back['tree'], git(self.repo.root, 'rev-parse', 'HEAD^{tree}'))
        self.assertEqual(back['code'], cl.code_fingerprint(self.repo.root, 'HEAD'))
        self.assertEqual(back['checkout'], os.path.realpath(self.repo.root))
        self.assertEqual(back['log'], self.log)
        self.assertEqual(back['counts']['tests_executed'], 12)

    def test_an_unknown_verdict_or_check_is_refused(self):
        with self.assertRaises(cl.LedgerError):
            cl.make_record(self.repo.root, 'combined', 'passed')
        with self.assertRaises(cl.LedgerError):
            cl.make_record(self.repo.root, 'combinedd', 'pass')

    def test_a_ledger_inside_a_git_checkout_is_refused(self):
        inside = os.path.join(self.repo.root, 'tmp', 'ledger.jsonl')
        with self.assertRaises(cl.LedgerError):
            cl.append(inside, cl.make_record(self.repo.root, 'combined', 'pass'))

    def test_concurrent_writers_lose_nothing(self):
        script = ('import sys; sys.path.insert(0, %r); import closing_ledger as cl\n'
                  'rec = cl.make_record(%r, "x86_64", "pass", note="w" * 5000)\n'
                  'for i in range(40):\n'
                  '    rec["note"] = "%%s-%%d-" %% (sys.argv[1], i) + "w" * 5000\n'
                  '    cl.append(%r, rec)\n' % (TOOLS, self.repo.root, self.ledger))
        procs = [subprocess.Popen([sys.executable, '-B', '-c', script, str(n)]) for n in range(6)]
        for p in procs:
            self.assertEqual(p.wait(), 0)
        notes = sorted(r['note'].split('-w')[0] for r in cl.read_records(self.ledger))
        self.assertEqual(len(notes), 240)
        self.assertEqual(len(set(notes)), 240)

    def test_a_torn_last_line_does_not_swallow_the_next_record(self):
        self.record('combined', 'pass')
        with open(self.ledger, 'a') as f:
            f.write('{"check": "combined", "verdict": "pa')
        self.record('combined', 'fail')
        bad = []
        self.assertEqual([r['verdict'] for r in cl.read_records(self.ledger, bad=bad)], ['pass', 'fail'])
        self.assertEqual(len(bad), 1)

    def test_records_are_ordered_by_their_moment_not_their_text(self):
        # The night the clocks go back: 01:10 at -08:00 is after 01:30 at
        # -07:00, though it sorts before it as text.
        self.record('thread', 'fail', ended='2026-11-01T01:10:00-08:00')
        self.record('thread', 'pass', ended='2026-11-01T01:30:00-07:00')
        self.assertIn('thread: FAILED', self.cli('status')[1])

    def test_a_damaged_line_is_skipped_and_counted(self):
        self.record('combined', 'pass')
        with open(self.ledger, 'a') as f:
            f.write('{not json\n')
        self.record('thread', 'pass')
        bad = []
        self.assertEqual([r['check'] for r in cl.read_records(self.ledger, bad=bad)], ['combined', 'thread'])
        self.assertEqual(len(bad), 1)


class StatusTests(LedgerTestCase):
    def test_nothing_on_record_is_owed(self):
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)
        self.assertIn('combined: not run', out)

    def test_every_check_passed_on_head(self):
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.repo.write('sources/A.m', 'int c;\n')
        self.repo.commit('Port A\n\nSwift-Port: A kind=port')
        self.record('swift_lints', 'pass')
        self.record('swift_ast_lints', 'pass')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)
        self.assertIn('owed: none', out)

    def test_a_pass_on_a_document_only_ancestor_counts(self):
        self.record_all()
        self.repo.write('docs/swift-migration/claims.md', 'more\n')
        self.repo.commit('Record the night')
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)
        self.assertIn('same code', out)

    def test_a_pass_in_another_checkout_counts(self):
        other = Repo(self.tmp, 'other')
        other.write('docs/elsewhere.md', 'only in the other checkout\n')
        other.commit('Other docs')
        self.record_all(root=other.root)
        # The tree-wide checks count by their code; neither repository has
        # a port, so no lint is owed.
        status, out = self.cli('status')
        for check in cl.TREE_CHECKS:
            self.assertIn('%s: passed' % check, out)
        self.assertEqual(status, cl.EXIT_PASSED, out)

    def test_a_code_change_makes_the_checks_owed_and_lists_the_commits(self):
        self.record_all()
        self.repo.write('sources/A.m', 'int d;\n')
        sha = self.repo.commit('Fix A\n\nSwift-Port: 2-wrong-a kind=fix')
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)
        self.assertIn('combined: not run', out)
        self.assertIn(sha[:10], out)
        self.assertIn('kind=fix', out)

    def test_a_failure_on_this_code_is_failed(self):
        self.record('combined', 'fail', counts={'outside_baseline': 1})
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_FAILED, out)
        self.assertIn('combined: FAILED', out)

    def test_the_latest_conclusive_verdict_wins(self):
        self.record('thread', 'stalled')
        self.record('thread', 'pass')
        self.assertIn('thread: passed', self.cli('status')[1])
        self.record('thread', 'fail')
        self.assertIn('thread: FAILED', self.cli('status')[1])
        self.record('thread', 'stalled')
        self.assertIn('thread: FAILED', self.cli('status')[1])

    def test_a_failed_lint_on_an_owed_commit_is_failed(self):
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all()
        self.repo.write('sources/B.swift', 'let b = 1\n')
        self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        self.record('swift_lints', 'fail')
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_FAILED, out)
        self.assertIn('swift_lints', out)

    def test_a_waived_lint_counts_as_passed(self):
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all(rev=base)
        self.repo.write('sources/B.swift', 'let b = 1\n')
        self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        self.record('swift_lints', 'waived', note='findings on lines the commit did not change')
        self.record('swift_ast_lints', 'pass')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)

    def test_a_long_owed_list_is_shortened_in_the_text(self):
        for n in range(45):
            self.repo.write('sources/A.m', 'int n%d;\n' % n)
            self.repo.commit('Code %d' % n)
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)
        self.assertIn('and 16 more', out)
        self.assertLess(len(out.splitlines()), 50)
        for n in range(45):
            self.repo.write('sources/A.m', 'int p%d;\n' % n)
            self.repo.write('sources/P%d.swift' % n, 'let p = %d\n' % n)
            self.repo.commit('Port %d\n\nSwift-Port: P%d kind=port' % (n, n))
        status, out = self.cli('status')
        self.assertIn('and 15 more commits owing lints', out)
        self.assertLess(len(out.splitlines()), 80)

    def test_a_fix_commit_owes_no_lints(self):
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all()
        for kind in ('fix', 'improve', 'tool', 'dossier', 'test'):
            self.repo.write('sources/A.m', 'int %s;\n' % kind)
            self.repo.commit('A %s\n\nSwift-Port: x kind=%s' % (kind, kind))
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)

    def test_a_reworded_commit_stays_passed(self):
        # The owner squashes or rewords unpushed commits; the code is the
        # same.
        self.record_all()
        git(self.repo.root, 'commit', '-q', '--amend', '-m', 'Start, reworded')
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)

    def test_a_rebased_port_keeps_its_lint_results(self):
        # The same change on a new base has the same patch-id.
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all()
        self.repo.write('sources/B.swift', 'let b = 1\n')
        self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        self.record('swift_lints', 'pass')
        self.record('swift_ast_lints', 'pass')
        git(self.repo.root, 'commit', '-q', '--amend', '-m', 'Port B, reworded\n\nSwift-Port: B kind=port')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)

    def test_a_port_authored_before_the_ledger_began_owes_no_lints(self):
        # The night sessions ran those lints by hand before the ledger.
        self.repo.write('sources/B.swift', 'let b = 1\n')
        self.repo.commit('Port B\n\nSwift-Port: B kind=port', date='2026-12-12T23:00:00')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)
        self.repo.write('sources/C.swift', 'let c = 1\n')
        port = self.repo.commit('Port C\n\nSwift-Port: C kind=port')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)
        self.assertIn(port[:10], out)

    def test_a_reverted_port_owes_no_lints(self):
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all()
        self.repo.write('sources/B.swift', 'let b = 1\n')
        self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        git(self.repo.root, 'revert', '--no-edit', 'HEAD')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_PASSED, out)

    def test_a_port_whose_revert_was_reverted_still_owes_its_lints(self):
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all()
        self.repo.write('sources/B.swift', 'let b = 1\n')
        port = self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        git(self.repo.root, 'revert', '--no-edit', 'HEAD')
        git(self.repo.root, 'revert', '--no-edit', 'HEAD')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)
        self.assertIn(port[:10], out)

    def test_a_lint_that_ended_in_error_is_owed_not_failed(self):
        base = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all()
        self.repo.write('sources/B.swift', 'let b = 1\n')
        self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        self.record('swift_lints', 'pass')
        self.record('swift_ast_lints', 'error')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)

    def test_status_of_an_older_revision(self):
        first = git(self.repo.root, 'rev-parse', 'HEAD')
        self.record_all()
        self.repo.write('sources/A.m', 'int e;\n')
        self.repo.commit('Code')
        self.assertEqual(self.cli('status', first)[0], cl.EXIT_PASSED)
        self.assertEqual(self.cli('status')[0], cl.EXIT_OWED)


class RecordCommandTests(LedgerTestCase):
    def test_record_by_hand_needs_evidence(self):
        status, out = self.cli('record', '--check', 'whole_suite', '--verdict', 'pass', '--rev', 'HEAD')
        self.assertEqual(status, cl.EXIT_USAGE, out)
        status, out = self.cli('record', '--check', 'whole_suite', '--verdict', 'pass', '--rev', 'HEAD',
                               '--log', os.path.join(self.tmp, 'missing.log'))
        self.assertEqual(status, cl.EXIT_USAGE, out)
        status, out = self.cli('record', '--check', 'whole_suite', '--verdict', 'pass', '--rev', 'HEAD',
                               '--log', self.log)
        self.assertEqual(status, 0, out)
        (rec,) = list(cl.read_records(self.ledger))
        self.assertEqual(rec['source'], 'by hand')

    def test_an_exit_status_gives_the_verdict(self):
        # whole_suite.sh exits 2 for a usage error and 75 when --no-wait
        # finds the lock held: neither is a test result.
        cases = ((0, 'pass'), (124, 'stalled'), (65, 'fail'), (2, 'error'), (75, 'error'))
        for code, verdict in cases:
            status, out = self.cli('record', '--check', 'whole_suite', '--exit-status', str(code),
                                   '--rev', 'HEAD', '--log', self.log)
            self.assertEqual(status, 0, out)
        self.assertEqual([r['verdict'] for r in cl.read_records(self.ledger)], [v for _, v in cases])

    def test_a_lint_pass_cannot_be_recorded_by_hand(self):
        # Only the runner records a lint's pass; by hand a per-commit lint
        # can only be waived, with a note, and range records not at all.
        for args in (('--check', 'swift_lints', '--verdict', 'pass'),
                     ('--check', 'swift_ast_lints', '--exit-status', '0'),
                     ('--check', 'swift_lints', '--verdict', 'fail'),
                     ('--check', 'warning_survey', '--verdict', 'pass', '--rev-range', 'HEAD..HEAD'),
                     ('--check', 'swift_interface', '--verdict', 'review', '--rev-range', 'HEAD..HEAD')):
            status, out = self.cli('record', '--rev', 'HEAD', '--log', self.log, *args)
            self.assertEqual(status, cl.EXIT_USAGE, (args, out))
        self.assertEqual(list(cl.read_records(self.ledger)), [])

    def test_a_waiver_needs_a_note(self):
        status, out = self.cli('record', '--check', 'swift_lints', '--verdict', 'waived', '--rev', 'HEAD',
                               '--log', self.log)
        self.assertEqual(status, cl.EXIT_USAGE, out)
        status, out = self.cli('record', '--check', 'swift_lints', '--verdict', 'waived', '--rev', 'HEAD',
                               '--note', 'findings on lines the commit did not change', '--log', self.log)
        self.assertEqual(status, 0, out)

    def test_only_a_per_commit_lint_can_be_waived(self):
        # A waiver of a tree-wide check would hide a real sanitizer failure.
        for check in cl.TREE_CHECKS + ('whole_suite',):
            with self.assertRaises(cl.LedgerError):
                cl.make_record(self.repo.root, check, 'waived', note='flaky, not ours')

    def test_tree_wide_checks_cannot_be_recorded_by_hand(self):
        # A by-hand log cannot show a whole run on a clean checkout (a
        # targeted sanitizer run exits 0 too); closing_checks.py --only can.
        for check in cl.TREE_CHECKS:
            status, out = self.cli('record', '--check', check, '--exit-status', '0', '--rev', 'HEAD',
                                   '--log', self.log)
            self.assertEqual(status, cl.EXIT_USAGE, out)
            self.assertIn('closing_checks.py --only %s' % check, out)
        self.assertEqual(list(cl.read_records(self.ledger)), [])

    def test_a_whole_suite_record_names_the_commit_explicitly(self):
        status, out = self.cli('record', '--check', 'whole_suite', '--exit-status', '0', '--log', self.log)
        self.assertEqual(status, cl.EXIT_USAGE, out)
        first = git(self.repo.root, 'rev-parse', 'HEAD')
        self.repo.write('sources/A.m', 'int moved;\n')
        self.repo.commit('Code')
        status, out = self.cli('record', '--check', 'whole_suite', '--exit-status', '0', '--rev', first,
                               '--log', self.log)
        self.assertEqual(status, cl.EXIT_USAGE, out)
        self.assertIn('HEAD', out)
        self.assertEqual(list(cl.read_records(self.ledger)), [])

    def test_a_whole_suite_record_refuses_a_dirty_checkout(self):
        self.repo.write('sources/A.m', 'int dirty;\n')
        status, out = self.cli('record', '--check', 'whole_suite', '--exit-status', '0', '--rev', 'HEAD',
                               '--log', self.log)
        self.assertEqual(status, cl.EXIT_USAGE, out)
        self.assertIn('sources/A.m', out)
        git(self.repo.root, 'checkout', '--', 'sources/A.m')
        self.repo.write('ModernTests/Stray.swift', 'let x = 1\n')
        status, out = self.cli('record', '--check', 'whole_suite', '--exit-status', '0', '--rev', 'HEAD',
                               '--log', self.log)
        self.assertEqual(status, cl.EXIT_USAGE, out)
        self.assertEqual(list(cl.read_records(self.ledger)), [])


class BaselineTests(LedgerTestCase):
    def test_no_baseline_on_record(self):
        status, out = self.cli('baseline-on-record')
        self.assertEqual(status, 1, out)

    def test_a_whole_suite_pass_is_a_baseline(self):
        self.record('whole_suite', 'pass')
        self.assertEqual(self.cli('baseline-on-record')[0], 0)

    def test_a_combined_run_that_passed_is_a_baseline(self):
        self.record('combined', 'pass', counts={'tests_verdict': 'pass', 'outside_baseline': 0})
        self.assertEqual(self.cli('baseline-on-record')[0], 0)

    def test_a_combined_run_whose_nullability_verdict_failed_is_not(self):
        # Since 2026-12-15 the gate's whole suite fails on a nullability report outside the baseline, so a night
        # that skipped its baseline on such a run would fail its first gate on a report it inherited.
        self.record('combined', 'fail', counts={'tests_verdict': 'pass', 'outside_baseline': 1})
        self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_a_combined_run_whose_tests_failed_is_not(self):
        self.record('combined', 'fail', counts={'tests_verdict': 'fail'})
        self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_a_stalled_combined_run_is_not_a_baseline(self):
        self.record('combined', 'stalled', counts={'tests_verdict': 'pass'})
        self.record('combined', 'error', counts={'tests_verdict': 'pass'})
        self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_a_later_failure_cancels_an_earlier_baseline(self):
        self.record('whole_suite', 'pass', ended='2026-12-13T01:00:00')
        self.record('whole_suite', 'fail', ended='2026-12-13T02:00:00')
        self.assertEqual(self.cli('baseline-on-record')[0], 1)
        self.record('combined', 'pass', counts={'tests_verdict': 'pass'}, ended='2026-12-13T03:00:00')
        self.assertEqual(self.cli('baseline-on-record')[0], 0)

    def test_a_pass_on_a_document_only_ancestor_is_a_baseline(self):
        self.record('whole_suite', 'pass')
        self.repo.write('docs/swift-migration/claims.md', 'x\n')
        self.repo.commit('Docs')
        self.assertEqual(self.cli('baseline-on-record')[0], 0)
        self.repo.write('sources/A.m', 'int z;\n')
        self.repo.commit('Code')
        self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_a_stalled_run_does_not_cancel_an_earlier_pass(self):
        # A stalled or failed-to-start run says nothing about the tests, so the outright pass before it stands.
        self.record('whole_suite', 'pass', ended='2026-12-13T01:00:00')
        self.record('whole_suite', 'stalled', ended='2026-12-13T02:00:00')
        self.record('combined', 'error', ended='2026-12-13T03:00:00')
        self.assertEqual(self.cli('baseline-on-record')[0], 0)


class SuiteCodeTests(LedgerTestCase):
    """The baseline is judged by the suite fingerprint, which leaves out the
    iOS companion app's own project, sources, tests, tools and release
    notes as well as the documents: the Mac build and the tests read none of them (the night of
    2026-12-28 ran a baseline because an upstream commit had changed only
    the companion app's version)."""

    def companion_bump(self):
        self.repo.write('Companion/iTerm2Companion.xcodeproj/project.pbxproj', 'MARKETING_VERSION = 1.6\n')
        self.repo.write('Companion/tools/generate_companion_project.rb', 'VERSION = "1.6"\n')
        self.repo.write('Companion/iTerm2Companion/AppView.swift', 'let version = "1.6"\n')
        self.repo.write('Companion/iTerm2CompanionTests/AppViewTests.swift', 'let tested = "1.6"\n')
        self.repo.write('Companion/docs/notes.txt', 'Version 1.6\n')
        return self.repo.commit('Bump Companion marketing version to 1.6')

    def test_a_companion_app_only_commit_keeps_the_baseline(self):
        self.record('whole_suite', 'pass')
        self.companion_bump()
        status, out = self.cli('baseline-on-record')
        self.assertEqual(status, 0, out)

    def test_a_companion_app_only_commit_still_owes_the_closing_checks(self):
        # Only the baseline uses the narrower fingerprint; the closing checks keep theirs.
        self.record_all()
        self.companion_bump()
        self.assertIn('combined: not run', self.cli('status')[1])

    def test_companion_files_the_mac_build_or_the_tests_read_still_count(self):
        # The Mac app builds the CompanionCore package, and ModernTests reads the Android golden files and compiles
        # a file from Companion/Android/tools.
        for path in ('Companion/CompanionCore/Sources/CompanionProtocol/Wire.swift',
                     'Companion/Android/wire/src/test/resources/golden/messages.json',
                     'Companion/Android/tools/media-goldens/MediaVectors.swift',
                     'Companion/PushRelay/relay.go', 'Companion/iTerm2CompanionX/A.swift',
                     'Companion/fastlane/Fastfile', 'Companion/docsx/a.txt'):
            with self.subTest(path=path):
                self.record('whole_suite', 'pass')
                self.repo.write(path, 'changed %s\n' % path)
                self.repo.commit('Change %s' % path)
                self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_companion_paths_the_mac_project_names_still_count(self):
        # Once the Mac project refers to the companion app's files, they can be in the build.
        self.repo.write('iTerm2.xcodeproj/project.pbxproj', 'path = ../Companion/iTerm2Companion/Shared.swift;\n')
        self.repo.commit('Share a file with the companion app')
        self.record('whole_suite', 'pass')
        self.repo.write('Companion/iTerm2Companion/Shared.swift', 'let shared = 2\n')
        self.repo.commit('Change the shared file')
        self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_a_later_failure_on_the_same_suite_code_cancels_the_pass(self):
        self.record('whole_suite', 'pass', ended='2026-12-13T01:00:00')
        self.companion_bump()
        self.record('whole_suite', 'fail', ended='2026-12-13T02:00:00')
        git(self.repo.root, 'reset', '-q', '--hard', 'HEAD~1')
        self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_a_record_made_before_the_suite_fingerprint_counts_by_its_code(self):
        rec = cl.make_record(self.repo.root, 'whole_suite', 'pass', log=self.log)
        del rec['suite_code']
        cl.append(self.ledger, rec)
        self.assertEqual(self.cli('baseline-on-record')[0], 0)


class WorktreeRecordTests(LedgerTestCase):
    """A whole suite run on a checkout whose index holds changes not yet
    committed (the gate's assembled tree in the full-suite lane) is recorded
    by the content of that index."""

    def test_the_index_fingerprints_equal_the_commit_fingerprints(self):
        self.repo.write('sources/Z.m', 'int z;\n')
        self.repo.write('docs/swift-migration/claims.md', 'staged document\n')
        git(self.repo.root, 'add', '-A')
        staged = cl.worktree_fingerprints(self.repo.root)
        self.repo.commit('Land it')
        self.assertEqual(staged, cl.fingerprints(self.repo.root, 'HEAD'))

    def test_unstaged_changes_and_new_compiled_files_are_refused(self):
        self.repo.write('sources/A.m', 'int unstaged;\n')
        with self.assertRaises(cl.LedgerError):
            cl.worktree_fingerprints(self.repo.root)
        git(self.repo.root, 'add', 'sources/A.m')
        cl.worktree_fingerprints(self.repo.root)
        self.repo.write('ModernTests/Stray.swift', 'let x = 1\n')
        with self.assertRaises(cl.LedgerError):
            cl.worktree_fingerprints(self.repo.root)
        status, out = self.cli('worktree-code')
        self.assertEqual(status, cl.EXIT_USAGE, out)
        self.assertIn('ModernTests/Stray.swift', out)

    def assembled(self):
        """Stages a change, as lane_clone.py acquire --apply-patch does, and
        returns the code worktree-code prints for it."""
        self.repo.write('sources/B.m', 'int assembled;\n')
        git(self.repo.root, 'add', '-A')
        status, out = self.cli('worktree-code')
        self.assertEqual(status, 0, out)
        return out.strip()

    def test_a_pass_on_an_assembled_tree_counts_once_it_lands(self):
        code = self.assembled()
        status, out = self.cli('record', '--check', 'whole_suite', '--exit-status', '0', '--log', self.log,
                               '--worktree', code)
        self.assertEqual(status, 0, out)
        (rec,) = list(cl.read_records(self.ledger))
        self.assertEqual(rec['commit'], git(self.repo.root, 'rev-parse', 'HEAD'))
        self.assertIsNone(rec['tree'])
        self.assertEqual(self.cli('baseline-on-record')[0], 1)
        self.repo.commit('Port B')
        self.repo.write('docs/swift-migration/claims.md', 'B landed\n')
        self.repo.commit('Record B')
        status, out = self.cli('baseline-on-record')
        self.assertEqual(status, 0, out)

    def test_a_tree_that_changed_while_the_suite_ran_is_an_error(self):
        code = self.assembled()
        self.repo.write('sources/C.m', 'int later;\n')
        git(self.repo.root, 'add', '-A')
        status, out = self.cli('record', '--check', 'whole_suite', '--exit-status', '0', '--log', self.log,
                               '--worktree', code)
        self.assertEqual(status, 0, out)
        (rec,) = list(cl.read_records(self.ledger))
        self.assertEqual(rec['verdict'], 'error')
        self.repo.commit('Land both')
        self.assertEqual(self.cli('baseline-on-record')[0], 1)

    def test_only_a_whole_suite_is_recorded_by_its_worktree(self):
        code = self.assembled()
        status, out = self.cli('record', '--check', 'swift_lints', '--verdict', 'waived', '--note', 'n',
                               '--log', self.log, '--worktree', code)
        self.assertEqual(status, cl.EXIT_USAGE, out)
        self.assertEqual(list(cl.read_records(self.ledger)), [])


class LedgerLocationTests(unittest.TestCase):
    def test_environment_overrides_the_default(self):
        old = os.environ.get(cl.LEDGER_ENV)
        os.environ[cl.LEDGER_ENV] = '/x/y.jsonl'
        try:
            self.assertEqual(cl.ledger_path(None), '/x/y.jsonl')
            self.assertEqual(cl.ledger_path('/a/b.jsonl'), '/a/b.jsonl')
        finally:
            if old is None:
                del os.environ[cl.LEDGER_ENV]
            else:
                os.environ[cl.LEDGER_ENV] = old

    def test_the_default_is_outside_every_checkout_under_home(self):
        old = os.environ.pop(cl.LEDGER_ENV, None)
        try:
            path = cl.ledger_path(None)
        finally:
            if old is not None:
                os.environ[cl.LEDGER_ENV] = old
        self.assertTrue(path.startswith(os.path.expanduser('~') + os.sep))
        self.assertNotIn('/git/', path)



class PushedPortTests(LedgerTestCase):
    """The owner pushes in the morning while the closing checks may still be
    running: a pushed port keeps its own lint results (the reviewer's
    reproductions of round 4)."""

    def setUp(self):
        super().setUp()
        start = git(self.repo.root, 'rev-parse', 'HEAD')
        git(self.repo.root, 'update-ref', 'refs/remotes/origin/master', start)
        self.repo.write('sources/B.swift', 'let b = 1\n')
        self.port = self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        self.repo.write('docs/swift-migration/claims.md', 'B landed\n')
        self.repo.commit('Record B')

    def push(self):
        git(self.repo.root, 'update-ref', 'refs/remotes/origin/master', 'HEAD')

    def test_a_failed_lint_is_still_failed_after_the_port_is_pushed(self):
        self.record_all()
        self.record('swift_lints', 'fail', rev=self.port)
        self.record('swift_ast_lints', 'pass', rev=self.port)
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_FAILED, out)
        self.push()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_FAILED, out)

    def test_a_port_pushed_before_its_lints_ran_is_still_owed(self):
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)
        self.push()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)


class RevertThenDocumentTests(LedgerTestCase):
    def test_a_reapplied_port_after_a_documented_revert_is_owed(self):
        self.record_all()
        self.repo.write('sources/B.swift', 'let b = 1\n')
        port = self.repo.commit('Port B\n\nSwift-Port: B kind=port')
        git(self.repo.root, 'revert', '--no-edit', 'HEAD')
        self.repo.write('docs/swift-migration/claims.md', 'B reverted\n')
        self.repo.commit('Record the revert')
        git(self.repo.root, 'revert', '--no-edit', 'HEAD~1')
        self.record_all()
        status, out = self.cli('status')
        self.assertEqual(status, cl.EXIT_OWED, out)
        self.assertIn(port[:10], out)


if __name__ == '__main__':
    unittest.main()
