#!/usr/bin/env python3
"""Record which tree a build directory was built from, and tell whether a
checkout's tree is still that tree, by content, for the files the
type-aware lint reads through a build.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
README.md section 5, gate step 4). gate_lints.py runs swift_ast_lints.py
with a lane's own nullability build, whose header maps, generated headers
and Swift modules describe the tree that build compiled. A build of
another tree gives false findings: on the night of 2026-12-28 a gate
lane's build, made before a port was applied, still declared the ported
class in Objective-C, and the lint reported five implicitly unwrapped
values that were not there. Modification times cannot say which tree a
build compiled (a patch applied after the build makes its files newer,
but so does any touch, and a build started after the change can fail),
so the build records the content itself:

  built_tree.py begin --root ROOT BUILD_DIR
      Before a build into BUILD_DIR: removes BUILD_DIR's record, then
      writes ROOT's state to a pending file beside it.
  built_tree.py end --root ROOT BUILD_DIR
      After the build succeeded: when ROOT's state is still the pending
      one, makes it the record (BUILD_DIR/built-tree.json); otherwise (the
      tree changed during the build) leaves no record. A build that fails
      or is interrupted never reaches end, so it leaves no record either.

sanitizer_tests.sh calls both around its build step. A state is the HEAD
commit and the content (a blob id, or absent) of each file that differs
from HEAD in the index or the working tree, including untracked files
that are not ignored, restricted to the kinds of file that change what the
Swift compiler sees through a build: Swift files, headers, module maps,
project files and build settings (KINDS). gate_lints.py calls differences()
to compare a record with the checkout's tree now. Python 3 standard
library only.
"""

import argparse
import json
import os
import subprocess
import sys

RECORD = 'built-tree.json'
PENDING = 'built-tree.pending.json'
KINDS = ('.swift', '.h', '.hh', '.hpp', '.modulemap', '.pbxproj', '.xcconfig')
VERSION = 1


class TreeError(Exception):
    """The state of the tree, or of a record, cannot be read."""


def git(root, *args, input_text=None):
    p = subprocess.run(['git'] + list(args), cwd=root, input=input_text, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, universal_newlines=True)
    if p.returncode != 0:
        raise TreeError('git %s failed: %s' % (' '.join(args[:2]), p.stderr.strip() or 'status %d' % p.returncode))
    return p.stdout


def relevant(path):
    return path.lower().endswith(KINDS)


def tree_state(root):
    """{'head': commit, 'dirty': {path: blob id or None}} for root's working tree, as described above."""
    head = git(root, 'rev-parse', '--verify', 'HEAD').strip()
    out = git(root, 'status', '--porcelain=v1', '-z', '--untracked-files=all', '--ignore-submodules=all',
              '--no-renames')
    paths = sorted(set(entry[3:] for entry in out.split('\0') if len(entry) > 3 and relevant(entry[3:])))
    present = [p for p in paths if os.path.isfile(os.path.join(root, p))]
    blobs = git(root, 'hash-object', '--stdin-paths', input_text=''.join(p + '\n' for p in present)).split() \
        if present else []
    if len(blobs) != len(present):
        raise TreeError('git hash-object returned %d ids for %d files' % (len(blobs), len(present)))
    dirty = dict((p, None) for p in paths)
    dirty.update(zip(present, blobs))
    return {'version': VERSION, 'head': head, 'dirty': dirty}


def committed_blobs(root, commit, paths):
    """{path: blob id} for each of paths that commit holds."""
    found = {}
    paths = sorted(paths)
    for i in range(0, len(paths), 500):
        out = git(root, '--literal-pathspecs', 'ls-tree', '-r', '-z', '--full-tree', commit, '--',
                  *paths[i:i + 500])
        for entry in filter(None, out.split('\0')):
            meta, _, path = entry.partition('\t')
            found[path] = meta.split()[2]
    return found


def differences(root, record):
    """The sorted paths of the relevant kinds whose content in root's working tree differs from the tree the
    record was made from. Raises TreeError when either cannot be read."""
    if not isinstance(record, dict) or record.get('version') != VERSION or \
            not isinstance(record.get('head'), str) or not isinstance(record.get('dirty'), dict):
        raise TreeError('the record is not one this script writes')
    now = tree_state(root)
    paths = set(record['dirty']) | set(now['dirty'])
    if record['head'] != now['head']:
        out = git(root, 'diff', '--name-only', '-z', '--no-renames', record['head'], now['head'])
        paths |= set(p for p in out.split('\0') if p and relevant(p))
    built_head = committed_blobs(root, record['head'], paths)
    head_now = built_head if record['head'] == now['head'] else committed_blobs(root, now['head'], paths)

    def content(state, at_head, path):
        return state['dirty'][path] if path in state['dirty'] else at_head.get(path)
    return sorted(p for p in paths if content(record, built_head, p) != content(now, head_now, p))


def read_record(build_dir):
    """The record in build_dir, or None when there is none. Raises TreeError when it cannot be read."""
    path = os.path.join(build_dir, RECORD)
    try:
        with open(path, encoding='utf-8') as f:
            return json.load(f)
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as e:
        raise TreeError('cannot read %s: %s' % (path, e))


def write_json(path, value):
    with open(path + '.tmp', 'w', encoding='utf-8') as f:
        json.dump(value, f, indent=1, sort_keys=True)
    os.replace(path + '.tmp', path)


def begin(root, build_dir):
    os.makedirs(build_dir, exist_ok=True)
    for name in (RECORD, PENDING):
        try:
            os.remove(os.path.join(build_dir, name))
        except FileNotFoundError:
            pass
    write_json(os.path.join(build_dir, PENDING), tree_state(root))


def end(root, build_dir):
    """True when the record was written."""
    pending = os.path.join(build_dir, PENDING)
    try:
        with open(pending, encoding='utf-8') as f:
            before = json.load(f)
    except (OSError, ValueError) as e:
        raise TreeError('cannot read %s: %s' % (pending, e))
    os.remove(pending)
    if tree_state(root) != before:
        return False
    write_json(os.path.join(build_dir, RECORD), before)
    return True


def main(argv=None):
    parser = argparse.ArgumentParser(prog='built_tree.py', description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('step', choices=('begin', 'end'))
    parser.add_argument('--root', required=True, help='the checkout being built')
    parser.add_argument('build_dir', help='the build directory (SYMROOT)')
    args = parser.parse_args(argv)
    try:
        if args.step == 'begin':
            begin(args.root, args.build_dir)
        elif not end(args.root, args.build_dir):
            print('built_tree.py: the tree changed during the build, so %s records no tree' % args.build_dir)
    except (TreeError, OSError) as e:
        print('built_tree.py: %s; %s records no tree' % (e, args.build_dir), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
