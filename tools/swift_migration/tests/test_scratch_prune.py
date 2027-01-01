"""Tests for tools/swift_migration/scratch_prune.py, which keeps the
migration's scratch from filling the disk.

Run from the repository root:
    python3 -B tools/swift_migration/tests/test_scratch_prune.py

Everything happens in a temporary directory from the system's temporary
location. A mount point is stood in for by replacing the tool's lstat, so
that no volume has to be mounted.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
TOOL = os.path.join(TOOLS, 'scratch_prune.py')
if TOOLS not in sys.path:
    sys.path.insert(0, TOOLS)

import scratch_prune  # noqa: E402


def write(path, text='x\n'):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(text)


class ScratchTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='scratch-prune-test-'))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.env = dict(os.environ)

    def run_tool(self, *args, env=None):
        return subprocess.run([sys.executable, '-B', TOOL] + list(args), stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, universal_newlines=True, env=env or self.env)


class ClearTests(ScratchTestCase):
    def test_keeps_the_listed_paths_and_removes_the_rest(self):
        top = os.path.join(self.tmp, 'lane', 'tmp')
        write(os.path.join(top, 'codedb', 'cdb-fragments', 'a.json'))
        write(os.path.join(top, 'sanitizers', 'nullability', 'Build', 'product.o'))
        write(os.path.join(top, 'sanitizers', 'nullability', 'ignorelist.txt'))
        write(os.path.join(top, 'sanitizers', 'combined', 'Build', 'product.o'))
        write(os.path.join(top, 'sanitizers', 'runs', 'nullability-20261231-010101', 'test.log'))
        write(os.path.join(top, 'mutation-runs', '20261231-010101', 'record.txt'))
        write(os.path.join(top, 'port-message.txt'))
        errors = []
        freed = scratch_prune.clear_except(top, ('codedb', 'sanitizers/nullability/Build'), errors)
        self.assertEqual(errors, [])
        self.assertGreater(freed, 0)
        found = sorted(os.path.relpath(os.path.join(d, f), top) for d, _, fs in os.walk(top) for f in fs)
        self.assertEqual(found, ['codedb/cdb-fragments/a.json', 'sanitizers/nullability/Build/product.o'])
        self.assertTrue(os.path.isdir(top))

    def test_links_are_removed_and_never_followed(self):
        outside = os.path.join(self.tmp, 'outside')
        write(os.path.join(outside, 'precious.txt'), 'keep me\n')
        top = os.path.join(self.tmp, 'lane', 'tmp')
        write(os.path.join(top, 'real', 'file.txt'))
        os.makedirs(os.path.join(top, 'deep'))
        os.symlink(outside, os.path.join(top, 'link-to-folder'))
        os.symlink(outside, os.path.join(top, 'deep', 'link-inside'))
        os.symlink(os.path.join(outside, 'precious.txt'), os.path.join(top, 'link-to-file'))
        # A kept path that is a link is kept as a link, and a link where a
        # kept path's parent should be is removed without being entered.
        os.symlink(outside, os.path.join(top, 'codedb'))
        os.symlink(outside, os.path.join(top, 'sanitizers'))
        errors = []
        scratch_prune.clear_except(top, ('codedb', 'sanitizers/nullability/Build'), errors)
        self.assertEqual(errors, [])
        self.assertEqual(sorted(os.listdir(top)), ['codedb'])
        self.assertTrue(os.path.islink(os.path.join(top, 'codedb')))
        self.assertEqual(sorted(os.listdir(outside)), ['precious.txt'])

    def test_another_volume_mounted_inside_is_left_alone(self):
        top = os.path.join(self.tmp, 'lane', 'tmp')
        write(os.path.join(top, 'mounted', 'on-the-other-volume.txt'))
        write(os.path.join(top, 'sanitizers', 'mounted', 'inner.txt'))
        write(os.path.join(top, 'sanitizers', 'nullability', 'Build', 'product.o'))
        write(os.path.join(top, 'plain.txt'))
        mounts = {os.path.join(top, 'mounted'), os.path.join(top, 'sanitizers', 'mounted')}
        real_lstat = os.lstat

        def fake_lstat(path):
            st = real_lstat(path)
            if path in mounts:
                values = list(st)
                values[stat_dev_index()] = st.st_dev + 1
                extra = {name: getattr(st, name) for name in ('st_blocks', 'st_blksize', 'st_rdev', 'st_flags')}
                return os.stat_result(values, extra)
            return st

        errors = []
        with mock.patch.object(scratch_prune, '_lstat', fake_lstat):
            scratch_prune.clear_except(top, ('sanitizers/nullability/Build',), errors)
        self.assertEqual(sorted(os.listdir(top)), ['mounted', 'sanitizers'])
        self.assertEqual(os.listdir(os.path.join(top, 'mounted')), ['on-the-other-volume.txt'])
        self.assertEqual(os.listdir(os.path.join(top, 'sanitizers', 'mounted')), ['inner.txt'])
        self.assertEqual(len(errors), 2, errors)
        self.assertIn('another volume', errors[0])

    def test_a_top_that_is_a_link_is_left_alone(self):
        outside = os.path.join(self.tmp, 'outside')
        write(os.path.join(outside, 'precious.txt'))
        os.makedirs(os.path.join(self.tmp, 'lane'))
        top = os.path.join(self.tmp, 'lane', 'tmp')
        os.symlink(outside, top)
        errors = []
        self.assertEqual(scratch_prune.clear_except(top, (), errors), 0)
        self.assertEqual(os.listdir(outside), ['precious.txt'])
        self.assertIn('symbolic link', errors[0])

    def test_an_entry_that_vanishes_before_its_lstat_is_ignored(self):
        # Another process may remove a folder between its listing and its
        # lstat: the top folder itself, or a folder that leads to a kept
        # path. Either is ignored, with no error and nothing raised.
        top = os.path.join(self.tmp, 'lane', 'tmp')
        write(os.path.join(top, 'sanitizers', 'nullability', 'Build', 'product.o'))
        real_lstat = os.lstat
        for vanished in (top, os.path.join(top, 'sanitizers')):
            def fake_lstat(path, vanished=vanished):
                if path == vanished:
                    raise FileNotFoundError(2, 'No such file or directory', path)
                return real_lstat(path)
            errors = []
            with mock.patch.object(scratch_prune, '_lstat', fake_lstat):
                freed = scratch_prune.clear_except(top, ('sanitizers/nullability/Build',), errors)
            self.assertEqual((freed, errors), (0, []), vanished)
        self.assertTrue(os.path.exists(os.path.join(top, 'sanitizers', 'nullability', 'Build', 'product.o')))

    def test_read_only_folders_are_removed(self):
        top = os.path.join(self.tmp, 'tmp')
        write(os.path.join(top, 'ro', 'inner', 'f.txt'))
        os.chmod(os.path.join(top, 'ro', 'inner'), 0o555)
        os.chmod(os.path.join(top, 'ro'), 0o555)
        errors = []
        scratch_prune.clear_except(top, (), errors)
        self.assertEqual(errors, [])
        self.assertEqual(os.listdir(top), [])


def stat_dev_index():
    """The index of st_dev in the sequence an os.stat_result is made from."""
    return 2


def stamp(seconds_ago):
    return time.strftime('%Y%m%d-%H%M%S', time.localtime(time.time() - seconds_ago))


class RunFolderTests(ScratchTestCase):
    def make_runs(self, root, names, finished=True):
        runs = os.path.join(root, 'tmp', 'sanitizers', 'runs')
        for name in names:
            write(os.path.join(runs, name, 'summary.txt' if finished else 'build.log'))
        return runs

    def test_the_newest_three_of_each_mode_are_kept(self):
        root = os.path.join(self.tmp, 'notarepo')
        nullability = ['nullability-2026122%d-010000' % i for i in range(1, 6)]
        combined = ['combined-20261201-010000', 'combined-20261202-010000']
        runs = self.make_runs(root, nullability + combined + ['notes'])
        write(os.path.join(runs, 'README.txt'))
        result = self.run_tool('runs', '--root', root)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(sorted(os.listdir(runs)), sorted(nullability[2:] + combined + ['notes', 'README.txt']))
        self.assertIn('removed 2 old run folder(s)', result.stderr)

    def test_a_run_that_may_still_be_going_is_kept_for_a_day(self):
        root = os.path.join(self.tmp, 'notarepo')
        going = 'thread-' + stamp(2 * 3600)
        abandoned = 'thread-' + stamp(30 * 86400)
        newer = ['thread-' + stamp(s) for s in (3600, 1800, 600)]
        runs = self.make_runs(root, [going, abandoned], finished=False)
        self.make_runs(root, newer)
        removed, _, errors = scratch_prune.prune_sanitizer_runs(root)
        self.assertEqual(errors, [])
        self.assertEqual(removed, [abandoned])
        self.assertEqual(sorted(os.listdir(runs)), sorted([going] + newer))

    def test_a_closing_checks_run_without_its_result_is_kept_for_a_day(self):
        root = os.path.join(self.tmp, 'notarepo')
        base = os.path.join(root, 'tmp', 'closing-checks')
        going, abandoned = stamp(5 * 3600), stamp(3 * 86400)
        newer = [stamp(s) for s in (3600, 1800, 600)]
        for name in (going, abandoned):
            write(os.path.join(base, name, 'combined.log'))
        for name in newer:
            write(os.path.join(base, name, 'result.txt'))
        removed, _, errors = scratch_prune.prune_closing_checks(root)
        self.assertEqual(errors, [])
        self.assertEqual(removed, [abandoned])
        self.assertEqual(sorted(os.listdir(base)), sorted([going] + newer))

    def test_closing_checks_folders_keep_their_other_files(self):
        root = os.path.join(self.tmp, 'notarepo')
        base = os.path.join(root, 'tmp', 'closing-checks')
        stamps = ['2026122%d-230000' % i for i in range(1, 6)]
        for name in stamps:
            write(os.path.join(base, name, 'result.txt'))
        write(os.path.join(base, 'latest-result.txt'))
        write(os.path.join(base, 'runner.lock'))
        write(os.path.join(base, 'Build-x86_64', 'product.o'))
        removed, _, errors = scratch_prune.prune_closing_checks(root)
        self.assertEqual(errors, [])
        self.assertEqual(sorted(removed), stamps[:2])
        self.assertEqual(sorted(os.listdir(base)),
                         sorted(stamps[2:] + ['latest-result.txt', 'runner.lock', 'Build-x86_64']))

    def test_an_unreadable_folder_of_runs_prunes_nothing(self):
        root = os.path.join(self.tmp, 'notarepo')
        names = ['combined-2026122%d-010000' % i for i in range(1, 6)]
        runs = self.make_runs(root, names)
        os.chmod(runs, 0o000)
        self.addCleanup(os.chmod, runs, 0o755)
        removed, _, errors = scratch_prune.prune_sanitizer_runs(root)
        os.chmod(runs, 0o755)
        self.assertEqual(removed, [])
        self.assertIn('nothing pruned', errors[0])
        self.assertEqual(sorted(os.listdir(runs)), names)


class FreeSpaceTests(ScratchTestCase):
    def test_refuses_below_the_floor_with_status_28(self):
        env = dict(self.env, SWIFT_MIGRATION_MIN_FREE_GB='1000000000')
        result = self.run_tool('check-free', '--root', self.tmp, env=env)
        self.assertEqual(result.returncode, 28, result.stderr)
        self.assertIn('below the floor', result.stderr)
        self.assertIn('SWIFT_MIGRATION_MIN_FREE_GB', result.stderr)

    def test_passes_above_the_floor_and_when_turned_off(self):
        for floor in ('0', '0.000001'):
            env = dict(self.env, SWIFT_MIGRATION_MIN_FREE_GB=floor)
            result = self.run_tool('check-free', '--root', self.tmp, env=env)
            self.assertEqual(result.returncode, 0, (floor, result.stderr))

    def test_a_bad_floor_is_a_usage_error(self):
        for value in ('lots', 'inf', 'nan', '-1'):
            env = dict(self.env, SWIFT_MIGRATION_MIN_FREE_GB=value)
            result = self.run_tool('check-free', '--root', self.tmp, env=env)
            self.assertEqual(result.returncode, 2, (value, result.stderr))
            self.assertIn('finite number', result.stderr)


if __name__ == '__main__':
    unittest.main()
