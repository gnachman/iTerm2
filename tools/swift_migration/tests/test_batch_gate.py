"""Tests for tools/swift_migration/batch_gate.py, which gates reviewed
units in batches and lands each as its own commit.

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_batch_gate.py'

Each test makes a scratch repository in the system's temporary directory,
outside every checkout, with no network and without the owner's git
configuration (GIT_CONFIG_GLOBAL=/dev/null, GIT_CONFIG_NOSYSTEM=1). The
project file is the small fixture of test_pbxproj_swap.py with a third
Objective-C file added, and the real pbxproj_swap.py edits it, always
through --project. A unit is made the way an author makes one: in its own
worktree (a lane) from the base commit, with its patch taken as
`lane_clone.py collect` takes it. The orchestrator's checkout stages each
unit the way `collect --to-index` and the skill's collect step do, with
the project-file swap made again there.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL_DIR = os.path.dirname(HERE)
TOOL = os.path.join(TOOL_DIR, 'batch_gate.py')
SWAP = os.path.join(TOOL_DIR, 'pbxproj_swap.py')
if HERE not in sys.path:
    sys.path.insert(0, HERE)

from test_pbxproj_swap import FIXTURE  # noqa: E402

PROJECT = 'iTerm2.xcodeproj/project.pbxproj'
BRIDGE = 'bridge.h'
DIFF_FLAGS = ['--binary', '--no-color', '--no-ext-diff', '--no-textconv', '--no-renames',
              '--src-prefix=a/', '--dst-prefix=b/']


def fixture():
    """The swap test's fixture with Things/Qux.m added beside Baz.m."""
    out = []
    for line in FIXTURE.split('\n'):
        out.append(line)
        if 'Baz.m' in line and '777777777777777777777777' in line and 'isa = PBXBuildFile' in line:
            out.append(line.replace('777777777777777777777777', 'ABABABABABABABABABABABAB')
                       .replace('888888888888888888888888', 'CDCDCDCDCDCDCDCDCDCDCDCD').replace('Baz', 'Qux'))
        elif 'Baz.m' in line and '888888888888888888888888' in line and 'isa = PBXFileReference' in line:
            out.append(line.replace('888888888888888888888888', 'CDCDCDCDCDCDCDCDCDCDCDCD').replace('Baz', 'Qux'))
        elif line.strip() == '888888888888888888888888 /* Baz.m */,':
            out.append(line.replace('888888888888888888888888', 'CDCDCDCDCDCDCDCDCDCDCDCD').replace('Baz', 'Qux'))
        elif line.strip() == '777777777777777777777777 /* Baz.m in Sources */,':
            out.append(line.replace('777777777777777777777777', 'ABABABABABABABABABABABAB').replace('Baz', 'Qux'))
    return '\n'.join(out)


def env():
    e = {
        'PATH': '/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin',
        'HOME': os.environ.get('HOME', '/nonexistent'),
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_CONFIG_NOSYSTEM': '1',
        'LANG': 'en_US.UTF-8',
        'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@example.invalid',
        'GIT_COMMITTER_NAME': 't', 'GIT_COMMITTER_EMAIL': 't@example.invalid',
    }
    return e


def run(cwd, *args, check=True, data=None):
    p = subprocess.run(list(args), cwd=cwd, env=env(), input=data, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, universal_newlines=True)
    if check and p.returncode != 0:
        raise AssertionError('%s failed in %s (%d): %s %s' % (' '.join(args), cwd, p.returncode,
                                                             p.stdout, p.stderr))
    return p


def git(cwd, *args, check=True):
    return run(cwd, 'git', '-c', 'rerere.enabled=false', *args, check=check)


BRIDGE_LINES = ['#import "L%02d.h"' % i for i in range(1, 21)]

UNITS = {
    'Foo': {'delete': ['Things/Foo.m', 'Things/Foo.h'], 'add': 'Things/Foo.swift',
            'swap': '--m Things/Foo.m --h Things/Foo.h --swift Things/Foo.swift'},
    'Baz': {'delete': ['Things/Baz.m'], 'add': 'Things/Baz.swift',
            'swap': '--m Things/Baz.m --swift Things/Baz.swift'},
    'Qux': {'delete': ['Things/Qux.m'], 'add': 'Things/Qux.swift',
            'swap': '--m Things/Qux.m --swift Things/Qux.swift'},
}


class BatchGateTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='batch_gate_test.')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.root = os.path.join(self.tmp, 'checkout')
        os.makedirs(os.path.join(self.root, 'iTerm2.xcodeproj'))
        os.makedirs(os.path.join(self.root, 'Things'))
        os.makedirs(os.path.join(self.root, 'docs', 'swift-migration', 'units'))
        self.write(PROJECT, fixture())
        for name in ('Foo.m', 'Foo.h', 'Baz.m', 'Qux.m', 'Bar.swift'):
            self.write('Things/' + name, '// %s\n' % name)
        self.write(BRIDGE, '\n'.join(BRIDGE_LINES) + '\n')
        self.write('docs/swift-migration/units/.keep', '')
        self.write('.gitignore', 'tmp/\n')
        git(self.root, 'init', '-q', '-b', 'master')
        git(self.root, 'add', '-A')
        git(self.root, 'commit', '-q', '-m', 'base')
        self.lanes = 0

    # helpers -----------------------------------------------------------

    def write(self, rel, text, root=None):
        path = os.path.join(root or self.root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            f.write(text)

    def read(self, rel, root=None):
        with open(os.path.join(root or self.root, rel)) as f:
            return f.read()

    def tool(self, *args, check=True, expect=0):
        p = run(self.root, sys.executable, TOOL, '--root', self.root, '--swap-tool', SWAP, *args, check=False)
        if check:
            self.assertEqual(p.returncode, expect, 'batch_gate %s: %s %s' % (' '.join(args), p.stdout, p.stderr))
        return p

    def lane(self):
        self.lanes += 1
        path = os.path.join(self.tmp, 'lane%d' % self.lanes)
        git(self.root, 'worktree', 'add', '-q', '--detach', path, 'HEAD')
        return path

    def bridge_edit(self, text, edit):
        lines = text.rstrip('\n').split('\n')
        kind, arg = edit
        if kind == 'remove':
            lines.remove(arg)
        elif kind == 'after':
            anchor, new = arg
            lines.insert(lines.index(anchor) + 1, new)
        return '\n'.join(lines) + '\n'

    def make_unit(self, name, bridge=None, dossier=False, swift='// swift v1\n', lane=None):
        """Makes the unit in a lane from HEAD the way an author does and
        returns the patch file, as lane_clone.py collect writes it."""
        spec = UNITS[name]
        lane = lane or self.lane()
        for path in spec['delete']:
            git(lane, 'rm', '-q', path)
        self.write(spec['add'], swift, root=lane)
        git(lane, 'add', spec['add'])
        if bridge is not None:
            self.write(BRIDGE, self.bridge_edit(self.read(BRIDGE, root=lane), bridge), root=lane)
            git(lane, 'add', BRIDGE)
        if dossier:
            self.write('docs/swift-migration/units/%s.md' % name, 'dossier of %s\n' % name, root=lane)
            git(lane, 'add', 'docs/swift-migration/units/%s.md' % name)
        run(lane, sys.executable, SWAP, '--project', os.path.join(lane, PROJECT), *spec['swap'].split())
        git(lane, 'add', PROJECT)
        base = git(lane, 'rev-parse', 'HEAD').stdout.strip()
        patch = os.path.join(self.tmp, '%s-%d.patch' % (name, self.lanes))
        with open(patch, 'w') as f:
            f.write(git(lane, 'diff', '--cached', *(DIFF_FLAGS + [base])).stdout)
        return patch

    def stage(self, name, patch, hand_bridge=None, swap=None):
        """Stages the unit in the checkout as `collect --to-index` and the
        skill's collect step do; hand_bridge is the bridging header to
        write by hand when the apply conflicts."""
        p = git(self.root, 'apply', '--index', '--3way', '--exclude=' + PROJECT, patch, check=False)
        if p.returncode != 0:
            self.assertIsNotNone(hand_bridge, 'unexpected conflict collecting %s: %s' % (name, p.stderr))
            self.write(BRIDGE, hand_bridge)
            git(self.root, 'add', BRIDGE)
        run(self.root, sys.executable, SWAP, '--project', os.path.join(self.root, PROJECT),
            *(swap or UNITS[name]['swap']).split())
        git(self.root, 'add', PROJECT)

    def collect(self, name, patch, path='light', hand_bridge=None):
        """Stages the unit, then records it, in the order the collect step
        uses."""
        self.stage(name, patch, hand_bridge=hand_bridge)
        self.tool('save', name, '--path', path, '--patch', patch, '--swap', UNITS[name]['swap'])

    def gate(self):
        """The gate lane: HEAD with the batch patch applied, as
        `lane_clone.py acquire --full-suite --apply-patch` makes it."""
        lane = self.lane()
        git(lane, 'apply', '--index', os.path.join(self.root, 'tmp', 'batch', 'batch.patch'))
        return lane

    def message(self, name):
        path = os.path.join(self.tmp, name + '.msg')
        self.write(path, 'Port %s\n\nSwift-Port: %s kind=port\n' % (name, name))
        return path

    def committed(self, rev):
        return set(git(self.root, 'show', '--name-only', '--format=', rev).stdout.split())

    def staged(self):
        return set(git(self.root, 'diff', '--cached', '--name-only', 'HEAD').stdout.split())

    def state(self):
        return (git(self.root, 'rev-parse', 'HEAD').stdout, git(self.root, 'write-tree').stdout,
                git(self.root, 'status', '--porcelain', '--untracked-files=no').stdout,
                git(self.root, 'diff').stdout)

    def state_of(self, name):
        with open(os.path.join(self.root, 'tmp', 'units', name + '.json')) as f:
            return json.load(f)['state']

    def head(self, rev='HEAD'):
        return git(self.root, 'rev-parse', rev).stdout.strip()

    def write_hook(self, body):
        hook = os.path.join(self.root, '.git', 'hooks', 'pre-commit')
        os.makedirs(os.path.dirname(hook), exist_ok=True)
        with open(hook, 'w') as f:
            f.write('#!/bin/sh\n' + body)
        os.chmod(hook, 0o755)

    def project_changes_naming(self, name):
        """The lines your index adds to or removes from HEAD's project file
        that name name: none once that unit's swap is HEAD's own."""
        diff = git(self.root, 'diff', '--cached', 'HEAD', '--', PROJECT).stdout.splitlines()
        return [l for l in diff if l[:1] in '+-' and l[:3] not in ('+++', '---') and name in l]

    def messages(self, *names):
        args = []
        for name in names:
            args += ['--message', name, self.message(name)]
        return args

    def land_batch(self, *names):
        lane = self.gate()
        self.tool('passed', '--lane', lane)
        args = []
        for name in names:
            args += ['--message', name, self.message(name)]
        self.tool('land', *args)

    # tests --------------------------------------------------------------

    def test_two_units_editing_one_file_land_separately_and_a_staged_unit_survives(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]), dossier=True)
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), dossier=False)
        qux = self.make_unit('Qux', bridge=('after', (BRIDGE_LINES[9], '#import "Qux.h"')))
        self.collect('Foo', foo, path='light')
        self.collect('Baz', baz, path='trivial')
        self.collect('Qux', qux, path='trivial')
        base = git(self.root, 'rev-parse', 'HEAD').stdout.strip()
        before = self.state()
        self.tool('assemble', 'Foo', 'Baz')
        self.assertEqual(self.state(), before, 'assemble must not touch the index, the tree or HEAD')
        self.land_batch('Foo', 'Baz')
        # Each commit holds exactly its unit: deletions, the new Swift file,
        # its bridging line and its swap; never the light path's dossier.
        self.assertEqual(self.committed('HEAD~1'),
                         {'Things/Foo.m', 'Things/Foo.h', 'Things/Foo.swift', BRIDGE, PROJECT})
        self.assertEqual(self.committed('HEAD'), {'Things/Baz.m', 'Things/Baz.swift', BRIDGE, PROJECT})
        self.assertEqual(git(self.root, 'rev-parse', 'HEAD~2').stdout.strip(), base)
        head_bridge = git(self.root, 'show', 'HEAD:' + BRIDGE).stdout
        self.assertNotIn(BRIDGE_LINES[4], head_bridge)
        self.assertNotIn(BRIDGE_LINES[14], head_bridge)
        self.assertNotIn('Qux', head_bridge)
        head_project = git(self.root, 'show', 'HEAD:' + PROJECT).stdout
        self.assertIn('Foo.swift', head_project)
        self.assertIn('Baz.swift', head_project)
        self.assertIn('Qux.m', head_project)
        # The clean-up leaves exactly Qux, still staged, and Foo's dossier.
        self.tool('cleanup')
        self.assertEqual(self.staged(), {'Things/Qux.m', 'Things/Qux.swift', BRIDGE, PROJECT,
                                         'docs/swift-migration/units/Foo.md'})
        index_bridge = git(self.root, 'show', ':' + BRIDGE).stdout
        self.assertEqual(index_bridge, self.bridge_edit(head_bridge, ('after', (BRIDGE_LINES[9],
                                                                               '#import "Qux.h"'))))
        self.assertEqual(self.read(BRIDGE), index_bridge)
        index_project = git(self.root, 'show', ':' + PROJECT).stdout
        self.assertIn('Qux.swift', index_project)
        self.assertNotIn('Qux.m', index_project)
        self.assertIn('Foo.swift', index_project)
        self.assertEqual(git(self.root, 'diff').stdout, '', 'the working tree must match the index')
        # At Foo's close its dossier leaves the index and is kept aside.
        self.tool('drop', 'Foo')
        self.assertNotIn('docs/swift-migration/units/Foo.md', self.staged())
        self.assertTrue(os.path.exists(os.path.join(
            self.root, 'tmp/units/Foo.left-out/docs/swift-migration/units/Foo.md')))

    def test_adjacent_lines_conflict_hand_merge_kept_way_back_then_batch_of_one(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]), dossier=True)
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]))
        self.collect('Foo', foo)
        merged = self.bridge_edit(self.bridge_edit(git(self.root, 'show', 'HEAD:' + BRIDGE).stdout,
                                                  ('remove', BRIDGE_LINES[4])),
                                  ('remove', BRIDGE_LINES[5]))
        self.collect('Baz', baz, path='trivial', hand_bridge=merged)
        self.assertEqual(git(self.root, 'show', ':' + BRIDGE).stdout, merged)
        p = self.tool('assemble', 'Foo', 'Baz')
        self.assertIn('left out Baz', p.stderr)
        self.land_batch('Foo')
        self.assertEqual(self.committed('HEAD'),
                         {'Things/Foo.m', 'Things/Foo.h', 'Things/Foo.swift', BRIDGE, PROJECT})
        p = self.tool('cleanup')
        self.assertIn('Baz no longer applies on HEAD', p.stderr)
        self.assertEqual(git(self.root, 'show', ':' + BRIDGE).stdout, merged, 'the hand merge is kept')
        self.assertEqual(self.read(BRIDGE), merged)
        # The way back: the author applies the saved patch in a lane at the
        # new HEAD, resolves the conflict with its own change only, and
        # hands back a new patch.
        lane = self.lane()
        p = git(lane, 'apply', '--index', '--3way', '--exclude=' + PROJECT,
                os.path.join(self.root, 'tmp/units/Baz.patch'), check=False)
        self.assertNotEqual(p.returncode, 0)
        resolved = self.bridge_edit(git(lane, 'show', 'HEAD:' + BRIDGE).stdout, ('remove', BRIDGE_LINES[5]))
        self.write(BRIDGE, resolved, root=lane)
        git(lane, 'add', BRIDGE)
        run(lane, sys.executable, SWAP, '--project', os.path.join(lane, PROJECT), *UNITS['Baz']['swap'].split())
        git(lane, 'add', PROJECT)
        new = os.path.join(self.tmp, 'Baz-new.patch')
        with open(new, 'w') as f:
            f.write(git(lane, 'diff', '--cached', *(DIFF_FLAGS + ['HEAD'])).stdout)
        self.tool('same-lines', os.path.join(self.root, 'tmp/units/Baz.patch'), new)
        self.tool('replace', 'Baz', '--patch', new)
        self.assertEqual(git(self.root, 'show', ':' + BRIDGE).stdout, resolved)
        self.tool('assemble', 'Baz')
        self.land_batch('Baz')
        self.assertEqual(self.committed('HEAD'), {'Things/Baz.m', 'Things/Baz.swift', BRIDGE, PROJECT})
        self.tool('cleanup')
        self.assertEqual(self.staged(), {'docs/swift-migration/units/Foo.md'})

    def test_a_changed_way_back_replaces_the_stale_copy_in_the_index(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]), swift='// swift v1\n')
        self.collect('Foo', foo)
        merged = self.bridge_edit(self.bridge_edit(git(self.root, 'show', 'HEAD:' + BRIDGE).stdout,
                                                  ('remove', BRIDGE_LINES[4])),
                                  ('remove', BRIDGE_LINES[5]))
        self.collect('Baz', baz, path='trivial', hand_bridge=merged)
        self.tool('assemble', 'Foo', 'Baz')
        self.land_batch('Foo')
        self.tool('cleanup')
        lane = self.lane()
        new = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]), swift='// swift v2\n', lane=lane)
        p = self.tool('same-lines', os.path.join(self.root, 'tmp/units/Baz.patch'), new, expect=1)
        self.assertIn('a fresh review is due', p.stdout)
        self.tool('replace', 'Baz', '--patch', new)
        self.assertEqual(git(self.root, 'show', ':Things/Baz.swift').stdout, '// swift v2\n')
        self.tool('assemble', 'Baz')
        self.land_batch('Baz')
        self.tool('cleanup')
        self.assertEqual(self.staged(), set(), 'nothing stale may stay staged after the unit landed')
        self.assertEqual(git(self.root, 'show', 'HEAD:Things/Baz.swift').stdout, '// swift v2\n')

    def test_land_refuses_without_a_recorded_pass(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.tool('assemble', 'Foo')
        p = self.tool('land', '--message', 'Foo', self.message('Foo'), expect=3)
        self.assertIn('not recorded as passed', p.stderr)

    def test_passed_and_land_refuse_when_head_moved(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.tool('assemble', 'Foo')
        lane = self.gate()
        self.write('other.txt', 'x\n')
        git(self.root, 'add', 'other.txt')
        git(self.root, 'commit', '-q', '-m', 'foreign', '--', 'other.txt')
        p = self.tool('passed', '--lane', lane, expect=3)
        self.assertIn('HEAD moved', p.stderr)

    def test_land_refuses_after_a_foreign_commit_between_the_batch_commits(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]))
        self.collect('Foo', foo)
        self.collect('Baz', baz)
        self.tool('assemble', 'Foo', 'Baz')
        lane = self.gate()
        self.tool('passed', '--lane', lane)
        # A hook that refuses the second commit stops the landing part way.
        hook = os.path.join(self.root, '.git', 'hooks', 'pre-commit')
        os.makedirs(os.path.dirname(hook), exist_ok=True)
        base = git(self.root, 'rev-parse', 'HEAD').stdout.strip()
        with open(hook, 'w') as f:
            f.write('#!/bin/sh\n[ "$(git rev-parse HEAD)" = "%s" ] && exit 0\n'
                    '[ -e "%s/stop" ] && exit 1\nexit 0\n' % (base, self.root))
        os.chmod(hook, 0o755)
        self.write('stop', '')
        msgs = ['--message', 'Foo', self.message('Foo'), '--message', 'Baz', self.message('Baz')]
        self.tool('land', *msgs, expect=1)
        self.assertEqual(git(self.root, 'rev-parse', 'HEAD~1').stdout.strip(), base)
        os.unlink(os.path.join(self.root, 'stop'))
        self.write('other.txt', 'x\n')
        git(self.root, 'add', 'other.txt')
        git(self.root, 'commit', '-q', '-m', 'foreign', '--', 'other.txt')
        foreign = self.head()
        p = self.tool('land', *msgs, expect=3)
        self.assertIn('something else was committed', p.stderr)
        self.assertIn('batch_gate.py abandon', p.stderr)
        # The way forward: end the batch where it stopped, then gate Baz
        # again on the new HEAD.
        self.tool('abandon')
        self.tool('assemble', 'Baz')
        self.land_batch('Baz')
        self.assertEqual(self.head('HEAD~1'), foreign)
        self.assertEqual(self.staged(), set())

    def test_land_resumes_where_a_refused_commit_stopped_it(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]))
        self.collect('Foo', foo)
        self.collect('Baz', baz)
        self.tool('assemble', 'Foo', 'Baz')
        lane = self.gate()
        self.tool('passed', '--lane', lane)
        hook = os.path.join(self.root, '.git', 'hooks', 'pre-commit')
        base = git(self.root, 'rev-parse', 'HEAD').stdout.strip()
        with open(hook, 'w') as f:
            f.write('#!/bin/sh\n[ "$(git rev-parse HEAD)" = "%s" ] && exit 0\n'
                    '[ -e "%s/stop" ] && exit 1\nexit 0\n' % (base, self.root))
        os.chmod(hook, 0o755)
        self.write('stop', '')
        msgs = ['--message', 'Foo', self.message('Foo'), '--message', 'Baz', self.message('Baz')]
        self.tool('land', *msgs, expect=1)
        os.unlink(os.path.join(self.root, 'stop'))
        self.tool('land', *msgs)
        self.assertEqual(git(self.root, 'rev-parse', 'HEAD~2').stdout.strip(), base)

    def test_a_failed_assemble_leaves_index_tree_and_head_untouched(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        self.collect('Foo', foo)
        # Recorded with a swap the tool refuses on HEAD's project file.
        rec_path = os.path.join(self.root, 'tmp/units/Foo.json')
        with open(rec_path) as f:
            text = f.read()
        with open(rec_path, 'w') as f:
            f.write(text.replace('--m Things/Foo.m', '--m Things/Nope.m'))
        before = self.state()
        p = self.tool('assemble', 'Foo', expect=4)
        self.assertIn('no unit could be assembled', p.stderr)
        self.assertEqual(self.state(), before)

    def test_a_unit_that_does_not_apply_is_left_out_whole(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]))
        self.collect('Foo', foo)
        merged = self.bridge_edit(self.bridge_edit(git(self.root, 'show', 'HEAD:' + BRIDGE).stdout,
                                                  ('remove', BRIDGE_LINES[4])),
                                  ('remove', BRIDGE_LINES[5]))
        self.collect('Baz', baz, hand_bridge=merged)
        self.tool('assemble', 'Foo', 'Baz')
        patch = self.read('tmp/batch/batch.patch')
        # No part of the left-out unit reaches the gate: not its files, not
        # its bridging line, not its swap.
        self.assertNotIn('b/Things/Baz', patch)
        self.assertNotIn('-%s' % BRIDGE_LINES[5], patch)
        self.assertNotIn('Baz.swift', patch)

    def test_a_review_patch_leaves_the_gate_assembly_alone(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14])))
        self.tool('assemble', 'Foo')
        lane = self.gate()
        self.tool('passed', '--lane', lane)
        review = os.path.join(self.tmp, 'review.patch')
        self.tool('assemble', 'Baz', '--patch-only', review)
        self.assertIn('b/Things/Baz.swift', self.read(review))
        self.assertNotIn('b/Things/Foo.swift', self.read(review))
        self.tool('land', '--message', 'Foo', self.message('Foo'))
        self.assertEqual(self.committed('HEAD'),
                         {'Things/Foo.m', 'Things/Foo.h', 'Things/Foo.swift', BRIDGE, PROJECT})

    def test_assemble_caps_a_batch_at_four(self):
        p = self.tool('assemble', 'A', 'B', 'C', 'D', 'E', expect=2)
        self.assertIn('at most 4', p.stderr)

    def test_save_needs_the_swap_for_a_project_change(self):
        foo = self.make_unit('Foo')
        p = self.tool('save', 'Foo', '--path', 'light', '--patch', foo, expect=2)
        self.assertIn('--swap', p.stderr)

    def test_save_names_a_unit_given_as_a_path_flatly(self):
        foo = self.make_unit('Foo')
        self.stage('Foo', foo)
        self.tool('save', 'sources/Things/Foo.m', '--path', 'trivial', '--patch', foo, '--swap',
                  UNITS['Foo']['swap'])
        self.assertTrue(os.path.exists(os.path.join(self.root, 'tmp/units/Foo.m.patch')))

    def test_a_full_path_dossier_rides_in_the_commit(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]), dossier=True)
        self.collect('Foo', foo, path='full')
        self.tool('assemble', 'Foo')
        self.land_batch('Foo')
        self.assertIn('docs/swift-migration/units/Foo.md', self.committed('HEAD'))

    def test_same_lines_ignores_context_but_not_an_own_line(self):
        old = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]))
        # The same change made on a tree where the neighbouring line is gone:
        # only context differs.
        git(self.root, 'rm', '-q', '--cached', BRIDGE)
        self.write(BRIDGE, self.bridge_edit(self.read(BRIDGE), ('remove', BRIDGE_LINES[4])))
        git(self.root, 'add', BRIDGE)
        git(self.root, 'commit', '-q', '-m', 'neighbour')
        rebased = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]))
        self.tool('same-lines', old, rebased)
        changed = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]), swift='// swift v2\n')
        self.tool('same-lines', old, changed, expect=1)
        # A dossier written on the way back does not count.
        with_dossier = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]), dossier=True)
        self.tool('same-lines', old, with_dossier)


    # Records never go stale. ---------------------------------------------

    def test_a_unit_landed_outside_the_tool_is_reconciled_and_blocks_nothing(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        self.collect('Foo', foo, path='trivial')
        git(self.root, 'commit', '-q', '-m', 'Foo', '--', 'Things/Foo.m', 'Things/Foo.h',
            'Things/Foo.swift', BRIDGE, PROJECT)
        p = self.tool('list')
        self.assertIn('Foo is already in HEAD', p.stderr)
        self.assertEqual(self.state_of('Foo'), 'landed')
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]))
        qux = self.make_unit('Qux', bridge=('remove', BRIDGE_LINES[6]))
        self.collect('Baz', baz, path='trivial')
        merged = self.bridge_edit(git(self.root, 'show', ':' + BRIDGE).stdout, ('remove', BRIDGE_LINES[6]))
        self.collect('Qux', qux, path='trivial', hand_bridge=merged)
        p = self.tool('assemble', 'Baz', 'Qux')
        self.assertIn('left out Qux', p.stderr)
        self.tool('passed', '--lane', self.gate())
        p = self.tool('land', *self.messages('Baz'))
        self.assertIn('Qux no longer applies on HEAD', p.stderr)
        self.assertNotIn('Foo', p.stderr)
        self.assertEqual(self.project_changes_naming('Foo'), [])
        lane = self.lane()
        new = self.make_unit('Qux', bridge=('remove', BRIDGE_LINES[6]), lane=lane)
        self.tool('replace', 'Qux', '--patch', new)
        self.tool('assemble', 'Qux')
        self.land_batch('Qux')
        self.assertEqual(self.staged(), set())

    def test_a_unit_taken_out_of_the_index_by_the_clean_stop_is_marked_absent(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]), dossier=True)
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]))
        self.collect('Foo', foo)
        self.collect('Baz', baz)
        # The clean stop returns the checkout to the last commit.
        git(self.root, 'reset', '-q', '--hard')
        p = self.tool('list')
        self.assertIn('Foo is in neither HEAD nor your index', p.stderr)
        self.assertEqual(self.state_of('Foo'), 'absent')
        self.assertEqual(self.state_of('Baz'), 'absent')
        p = self.tool('assemble', 'Foo', expect=3)
        self.assertIn('absent', p.stderr)
        p = self.tool('cleanup')
        self.assertNotIn('no longer applies', p.stderr)
        # The next session resumes Baz: collected and recorded again.
        self.collect('Baz', baz)
        self.tool('assemble', 'Baz')
        self.land_batch('Baz')
        self.assertEqual(self.staged(), set())

    def test_a_unit_parked_by_hand_beside_a_staged_one_is_marked_absent(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]))
        self.collect('Foo', foo)
        self.collect('Baz', baz)
        # Foo is taken out by hand: its own files and its bridging line go
        # back to HEAD's, Baz's change stays.
        git(self.root, 'rm', '-q', '-f', 'Things/Foo.swift')
        git(self.root, 'checkout', 'HEAD', '--', 'Things/Foo.m', 'Things/Foo.h', PROJECT)
        self.write(BRIDGE, self.bridge_edit(git(self.root, 'show', 'HEAD:' + BRIDGE).stdout,
                                            ('remove', BRIDGE_LINES[14])))
        git(self.root, 'add', BRIDGE)
        run(self.root, sys.executable, SWAP, '--project', os.path.join(self.root, PROJECT),
            *UNITS['Baz']['swap'].split())
        git(self.root, 'add', PROJECT)
        self.tool('list')
        self.assertEqual(self.state_of('Foo'), 'absent')
        self.assertEqual(self.state_of('Baz'), 'staged')
        self.tool('assemble', 'Baz')
        self.land_batch('Baz')
        self.assertEqual(self.staged(), set())

    def test_save_refuses_a_unit_whose_change_is_not_in_the_index(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        p = self.tool('save', 'Foo', '--path', 'light', '--patch', foo, '--swap', UNITS['Foo']['swap'],
                      expect=3)
        self.assertIn('collect', p.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.root, 'tmp/units/Foo.json')))

    # A batch stopped part way. -------------------------------------------

    def test_a_batch_whose_later_commit_is_refused_is_abandoned_and_the_rest_gated_again(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// REFUSED-CONTENT swift\n')
        qux = self.make_unit('Qux', bridge=('after', (BRIDGE_LINES[9], '#import "Qux.h"')))
        self.collect('Foo', foo)
        self.collect('Baz', baz)
        self.collect('Qux', qux)
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        base = self.head()
        # A content check, as the repository's pre-commit hook makes.
        self.write_hook('git diff --cached | grep -q REFUSED-CONTENT && exit 1\nexit 0\n')
        msgs = self.messages('Foo', 'Baz')
        p = self.tool('land', *msgs, expect=1)
        self.assertIn('batch_gate.py abandon', p.stderr)
        self.assertEqual(self.head('HEAD~1'), base)
        p = self.tool('assemble', 'Baz', expect=3)
        self.assertIn('abandon', p.stderr)
        self.tool('abandon')
        self.assertEqual(self.state_of('Foo'), 'landed')
        self.assertEqual(self.state_of('Baz'), 'staged')
        self.assertEqual(self.staged(), {'Things/Baz.m', 'Things/Baz.swift', 'Things/Qux.m', 'Things/Qux.swift',
                                         BRIDGE, PROJECT})
        self.assertEqual(self.project_changes_naming('Foo'), [])
        self.assertEqual(git(self.root, 'diff').stdout, '')
        # The author fixes Baz at the new HEAD, and it is gated again.
        new = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// good swift\n')
        self.tool('replace', 'Baz', '--patch', new)
        self.tool('assemble', 'Baz')
        self.land_batch('Baz')
        self.assertEqual(self.head('HEAD~2'), base)
        self.assertEqual(git(self.root, 'show', 'HEAD:Things/Baz.swift').stdout, '// good swift\n')
        self.assertEqual(self.staged(), {'Things/Qux.m', 'Things/Qux.swift', BRIDGE, PROJECT})

    def test_land_adopts_a_commit_made_just_before_a_crash(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14])))
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        base = self.head()
        with open(os.path.join(self.root, 'tmp/batch/assembly.json')) as f:
            trees = json.load(f)['trees']
        # Foo's commit was made, and the tool stopped before recording it.
        commit = git(self.root, 'commit-tree', trees[1], '-p', base, '-m', 'Port Foo').stdout.strip()
        git(self.root, 'update-ref', 'HEAD', commit)
        self.tool('land', *self.messages('Foo', 'Baz'))
        self.assertEqual(self.head('HEAD~1'), commit)
        self.assertEqual(self.head('HEAD~2'), base)
        self.assertEqual(self.state_of('Foo'), 'landed')
        self.assertEqual(self.state_of('Baz'), 'landed')

    # passed checks the lane. ----------------------------------------------

    def test_passed_refuses_a_lane_holding_more_than_the_assembly(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.tool('assemble', 'Foo')
        lane = self.gate()
        self.write('extra.txt', 'x\n', root=lane)
        git(lane, 'add', 'extra.txt')
        p = self.tool('passed', '--lane', lane, expect=3)
        self.assertIn('does not hold this assembly\'s tree', p.stderr)

    def test_passed_refuses_a_lane_on_another_commit(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.tool('assemble', 'Foo')
        lane = self.lane()
        self.write('extra.txt', 'x\n', root=lane)
        git(lane, 'add', 'extra.txt')
        git(lane, 'commit', '-q', '-m', 'elsewhere')
        git(lane, 'apply', '--index', os.path.join(self.root, 'tmp', 'batch', 'batch.patch'))
        git(lane, 'rm', '-q', '--cached', 'extra.txt')
        p = self.tool('passed', '--lane', lane, expect=3)
        self.assertIn('not at the assembly\'s base', p.stderr)

    def test_passed_refuses_a_lane_with_a_change_its_index_does_not_hold(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.tool('assemble', 'Foo')
        lane = self.gate()
        self.write('Things/Foo.swift', '// edited\n', root=lane)
        p = self.tool('passed', '--lane', lane, expect=3)
        self.assertIn('changes in its working tree', p.stderr)

    # Unstaged edits are never overwritten. --------------------------------

    def test_cleanup_refuses_to_overwrite_an_unstaged_edit(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// REFUSED-CONTENT\n'))
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        self.write_hook('git diff --cached | grep -q REFUSED-CONTENT && exit 1\nexit 0\n')
        self.tool('land', *self.messages('Foo', 'Baz'), expect=1)
        p = self.tool('drop', 'Foo', expect=3)
        self.assertIn('cleanup first', p.stderr)
        mine = self.read(BRIDGE) + '// mine\n'
        self.write(BRIDGE, mine)
        p = self.tool('cleanup', expect=3)
        self.assertIn('working tree', p.stderr)
        self.assertIn(BRIDGE, p.stderr)
        self.assertEqual(self.read(BRIDGE), mine)

    def test_land_refuses_before_its_first_commit_when_an_unstaged_edit_would_be_lost(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.tool('assemble', 'Foo')
        self.tool('passed', '--lane', self.gate())
        base = self.head()
        mine = self.read(BRIDGE) + '// mine\n'
        self.write(BRIDGE, mine)
        p = self.tool('land', *self.messages('Foo'), expect=3)
        self.assertIn(BRIDGE, p.stderr)
        self.assertEqual(self.head(), base)
        self.assertEqual(self.read(BRIDGE), mine)

    def test_replace_and_drop_refuse_to_overwrite_an_unstaged_edit(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14])))
        new = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// swift v2\n')
        self.write('Things/Baz.swift', '// mine\n')
        p = self.tool('replace', 'Baz', '--patch', new, expect=3)
        self.assertIn('Things/Baz.swift', p.stderr)
        self.assertEqual(self.read('Things/Baz.swift'), '// mine\n')
        p = self.tool('drop', 'Baz', expect=3)
        self.assertIn('Things/Baz.swift', p.stderr)
        self.assertEqual(self.read('Things/Baz.swift'), '// mine\n')
        self.assertEqual(self.state_of('Baz'), 'staged')

    # replace. -------------------------------------------------------------

    def test_replace_can_move_a_unit_to_the_full_path(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]), dossier=True)
        self.collect('Foo', foo, path='light')
        self.tool('replace', 'Foo', '--patch', foo, '--path', 'full')
        self.tool('assemble', 'Foo')
        self.land_batch('Foo')
        self.assertIn('docs/swift-migration/units/Foo.md', self.committed('HEAD'))

    def test_an_interrupted_replace_keeps_the_first_patch_as_the_old_one(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        new = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]), swift='// swift v2\n')
        saved = os.path.join(self.root, 'tmp/units/Foo.patch')
        original = self.read(saved)
        # A replace that stopped after copying the new patch in, before it
        # recorded the unit again.
        shutil.copyfile(saved, saved + '.old')
        shutil.copyfile(new, saved)
        self.tool('replace', 'Foo', '--patch', new)
        self.assertEqual(self.read(saved + '.old'), original)
        self.assertEqual(self.read(saved), self.read(new))

    def test_land_refuses_when_a_unit_was_collected_again_after_the_gate(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14])))
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        base = self.head()
        new = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// swift v2\n')
        self.tool('replace', 'Baz', '--patch', new)
        p = self.tool('land', *self.messages('Foo', 'Baz'), expect=3)
        self.assertIn('collected again', p.stderr)
        self.assertEqual(self.head(), base)

    # land. ----------------------------------------------------------------

    def test_land_takes_the_flat_name_of_a_unit_saved_by_path(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        self.stage('Foo', foo)
        self.tool('save', 'Things/Foo.m', '--path', 'trivial', '--patch', foo, '--swap', UNITS['Foo']['swap'])
        self.tool('assemble', 'Things/Foo.m')
        self.tool('passed', '--lane', self.gate())
        self.tool('land', '--message', 'Foo.m', self.message('Foo'))
        self.assertIn('Things/Foo.swift', self.committed('HEAD'))

    def test_land_ends_with_the_cleanup(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Qux', self.make_unit('Qux', bridge=('after', (BRIDGE_LINES[9], '#import "Qux.h"'))))
        self.tool('assemble', 'Foo')
        self.land_batch('Foo')
        self.assertEqual(self.staged(), {'Things/Qux.m', 'Things/Qux.swift', BRIDGE, PROJECT})
        self.assertEqual(self.project_changes_naming('Foo'), [])
        self.assertEqual(git(self.root, 'diff').stdout, '')

    # save checks the swap. ------------------------------------------------

    def test_save_refuses_swap_arguments_that_do_not_make_the_authors_change(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        self.stage('Foo', foo)
        p = self.tool('save', 'Foo', '--path', 'light', '--patch', foo, '--swap',
                      '--m Things/Foo.m --swift Things/Foo.swift', expect=3)
        self.assertIn('Foo.h', p.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.root, 'tmp/units/Foo.json')))

    # Round 5. -------------------------------------------------------------

    def test_land_refuses_a_unit_dropped_after_the_gate(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14])))
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        base = self.head()
        self.tool('drop', 'Baz')
        p = self.tool('land', *self.messages('Foo', 'Baz'), expect=3)
        self.assertIn('Baz was marked dropped', p.stderr)
        self.assertEqual(self.head(), base)

    def test_cleanup_refuses_to_overwrite_an_untracked_file_where_the_index_has_none(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// REFUSED-CONTENT\n'))
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        self.write_hook('git diff --cached | grep -q REFUSED-CONTENT && exit 1\nexit 0\n')
        self.tool('land', *self.messages('Foo', 'Baz'), expect=1)
        # Foo deleted Things/Foo.m; a file written there by hand is not in
        # the index, and the clean-up would remove it.
        self.write('Things/Foo.m', '// mine\n')
        p = self.tool('cleanup', expect=3)
        self.assertIn('Things/Foo.m', p.stderr)
        self.assertEqual(self.read('Things/Foo.m'), '// mine\n')

    def test_a_refused_abandon_keeps_the_assembly_and_changes_nothing(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// REFUSED-CONTENT\n'))
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        self.write_hook('git diff --cached | grep -q REFUSED-CONTENT && exit 1\nexit 0\n')
        self.tool('land', *self.messages('Foo', 'Baz'), expect=1)
        original = self.read(BRIDGE)
        self.write(BRIDGE, original + '// mine\n')
        p = self.tool('abandon', expect=3)
        self.assertIn(BRIDGE, p.stderr)
        self.assertNotIn('abandoned', p.stderr)
        self.assertTrue(os.path.exists(os.path.join(self.root, 'tmp/batch/assembly.json')))
        self.write(BRIDGE, original)
        p = self.tool('abandon')
        self.assertIn('abandoned', p.stderr)

    def test_abandon_after_a_crash_names_the_adopted_unit_as_landed(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14])))
        self.tool('assemble', 'Foo', 'Baz')
        self.tool('passed', '--lane', self.gate())
        with open(os.path.join(self.root, 'tmp/batch/assembly.json')) as f:
            trees = json.load(f)['trees']
        commit = git(self.root, 'commit-tree', trees[1], '-p', self.head(), '-m', 'Port Foo').stdout.strip()
        git(self.root, 'update-ref', 'HEAD', commit)
        p = self.tool('abandon')
        self.assertIn('landed and kept: Foo;', p.stderr)
        self.assertIn('still staged, to be assembled again: Baz', p.stderr)

    def test_a_shared_only_unit_taken_out_by_hand_is_marked_absent(self):
        # A fix that changes only the bridging header, which Foo changes
        # too, and whose line is put back by hand.
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        lane = self.lane()
        self.write(BRIDGE, self.bridge_edit(self.read(BRIDGE, root=lane), ('remove', BRIDGE_LINES[12])), root=lane)
        git(lane, 'add', BRIDGE)
        fix = os.path.join(self.tmp, 'fix.patch')
        with open(fix, 'w') as f:
            f.write(git(lane, 'diff', '--cached', *(DIFF_FLAGS + ['HEAD'])).stdout)
        git(self.root, 'apply', '--index', fix)
        self.tool('save', 'Fix', '--path', 'fix', '--patch', fix)
        self.write(BRIDGE, self.bridge_edit(git(self.root, 'show', 'HEAD:' + BRIDGE).stdout,
                                            ('remove', BRIDGE_LINES[4])))
        git(self.root, 'add', BRIDGE)
        self.tool('list')
        self.assertEqual(self.state_of('Fix'), 'absent')
        self.assertEqual(self.state_of('Foo'), 'staged')
        self.tool('assemble', 'Foo')
        self.land_batch('Foo')
        self.assertIn(BRIDGE_LINES[12], self.read(BRIDGE))
        self.assertEqual(self.staged(), set())

    def test_a_unit_partly_committed_by_hand_is_marked_partial_and_blocks_writes_until_dropped(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]))
        self.collect('Foo', foo)
        self.collect('Baz', baz)
        # Foo's own files are committed by hand, without its bridging
        # line and its swap, which stay staged.
        git(self.root, 'commit', '-q', '-m', 'part of Foo', '--', 'Things/Foo.m', 'Things/Foo.h',
            'Things/Foo.swift')
        p = self.tool('list')
        self.assertIn('only part of Foo', p.stderr)
        self.assertEqual(self.state_of('Foo'), 'partial')
        before = self.state()
        new = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14]), swift='// swift v2\n')
        p = self.tool('replace', 'Baz', '--patch', new, expect=3)
        self.assertIn('Foo', p.stderr)
        self.tool('cleanup', expect=3)
        self.assertEqual(self.state(), before)
        # drop takes the rest of Foo out, and the others go on.
        self.tool('drop', 'Foo')
        self.assertIn(BRIDGE_LINES[4], git(self.root, 'show', ':' + BRIDGE).stdout)
        self.assertEqual(self.project_changes_naming('Foo'), [])
        self.tool('replace', 'Baz', '--patch', new)

    def test_a_unit_needing_two_swaps_gives_swap_twice(self):
        lane = self.lane()
        for path in ('Things/Foo.m', 'Things/Foo.h', 'Things/Baz.m'):
            git(lane, 'rm', '-q', path)
        for name in ('Foo', 'Baz'):
            self.write('Things/%s.swift' % name, '// %s\n' % name, root=lane)
            git(lane, 'add', 'Things/%s.swift' % name)
            run(lane, sys.executable, SWAP, '--project', os.path.join(lane, PROJECT), *UNITS[name]['swap'].split())
        git(lane, 'add', PROJECT)
        patch = os.path.join(self.tmp, 'two.patch')
        with open(patch, 'w') as f:
            f.write(git(lane, 'diff', '--cached', *(DIFF_FLAGS + ['HEAD'])).stdout)
        git(self.root, 'apply', '--index', '--exclude=' + PROJECT, patch)
        for name in ('Foo', 'Baz'):
            run(self.root, sys.executable, SWAP, '--project', os.path.join(self.root, PROJECT),
                *UNITS[name]['swap'].split())
        git(self.root, 'add', PROJECT)
        p = self.tool('save', 'Two', '--path', 'trivial', '--patch', patch, '--swap', UNITS['Foo']['swap'], expect=3)
        self.assertIn('Baz', p.stderr)
        self.tool('save', 'Two', '--path', 'trivial', '--patch', patch, '--swap', UNITS['Foo']['swap'],
                  '--swap', UNITS['Baz']['swap'])
        self.tool('assemble', 'Two')
        self.land_batch('Two')
        project = git(self.root, 'show', 'HEAD:' + PROJECT).stdout
        self.assertIn('Foo.swift', project)
        self.assertIn('Baz.swift', project)
        self.assertNotIn('Baz.m', project)
        self.assertEqual(self.staged(), set())

    def test_a_hand_merged_unit_whose_own_files_were_committed_by_hand_is_marked_partial(self):
        foo = self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4]))
        baz = self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[5]))
        self.collect('Foo', foo)
        merged = self.bridge_edit(self.bridge_edit(git(self.root, 'show', 'HEAD:' + BRIDGE).stdout,
                                                  ('remove', BRIDGE_LINES[4])),
                                  ('remove', BRIDGE_LINES[5]))
        self.collect('Baz', baz, hand_bridge=merged)
        git(self.root, 'commit', '-q', '-m', 'part of Baz', '--', 'Things/Baz.m', 'Things/Baz.swift')
        p = self.tool('list')
        self.assertIn('only part of Baz', p.stderr)
        self.assertEqual(self.state_of('Baz'), 'partial')
        p = self.tool('cleanup', expect=3)
        self.assertIn('Baz', p.stderr)

    def test_passed_accepts_lane_number_name_and_lanes_dir(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.collect('Baz', self.make_unit('Baz', bridge=('remove', BRIDGE_LINES[14])))
        # Assemble only Foo so self.root's index (Foo + Baz) does not match the assembly tree.
        self.tool('assemble', 'Foo')
        patch = os.path.join(self.root, 'tmp', 'batch', 'batch.patch')
        asm_path = os.path.join(self.root, 'tmp', 'batch', 'assembly.json')

        def clear_passed():
            with open(asm_path) as f:
                asm = json.load(f)
            asm['passed'] = None
            with open(asm_path, 'w') as f:
                json.dump(asm, f)
            return asm['trees'][-1]

        # Default lanes directory beside the checkout (<repo>.lanes/lane-7).
        default_lanes = os.path.realpath(self.root) + '.lanes'
        lane7 = os.path.join(default_lanes, 'lane-7')
        os.makedirs(default_lanes, exist_ok=True)
        git(self.root, 'worktree', 'add', '-q', '--detach', lane7, 'HEAD')
        git(lane7, 'apply', '--index', patch)

        # Even if directories named "7" and "07" exist in cwd, --lane 7 / 07 / lane-7 / lane-07
        # resolve <repo>.lanes/lane-7; resolving by number also works outside self.root with --root.
        os.makedirs(os.path.join(self.root, '7'), exist_ok=True)
        os.makedirs(os.path.join(self.root, '07'), exist_ok=True)
        for args in (
            ['passed', '--lane', '7'],
            ['passed', '--lane', '07'],
            ['passed', '--lane', 'lane-7'],
            ['passed', '--lane', 'lane-07'],
        ):
            expected_tree = clear_passed()
            self.tool(*args)
            with open(asm_path) as f:
                self.assertEqual(json.load(f)['passed'], expected_tree, args)
        expected_tree = clear_passed()
        run(self.tmp, sys.executable, TOOL, '--root', self.root, '--swap-tool', SWAP, 'passed', '--lane', '7')
        with open(asm_path) as f:
            self.assertEqual(json.load(f)['passed'], expected_tree)

        # Custom --lanes-dir resolves lane numbers and lane-N names under that directory,
        # while still allowing an explicit directory path (including a relative ./0 path).
        custom_lanes = os.path.join(self.tmp, 'custom-lanes')
        lane3 = os.path.join(custom_lanes, 'lane-3')
        os.makedirs(custom_lanes, exist_ok=True)
        git(self.root, 'worktree', 'add', '-q', '--detach', lane3, 'HEAD')
        git(lane3, 'apply', '--index', patch)
        rel_zero_gate = os.path.join(self.tmp, '0')
        git(self.root, 'worktree', 'add', '-q', '--detach', rel_zero_gate, 'HEAD')
        git(rel_zero_gate, 'apply', '--index', patch)
        trailing_space_gate = os.path.join(self.tmp, 'gate ')
        git(self.root, 'worktree', 'add', '-q', '--detach', trailing_space_gate, 'HEAD')
        git(trailing_space_gate, 'apply', '--index', patch)
        explicit_cases = [
            ['passed', '--lane', '3', '--lanes-dir', custom_lanes],
            ['passed', '--lane', 'lane-3', '--lanes-dir', custom_lanes],
            ['passed', '--lane', self.gate(), '--lanes-dir', custom_lanes],
            ['passed', '--lane', trailing_space_gate],
        ]
        alt_case_lane = os.path.join(default_lanes, 'LANE-7')
        if os.path.isdir(alt_case_lane) and os.path.samefile(lane7, alt_case_lane):
            explicit_cases.append(['passed', '--lane', alt_case_lane])
        for args in explicit_cases:
            expected_tree = clear_passed()
            self.tool(*args)
            with open(asm_path) as f:
                self.assertEqual(json.load(f)['passed'], expected_tree, args)
        expected_tree = clear_passed()
        run(self.tmp, sys.executable, TOOL, '--root', self.root, '--swap-tool', SWAP, 'passed', '--lane', './0')
        with open(asm_path) as f:
            self.assertEqual(json.load(f)['passed'], expected_tree)

        # Assembly recorded as passed can now land cleanly while Baz stays staged.
        self.tool('land', *self.messages('Foo'))
        self.assertEqual(self.state_of('Foo'), 'landed')
        self.assertEqual(self.state_of('Baz'), 'staged')

    def test_passed_refuses_missing_or_invalid_lane_without_traceback(self):
        self.collect('Foo', self.make_unit('Foo', bridge=('remove', BRIDGE_LINES[4])))
        self.tool('assemble', 'Foo')
        default_lanes = os.path.realpath(self.root) + '.lanes'
        # Directories named "8", "0", and "lane-0" in cwd must not bypass lane-number rules.
        for shadow in ('8', '0', 'lane-0'):
            os.makedirs(os.path.join(self.root, shadow), exist_ok=True)
        regular_file = os.path.join(self.tmp, 'not-a-dir')
        self.write(regular_file, 'x\n')
        custom_lanes = os.path.realpath(os.path.join(self.tmp, 'empty-lanes'))
        os.makedirs(custom_lanes, exist_ok=True)
        non_git_dir = os.path.join(self.tmp, 'not-a-repo')
        os.makedirs(non_git_dir, exist_ok=True)
        # An empty lane-3 inside a staged gate checkout's ignored tmp/lanes must not walk up to the gate.
        gate = self.gate()
        nested_lanes = os.path.join(gate, 'tmp', 'lanes')
        nested_empty_lane = os.path.join(nested_lanes, 'lane-3')
        os.makedirs(nested_empty_lane, exist_ok=True)

        cases = [
            (['passed', '--lane', '99'], 'no lane directory ' + os.path.join(default_lanes, 'lane-99')),
            (['passed', '--lane', '8'], 'no lane directory ' + os.path.join(default_lanes, 'lane-8')),
            (['passed', '--lane', 'lane-99'], 'no lane directory ' + os.path.join(default_lanes, 'lane-99')),
            (['passed', '--lane', '9' * 5000], 'no lane directory '),
            (['passed', '--lane', '3', '--lanes-dir', custom_lanes],
             'no lane directory ' + os.path.join(custom_lanes, 'lane-3')),
            (['passed', '--lane', os.path.join(self.tmp, 'missing-gate')],
             'no lane directory ' + os.path.abspath(os.path.join(self.tmp, 'missing-gate'))),
            (['passed', '--lane', regular_file], 'no lane directory ' + os.path.abspath(regular_file)),
            (['passed', '--lane', '0'], 'invalid lane 0'),
            (['passed', '--lane', 'lane-0'], 'invalid lane lane-0'),
            (['passed', '--lane', ''], '--lane must not be empty'),
            (['passed', '--lane', '7', '--lanes-dir', ''], '--lanes-dir must not be empty'),
            (['passed', '--lane', non_git_dir], 'is not a git working tree:'),
            (['passed', '--lane', '3', '--lanes-dir', nested_lanes], 'is not a git working tree root'),
            (['passed', '--lane', os.path.join(gate, 'Things')], 'is not a git working tree root'),
        ]
        if os.geteuid() != 0:
            unreadable = os.path.join(self.tmp, 'no-access')
            os.makedirs(unreadable, exist_ok=True)
            os.chmod(unreadable, 0)
            self.addCleanup(os.chmod, unreadable, 0o755)
            cases.append((['passed', '--lane', unreadable], 'cannot access lane directory'))

        for args, expected in cases:
            p = self.tool(*args, expect=2)
            self.assertNotIn('Traceback', p.stderr, args)
            self.assertNotIn('ValueError', p.stderr, args)
            self.assertNotIn('FileNotFoundError', p.stderr, args)
            self.assertNotIn('NotADirectoryError', p.stderr, args)
            self.assertNotIn('PermissionError', p.stderr, args)
            self.assertIn(expected, p.stderr, args)

        with open(os.path.join(self.root, 'tmp', 'batch', 'assembly.json')) as f:
            self.assertIsNone(json.load(f)['passed'])

if __name__ == '__main__':
    unittest.main()
