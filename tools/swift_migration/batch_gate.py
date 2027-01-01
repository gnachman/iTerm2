#!/usr/bin/env python3
"""Gate reviewed units in batches: save, assemble, record the gate, land,
clean up, and bring a rebased unit back.

Part of the Objective-C to Swift migration tooling (docs/swift-migration/
orchestration.md section 3, "Gating reviewed units in batches"). The
owner, 2026-12-11: when more than one reviewed unit waits to be gated,
up to four are gated together with one build, one run of their targeted
tests and, when any needs it, one whole suite, and each then lands as
its own commit.

Why a tool. The orchestrator's index holds every staged unit's change at
once, so a file two units change (the bridging header, which most ports
edit, and the project file) holds both units' hunks there. A
batch therefore cannot be gated with `lane_clone.py acquire
--apply-staged` or committed by pathspec. This tool builds every unit's
step from that unit's own saved patch in a temporary index, makes each
project-file swap again on a copy, records a tree per unit, and commits
each unit from its tree, so that what is committed is exactly what was
gated.

Usage (run in the orchestrator's checkout, or pass --root). Every unit
lands through this tool, a lone unit as a batch of one, so that its
record is closed when it lands.

  batch_gate.py save UNIT --path PATH --patch FILE
                [--swap 'SWAP ARGS'... | --project-hunks] [--leave-out P]...
      Record a collected unit, after `lane_clone.py collect N --to-index`
      (or the skill's collect step) has staged it: copy its `lane_clone.py
      collect N` output to tmp/units/<name>.patch and its facts to
      tmp/units/<name>.json. <name> is UNIT with directories dropped (a
      unit named by a file uses the file's name) and any character other
      than letters, digits and ._()+- replaced by _; every command takes
      either name. PATH is the unit's path (trivial, light, full, or fix).
      When the patch changes the project file, --swap gives the
      pbxproj_swap.py arguments the author ran and reported (without
      --project), once per run in the order the author ran them (a
      commit porting two units runs it twice), or --project-hunks says
      the change was not made by the swap and its hunks are applied as
      they are. The swap is checked: run
      on HEAD's project file, it must add and remove the lines the patch
      adds and removes there, identifiers aside, or save refuses. The paths
      the unit's commit leaves out are computed, never judged: a dossier,
      docs/swift-migration/units/*.md, unless PATH is full, plus every
      --leave-out path. Refuses, recording nothing, a unit whose change is
      not in your index (stage it first) or already in HEAD, and a unit
      already recorded as staged (use replace).

  batch_gate.py assemble UNIT... [--patch-only FILE]
      Build a batch of one to four recorded units, in the order given
      (landing order), from their saved patches: in a temporary index
      from HEAD, each unit's patch is applied with `git apply --cached
      --3way` without its left-out paths and (for a swap) without the
      project file, the swap is made again with pbxproj_swap.py --project
      on a copy of the project file, and a tree is written. A unit whose
      patch does not apply on the earlier ones, leaves unmerged entries,
      or whose swap is refused is left out and reported; it is never
      half applied. Writes tmp/batch/batch.patch for the gate lane
      (`lane_clone.py acquire --full-suite --apply-patch
      tmp/batch/batch.patch`). Touches neither your index nor your
      working tree nor HEAD. Replaces an earlier assembly unless one is
      partly landed (then land again, or abandon). With --patch-only FILE
      it writes the combined patch to FILE and records no assembly,
      leaving any current one alone: for a reviewer's lane while other
      units are staged (`lane_clone.py acquire --apply-patch FILE`).

  batch_gate.py passed --lane LANE [--lanes-dir DIR]
      Record that the gate passed on this assembly. LANE is a lane
      number (7), lane name (lane-7), or directory path; lane numbers
      and names resolve under DIR (default: <repo>.lanes). Refuses
      unless HEAD is the commit the assembly was built on, no unit of
      it was collected again since, and the lane's HEAD is that commit
      and its index is the assembly's final tree with no change in its
      working tree. Run it only after the build, the targeted tests and
      (when due) the whole suite all passed there.

  batch_gate.py land --message UNIT FILE [--message UNIT FILE]...
      Commit each assembled unit, in order, from its own tree, with its
      message file, then run the clean-up (below) and exit with its
      status. Refuses, committing nothing, unless `passed` was recorded
      for this assembly's final tree, no unit was collected again since
      it was assembled (replace), and no path the clean-up will write has
      a change in your working tree that your index does not hold. Before
      each commit it refuses unless HEAD is exactly the commit expected
      (the base, then each landed unit's commit); a HEAD whose parent is
      that commit and whose tree is the unit's tree is the unit's own
      commit, made just before an earlier run stopped, and is taken as
      landed. A landing stopped by a refused commit resumes where it
      stopped when run again with the cause removed; the gated trees do
      not change. When the cause is the unit's own content, or another
      commit landed in between, run abandon instead.

  batch_gate.py abandon
      Stop the current assembly where it is: the units landed so far
      stay landed, the rest stay staged and are assembled and gated again
      (after the way back for a unit whose content was refused). Then
      runs the clean-up and exits with its status. When the clean-up
      would refuse, abandon refuses first and leaves the assembly as it
      is.

  batch_gate.py cleanup
      Bring your index and working tree in line after units landed; land
      and abandon run it themselves. The paths of each landed unit not
      cleaned up yet are set to HEAD plus the saved patches of the units
      still staged, worked out in a temporary index first; the paths of a
      unit whose patch no longer applies on HEAD are left exactly as they
      are (a merge you made by hand there included) and the unit is
      reported: it needs the way back. The project file is set to HEAD's
      plus the still-staged units' changes, with each swap made again. A
      landed unit's left-out paths (its dossier) stay staged until
      `drop`. Then checks that `git diff --cached HEAD` names only paths
      of units still staged and left-out paths.

  batch_gate.py replace UNIT --patch FILE [--path PATH]
                [--swap 'ARGS'... | --project-hunks]
      The way back, and any later collection of a staged unit: take the
      unit's old change out of your index and working tree and put the
      new patch in, worked out in a temporary index from HEAD and the
      other still-staged units' patches. --path moves the unit to another
      path (a light unit made full keeps its dossier in its commit).
      Refuses, changing nothing, when the new patch does not apply there,
      or when another staged unit that shares a path with it no longer
      applies on HEAD (bring that one back first). Keeps the patch it
      replaces as <name>.patch.old.

  batch_gate.py same-lines OLD NEW [--leave-out P]...
      Exit 0 when the two patches add and remove the same lines in the
      same files (a mechanical rebase, which needs only the gate), 1 when
      they differ (printing the difference; a fresh review is due).
      Context lines are ignored; the project file and dossiers are left
      out; a binary file counts as differing unless its new content is
      the same.

  batch_gate.py drop UNIT
      Forget a unit. For a unit staged or partial (parked, abandoned): its
      change is taken out of your index and working tree, as replace
      would with an empty patch. For a landed unit (at its close): its
      left-out paths are taken out of the index and moved under
      tmp/units/<name>.left-out/, since they are never committed.

  batch_gate.py list
      The recorded units and their states, and the current assembly.

Records never go stale. Every command that reads the records first
compares each unit recorded as staged with HEAD and your index: a unit
whose change HEAD already holds becomes landed (its clean-up still due),
and a unit whose change is in neither (taken out by hand, or by the
clean stop's return to the last commit) becomes absent, which every
command ignores until it is collected and saved again. A unit only part
of whose change is in your index (some of its files committed or put
back by hand) becomes partial: cleanup, land, abandon, and replace or
drop of any other unit refuse until it is taken out whole with drop, or,
if nothing of it was committed, put back whole with replace and its
saved patch (which applies on HEAD only while HEAD holds none of it).
Take units out only with drop, which never leaves a unit partial.
cleanup, replace, drop and land never overwrite a change in your
working tree that your index does not hold: they refuse and name the
paths.

Exit status: 0 success (same-lines: the same); 1 an error, including a
refused commit in land (same-lines: different); 2 usage; 3 refused: a
precondition does not hold (nothing changed); 4 a patch does not apply
(assemble: no unit could be assembled; replace: the new patch); 5 the
clean-up's final check found staged paths that belong to no unit
(listed; nothing undone), from cleanup, land or abandon.

State lives under tmp/units/ and tmp/batch/ in the checkout, which git
ignores and nothing cleans. Python 3.9, standard library only.
"""

import argparse
import collections
import fnmatch
import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time

PROJECT = 'iTerm2.xcodeproj/project.pbxproj'
DOSSIER_GLOB = 'docs/swift-migration/units/*.md'
MAX_BATCH = 4
PATHS = ('trivial', 'light', 'full', 'fix')

EXIT_ERROR = 1
EXIT_USAGE = 2
EXIT_REFUSED = 3
EXIT_CONFLICT = 4
EXIT_CHECK = 5

# A 24-digit hexadecimal object identifier in an Xcode project file.
PBX_ID = re.compile(r'\b[0-9A-Fa-f]{24}\b')
# A bare lane number or lane-N name accepted by `passed --lane`.
LANE_NAME = re.compile(r'^(?:lane-)?([0-9]+)\Z')

SAFE = ['-c', 'core.fsmonitor=false', '-c', 'submodule.recurse=false', '-c', 'rerere.enabled=false',
        '-c', 'core.pager=cat', '-c', 'diff.mnemonicprefix=false']
DIFF_FLAGS = ['--binary', '--no-color', '--no-ext-diff', '--no-textconv', '--no-renames',
              '--src-prefix=a/', '--dst-prefix=b/']
INHERITED_GIT_VARS = ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_PREFIX', 'GIT_COMMON_DIR',
                      'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_NAMESPACE']


class Fail(Exception):
    def __init__(self, message, status=EXIT_ERROR):
        Exception.__init__(self, message)
        self.status = status


def say(message):
    print('batch_gate: %s' % message, file=sys.stderr)


class Repo(object):
    def __init__(self, root, swap_tool):
        self.root = root
        self.swap_tool = swap_tool
        self.units_dir = os.path.join(root, 'tmp', 'units')
        self.batch_dir = os.path.join(root, 'tmp', 'batch')

    # git ------------------------------------------------------------------

    def git(self, *args, index=None, data=None, check=True, cwd=None, safe=True):
        env = dict(os.environ)
        for name in INHERITED_GIT_VARS:
            env.pop(name, None)
        if index is not None:
            env['GIT_INDEX_FILE'] = index
        cmd = ['git'] + (SAFE if safe else []) + list(args)
        p = subprocess.run(cmd, cwd=cwd or self.root, env=env, input=data,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if check and p.returncode != 0:
            raise Fail('git %s failed (%d): %s' % (' '.join(args), p.returncode,
                                                  p.stderr.decode('utf-8', 'replace').strip()))
        return p

    def out(self, *args, **kw):
        return self.git(*args, **kw).stdout.decode('utf-8', 'surrogateescape').strip()

    def head(self):
        return self.out('rev-parse', 'HEAD')

    def head_tree(self):
        return self.out('rev-parse', 'HEAD^{tree}')

    def tmp_index(self, name, tree):
        path = os.path.join(self.batch_dir, name)
        os.makedirs(self.batch_dir, exist_ok=True)
        if os.path.exists(path):
            os.unlink(path)
        self.git('read-tree', tree, index=path)
        return path

    def copy_index(self, src, name):
        dst = os.path.join(self.batch_dir, name)
        shutil.copyfile(src, dst)
        return dst

    def unmerged(self, index=None):
        return bool(self.git('ls-files', '-u', index=index).stdout.strip())

    def entry(self, index, path):
        """(mode, sha) of path in index, or None."""
        raw = self.git('ls-files', '-s', '-z', '--', path, index=index).stdout
        for rec in raw.split(b'\0'):
            if not rec:
                continue
            meta, name = rec.split(b'\t', 1)
            if name.decode('utf-8', 'surrogateescape') == path:
                mode, sha, _stage = meta.decode().split()
                return mode, sha
        return None

    def apply_cached(self, index, patch, excludes=(), includes=()):
        args = ['apply', '--cached', '--3way']
        args += ['--exclude=%s' % p for p in excludes]
        args += ['--include=%s' % p for p in includes]
        p = self.git(*(args + [patch]), index=index, check=False)
        return p.returncode == 0 and not self.unmerged(index)

    def blob_text(self, index, path):
        e = self.entry(index, path)
        if e is None:
            return None
        return self.git('cat-file', 'blob', e[1]).stdout

    def put_blob(self, index, path, data, mode='100644'):
        sha = self.git('hash-object', '-w', '--stdin', data=data).stdout.decode().strip()
        self.git('update-index', '--add', '--cacheinfo', '%s,%s,%s' % (mode, sha, path), index=index)

    def unstaged(self, paths):
        """The paths among paths whose working-tree copy differs from your
        index, including a file present in the working tree where your
        index has none. Writing any of them would lose an edit."""
        paths = sorted(paths)
        if not paths:
            return []
        raw = self.git('--literal-pathspecs', 'diff', '--name-only', '-z', '--', *paths).stdout
        bad = set(p.decode('utf-8', 'surrogateescape') for p in raw.split(b'\0') if p)
        for path in paths:
            if self.entry(None, path) is None and os.path.lexists(os.path.join(self.root, path)):
                bad.add(path)
        return sorted(bad)

    def refuse_unstaged(self, paths):
        bad = self.unstaged(paths)
        if bad:
            raise Fail('these paths have changes in your working tree that your index does not hold, and '
                       'the tool would overwrite them: %s; stage or discard those changes first; nothing '
                       'changed' % ', '.join(bad), EXIT_REFUSED)

    # records -----------------------------------------------------------

    def unit_name(self, unit):
        base = unit.rstrip('/').split('/')[-1]
        return re.sub(r'[^A-Za-z0-9._()+-]', '_', base)

    def record_path(self, unit):
        return os.path.join(self.units_dir, self.unit_name(unit) + '.json')

    def load(self, unit):
        try:
            with open(self.record_path(unit)) as f:
                return json.load(f)
        except FileNotFoundError:
            raise Fail('unit %s is not recorded (batch_gate.py save)' % unit, EXIT_REFUSED)

    def store(self, rec):
        os.makedirs(self.units_dir, exist_ok=True)
        tmp = self.record_path(rec['unit']) + '.tmp'
        with open(tmp, 'w') as f:
            json.dump(rec, f, indent=1, sort_keys=True)
        os.replace(tmp, self.record_path(rec['unit']))

    def records(self):
        recs = []
        if os.path.isdir(self.units_dir):
            for name in sorted(os.listdir(self.units_dir)):
                if name.endswith('.json'):
                    with open(os.path.join(self.units_dir, name)) as f:
                        recs.append(json.load(f))
        recs.sort(key=lambda r: r.get('saved', 0))
        return recs

    def staged_records(self, but=None):
        return [r for r in self.records() if r['state'] == 'staged' and r['unit'] != but]

    def patch_file(self, rec):
        return os.path.join(self.units_dir, self.unit_name(rec['unit']) + '.patch')

    def put_file(self, src, dst):
        """Copies src to dst through a temporary name, so that dst is never
        half written."""
        shutil.copyfile(src, dst + '.tmp')
        os.replace(dst + '.tmp', dst)

    def patch_paths(self, patch):
        raw = self.git('apply', '--numstat', '-z', patch).stdout
        paths = []
        for rec in raw.split(b'\0'):
            if rec:
                paths.append(rec.split(b'\t', 2)[2].decode('utf-8', 'surrogateescape'))
        return paths

    # assembly ----------------------------------------------------------

    def assembly_path(self):
        return os.path.join(self.batch_dir, 'assembly.json')

    def load_assembly(self):
        try:
            with open(self.assembly_path()) as f:
                return json.load(f)
        except FileNotFoundError:
            return None

    def store_assembly(self, a):
        os.makedirs(self.batch_dir, exist_ok=True)
        tmp = self.assembly_path() + '.tmp'
        with open(tmp, 'w') as f:
            json.dump(a, f, indent=1, sort_keys=True)
        os.replace(tmp, self.assembly_path())

    # project file ------------------------------------------------------

    def swap(self, text, args):
        """Runs pbxproj_swap.py --project on a copy holding text; returns the
        new text, or None when the tool refuses."""
        path = os.path.join(self.batch_dir, 'project.pbxproj.work')
        os.makedirs(self.batch_dir, exist_ok=True)
        with open(path, 'wb') as f:
            f.write(text)
        p = subprocess.run([sys.executable, self.swap_tool, '--project', path] + shlex.split(args),
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if p.returncode != 0:
            say('pbxproj_swap.py refused: %s' % p.stderr.decode('utf-8', 'replace').strip())
            return None
        with open(path, 'rb') as f:
            return f.read()

    def excludes(self, rec):
        ex = list(rec['left_out'])
        if rec['project'] != 'hunks':
            ex.append(PROJECT)
        return ex

    # writing the real index -------------------------------------------

    def materialize(self, paths, index):
        """Sets each path in your index and working tree to its state in
        index (removing it where index has none)."""
        for path in sorted(paths):
            e = self.entry(index, path)
            full = os.path.join(self.root, path)
            if e is None:
                self.git('update-index', '--force-remove', '--', path)
                if os.path.lexists(full):
                    os.unlink(full)
            else:
                self.git('update-index', '--add', '--cacheinfo', '%s,%s,%s' % (e[0], e[1], path))
                self.git('checkout-index', '-f', '--', path, index=index)

    def desired(self, units, name, new=None):
        """A temporary index from HEAD with each record's saved patch applied
        in turn (all of its paths but the project file for a swap), then the
        project file made again. new is (rec, patch) for a unit whose patch
        replaces its saved one. Returns (index, failed records, project ok)."""
        index = self.tmp_index(name, 'HEAD')
        failed = []
        swaps = []
        for rec in units:
            patch = new[1] if new is not None and rec['unit'] == new[0]['unit'] else self.patch_file(rec)
            trial = self.copy_index(index, name + '.try')
            ex = [] if rec['project'] == 'hunks' else [PROJECT]
            if self.apply_cached(trial, patch, excludes=ex):
                shutil.copyfile(trial, index)
            else:
                failed.append(rec)
            if rec['project'] == 'swap':
                swaps.append(rec)
        project_ok = True
        if any(r['project'] == 'hunks' and r in failed and PROJECT in r['paths'] for r in units):
            project_ok = False
        else:
            text = self.blob_text(index, PROJECT)
            if text is not None:
                for rec in swaps:
                    changed = text
                    for swap in swaps_of(rec):
                        changed = self.swap(changed, swap) if changed is not None else None
                    if changed is None:
                        project_ok = False
                        if rec not in failed:
                            failed.append(rec)
                        break
                    text = changed
                if project_ok:
                    self.put_blob(index, PROJECT, text)
        return index, failed, project_ok


# records against HEAD and the index ------------------------------------------

def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(1 << 16), b''):
            h.update(block)
    return h.hexdigest()


def checked_paths(rec):
    """The paths that show where a unit's change is: all of its paths but
    the project file, which most units change and whose staged lines need
    not be the patch's (a swap unit's are made again by its swap), and its
    left-out paths, which never land."""
    return [p for p in rec['paths'] if p != PROJECT and p not in rec['left_out']]


def in_head(repo, rec, patch, head_index):
    """True when HEAD already holds the unit's change: its patch, without
    the project file and its left-out paths, applies in reverse on HEAD."""
    if not checked_paths(rec):
        return False
    args = ['apply', '--cached', '--check', '-R', '--exclude=%s' % PROJECT]
    args += ['--exclude=%s' % p for p in rec['left_out']]
    return repo.git(*(args + [patch]), index=head_index, check=False).returncode == 0


def hunks_in_index(repo, patch, path):
    """True when the unit's change to path is in your index: the patch's
    part for path applies in reverse there."""
    p = repo.git('apply', '--cached', '--check', '-R', '--include=%s' % path, patch, check=False)
    return p.returncode == 0


def presence(repo, rec, patch, others, head_index):
    """'present', 'absent' or 'partial': whether your index holds the unit's
    change.

    The paths no other staged unit changes decide first: each differs from
    HEAD while the change is staged and equals HEAD once it is taken out.
    When all of them equal HEAD, a shared path the unit's change was not
    taken out of (taken_out below) means part of the change is still there
    (a hand commit took the rest). A unit whose every path is shared is
    judged by its shared paths alone."""
    shared_by_others = set()
    for other in others:
        shared_by_others |= set(other['paths'])
    paths = checked_paths(rec)
    own = [p for p in paths if p not in shared_by_others]
    shared = [p for p in paths if p in shared_by_others]
    without = []

    def taken_out(path):
        """The unit's change to a shared path is out of your index: its part
        of the patch does not apply in reverse, and the path is what HEAD,
        or HEAD with the other staged units' patches, has there. A hand
        merge is neither, and counts as still there."""
        if hunks_in_index(repo, patch, path):
            return False
        if not without:
            index = repo.copy_index(head_index, 'without-index')
            for other in others:
                trial = repo.copy_index(index, 'without-index.try')
                if repo.apply_cached(trial, repo.patch_file(other),
                                     excludes=[PROJECT] + list(other['left_out'])):
                    shutil.copyfile(trial, index)
            without.append(index)
        return repo.entry(None, path) in (repo.entry(head_index, path), repo.entry(without[0], path))

    if own:
        staged = [p for p in own if repo.entry(None, p) != repo.entry(head_index, p)]
        if len(staged) == len(own):
            return 'present'
        if staged or not all(taken_out(p) for p in shared):
            return 'partial'
        return 'absent'
    if not shared:
        return 'present'
    out = [p for p in shared if taken_out(p)]
    if not out:
        return 'present'
    return 'absent' if len(out) == len(shared) else 'partial'


def reconcile(repo):
    """Brings the records of staged units in line with HEAD and your index,
    so that no command acts on a unit that is no longer staged. A unit whose
    change HEAD already holds (committed some other way) becomes landed,
    with its clean-up still due. A unit whose change is in neither HEAD nor
    your index (taken out by hand, or by the clean stop's return to the last
    commit) becomes absent, which every command ignores; it is recorded
    again with save once it is collected again. A unit only part of whose
    change is in your index becomes partial: every command that writes your
    index refuses until it is taken out whole (drop) or put back whole
    (replace)."""
    live = [r for r in repo.records() if r['state'] in ('staged', 'partial')]
    if not live:
        return
    head_index = repo.tmp_index('reconcile-index', 'HEAD')
    for rec in live:
        if in_head(repo, rec, repo.patch_file(rec), head_index):
            rec['state'] = 'landed'
            rec['cleaned'] = False
            rec['commit'] = None
            repo.store(rec)
            say('%s is already in HEAD: marked landed' % rec['unit'])
    live = [r for r in live if r['state'] != 'landed']
    found = {}
    for rec in live:
        found[rec['unit']] = presence(repo, rec, repo.patch_file(rec), [r for r in live if r is not rec], head_index)
    for rec in live:
        mark(repo, rec, {'present': 'staged'}.get(found[rec['unit']], found[rec['unit']]))


def mark(repo, rec, state):
    if rec['state'] == state:
        return
    rec['state'] = state
    repo.store(rec)
    name = repo.unit_name(rec['unit'])
    if state == 'absent':
        say('%s is in neither HEAD nor your index: marked absent (collect it again and save it to '
            'resume it)' % rec['unit'])
    elif state == 'partial':
        say('only part of %s\'s change is in your index: marked partial. Take the rest out with '
            'batch_gate.py drop %s; if nothing of it was committed, you can instead put it all back with '
            'batch_gate.py replace %s --patch tmp/units/%s.patch. Until then cleanup, land, abandon, and '
            'replace or drop of another unit refuse' % (rec['unit'], name, name, name))
    else:
        say('%s is whole in your index again: marked %s' % (rec['unit'], state))


def refuse_partial(repo, but=None):
    partial = [r['unit'] for r in repo.records() if r['state'] == 'partial' and r['unit'] != but]
    if partial:
        raise Fail('only part of the change of %s is in your index; take the rest out with drop first (or, '
                   'if nothing of it was committed, put it all back with replace and its saved patch); '
                   'nothing changed' % ', '.join(partial), EXIT_REFUSED)


# the project-file swap -------------------------------------------------------

def signed_lines(old, new):
    """The lines new adds and removes relative to old, with every project
    identifier replaced, as a counter of line to count (negative for a
    removal). This does not depend on how a diff pairs the lines up."""
    count = collections.Counter()
    for line in new.splitlines():
        count[PBX_ID.sub('ID', line)] += 1
    for line in old.splitlines():
        count[PBX_ID.sub('ID', line)] -= 1
    return {k: v for k, v in count.items() if v}


def patch_project_lines(patch):
    """The same counter, read from the project-file part of a patch."""
    count = collections.Counter()
    current = None
    in_hunk = False
    with open(patch, 'rb') as f:
        for raw in f:
            line = raw.decode('utf-8', 'surrogateescape').rstrip('\n')
            if line.startswith('diff --git '):
                current = line
                in_hunk = False
                continue
            if current is None or not current.endswith(' b/' + PROJECT):
                continue
            if line.startswith('@@'):
                in_hunk = True
            elif in_hunk and line[:1] in ('+', '-'):
                count[PBX_ID.sub('ID', line[1:])] += 1 if line[0] == '+' else -1
    return {k: v for k, v in count.items() if v}


def swaps_of(rec):
    """The unit's pbxproj_swap.py argument strings, in the order they run."""
    swap = rec.get('swap')
    if not swap:
        return []
    return [swap] if isinstance(swap, str) else list(swap)


def check_swap(repo, patch, swaps):
    """Refuses swap arguments that do not make the author's project-file
    change: the swap is made on HEAD's project file, and the lines it adds
    and removes, identifiers aside, must be the lines the patch adds and
    removes there. A missing --h, for example, would otherwise keep a
    reference to a deleted header in every tree the tool builds."""
    text = repo.git('show', 'HEAD:' + PROJECT).stdout
    changed = text
    for swap in swaps:
        changed = repo.swap(changed, swap)
        if changed is None:
            break
    if changed is None:
        raise Fail('pbxproj_swap.py refuses these --swap arguments on HEAD\'s project file; give the ones the '
                   'author ran', EXIT_REFUSED)
    ours = signed_lines(text.decode('utf-8', 'surrogateescape'), changed.decode('utf-8', 'surrogateescape'))
    theirs = patch_project_lines(patch)
    if ours != theirs:
        for line in sorted(set(ours) | set(theirs)):
            if ours.get(line, 0) != theirs.get(line, 0):
                say('line %s: the author\'s patch adds it %d times, these arguments add it %d times '
                    '(a negative count is a removal)' % (line.strip(), theirs.get(line, 0), ours.get(line, 0)))
        raise Fail('the --swap arguments do not make the project-file change in the patch; give the '
                   'pbxproj_swap.py arguments the author ran; nothing recorded', EXIT_REFUSED)


# commands ---------------------------------------------------------------

def cmd_save(repo, a):
    if a.path not in PATHS:
        raise Fail('--path must be one of %s' % ', '.join(PATHS), EXIT_USAGE)
    rec = make_record(repo, a.unit, a.path, a.patch, a.swap, a.project_hunks, a.leave_out)
    reconcile(repo)
    try:
        old = repo.load(a.unit)
    except Fail:
        old = None
    if old is not None and old['state'] == 'staged':
        raise Fail('unit %s is already recorded and staged; use replace' % a.unit, EXIT_REFUSED)
    if rec['project'] == 'swap':
        check_swap(repo, a.patch, swaps_of(rec))
    head_index = repo.tmp_index('reconcile-index', 'HEAD')
    if in_head(repo, rec, a.patch, head_index):
        raise Fail('the change of %s is already in HEAD; nothing recorded' % a.unit, EXIT_REFUSED)
    others = repo.staged_records(but=rec['unit'])
    found = presence(repo, rec, a.patch, others, head_index)
    if found != 'present':
        raise Fail('the change of %s is %s your index: stage it first (lane_clone.py collect N --to-index), '
                   'then save it; nothing recorded'
                   % (a.unit, 'not in' if found == 'absent' else 'only partly in'), EXIT_REFUSED)
    repo.put_file(a.patch, repo.patch_file(rec))
    rec['patch_sha'] = sha256(repo.patch_file(rec))
    repo.store(rec)
    say('recorded %s (%s): %d paths, project %s, left out of its commit: %s'
        % (a.unit, a.path, len(rec['paths']), rec['project'], ', '.join(rec['left_out']) or 'nothing'))
    return 0


def make_record(repo, unit, path, patch, swap, hunks, leave_out):
    os.makedirs(repo.units_dir, exist_ok=True)
    paths = repo.patch_paths(patch)
    touches_project = PROJECT in paths
    if touches_project and not swap and not hunks:
        raise Fail('the patch changes %s: give --swap with the author\'s pbxproj_swap.py arguments, '
                   'or --project-hunks' % PROJECT, EXIT_USAGE)
    if swap and hunks:
        raise Fail('--swap and --project-hunks do not go together', EXIT_USAGE)
    if (swap or hunks) and not touches_project:
        raise Fail('the patch does not change %s' % PROJECT, EXIT_USAGE)
    if swap and any('--project' in shlex.split(one) for one in swap):
        raise Fail('--swap must not name --project; the tool adds it', EXIT_USAGE)
    left_out = sorted(set(p for p in paths
                          if (path != 'full' and fnmatch.fnmatchcase(p, DOSSIER_GLOB)))
                      | set(leave_out or []))
    return {'unit': unit, 'path': path, 'paths': paths, 'left_out': left_out,
            'project': 'swap' if swap else ('hunks' if hunks else 'none'),
            'swap': list(swap) if swap else None, 'state': 'staged', 'saved': time.time()}


def cmd_assemble(repo, a):
    if len(a.units) > MAX_BATCH:
        raise Fail('a batch holds at most %d units' % MAX_BATCH, EXIT_USAGE)
    if len(set(a.units)) != len(a.units):
        raise Fail('a unit is named twice', EXIT_USAGE)
    only = a.patch_only
    old = repo.load_assembly()
    if not only and old is not None and old.get('landed') and len(old['landed']) < len(old['units']):
        raise Fail('the earlier assembly is partly landed: run land again to finish it, or batch_gate.py '
                   'abandon to stop it where it is', EXIT_REFUSED)
    reconcile(repo)
    recs = [repo.load(u) for u in a.units]
    for rec in recs:
        if rec['state'] != 'staged':
            raise Fail('unit %s is %s, not staged' % (rec['unit'], rec['state']), EXIT_REFUSED)
    if not only and os.path.exists(repo.assembly_path()):
        os.unlink(repo.assembly_path())
    head = repo.head()
    prefix = 'review-' if only else ''
    index = repo.tmp_index(prefix + 'index', head)
    trees = [repo.head_tree()]
    done, left, patches = [], [], {}
    for rec in recs:
        trial = repo.copy_index(index, prefix + 'index.try')
        if not repo.apply_cached(trial, repo.patch_file(rec), excludes=repo.excludes(rec)):
            left.append({'unit': rec['unit'], 'why': 'its patch does not apply after the earlier units'})
            continue
        if rec['project'] == 'swap':
            changed = repo.blob_text(trial, PROJECT)
            for swap in swaps_of(rec):
                changed = repo.swap(changed, swap) if changed is not None else None
            if changed is None:
                left.append({'unit': rec['unit'], 'why': 'pbxproj_swap.py refused its swap'})
                continue
            repo.put_blob(trial, PROJECT, changed)
        shutil.copyfile(trial, index)
        trees.append(repo.out('write-tree', index=index))
        done.append(rec['unit'])
        patches[rec['unit']] = sha256(repo.patch_file(rec))
    for item in left:
        say('left out %s: %s; it needs the way back (replace) before it is gated again'
            % (item['unit'], item['why']))
    if not done:
        raise Fail('no unit could be assembled', EXIT_CONFLICT)
    patch = os.path.abspath(only) if only else os.path.join(repo.batch_dir, 'batch.patch')
    with open(patch, 'wb') as f:
        f.write(repo.git('diff', *(DIFF_FLAGS + [trees[0], trees[-1]])).stdout)
    if only:
        print('patch %s' % patch)
        return 0
    repo.store_assembly({'base': head, 'units': done, 'trees': trees, 'left_out': left,
                         'patches': patches, 'passed': None, 'landed': []})
    for unit, tree in zip(done, trees[1:]):
        print('%s %s' % (tree, unit))
    print('patch %s' % patch)
    return 0


def check_patches(repo, asm):
    """Refuses when a unit of the assembly not landed yet has been collected
    again (replace) or taken out since it was assembled, since what would
    land is then no longer what is staged."""
    for unit in asm['units'][len(asm['landed']):]:
        rec = repo.load(unit)
        changed = sha256(repo.patch_file(rec)) != asm.get('patches', {}).get(unit, sha256(repo.patch_file(rec)))
        if changed or rec['state'] in ('absent', 'dropped'):
            next_step = ('run batch_gate.py abandon, then assemble the rest again and gate them'
                         if asm['landed'] else 'assemble again and gate again')
            raise Fail('%s was %s since it was assembled; %s'
                       % (unit, 'collected again' if changed else 'marked %s' % rec['state'], next_step),
                       EXIT_REFUSED)


def resolve_lane(repo, lane_arg, lanes_dir=None):
    if not lane_arg:
        raise Fail('--lane must not be empty', EXIT_USAGE)
    if lanes_dir is not None and not lanes_dir:
        raise Fail('--lanes-dir must not be empty', EXIT_USAGE)
    m = LANE_NAME.match(lane_arg)
    if m:
        digits = m.group(1).lstrip('0')
        if not digits:
            raise Fail('invalid lane %s (lane numbers start at 1)' % lane_arg, EXIT_USAGE)
        lanes_root = os.path.realpath(
            os.path.abspath(lanes_dir) if lanes_dir is not None else os.path.realpath(repo.root) + '.lanes')
        lane = os.path.join(lanes_root, 'lane-%s' % digits)
        if not os.path.isdir(lane):
            raise Fail('no lane directory %s (from --lane %s)' % (lane, lane_arg), EXIT_USAGE)
    else:
        lane = os.path.abspath(lane_arg)
        if not os.path.isdir(lane):
            raise Fail('no lane directory %s' % lane, EXIT_USAGE)
    try:
        top = repo.git('rev-parse', '--show-toplevel', cwd=lane, check=False)
        if top.returncode != 0:
            detail = top.stderr.decode('utf-8', 'replace').strip()
            msg = 'lane directory %s is not a git working tree' % lane
            if detail:
                msg += ': %s' % detail
            raise Fail(msg, EXIT_USAGE)
        toplevel = top.stdout.decode('utf-8', 'surrogateescape')
        if toplevel.endswith('\n'):
            toplevel = toplevel[:-1]
        if not os.path.samefile(toplevel, lane):
            raise Fail('lane directory %s is not a git working tree root' % lane, EXIT_USAGE)
    except OSError as e:
        raise Fail('cannot access lane directory %s: %s' % (lane, e.strerror or e), EXIT_USAGE)
    return lane


def cmd_passed(repo, a):
    asm = need_assembly(repo)
    if asm['landed']:
        raise Fail('this assembly is already landing', EXIT_REFUSED)
    if repo.head() != asm['base']:
        raise Fail('HEAD moved since the assembly was built; assemble again', EXIT_REFUSED)
    check_patches(repo, asm)
    lane = resolve_lane(repo, a.lane, a.lanes_dir)
    if repo.out('rev-parse', 'HEAD', cwd=lane) != asm['base']:
        raise Fail('the lane is not at the assembly\'s base commit', EXIT_REFUSED)
    if repo.git('diff', '--quiet', cwd=lane, check=False).returncode != 0:
        raise Fail('the lane has changes in its working tree that its index does not hold', EXIT_REFUSED)
    if repo.out('write-tree', cwd=lane) != asm['trees'][-1]:
        raise Fail('the lane does not hold this assembly\'s tree', EXIT_REFUSED)
    asm['passed'] = asm['trees'][-1]
    repo.store_assembly(asm)
    say('recorded the gate as passed for %s' % ', '.join(asm['units']))
    return 0


def need_assembly(repo):
    asm = repo.load_assembly()
    if asm is None:
        raise Fail('there is no assembly (batch_gate.py assemble)', EXIT_REFUSED)
    return asm


def mark_landed(repo, unit, commit):
    rec = repo.load(unit)
    rec['state'] = 'landed'
    rec['commit'] = commit
    rec['cleaned'] = False
    repo.store(rec)


def cmd_land(repo, a):
    asm = need_assembly(repo)
    if asm['passed'] != asm['trees'][-1]:
        raise Fail('the gate is not recorded as passed for this assembly (batch_gate.py passed)',
                   EXIT_REFUSED)
    # A unit is named by the name it was saved under or by its flat name.
    messages = {}
    for unit, path in a.message or []:
        messages[repo.unit_name(unit)] = path
    flat = [repo.unit_name(u) for u in asm['units']]
    missing = [u for u, f in zip(asm['units'], flat) if f not in messages]
    extra = [u for u in messages if u not in flat]
    if missing or extra:
        raise Fail('give exactly one --message per assembled unit (missing: %s; not assembled: %s)'
                   % (', '.join(missing) or 'none', ', '.join(extra) or 'none'), EXIT_USAGE)
    for path in messages.values():
        if not os.path.isfile(path):
            raise Fail('no message file %s' % path, EXIT_USAGE)
    if repo.unmerged():
        raise Fail('your index has unmerged entries', EXIT_REFUSED)
    reconcile(repo)
    refuse_partial(repo)
    check_patches(repo, asm)
    # The clean-up at the end writes these paths; refuse now, before any
    # commit, rather than land and then be unable to clean up.
    paths = set()
    for rec in repo.records():
        if rec['unit'] in asm['units'] or (rec['state'] == 'landed' and not rec.get('cleaned')):
            paths |= set(rec['paths']) - set(rec['left_out'])
    repo.refuse_unstaged(paths)
    landed = asm['landed']
    for k in range(len(landed), len(asm['units'])):
        unit = asm['units'][k]
        expected = landed[-1] if landed else asm['base']
        head = repo.head()
        if head != expected:
            parent = repo.git('rev-parse', '--verify', '-q', 'HEAD^', check=False).stdout.decode().strip()
            if parent == expected and repo.head_tree() == asm['trees'][k + 1]:
                # The unit's commit was made and the tool stopped before
                # recording it.
                say('HEAD is the commit of %s made before the landing stopped; taking it as landed' % unit)
            else:
                raise Fail('HEAD is not %s, the commit %s was gated to land on: something else was committed. '
                           'The units of this batch landed so far stand; run batch_gate.py abandon (it also '
                           'runs the clean-up), then assemble the rest again and gate them'
                           % (expected[:12], unit), EXIT_REFUSED)
        else:
            if repo.head_tree() != asm['trees'][k]:
                raise Fail('HEAD\'s tree is not the assembled tree before %s' % unit, EXIT_REFUSED)
            index = repo.tmp_index('commit-index', asm['trees'][k + 1])
            p = repo.git('commit', '-q', '-F', os.path.abspath(messages[repo.unit_name(unit)]), index=index,
                         check=False, safe=False)
            if p.returncode != 0:
                raise Fail('the commit of %s was refused: %s. If the cause lies outside the gated change (a hook '
                           'that could not run, a full disk), remove it and run land again: it resumes with '
                           '%s. If the unit\'s own content was refused, run batch_gate.py abandon: the units '
                           'landed so far stand and the rest stay staged; send %s back to its author, bring '
                           'its new patch in with replace, and assemble and gate the rest again'
                           % (unit, (p.stderr + p.stdout).decode('utf-8', 'replace').strip(), unit, unit))
            if repo.head_tree() != asm['trees'][k + 1]:
                raise Fail('the commit of %s does not hold its assembled tree' % unit)
        landed.append(repo.head())
        asm['landed'] = landed
        repo.store_assembly(asm)
        mark_landed(repo, unit, landed[-1])
        print('%s %s' % (landed[-1], unit))
    say('landed %d units; now the clean-up' % len(landed))
    try:
        return cleanup(repo)
    except Fail as e:
        raise Fail('every unit landed, but the clean-up did not run: %s; run batch_gate.py cleanup once that '
                   'is fixed' % e, EXIT_ERROR)


def cmd_abandon(repo, a):
    asm = need_assembly(repo)
    reconcile(repo)
    # Everything the clean-up checks is checked before the assembly is
    # ended, so that a refusal leaves the assembly in place.
    plan = cleanup_plan(repo)
    landed = [u for u in asm['units'] if repo.load(u)['state'] == 'landed']
    rest = [u for u in asm['units'] if u not in landed]
    os.replace(repo.assembly_path(), os.path.join(repo.batch_dir, 'assembly.abandoned.json'))
    say('abandoned the assembly; landed and kept: %s; still staged, to be assembled again: %s'
        % (', '.join(landed) or 'none', ', '.join(rest) or 'none'))
    return apply_cleanup(repo, plan)


def cmd_cleanup(repo, a):
    reconcile(repo)
    return cleanup(repo)


def cleanup(repo):
    """Brings your index and working tree in line after units landed: the
    paths of each landed unit not cleaned up yet are set to HEAD plus the
    changes of the units still staged."""
    return apply_cleanup(repo, cleanup_plan(repo))


def cleanup_plan(repo):
    """Works out the clean-up and refuses, changing nothing, when it cannot
    be made: returns (landed records, paths to set, index to set them from)."""
    if repo.unmerged():
        raise Fail('your index has unmerged entries', EXIT_REFUSED)
    refuse_partial(repo)
    landed = [r for r in repo.records() if r['state'] == 'landed' and not r.get('cleaned')]
    staged = repo.staged_records()
    step_paths = set()
    for rec in landed:
        step_paths |= set(rec['paths']) - set(rec['left_out'])
    index, failed, project_ok = repo.desired(staged, 'after')
    keep = set()
    for rec in failed:
        keep |= set(rec['paths']) - {PROJECT}
        say('%s no longer applies on HEAD: its paths are left as they are in your index; it needs '
            'the way back (replace)' % rec['unit'])
    if not project_ok:
        keep.add(PROJECT)
        say('the project file is left as it is in your index')
    repo.refuse_unstaged(step_paths - keep)
    return landed, step_paths - keep, index


def apply_cleanup(repo, plan):
    landed, paths, index = plan
    repo.materialize(paths, index)
    for rec in landed:
        rec['cleaned'] = True
        repo.store(rec)
    return final_check(repo)


def final_check(repo):
    allowed = set()
    for rec in repo.records():
        if rec['state'] == 'staged':
            allowed |= set(rec['paths'])
        if rec['state'] in ('staged', 'landed'):
            allowed |= set(rec['left_out'])
    raw = repo.git('diff', '--cached', '--name-only', '-z', '--no-renames', 'HEAD').stdout
    staged = set(p.decode('utf-8', 'surrogateescape') for p in raw.split(b'\0') if p)
    extra = sorted(staged - allowed)
    if extra:
        for path in extra:
            say('staged but belongs to no unit: %s' % path)
        return EXIT_CHECK
    say('index check passed: %d staged paths, all belonging to recorded units' % len(staged))
    return 0


def cmd_replace(repo, a):
    if a.path is not None and a.path not in PATHS:
        raise Fail('--path must be one of %s' % ', '.join(PATHS), EXIT_USAGE)
    reconcile(repo)
    rec = repo.load(a.unit)
    if rec['state'] == 'absent':
        raise Fail('unit %s is absent from your index: stage it (lane_clone.py collect N --to-index) and save '
                   'it again' % a.unit, EXIT_REFUSED)
    if rec['state'] not in ('staged', 'partial'):
        raise Fail('unit %s is %s, not staged' % (a.unit, rec['state']), EXIT_REFUSED)
    if repo.unmerged():
        raise Fail('your index has unmerged entries', EXIT_REFUSED)
    swap = a.swap if a.swap is not None else (swaps_of(rec) if not a.project_hunks else None)
    hunks = a.project_hunks or (a.swap is None and rec['project'] == 'hunks')
    new = make_record(repo, rec['unit'], a.path or rec['path'], a.patch, swap, hunks,
                      [p for p in rec['left_out'] if not fnmatch.fnmatchcase(p, DOSSIER_GLOB)])
    if new['project'] == 'swap':
        check_swap(repo, a.patch, swaps_of(new))
    new['saved'] = rec['saved']
    return put_in_index(repo, rec, new, a.patch)


def put_in_index(repo, rec, new, patch):
    """Replaces rec's change in your index by new (whose patch is patch),
    or takes it out when new is None."""
    refuse_partial(repo, but=rec['unit'])
    others = repo.staged_records(but=rec['unit'])
    affected = set(rec['paths']) | (set(new['paths']) if new else set())
    units = others + ([new] if new else [])
    index, failed, project_ok = repo.desired(units, 'replace', new=(new, patch) if new else None)
    if new is not None and new in failed:
        raise Fail('the new patch of %s does not apply on HEAD with the other staged units; nothing '
                   'changed' % rec['unit'], EXIT_CONFLICT)
    for other in failed:
        if affected & set(other['paths']):
            raise Fail('%s shares a path with %s and no longer applies on HEAD; bring it back first; '
                       'nothing changed' % (other['unit'], rec['unit']), EXIT_REFUSED)
    if not project_ok and PROJECT in affected:
        raise Fail('the project file could not be made again; nothing changed', EXIT_REFUSED)
    repo.refuse_unstaged(affected)
    repo.materialize(affected, index)
    if new is not None:
        saved = repo.patch_file(rec)
        # A replace that stopped after copying the new patch in has left the
        # saved patch differing from the one recorded, and the patch kept as
        # .patch.old is then still the original: keep it.
        if rec.get('patch_sha') is None or sha256(saved) == rec['patch_sha']:
            repo.put_file(saved, saved + '.old')
        if os.path.abspath(patch) != os.path.abspath(saved):
            repo.put_file(patch, saved)
        new['patch_sha'] = sha256(saved)
        repo.store(new)
        say('replaced %s in your index' % rec['unit'])
    return final_check(repo)


def cmd_drop(repo, a):
    reconcile(repo)
    rec = repo.load(a.unit)
    if rec['state'] in ('staged', 'partial'):
        status = put_in_index(repo, rec, None, None)
    elif rec['state'] == 'landed':
        if not rec.get('cleaned'):
            raise Fail('%s has landed but is not cleaned up yet; run batch_gate.py cleanup first' % a.unit,
                       EXIT_REFUSED)
        keep = os.path.join(repo.units_dir, repo.unit_name(rec['unit']) + '.left-out')
        for path in rec['left_out']:
            full = os.path.join(repo.root, path)
            if repo.entry(None, path) is not None:
                repo.git('update-index', '--force-remove', '--', path)
            if os.path.lexists(full):
                os.makedirs(os.path.dirname(os.path.join(keep, path)), exist_ok=True)
                shutil.move(full, os.path.join(keep, path))
        status = 0
    else:
        status = 0
    rec['state'] = 'dropped'
    repo.store(rec)
    say('dropped %s' % rec['unit'])
    return status


def patch_lines(path, leave_out):
    """A sorted list of (file, line) for each line the patch adds or removes,
    leaving out the project file, dossiers and leave_out. A binary file
    counts as one entry naming its new content's id."""
    files = []
    with open(path, 'rb') as f:
        for raw in f:
            line = raw.decode('utf-8', 'surrogateescape').rstrip('\n')
            if line.startswith('diff --git '):
                m = re.match(r'diff --git a/(.*) b/(.*)$', line)
                files.append({'name': m.group(2) if m else line, 'lines': [], 'new': None,
                              'binary': False, 'in_hunk': False})
                continue
            if not files:
                continue
            cur = files[-1]
            if line.startswith('@@'):
                cur['in_hunk'] = True
            elif line.startswith('GIT binary patch'):
                cur['binary'] = True
            elif line.startswith('index ') and not cur['in_hunk']:
                cur['new'] = line.split()[1].split('..')[-1]
            elif cur['in_hunk'] and (line.startswith('+') or line.startswith('-')):
                cur['lines'].append(line)
    result = []
    for cur in files:
        name = cur['name']
        if name == PROJECT or fnmatch.fnmatchcase(name, DOSSIER_GLOB) or name in leave_out:
            continue
        if cur['binary']:
            result.append((name, 'binary file, new content %s' % cur['new']))
        else:
            result.extend((name, line) for line in cur['lines'])
    return sorted(result)


def cmd_same_lines(repo, a):
    old = patch_lines(a.old, set(a.leave_out or []))
    new = patch_lines(a.new, set(a.leave_out or []))
    if old == new:
        print('same: the patches add and remove the same lines; the gate is enough')
        return 0
    import difflib
    for line in difflib.unified_diff(['%s: %s' % x for x in old], ['%s: %s' % x for x in new],
                                     'old', 'new', lineterm='', n=0):
        print(line)
    print('different: a fresh review is due')
    return 1


def cmd_list(repo, a):
    reconcile(repo)
    for rec in repo.records():
        print('%-8s %-8s %-6s %s' % (rec['state'], rec['path'], rec['project'], rec['unit']))
    asm = repo.load_assembly()
    if asm:
        print('assembly on %s: %s; passed: %s; landed %d of %d' % (
            asm['base'][:12], ', '.join(asm['units']), 'yes' if asm['passed'] else 'no',
            len(asm['landed']), len(asm['units'])))
    return 0


def main(argv=None):
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--root', help='the checkout (default: the one holding the current directory)')
    ap.add_argument('--swap-tool', default=os.path.join(here, 'pbxproj_swap.py'))
    sub = ap.add_subparsers(dest='command')
    p = sub.add_parser('save')
    p.add_argument('unit')
    p.add_argument('--path', required=True)
    p.add_argument('--patch', required=True)
    p.add_argument('--swap', action='append')
    p.add_argument('--project-hunks', action='store_true')
    p.add_argument('--leave-out', action='append')
    p = sub.add_parser('assemble')
    p.add_argument('units', nargs='+')
    p.add_argument('--patch-only', metavar='FILE')
    p = sub.add_parser('passed')
    p.add_argument('--lane', required=True)
    p.add_argument('--lanes-dir', help='where lanes live (default: <repo>.lanes)')
    p = sub.add_parser('land')
    p.add_argument('--message', nargs=2, action='append', metavar=('UNIT', 'FILE'))
    sub.add_parser('cleanup')
    sub.add_parser('abandon')
    p = sub.add_parser('replace')
    p.add_argument('unit')
    p.add_argument('--patch', required=True)
    p.add_argument('--path')
    p.add_argument('--swap', action='append')
    p.add_argument('--project-hunks', action='store_true')
    p = sub.add_parser('same-lines')
    p.add_argument('old')
    p.add_argument('new')
    p.add_argument('--leave-out', action='append')
    p = sub.add_parser('drop')
    p.add_argument('unit')
    sub.add_parser('list')
    a = ap.parse_args(argv)
    if a.command is None:
        ap.print_help(sys.stderr)
        return EXIT_USAGE
    try:
        root = a.root
        if root is None:
            p = subprocess.run(['git', 'rev-parse', '--show-toplevel'], stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE)
            if p.returncode != 0:
                raise Fail('not in a git checkout; pass --root', EXIT_USAGE)
            root = p.stdout.decode().strip()
        repo = Repo(os.path.abspath(root), a.swap_tool)
        handler = {'save': cmd_save, 'assemble': cmd_assemble, 'passed': cmd_passed, 'land': cmd_land,
                   'cleanup': cmd_cleanup, 'abandon': cmd_abandon, 'replace': cmd_replace, 'same-lines': cmd_same_lines,
                   'drop': cmd_drop, 'list': cmd_list}[a.command]
        return handler(repo, a)
    except Fail as e:
        say(str(e))
        return e.status


if __name__ == '__main__':
    sys.exit(main())
