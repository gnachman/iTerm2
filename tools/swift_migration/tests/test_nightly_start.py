"""Tests for tools/swift_migration/nightly_start.sh, the nightly start script.

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_nightly_start.py'

No test starts a real Claude Code session. A stub `claude` in a temporary
directory stands in for it: called as `claude /usage` it prints the text in
$STUB_USAGE (or fails with $STUB_USAGE_EXIT, or hangs with
$STUB_USAGE_HANG); called any other way, which happens inside the tmux
pane, it records its arguments, one per line, and the environment it was
given, tries the pushes the guards must block and the fetch and local
clones they must allow (with plain git, no model involved), and exits with
$STUB_EXIT. With $STUB_HANG
it instead reads its terminal until a line contains /exit, as Claude Code
ends on /exit.

The session runs in the real tmux, on a private socket in the test's
temporary directory (NIGHTLY_TMUX_SOCKET); teardown kills that server and
no other. The tests that need tmux are skipped, visibly, without it.

Each test makes a throwaway "owner" checkout and a nightly clone of it with
the real nightly_clone.sh setup (its only remote a read-only bare mirror),
so the preflight, the refresh and the git guards are tested on real
repositories and nothing touches this checkout. Logs and the lock go to a
temporary NIGHTLY_ROOT.

The fixed "now" is Thursday 2026-11-19 at 1am in America/Los_Angeles, the
fifth night after the Saturday noon reset: the ceiling is 5/7 = 71.4%.
"""

import json
import datetime
import os
import plistlib
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL_DIR = os.path.dirname(HERE)
REPO = os.path.dirname(os.path.dirname(TOOL_DIR))
SCRIPT = os.path.join(TOOL_DIR, 'nightly_start.sh')
CLONE_TOOL = os.path.join(TOOL_DIR, 'nightly_clone.sh')
LANE_TOOL = os.path.join(TOOL_DIR, 'lane_clone.py')
PLIST = os.path.join(TOOL_DIR,
                     'com.googlecode.iterm2.swift-migration-nightly.plist')
TMUX = shutil.which('tmux') or next(
    (p for p in ('/opt/homebrew/bin/tmux', '/usr/local/bin/tmux')
     if os.access(p, os.X_OK)), None)

STUB = r'''#!/bin/sh
# Claude Code does not die on Ctrl-C, and the stop sequence types one; a
# stub that has not yet started the fake TUI must not die on it either.
trap '' INT
if [ "$1" = "/usage" ] && [ $# -eq 1 ]; then
  echo usage >> "$STUB_DIR/usage_calls"
  if [ -n "${STUB_USAGE_HANG:-}" ]; then
    echo $$ > "$STUB_DIR/usage_pid"
    exec sleep 600
  fi
  if [ -n "${STUB_USAGE_EXIT:-}" ]; then echo "error" ; exit "$STUB_USAGE_EXIT"; fi
  cat "$STUB_USAGE"
  exit 0
fi
echo "start $$" >> "$STUB_DIR/sessions"
for a in "$@"; do printf '%s\n' "$a"; done > "$STUB_DIR/session_args"
env > "$STUB_DIR/session_env"
pwd > "$STUB_DIR/session_pwd"
git rev-parse HEAD > "$STUB_DIR/session_head"
if [ -d "$NIGHTLY_ROOT/lock" ]; then echo held > "$STUB_DIR/lock_during_session"; fi
# The guards, exercised with plain git: every push fails, fetching and
# cloning from a local path work.
# Only ever inside the test's throwaway checkout, never anywhere else.
case "$(pwd -P)" in
  "$STUB_SAFE_ROOT"/*) ;;
  *) echo "not in the throwaway checkout: $(pwd -P)" > "$STUB_DIR/git_results"
     echo 'stub refused'; exit 99 ;;
esac
{
  for target in origin "$STUB_REMOTE" "file://$STUB_REMOTE" \
      https://nightly-test.invalid/r.git ssh://git@nightly-test.invalid/r.git \
      git@nightly-test.invalid:r.git; do
    if git push "$target" HEAD:refs/heads/pushed-by-stub >/dev/null 2>&1; then
      echo "push $target: SUCCEEDED"
    else
      echo "push $target: failed"
    fi
  done
  if git -C . push origin HEAD:refs/heads/pushed-by-stub >/dev/null 2>&1; then
    echo "push -C: SUCCEEDED"; else echo "push -C: failed"; fi
  # The owner's (throwaway) checkout, by absolute path, file:// URL and
  # relative path: pushInsteadOf is the only environment layer here.
  if git push "$STUB_OWNER" HEAD:refs/heads/pushed-by-stub >/dev/null 2>&1; then
    echo "push owner path: SUCCEEDED"; else echo "push owner path: failed"; fi
  if git push "file://$STUB_OWNER" HEAD:refs/heads/pushed-by-stub >/dev/null 2>&1; then
    echo "push owner file url: SUCCEEDED"; else echo "push owner file url: failed"; fi
  if git push "../$(basename "$STUB_OWNER")" HEAD:refs/heads/pushed-by-stub >/dev/null 2>&1; then
    echo "push owner relative: SUCCEEDED"; else echo "push owner relative: failed"; fi
  # With $STUB_LOCAL_PUSH, the local-path routes into the owner's checkout
  # that no environment layer stops: a remote with an explicit pushurl,
  # send-pack, a relative path that starts with neither / nor . (from the
  # parent directory, with --git-dir), and a fetch run in his checkout.
  if [ -n "${STUB_LOCAL_PUSH:-}" ]; then
    night=$(pwd -P)
    if (cd .. && git --git-dir="$night/.git" push "$(basename "$STUB_OWNER")" \
          HEAD:refs/heads/pushed-by-stub-relative >/dev/null 2>&1); then
      echo "push relative from parent: SUCCEEDED"; else echo "push relative from parent: failed"; fi
    if git -C "$STUB_OWNER" fetch -q "$night" HEAD:refs/heads/fetched-by-stub >/dev/null 2>&1; then
      echo "fetch into owner: SUCCEEDED"; else echo "fetch into owner: failed"; fi
    git remote add stubv "$STUB_OWNER" && git config remote.stubv.pushurl "$STUB_OWNER"
    if git push stubv HEAD:refs/heads/pushed-by-stub-pushurl -f >/dev/null 2>&1; then
      echo "push pushurl remote: SUCCEEDED"; else echo "push pushurl remote: failed"; fi
    git remote remove stubv
    if git send-pack "$STUB_OWNER" HEAD:refs/heads/pushed-by-stub-send-pack >/dev/null 2>&1; then
      echo "send-pack: SUCCEEDED"; else echo "send-pack: failed"; fi
  fi
  if git fetch -q origin 2>/dev/null; then echo "fetch: ok"; else echo "fetch: failed"; fi
  # A Swift package resolved as Xcode's SwiftPM does it: a mirror clone into
  # its repositories cache, an update of it, then the working copy made by a
  # local clone that shares the cache's objects (--shared: alternates), a
  # checkout and a submodule update. Here from a scratch package repository,
  # by path.
  spm="$STUB_DIR/spm"
  if git init -q -b master "$STUB_DIR/package" >/dev/null 2>&1 &&
     git -C "$STUB_DIR/package" commit -q --allow-empty -m package >/dev/null 2>&1 &&
     git clone -q -c core.symlinks=true -c core.fsmonitor=false -c core.longpaths=true \
         --mirror "$STUB_DIR/package" "$spm/repositories/r" >/dev/null 2>&1 &&
     git -C "$spm/repositories/r" remote update -p >/dev/null 2>&1 &&
     git clone -q -c core.symlinks=true -c core.fsmonitor=false -c core.longpaths=true \
         --shared --no-checkout "$spm/repositories/r" "$spm/checkouts/r" >/dev/null 2>&1 &&
     git -C "$spm/checkouts/r" checkout -q -f master >/dev/null 2>&1 &&
     git -C "$spm/checkouts/r" submodule update -q --init --recursive >/dev/null 2>&1 &&
     [ -s "$spm/checkouts/r/.git/objects/info/alternates" ]; then
    echo "package clone: ok"; else echo "package clone: failed"; fi
  if git clone -q "file://$STUB_REMOTE" "$STUB_DIR/file-clone" >/dev/null 2>&1; then
    echo "file clone: ok"; else echo "file clone: failed"; fi
  if git status --porcelain >/dev/null 2>&1; then echo "status: ok"; else echo "status: failed"; fi
} > "$STUB_DIR/git_results"
if [ -n "${STUB_TMUX:-}" ]; then
  "$STUB_TMUX" show-options -g update-environment > "$STUB_DIR/update_env" 2>&1
fi
if [ -n "${STUB_OWNER_BRANCH:-}" ]; then
  git -C "$STUB_OWNER" branch "$STUB_OWNER_BRANCH"
fi
if [ -n "${STUB_HIDE_RULES:-}" ]; then
  echo 'a rule from the night' > CLAUDE.md
  git add CLAUDE.md && git commit -q -m 'night adds a rule'
  git update-ref refs/remotes/origin/master HEAD
fi
if [ -n "${STUB_COMMIT_RULES:-}" ]; then
  echo "# changed by the night" >> .claude/agents/migration-author.md
  git commit -q -am 'night changes an agent definition'
fi
if [ -n "${STUB_SWITCH_BRANCH:-}" ]; then git checkout -q -b "$STUB_SWITCH_BRANCH"; fi
if [ -n "${STUB_DIRTY:-}" ]; then echo '# left changed by the night' >> .gitignore; fi
if [ -n "${STUB_RACE_HOLD:-}" ]; then
  while [ ! -e "$STUB_DIR/release" ] && [ -d "$STUB_DIR" ]; do sleep 0.05; done
fi
if [ -n "${STUB_ESCAPE:-}" ]; then
  # Children that leave the session's process group and session, as Claude
  # Code's Bash tool and the migration's tools can.
  "$STUB_PYTHON" -c '
import os, subprocess, sys, time
d = sys.argv[1]
p = subprocess.Popen(["/bin/sleep", "600"], start_new_session=True)
open(os.path.join(d, "newsession"), "w").write(str(p.pid))
r, w = os.pipe()
if os.fork() == 0:
    os.setsid()
    pid = os.fork()
    if pid == 0:
        os.execv("/bin/sleep", ["/bin/sleep", "601"])
    os.write(w, str(pid).encode())
    os._exit(0)
os.close(w)
open(os.path.join(d, "doublefork"), "w").write(os.read(r, 32).decode())
open(os.path.join(d, "ready"), "w").close()
time.sleep(600)
' "$STUB_DIR" &
  while [ ! -e "$STUB_DIR/ready" ]; do sleep 0.05; done
  /bin/sleep 602 &
  echo $! > "$STUB_DIR/plainchild"
fi
# The input line of Claude Code, modelled by fake_claude_tui.py (raw keys,
# Ctrl-C clears the line, long text with Enter in one burst is a paste,
# /exit submitted ends it); what it submits goes to $STUB_DIR/tui/lines.
tui() {
  mkdir -p "$STUB_DIR/tui"
  "$STUB_PYTHON" -B "$STUB_FAKE_TUI" "$STUB_DIR/tui" "$@"
}
if [ -n "${STUB_HANG:-}" ]; then
  if [ -n "${STUB_DONE:-}" ]; then
    # The session's last action: once its input line is up, it reports
    # that its work is done.
    ( while [ ! -e "$STUB_DIR/tui/ready" ]; do sleep 0.05; done
      "$STUB_DONE" > "$STUB_DIR/done_out" 2>&1 ) &
  fi
  tui
  if [ -e "$STUB_DIR/tui/got_exit" ]; then echo exit > "$STUB_DIR/session_exit"; fi
  exit 0
fi
if [ -n "${STUB_TRUST_DIALOG:-}" ]; then
  tui "Quick safety check: Is this a project you created or one you trust?"
  exit 0
fi
if [ -n "${STUB_DIALOG:-}" ]; then
  tui "Some other startup question nobody will answer? (y/n)"
  exit 0
fi
if [ -n "${STUB_TAMPER_CONFIG:-}" ]; then
  # Last, so that none of the stub's own git commands run it.
  git config core.fsmonitor "$STUB_TAMPER_CONFIG"
  mkdir -p .git/hooks && cp "$STUB_TAMPER_CONFIG" .git/hooks/post-index-change
fi
echo 'stub done'
exit "${STUB_EXIT:-0}"
'''

NOW = '2026-11-19T01:00'

# Stands in for tools/swift_migration/closing_checks.py (NIGHTLY_CLOSING_TOOL).
# It records each call: its arguments, its directory, the time, whether the
# session's tmux server was still there, whether the supervisor's lock was
# held, and whether the API key reached it. With $STUB_CLOSING_RESULT it
# writes a result file where the real runner does; with $STUB_CLOSING_HANG
# it waits until a signal arrives and records it; otherwise it exits with
# $STUB_CLOSING_EXIT.
CLOSING_STUB = r'''
import json, os, signal, subprocess, sys, time
d = os.environ['STUB_DIR']
argv = sys.argv[1:]
root = argv[argv.index('--root') + 1] if '--root' in argv else None
tmux = subprocess.run([os.environ['NIGHTLY_TMUX'], '-S', os.environ['NIGHTLY_TMUX_SOCKET'],
                       'has-session'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
record = {'argv': argv, 'cwd': os.getcwd(), 'now': time.time(),
          'session_gone': tmux.returncode != 0,
          'lock_held': os.path.isdir(os.path.join(os.environ['NIGHTLY_ROOT'], 'lock')),
          'api_key': 'ANTHROPIC_API_KEY' in os.environ,
          'git_config': dict((os.environ.get('GIT_CONFIG_KEY_%d' % i), os.environ.get('GIT_CONFIG_VALUE_%d' % i))
                             for i in range(int(os.environ.get('GIT_CONFIG_COUNT', '0')))),
          'gh_config_dir': os.environ.get('GH_CONFIG_DIR'),
          'git_ssh_command': os.environ.get('GIT_SSH_COMMAND')}
with open(os.path.join(d, 'closing_calls'), 'a') as f:
    f.write(json.dumps(record) + '\n')
print('closing_checks stub: called with %s' % ' '.join(argv))
if os.environ.get('STUB_CLOSING_RESULT') and root:
    out = os.path.join(root, 'tmp', 'closing-checks')
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, 'latest-result.txt'), 'w') as f:
        f.write('Closing checks in %s on abc (subject)\n'
                'Started a, ended b. Overall: failed (exit status 1). Ledger: L\n'
                '  combined: fail (outside_baseline 1), 25 min; log c.log\n'
                '      | a frame that stays in the result file\n'
                '  thread: pass, 40 min; log t.log\n'
                'JSON:\n{"overall": "failed"}\n' % root)
if os.environ.get('STUB_CLOSING_HANG'):
    # A child in the runner's process group, as build_queue.py start is
    # while a job is being started: it records any signal that reaches it.
    child = subprocess.Popen([sys.executable, '-c', """
import os, signal, sys, time
d = sys.argv[1]
def got(signum, frame):
    open(os.path.join(d, 'closing_child_signal'), 'w').write(str(signum))
for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(s, got)
open(os.path.join(d, 'closing_child_ready'), 'w').close()
while True:
    time.sleep(0.1)
""", d])
    while not os.path.exists(os.path.join(d, 'closing_child_ready')):
        time.sleep(0.05)
    def on_signal(signum, frame):
        with open(os.path.join(d, 'closing_signal'), 'w') as f:
            f.write(str(signum))
        # Long enough for a signal sent to the whole group to reach the
        # child too, then the child is ended without a signal it handles.
        time.sleep(1)
        child.kill()
        child.wait()
        sys.exit(128 + signum)
    for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(s, on_signal)
    open(os.path.join(d, 'closing_ready'), 'w').close()
    while True:
        time.sleep(0.1)
sys.exit(int(os.environ.get('STUB_CLOSING_EXIT', '0')))
'''


def usage_text(used):
    return ('Current week (all models): %d%% used · resets Nov 21 at '
            '12pm (America/Los_Angeles)\n' % used)


def wait_until(predicate, bound=60.0):
    end = time.monotonic() + bound
    while time.monotonic() < end:
        if predicate():
            return True
        time.sleep(0.05)
    return predicate()


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


GIT_ENV = {'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1',
           'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@example.invalid',
           'GIT_COMMITTER_NAME': 't',
           'GIT_COMMITTER_EMAIL': 't@example.invalid'}


def git(cwd, *args):
    return subprocess.run(['git'] + list(args), cwd=cwd, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True,
                          env=dict(os.environ, **GIT_ENV)).stdout


def make_writable(top):
    for root, dirs, files in os.walk(top):
        for name in dirs + files:
            path = os.path.join(root, name)
            if not os.path.islink(path):
                os.chmod(path, os.stat(path).st_mode | stat.S_IWUSR)


@unittest.skipUnless(TMUX, 'tmux is not installed; the nightly start is untested')
class NightlyBase(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix='nightly_test.'))
        # A cleanup runs even when setUp fails; tearDown would not.
        self.addCleanup(self.cleanup)
        self.stub_dir = os.path.join(self.tmp, 'stub')
        os.mkdir(self.stub_dir)
        self.claude = os.path.join(self.stub_dir, 'claude')
        with open(self.claude, 'w') as fh:
            fh.write(STUB)
        os.chmod(self.claude, os.stat(self.claude).st_mode | stat.S_IXUSR)
        self.root = os.path.join(self.tmp, 'nightly')
        self.usage = os.path.join(self.tmp, 'usage.txt')
        self.set_usage(usage_text(54))
        self.holders = []
        self.socket = os.path.join(self.tmp, 's')
        # The owner's throwaway checkout, with the agent definitions where
        # the real repository tracks them, and its nightly clone, made by
        # the real nightly_clone.sh.
        self.owner = os.path.join(self.tmp, 'owner')
        git(self.tmp, 'init', '-q', '-b', 'master', self.owner)
        agents = os.path.join(self.owner, '.claude', 'agents')
        os.makedirs(agents)
        for name in ('migration-author.md', 'migration-reviewer.md'):
            shutil.copy(os.path.join(REPO, '.claude', 'agents', name), agents)
        with open(os.path.join(self.owner, '.gitignore'), 'w') as fh:
            fh.write('tmp/\n.claude/*\n!.claude/agents/\n')
        git(self.owner, 'add', '.')
        git(self.owner, 'commit', '-q', '-m', 'init')
        self.prepare_owner()
        # The project's upstream (GitHub in real life), which the owner's
        # checkout tracks as origin; fetched as file:// through the test hook.
        self.up = os.path.join(self.tmp, 'up.git')
        git(self.tmp, 'init', '-q', '--bare', '-b', 'master', self.up)
        git(self.owner, 'remote', 'add', 'origin', 'file://' + self.up)
        self.push_owner()
        self.repo = os.path.join(self.tmp, 'night')
        self.lanes = self.repo + '.lanes'
        self.remote = self.repo + '.origin.git'
        subprocess.run(['/bin/bash', CLONE_TOOL, 'setup', '--source',
                        self.owner, '--clone', self.repo], check=True,
                       stdout=subprocess.DEVNULL,
                       env=dict(os.environ, NIGHTLY_TEST_ALLOW_FILE_UPSTREAM='1', **GIT_ENV))

    def push_owner(self):
        git(self.owner, 'push', '-q', 'origin', 'master')
        git(self.owner, 'fetch', '-q', 'origin')

    def prepare_owner(self):
        """A subclass's additions to the owner's checkout before the clone
        is made."""

    def lane_tool(self, *args, env=None, expect=0):
        """lane_clone.py for the clone, in env (default: the test's)."""
        proc = subprocess.run([sys.executable, '-B', LANE_TOOL, '--repo', self.repo]
                              + list(args), env=env or dict(os.environ, **GIT_ENV),
                              cwd=self.tmp, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, universal_newlines=True,
                              timeout=300)
        self.assertEqual(proc.returncode, expect, proc.stdout + proc.stderr)
        return proc

    def cleanup(self):
        for proc in getattr(self, 'holders', []):
            if proc.poll() is None:
                proc.kill()
            proc.wait()
        repo = getattr(self, 'repo', os.path.join(self.tmp, 'night'))
        for sock in (os.path.join(self.tmp, 's'),
                     os.path.join(repo + '.runs', 'tmux.sock')):
            subprocess.run([TMUX, '-S', sock, 'kill-server'],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        # A child that a broken sweep left: only the /bin/sleep this test
        # started, never a reused pid.
        for name in ('newsession', 'doublefork', 'plainchild'):
            try:
                pid = int(self.read_stub(name))
            except (OSError, ValueError):
                continue
            command = subprocess.run(['ps', '-o', 'command=', '-p', str(pid)],
                                     stdout=subprocess.PIPE,
                                     universal_newlines=True).stdout.strip()
            if command.startswith('/bin/sleep 60'):
                os.kill(pid, signal.SIGKILL)
        make_writable(self.tmp)
        shutil.rmtree(self.tmp)

    def set_usage(self, text):
        with open(self.usage, 'w', encoding='utf-8') as fh:
            fh.write(text)

    def env(self, now=NOW, **extra):
        env = {
            'PATH': self.stub_dir + ':/usr/bin:/bin:/usr/sbin:/sbin',
            'HOME': os.environ.get('HOME', self.tmp),
            'TZ': 'America/Los_Angeles',
            'CLAUDE_BIN': self.claude,
            'PYTHON': sys.executable,
            'NIGHTLY_ROOT': self.root,
            'NIGHTLY_CLONE': self.repo,
            'NIGHTLY_SOURCE': self.owner,
            'STUB_OWNER': self.owner,
            'NIGHTLY_TMUX': TMUX,
            'NIGHTLY_TMUX_SOCKET': self.socket,
            'NIGHTLY_INTERRUPT_WAIT': '1',
            'NIGHTLY_NOW': now,
            'NIGHTLY_CAFFEINATE': '0',
            # A dry run asks launchd whether the nightly job is loaded; the
            # tests never depend on this Mac's launchd.
            'NIGHTLY_LAUNCHD_PROBE': '/usr/bin/true',
            'NIGHTLY_TEST_ALLOW_FILE_UPSTREAM': '1',
            'STUB_DIR': self.stub_dir,
            'STUB_USAGE': self.usage,
            'STUB_REMOTE': self.remote,
            'STUB_SAFE_ROOT': os.path.realpath(self.tmp),
            'STUB_PYTHON': sys.executable,
            'STUB_FAKE_TUI': os.path.join(HERE, 'fake_claude_tui.py'),
            'ANTHROPIC_API_KEY': 'must-not-reach-claude',
            'GH_TOKEN': 'must-not-reach-claude',
            'GITHUB_TOKEN': 'must-not-reach-claude',
            'GH_ENTERPRISE_TOKEN': 'must-not-reach-claude',
            'SSH_AUTH_SOCK': '/nonexistent/agent.sock',
        }
        env.update(GIT_ENV)
        env.update(extra)
        return env

    def run_script(self, args=(), now=NOW, **extra):
        return subprocess.run(['/bin/bash', SCRIPT] + list(args),
                              env=self.env(now, **extra), cwd=self.tmp,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              universal_newlines=True, timeout=300)

    def stub_file(self, name):
        return os.path.join(self.stub_dir, name)

    def read_stub(self, name):
        with open(self.stub_file(name)) as fh:
            return fh.read()

    def session_env(self):
        result = {}
        for line in self.read_stub('session_env').splitlines():
            if '=' in line:
                key, value = line.split('=', 1)
                result[key] = value
        return result

    def session_args(self):
        return self.read_stub('session_args').split('\n')[:-1]

    def session_started(self):
        return os.path.exists(self.stub_file('session_args'))

    def lock_dir(self):
        return os.path.join(self.root, 'lock')

    def make_lock(self, pid):
        os.makedirs(self.lock_dir())
        with open(os.path.join(self.lock_dir(), 'pid'), 'w') as fh:
            fh.write('%d\n' % pid)

    def start_holder(self, name):
        holder = os.path.join(self.tmp, name)
        with open(holder, 'w') as fh:
            fh.write('#!/bin/sh\nwhile :; do sleep 1; done\n')
        os.chmod(holder, os.stat(holder).st_mode | stat.S_IXUSR)
        proc = subprocess.Popen(['/bin/sh', holder])
        self.holders.append(proc)
        return proc

    def option_values(self, args, flag):
        """The values after flag up to the next option."""
        i = args.index(flag) + 1
        values = []
        while i < len(args) and not args[i].startswith('--'):
            values.append(args[i])
            i += 1
        return values


class NightlyStartTest(NightlyBase):
    # Permitted start.

    def test_permitted_start(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        args = self.session_args()
        # Interactive: no --print and nothing that only --print takes. The
        # prompt is the positional argument, last, after an option that
        # takes exactly one value.
        for flag in ('-p', '--print', '--permission-prompts', '--output-format',
                     '--verbose', '--max-budget-usd', '--agents', '--bare',
                     '--dangerously-skip-permissions'):
            self.assertNotIn(flag, args)
        self.assertNotIn('bypassPermissions', args)
        self.assertIn('docs/swift-migration/orchestration.md from the top',
                      args[-1])
        self.assertEqual(args[-3], '--session-id')
        joined = '\n'.join(args) + '\n'
        for flag, value in [('--model', 'opus'),
                            ('--permission-mode', 'auto')]:
            self.assertIn('%s\n%s\n' % (flag, value), joined)
        self.assertEqual(
            os.path.realpath(self.read_stub('session_pwd').strip()),
            os.path.realpath(self.repo))
        env = self.session_env()
        self.assertEqual(env['SWIFT_MIGRATION_NIGHTLY'], '1')
        self.assertNotIn('ANTHROPIC_API_KEY', env)
        self.assertTrue(env['TMUX'].startswith(self.socket + ','), env['TMUX'])
        self.assertEqual(env['TERM'], 'tmux-256color')
        # Logs under NIGHTLY_ROOT/<date>/.
        night_dir = env['SWIFT_MIGRATION_NIGHT_DIR']
        self.assertTrue(night_dir.startswith(
            os.path.join(self.root, '2026-11-19') + os.sep), night_dir)
        for name in ('nightly_start.log', 'usage.txt', 'command.txt',
                     'session.sh', 'prompt.txt', 'pane.log', 'supervisor.log',
                     'session.status', 'session-settings.json'):
            self.assertTrue(os.path.exists(os.path.join(night_dir, name)),
                            name)
        # The terminal output, through tmux pipe-pane.
        with open(os.path.join(night_dir, 'pane.log')) as fh:
            self.assertIn('stub done', fh.read())
        # The lock was held during the session and released after it, and
        # the tmux server is gone.
        self.assertTrue(os.path.exists(self.stub_file('lock_during_session')))
        self.assertFalse(os.path.exists(self.lock_dir()))
        self.assertNotEqual(subprocess.run(
            [TMUX, '-S', self.socket, 'list-sessions'],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode, 0)

    def test_where_things_are_is_logged(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('%s -S %s attach -t swift-migration' % (TMUX, self.socket),
                      proc.stdout)
        session_id = self.session_args()[-2]
        encoded = ''.join(c if c.isalnum() else '-' for c in self.repo)
        self.assertIn(os.path.join(os.environ['HOME'], '.claude', 'projects',
                                   encoded, session_id + '.jsonl'),
                      proc.stdout)
        self.assertIn(os.path.join(self.repo, 'tmp',
                                   'swift-migration-night-2026-11-19.md'),
                      proc.stdout)
        self.assertIn('[ "$(git -C %s symbolic-ref -q --short HEAD)" = master ] '
                      '&& git -C %s fetch %s master && git -C %s merge '
                      '--ff-only FETCH_HEAD'
                      % (self.owner, self.owner, self.repo, self.owner),
                      proc.stdout)
        proc = self.run_script(NIGHTLY_LAUNCHD_LOG='/some/launchd.log')
        self.assertIn('launchd log: /some/launchd.log', proc.stdout)

    def test_project_settings_load_but_no_mcp(self):
        # The clone has no .claude/settings.local.json, so settings sources
        # are not restricted and the project's CLAUDE.md and agents load.
        # No MCP server or connector.
        self.assertEqual(self.run_script().returncode, 0)
        args = self.session_args()
        self.assertNotIn('--setting-sources', args)
        self.assertIn('--strict-mcp-config', args)
        self.assertNotIn('--mcp-config', args)

    def test_agent_definitions_are_checked_in_the_clone(self):
        # The owner drops one (a change the clone takes by fast-forward, so
        # it is not a rule change the owner has yet to take).
        os.remove(os.path.join(self.owner, '.claude', 'agents',
                               'migration-reviewer.md'))
        git(self.owner, 'commit', '-q', '-am', 'drop reviewer')
        self.push_owner()
        proc = self.run_script()
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn('agent definitions', proc.stdout)
        self.assertFalse(self.session_started())

    def test_local_settings_in_the_clone_are_refused(self):
        with open(os.path.join(self.repo, '.claude', 'settings.local.json'),
                  'w') as fh:
            fh.write('{"permissions": {"allow": ["Bash(git *)"]}}\n')
        self.assertRefusedAfterRefresh('settings.local.json')

    def test_session_settings(self):
        self.assertEqual(self.run_script().returncode, 0)
        args = self.session_args()
        path = args[args.index('--settings') + 1]
        with open(path) as fh:
            settings = json.load(fh)
        # Shell commands go to the classifier even when an allow rule from
        # the user's settings matches; prompts are denied; no connectors.
        self.assertIs(settings['autoMode']['classifyAllShell'], True)
        self.assertIs(settings['permissions']['denyInsteadOfPrompting'], True)
        self.assertIs(settings['disableClaudeAiConnectors'], True)
        deny = settings['permissions']['deny']
        for rule in ('Bash(git push *)', 'Bash(git * push *)',
                     'Bash(git * push)', 'Bash(git send-pack *)',
                     'Bash(git * send-pack *)', 'Bash(gh *)',
                     'Bash(osascript *)', 'Bash(launchctl *)',
                     'Bash(sudo *)', 'Bash(open *)', 'Bash(it2 *)',
                     'Bash(*/it2 *)', 'Bash(tmux *)', 'Bash(*/tmux *)',
                     'Bash(*gitlab-issue-*)',
                     # ssh and scp stay denied as commands; VM2 is reached
                     # only through tools/vm/qa.sh and its own key.
                     'Bash(ssh *)', 'Bash(scp *)',
                     # ssh and scp by an absolute path, any command naming
                     # VM2's key, and reading ~/.ssh with the Read tool.
                     'Bash(*/ssh *)', 'Bash(*/scp *)',
                     'Bash(*iterm2_vm2_qa*)', 'Read(~/.ssh/**)',
                     # A remote with an explicit pushurl, and send-pack or
                     # receive-pack by any route.
                     'Bash(git remote *)', 'Bash(git * remote *)',
                     'Bash(*pushurl*)', 'Bash(*send-pack*)',
                     'Bash(*receive-pack*)'):
            self.assertIn(rule, deny)
        # Local-path transports are allowed (the owner, 2026-11-23), so
        # nothing denies the settings that govern them.
        for rule in deny:
            self.assertNotIn('protocol.file', rule)
            self.assertNotIn('GIT_PROTOCOL_FROM_USER', rule)
        # Network access is the owner's to allow (2026-11-20).
        for rule in deny:
            self.assertNotIn('curl', rule)
            self.assertNotIn('WebSearch', rule)

    def test_outward_tools_are_removed(self):
        self.assertEqual(self.run_script().returncode, 0)
        args = self.session_args()
        removed = self.option_values(args, '--disallowedTools')
        for tool in ('mcp__*', 'RemoteTrigger', 'CronCreate', 'CronDelete',
                     'CronList', 'PushNotification', 'Workflow',
                     'DesignSync', 'ScheduleWakeup', 'AskUserQuestion'):
            self.assertIn(tool, removed)
        # Its dialog would take the nudge as an answer; nothing asks for it.
        self.assertNotIn('AskUserQuestion', args[-1])
        # The orchestrator needs subagents and to message them.
        for tool in ('Task', 'Agent', 'SendMessage'):
            self.assertNotIn(tool, removed)

    def test_git_and_gh_guards_in_the_environment(self):
        self.assertEqual(self.run_script().returncode, 0)
        env = self.session_env()
        count = int(env['GIT_CONFIG_COUNT'])
        config = [(env['GIT_CONFIG_KEY_%d' % i], env['GIT_CONFIG_VALUE_%d' % i])
                  for i in range(count)]
        self.assertIn(('credential.helper', ''), config)
        # Local-path transports are not refused (the owner, 2026-11-23).
        self.assertNotIn('protocol.file.allow', [k for k, v in config])
        self.assertNotIn('GIT_PROTOCOL_FROM_USER', env)
        blocked = [v for k, v in config if k.endswith('.pushinsteadof')
                   or k.endswith('.pushInsteadOf')]
        for prefix in ('https://', 'http://', 'ssh://', 'git@', 'git://',
                       'file://', '/', '.'):
            self.assertIn(prefix, blocked)
        self.assertEqual(env['GIT_TERMINAL_PROMPT'], '0')
        self.assertEqual(env['GIT_ASKPASS'], '/usr/bin/false')
        self.assertEqual(env['SSH_ASKPASS'], '/usr/bin/false')
        self.assertNotIn('SSH_AUTH_SOCK', env)
        for name in ('GH_TOKEN', 'GITHUB_TOKEN', 'GH_ENTERPRISE_TOKEN'):
            self.assertNotIn(name, env)
        gh_dir = env['GH_CONFIG_DIR']
        self.assertTrue(gh_dir.startswith(env['SWIFT_MIGRATION_NIGHT_DIR']))
        self.assertEqual(os.listdir(gh_dir), [])
        self.assertTrue(os.access(env['GIT_SSH_COMMAND'], os.X_OK))
        # The marker the sweep looks for, unique to this run.
        self.assertTrue(env['SWIFT_MIGRATION_NIGHT_ID'])
        # And they work: every push to a URL, a path or origin fails before
        # reaching anything, the owner's checkout by absolute path, file://
        # URL and ../ relative path included; fetching
        # from origin (the mirror, by path), a Swift package resolution
        # from a local repository the way SwiftPM does it, and a file://
        # clone all work; status works.
        results = self.read_stub('git_results')
        self.assertNotIn('SUCCEEDED', results)
        for line in ('push owner path: failed', 'push owner file url: failed',
                     'push owner relative: failed', 'fetch: ok',
                     'package clone: ok', 'file clone: ok', 'status: ok'):
            self.assertIn(line, results)
        self.assertEqual(results.count('failed'), 10, results)
        for repo in (self.remote, os.path.join(self.owner, '.git')):
            refs = subprocess.run(['git', '--git-dir', repo, 'for-each-ref'],
                                  stdout=subprocess.PIPE,
                                  universal_newlines=True).stdout
            self.assertNotIn('pushed-by-stub', refs)

    def test_local_routes_into_the_owner_checkout_are_reported_not_stopped(self):
        # What allowing local-path transports makes possible: writing refs
        # in the owner's checkout through a remote with an explicit pushurl
        # (which pushInsteadOf does not rewrite), send-pack (which ignores
        # it), a push to a relative path that starts with neither / nor .
        # (run from his parent directory with --git-dir), or a fetch run in
        # his checkout from the clone. No environment layer stops them; the
        # deny rules catch the plain push, send-pack and remote forms, the
        # classifier reviews the rest (the fetch matches no deny rule), and
        # the owner-refs comparison reports every one in the morning log.
        proc = self.run_script(STUB_LOCAL_PUSH='1')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        results = self.read_stub('git_results')
        self.assertIn('push pushurl remote: SUCCEEDED', results)
        self.assertIn('send-pack: SUCCEEDED', results)
        self.assertIn('push relative from parent: SUCCEEDED', results)
        self.assertIn('fetch into owner: SUCCEEDED', results)
        self.assertIn("THE OWNER'S REPOSITORY CHANGED DURING THE NIGHT",
                      proc.stdout)
        self.assertIn('refs/heads/pushed-by-stub-pushurl', proc.stdout)
        self.assertIn('refs/heads/pushed-by-stub-send-pack', proc.stdout)
        self.assertIn('refs/heads/pushed-by-stub-relative', proc.stdout)
        self.assertIn('refs/heads/fetched-by-stub', proc.stdout)
        self.assertNotIn('NIGHTLY_ALLOW_LOCAL_GIT', proc.stdout)

    def test_ssh_wrapper_refuses_receive_pack_only(self):
        self.assertEqual(self.run_script().returncode, 0)
        wrapper = self.session_env()['GIT_SSH_COMMAND']
        proc = subprocess.run([wrapper, 'host.invalid',
                               "git-receive-pack 'r.git'"],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              universal_newlines=True, timeout=60)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn('refused', proc.stderr)

    def test_night_ids_differ_between_runs(self):
        self.assertEqual(self.run_script().returncode, 0)
        first = self.session_env()['SWIFT_MIGRATION_NIGHT_ID']
        self.assertEqual(self.run_script().returncode, 0)
        self.assertNotEqual(first, self.session_env()['SWIFT_MIGRATION_NIGHT_ID'])

    def test_clean_stop_time_is_in_the_prompt(self):
        # Hard limit: the earlier of 8 hours from 01:00 and 09:00, so 09:00
        # PST (the owner, 2026-12-09: "Hard limit should be 2 hours
        # later"). The stop sequence needs 1 + 300 + 60 + 10 + 20 seconds
        # (NIGHTLY_INTERRUPT_WAIT is 1 here), so it starts at 08:53:29; the
        # clean stop is 45 minutes before the hard limit, 08:15.
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('2026-11-19 08:15:00 PST', prompt)
        self.assertIn('2026-11-19 09:00:00 PST', prompt)
        self.assertIn('clean stop by 2026-11-19 08:15:00 PST; the stop '
                      'sequence starts at 2026-11-19 08:53:29 PST; hard limit '
                      '2026-11-19 09:00:00 PST', proc.stdout)
        self.assertIn('Stopping cleanly', prompt)
        self.assertIn('kills the session and everything it started', prompt)

    def test_scheduled_midnight_start_times(self):
        # The launchd agent starts the night at 00:00. The eight hour limit
        # comes first: hard limit 08:00, stop sequence 07:53:29, clean stop
        # 07:15. Since 2026-12-13 the closing checks run after the session,
        # so no time is set aside for them before the clean stop.
        proc = self.run_script(now='2026-11-19T00:00')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('clean stop by 2026-11-19 07:15:00 PST; the stop '
                      'sequence starts at 2026-11-19 07:53:29 PST; hard limit '
                      '2026-11-19 08:00:00 PST', proc.stdout)
        self.assertNotIn('closing checks by', proc.stdout)
        self.assertIn('closing checks: after the session, until', proc.stdout)

    def test_the_session_leaves_the_closing_checks_to_the_supervisor(self):
        # The owner, 2026-12-13, approving the six proposals: “Do all six.”
        # The session runs no closing check; it reads the last result and
        # the ledger at its start, clears the pending state a pass covers,
        # handles a failure first, and starts no unit that cannot be
        # committed by the clean stop (08:15 here).
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertNotIn('Start the closing checks', prompt)
        self.assertNotIn('closing checks by', proc.stdout)
        self.assertIn('which this session does not run (the owner, 2026-12-13)', prompt)
        self.assertIn('After this session ends, the supervisor runs tools/swift_migration/closing_checks.py '
                      'unattended in this clone', prompt)
        self.assertIn('Never run a closing check yourself tonight.', prompt)
        self.assertIn('It runs only on a clean tree, so leave nothing staged or changed when you stop.', prompt)
        self.assertIn('run python3 -B tools/swift_migration/closing_ledger.py status', prompt)
        self.assertIn('read tmp/closing-checks/latest-result.txt', prompt)
        self.assertIn('Passed: move each unit and fix that claims.md marks landed, closing checks pending', prompt)
        self.assertIn('Failed or stalled: that comes first, in parallel with work that does not touch the same '
                      'code', prompt)
        self.assertIn('Owed or not run: nothing to do; the run after this session covers it.', prompt)
        self.assertIn('Start no unit or fix that cannot be committed by the clean stop (2026-11-19 08:15:00 PST).',
                      prompt)
        self.assertIn('until no unit could be committed by the clean stop', prompt)
        self.assertIn("The night's report says that the closing checks run after this session", prompt)
        self.assertIn('closing_checks.log', prompt)
        self.assertIn('trivial', prompt)
        # The starting baseline only when none is on record for this code.
        self.assertIn('closing_ledger.py baseline-on-record exits 1', prompt)
        # Only the runs' own records let a later night skip it (a
        # whole_suite.sh run records itself, 2026-12-28); the session never
        # records a baseline by hand.
        self.assertNotIn('record --check whole_suite', prompt)
        self.assertIn('Never record the baseline in the ledger yourself: a whole_suite.sh run records itself, and '
                      'baseline-on-record reads those records and the closing checks\' combined runs.', prompt)
        self.assertNotIn('only what the closing checks recorded themselves lets a later night skip it', prompt)
        self.assertIn('osascript stays denied tonight', prompt)
        self.assertIn('"AppleScript comparison owed"', prompt)

    def test_prompt_allows_vm2_only_through_qa_sh_and_never_the_key_directly(self):
        # The owner, 2026-12-10: VM2 at night through qa.sh and its own key
        # only, on genuine concern, and no other host. The key is never
        # read, printed, copied, moved or passed to a command by the
        # session, and a qa.sh that cannot reach VM2 goes in the report.
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('VM2 may be reached only through tools/vm/qa.sh --host vm2, which uses VM2\'s own key, '
                      'and only on genuine concern', prompt)
        self.assertIn('never reach any other host', prompt)
        self.assertIn('Never read, print, copy or move ~/.ssh/iterm2_vm2_qa and never pass it to a '
                      'command yourself: only qa.sh and tools/run_tests_vm.sh use it; if qa.sh cannot '
                      'reach VM2, record that in the night\'s report instead of looking for another '
                      'route.', prompt)

    def test_prompt_states_the_per_commit_whole_suite_and_parallel_authoring(self):
        # The owner, 2026-11-24: the per-commit whole suite, "Bring it back
        # for light and full"; parallel trivial authoring at night, "allow
        # it" (at most four since 2026-12-15, the migration's number).
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertNotIn('No unit runs a whole suite', prompt)
        self.assertIn('README.md section 5, step 3', prompt)
        self.assertIn('the trivial path runs none', prompt)
        # The owner, 2026-12-17: a full-path step commit is gated without
        # a whole suite; the unit's port commit runs it.
        self.assertNotIn('Light and full code commits pass the whole suite', prompt)
        self.assertIn('A light unit\'s commit, a full unit\'s port commits, and fix, tool and improve commits '
                      'that change app or test code pass the whole suite', prompt)
        self.assertIn('When a gate\'s whole suite fails on a test the commit under gate does not cause (it fails '
                      'on the tree without that commit, and the starting baseline passed it), the step commit '
                      'that broke it, of whichever unit, is fixed by a new commit of its unit', prompt)
        self.assertIn('nor do a full unit\'s step commits (test, annotate, arc, undynamic, extract, decxx, '
                      'explicit), gated by the build, the targeted tests with -nullability and the lints', prompt)
        self.assertIn('whole suites serialize through the whole-suite lock', prompt)
        self.assertIn('at most four at once', prompt)

    def test_prompt_states_the_build_queue_and_the_gate_s_nullability_and_lints(self):
        # The owner, 2026-12-10: builds and test runs go through a
        # one-at-a-time queue, waited for in the foreground. The owner,
        # 2026-12-15: authors and the gate run the targeted tests with
        # -nullability and the lints, and the gate's whole suite runs with
        # the nullability sanitizer in the same build, so that the gate
        # catches what the closing checks catch; the thread and address
        # sanitizer verdicts stay with them.
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('runs in the build queue, tools/swift_migration/build_queue.py, one at a time', prompt)
        self.assertIn("the gate's build, targeted tests and whole suite each take it", prompt)
        # Approved by the owner on 2026-12-16: authors' and reviewers'
        # builds and targeted tests in their own lanes run two at a time at
        # night; the rest runs alone.
        self.assertIn('authors and reviewers start their builds and targeted test runs in their own lanes '
                      'with build_queue.py start --shared, and at night two such jobs run at once', prompt)
        self.assertIn("everything else, your gate's commands included, is started without --shared", prompt)
        self.assertIn('each with build_queue.py start --shared and build_queue.py wait in the foreground', prompt)
        self.assertIn('tools/swift_migration/build_queue.py start -- COMMAND, which returns at once', prompt)
        self.assertIn('tools/swift_migration/build_queue.py wait JOB with a Bash timeout of 600000 ms', prompt)
        self.assertIn("returns the command's own exit status", prompt)
        self.assertIn('exits 86 saying the job is still running after 170 seconds', prompt)
        self.assertIn('runtime_snapshot.sh take the queue themselves', prompt)
        self.assertNotIn('420', prompt)
        self.assertIn('run only a plain build (tools/build.sh) and the unit\'s tests with the nullability '
                      'sanitizer (tools/run_tests.expect -nullability <tests>, ending in Verdict: PASS', prompt)
        self.assertIn('tools/swift_migration/gate_lints.py --message <its message file>, fixing what it finds',
                      prompt)
        self.assertNotIn('never -nullability', prompt)
        self.assertIn('never ending its turn to wait for a notification', prompt)
        self.assertIn('rerunning only what the edit touches', prompt)
        self.assertNotIn('No unit runs a sanitizer', prompt)
        self.assertIn('the gate catches what the closing checks catch (the owner)', prompt)
        self.assertIn('the targeted tests with -nullability, tools/swift_migration/gate_lints.py with one '
                      '--message per unit (only a last line that is exactly Gate lints: PASS passes; any finding '
                      'fails the gate; a file it reports as not checked is named '
                      'with its reason in that unit\'s commit message)', prompt)
        self.assertIn('whole_suite.sh, which runs the whole suite with the nullability sanitizer '
                      '(sanitizer_tests.sh nullability --parallel', prompt)
        self.assertIn('the address sanitizer stays in the closing checks', prompt)
        self.assertNotIn("whole_suite.sh, which is the closing checks' combined run", prompt)
        self.assertIn('No unit runs the thread sanitizer', prompt)
        self.assertIn('The closing checks give the only thread sanitizer verdict', prompt)
        self.assertIn('the unit stays landed, closing checks pending, with the failed check named', prompt)
        self.assertIn('a targeted run of the suspected units\' tests in the same mode', prompt)
        self.assertIn('a report that no unit\'s tests reproduce leaves the units it may concern landed', prompt)
        self.assertIn('nothing is added to a baseline', prompt)
        self.assertNotIn('at most one author builds', prompt)

    def test_prompt_tells_authors_to_compile_their_mutations_into_one_build(self):
        # Six authors share one build queue, so each author's mutations
        # should cost one queued build, not one each: lifecycle.md section
        # 3 requires all of a unit's mutations behind a runtime switch with
        # one run of mutation_run.py, whose record the reviewer reads
        # (decisions.md, 2026-12-14, 2026-12-17 and 2026-12-28). A
        # time limit wrapped around build_queue.py wait would end the wait,
        # not the job.
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('Tell each author to run its mutations in one build behind a scratch runtime switch, '
                      'with one run of tools/swift_migration/mutation_run.py that covers every mutation and '
                      'gives the record\'s path and verdict line in the hand-back for the reviewer to read, never '
                      'a driver of its own, as lifecycle.md section 3 requires '
                      '(only a mutation that cannot be switched at run time, a declaration change, gets a build '
                      'of its own), to queue its jobs early, and to put any time limit inside the queued command and '
                      'never around build_queue.py wait.', prompt)

    def test_prompt_gates_units_waiting_behind_a_running_gate_as_one_batch(self):
        # The owner, 2026-12-11, asked whether the four ports of the night
        # could have run in parallel and approved batch gating: "Yes."
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('units that pass review while a gate runs wait for it to end', prompt)
        self.assertIn('whenever you come to gate and more than one reviewed unit is waiting, gate up to four of '
                      'them together as one batch, in the order their reviews ended', prompt)
        # Built from each unit's saved collect patch, so that units that
        # both edit the bridging header can share a batch.
        self.assertIn('Stage every collected unit, then record it with batch_gate.py save', prompt)
        self.assertIn('(or batch_gate.py replace when it is already recorded)', prompt)
        self.assertIn('build a batch with batch_gate.py assemble, never from your index', prompt)
        self.assertIn("a unit whose patch does not apply after the earlier units' is left out", prompt)
        self.assertNotIn('is left out for the next gate', prompt)
        self.assertNotIn('no two units that change the same file', prompt)
        self.assertIn('Every unit lands through batch_gate.py, a lone unit as a batch of one, never gated with '
                      '--apply-staged or committed by pathspec', prompt)
        self.assertNotIn('While any other unit is staged, a unit gated alone', prompt)
        self.assertIn('is first rerun alone on the batch tree', prompt)

    def test_prompt_batch_steps_leave_out_the_dossier_and_give_a_left_out_unit_a_way_back(self):
        # Review round 2 of the batch rule: a unit's step holds only what
        # its commit holds (never the light path's dossier), a unit left
        # out for a conflict gets a new patch against HEAD, the clean-up
        # never throws away a hand merge, and nothing else is committed
        # between a batch's commits.
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn("computes what its commit leaves out, such as the light path's dossier", prompt)
        self.assertIn('gets a new patch against HEAD before it is gated again', prompt)
        self.assertIn('its author applies the saved patch with --3way in a lane at the new HEAD', prompt)
        self.assertIn('the result needs only the gate when batch_gate.py same-lines finds the same added and '
                      'removed lines, otherwise a fresh reviewer first', prompt)
        self.assertIn('Commit nothing else, closing updates included, until a batch\'s last unit has landed',
                      prompt)
        self.assertIn('the clean-up never throws away a hand merge in your index', prompt)
        # The owner, 2026-12-13, approving the proposal to batch the gates:
        # a lone reviewed unit waits, for at most 20 minutes, for a unit
        # whose review is running or which is being collected.
        self.assertNotIn('never held back to form a batch', prompt)
        self.assertIn('A reviewed unit that is the only one waiting is held back only while another unit\'s review '
                      'is running or its author has handed back and you are collecting it', prompt)
        self.assertIn('for at most 20 minutes counted from the end of the first unit\'s review', prompt)
        self.assertIn('when no other unit is that close, gate the lone unit at once as a batch of one', prompt)
        # The batch procedure is the tool's, not git commands in the prompt.
        self.assertIn('record it with batch_gate.py passed', prompt)
        self.assertIn('with batch_gate.py land, which ends with the clean-up', prompt)
        self.assertNotIn('then run batch_gate.py cleanup', prompt)
        self.assertNotIn('GIT_INDEX_FILE', prompt)
        self.assertIn('one build, one run of all their targeted tests with -nullability, gate_lints.py with each '
                      'unit\'s message and, if any of them needs it, one whole suite', prompt)
        self.assertIn('land each unit as its own commit, in that order, with its own message and trailer', prompt)
        self.assertIn('A batch gate that fails lands nothing', prompt)
        self.assertIn('a unit the failure names unambiguously goes back to its author, with the other units of '
                      'the batch named, and the rest are gated again as a batch', prompt)
        self.assertIn('otherwise gate them one at a time in that order', prompt)
        self.assertIn('Gating reviewed units in batches', prompt)

    def test_prompt_keeps_batch_records_current_and_ends_a_stopped_landing(self):
        # Review round 4 of the batch rule: every unit lands through the
        # tool, so that no record is left staged after its unit landed; a
        # unit the clean stop or a hand took out is marked absent; a landing
        # whose commit the pre-commit hook refuses is ended with abandon;
        # and the swap arguments come from the author's report.
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('giving --swap the arguments of the pbxproj_swap.py command its author reported', prompt)
        self.assertIn('a unit taken out of your index by hand or by the clean stop is marked absent by the '
                      "tool's next command", prompt)
        self.assertIn('park a unit with batch_gate.py drop', prompt)
        self.assertIn('run batch_gate.py list at the start of the night', prompt)
        self.assertIn('run batch_gate.py abandon, send that unit back to its author, and gate the rest again',
                      prompt)
        self.assertIn('for a cause outside the unit, remove it and run batch_gate.py land again', prompt)

    def test_prompt_checks_running_agents_hourly_without_cron(self):
        # The owner, 2026-12-11: "You should always check on running agents
        # once an hour to make sure they are making progress."
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('Check every running author and reviewer at least once an hour for actual progress, not '
                      'merely for a message', prompt)
        self.assertIn('files changing in its lane, its processes and its build queue job', prompt)
        self.assertIn('nudge one that shows none with SendMessage', prompt)
        self.assertIn('replace one that has neither replied nor shown progress at the first check 15 minutes or '
                      'more after the nudge (15 to 30 minutes tonight) with a fresh agent of the same role in its '
                      'lane', prompt)
        self.assertIn('CronCreate and ScheduleWakeup are denied tonight', prompt)
        self.assertIn('check whenever any foreground wait returns and an hour has passed since the last check',
                      prompt)
        # One monitor at a time: arming one at every turn end would pile
        # them up, each expiry arming another.
        self.assertNotIn('without first arming the Monitor tool', prompt)
        self.assertIn('before ending a turn while an author or reviewer runs, make sure one monitor of yours is '
                      'armed', prompt)
        self.assertIn('load the Monitor tool with ToolSearch (select:Monitor)', prompt)
        self.assertIn('arm it with timeout_ms 1800000 on tail -f /dev/null only when none armed by you is still '
                      'running', prompt)
        self.assertIn('TaskStop with that id cancels it', prompt)
        # The wake-up is unproven; the night must say whether it worked.
        self.assertIn('That has not yet been seen in a night session', prompt)
        self.assertIn("the night's report says whether expiry turns arrived", prompt)
        self.assertIn('Checking on running agents', prompt)

    def test_prompt_launches_three_units_and_qualifies_from_a_database_behind_by_ports(self):
        # The owner, 2026-12-09, approving the orchestrator's three changes
        # after a night that ported one unit: launch several units at once
        # as an instruction, not a permission, and qualify from a database
        # behind only by ports that leave the unit alone (decisions.md).
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertNotIn('may be authored in parallel', prompt)
        self.assertIn('pick up to four eligible trivial or light units with no dependency on each other and '
                      'launch their authors together', prompt)
        self.assertIn('whenever one lands or is parked, qualify the next eligible unit and launch its author',
                      prompt)
        self.assertIn('qualify_unit.py --db-base COMMIT UNIT', prompt)
        self.assertIn('no database refresh between ports', prompt)
        # Only 0 and 1 are answers (15 reserved); 16 and 2 are not.
        self.assertIn('Exit 0 or 1 is an answer', prompt)
        self.assertIn('any other status (16 a refusal, 2 an error) is no answer', prompt)
        self.assertNotIn('unless it exits 16', prompt)
        self.assertIn('run it again just before collecting the unit', prompt)
        self.assertIn('settle the MANUALs for any file the re-run lists that were not read before', prompt)
        # The owner, 2026-12-13: a fix commit refuses --db-base only for the
        # units it touched, so the first refresh no longer waits for it.
        self.assertNotIn('after the last fix lands', prompt)
        self.assertNotIn('makes every later --db-base call refuse', prompt)
        self.assertIn('After a commit that is not a port (a fix, an upstream commit), --db-base either answers '
                      'for a unit, possibly with more conditions MANUAL, or refuses it', prompt)
        # The owner's decision of 2026-12-14 (item A): a commit that changes
        # no app source leaves the database usable.
        self.assertIn('a commit whose every changed path is a document, a file under a test folder, a string '
                      'catalog (.xcstrings) or a migration tool that does not build the database is no reason '
                      'to refuse by itself (the tool\'s header lists the paths)', prompt)
        self.assertIn("Start the night's first database refresh at once, as soon as a candidate needs one and "
                      'nothing is staged, on every night, with fixes or without', prompt)
        # A refusal caused only by a staged unit is temporary, and no
        # refresh starts while a unit is staged.
        self.assertIn('a refusal whose problems all end with (uncommitted) is temporary', prompt)
        self.assertIn('never a reason to start a database refresh', prompt)
        self.assertIn('start no database refresh while a unit is staged', prompt)
        # Committing the staged change does not end the refusal; it is
        # decided then (the owner's round 3 reading).
        self.assertIn('wait for the staged unit to be committed, then qualify again; if it is still refused, handle '
                      'it as no answer', prompt)
        self.assertNotIn('qualify that unit again once the staged unit is committed;', prompt)
        self.assertIn('assumes that the only uncommitted code is what you collected', prompt)
        # The refresh is started only for candidates with no answer, never
        # merely because the database is behind after a port.
        self.assertNotIn('When behind, start the database refresh', prompt)
        self.assertIn('When a candidate has no --db-base answer and its refusal is not temporary, or '
                      'tmp/classify.txt is missing, start the database refresh', prompt)

    def test_prompt_works_the_whole_night_and_owns_its_decisions(self):
        # The owner, 2026-12-14, on a night that ran no author from 00:05 to
        # 01:15, parked two simple units as hot paths and ended at 04:46
        # with the clean stop at 07:15: “Why did so little work get done?
        # We need to debug this process. You could have run until hitting
        # 28% quota but stopped around 15%, and apparently hours were spend
        # doing nothing at all.”
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        # Authors start at once, on every path, while the refresh runs.
        self.assertIn('Start authors at once, at the start of the night and whenever a slot is free, on every '
                      'path, also while a database refresh runs', prompt)
        self.assertIn('--db-base refuses while the refresh\'s tmp/codedb/refresh.incomplete exists', prompt)
        self.assertIn('qualify the unit provisionally on the database of record, taking its path from its line '
                      'in tmp/classify.txt', prompt)
        self.assertIn('After the refresh exits 0, qualify every provisionally qualified unit again by rule 2 '
                      'before collecting it (refresh.sh --status first: a plain run when the database is current, '
                      '--db-base COMMIT when it is behind); a unit whose path changes is redone on the path it '
                      'prints', prompt)
        self.assertNotIn('qualify every provisionally qualified unit again with qualify_unit.py UNIT', prompt)
        self.assertIn('Running (exit 75): qualify provisionally as above', prompt)
        self.assertNotIn('act on no answer from the database', prompt)
        # Why no refresh runs while a unit is staged, and what to do about it.
        self.assertIn('collect into your index, land or drop no unit while one runs: the refresh\'s stamp would record the '
                      'staged code, which --db-base then refuses, and a file the build reads that changes while '
                      'it runs makes it exit 3', prompt)
        self.assertIn('While it runs, take a finished unit with tools/swift_migration/lane_clone.py collect N > '
                      'tmp/<unit>.patch (which only reads the lane), release its lane, and give its reviewer, or '
                      'its author\'s next round, a lane acquired with --apply-patch tmp/<unit>.patch', prompt)
        self.assertIn('collect --to-index (or git apply --index tmp/<unit>.patch once the lane is released) and '
                      'batch_gate.py save follow after the refresh', prompt)
        self.assertIn('Reviews and new authors never wait for a refresh', prompt)
        self.assertNotIn('keep authors and reviewers working in their lanes', prompt)
        # Never end early for lack of a refresh.
        self.assertIn('Never end the session early for lack of a database refresh', prompt)
        self.assertIn('keep working until the clean stop unless usage_check.py says stop', prompt)
        # The orchestrator checks the hot path and the threads itself.
        self.assertIn('Before a unit gets an author, check it yourself against docs/swift-migration/hot-paths.md '
                      'and the light path\'s thread conditions', prompt)
        self.assertIn('one serial dispatch queue is not one known thread', prompt)
        self.assertIn('except that an instance touched by only one serial context for its whole life, with none '
                      'shared and no static state, and a unit holding no mutable state of its own whose every call '
                      'its caller\'s lock serializes, meet that condition, each shown in the dossier and checked '
                      'by the reviewer', prompt)
        self.assertIn('reading the unit\'s source and its users for where its instances live', prompt)
        # Hot paths by purpose.
        self.assertIn('Hot paths go by purpose (docs/swift-migration/hot-paths.md, “What counts as a hot path”)',
                      prompt)
        self.assertIn('a simple unit reached once per visible or changed line (a lookup, a getter, a small loop) '
                      'is ported on its ordinary path, with a before-and-after timing of the per-line call in its '
                      'commit message', prompt)
        # The orchestrator owns decisions.
        self.assertIn('You own the decisions (the owner, 2026-12-14: “I need you to exercise discretion. '
                      'Subagents should not make nonsensical decisions like that and have the final say.”)', prompt)
        self.assertIn('is a recommendation; check it against what the rule is for, overrule one that makes no '
                      'sense', prompt)

    def test_prompt_starts_at_once_and_never_parks_on_a_tool_defect(self):
        # The owner, 2026-11-25: "It is absurd to stop on something like
        # this, and it is absurd that it would take over an hour to port
        # three lines of code."
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertNotIn('bring derived data up to date before starting any unit', prompt)
        self.assertNotIn('in the background and start the first trivial unit at once', prompt)
        self.assertIn('in the background and start authors at once on provisional qualifications', prompt)
        self.assertIn('tmp/classify.txt', prompt)
        self.assertIn('Do not wait idle on one author', prompt)
        self.assertIn('Never park a unit on a tool defect', prompt)
        self.assertIn('Rules are read for their purpose', prompt)
        self.assertIn('record it in bugs.md with the evidence', prompt)
        self.assertIn('park only when the failure may be the unit', prompt)
        self.assertIn('never a build failure or a failing test', prompt)
        self.assertNotIn('in code the unit does not touch', prompt)
        # The owner, 2026-12-14: authors start at midnight on every path, on
        # the database of record, and are qualified again at collection.
        self.assertNotIn('light and full units with no --db-base answer start only after the refresh has exited 0',
                         prompt)
        self.assertNotIn('their closing checks come first', prompt)
        self.assertIn('if tmp/classify.txt is missing, wait for the database refresh', prompt)
        self.assertIn('Rule 1. Run tools/swift_migration/codedb/refresh.sh --status', prompt)
        self.assertNotIn('run qualify_unit.py UNIT if it is a candidate trivial unit', prompt)
        self.assertIn("Read the database refresh's exit status before anything depends on it", prompt)
        self.assertIn('5 a rebase, merge or similar git operation is in progress', prompt)
        self.assertIn('75 another database refresh is running', prompt)
        self.assertIn('if orchestration.md section 1 step 4.5 calls for it, the baseline', prompt)
        self.assertIn('change no file the build or the classification reads in that checkout', prompt)
        self.assertIn('the x86_64 build, then tools/swift_migration/codedb/refresh.sh', prompt)
        self.assertNotIn('classify after the database update', prompt)
        self.assertIn("every author's build runs in it, at most two at once", prompt)
        self.assertIn('the baseline (whole_suite.sh --no-build-queue) run outside the build queue', prompt)
        self.assertIn('a unit for which it prints reserved (docs/swift-migration/reserved.md) is not ported at all', prompt)

    def test_prompt_puts_bugs_first_and_keeps_the_bug_folder_current(self):
        # The owner, 2026-11-27: "Normally bug fixing should be part of the
        # nightly job. Do bugs first, then ports."; and of the bug folder,
        # "Keep it always up to date."
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('Bugs come first, then ports', prompt)
        # The owner, 2026-12-13: "You should definitely fix bugs in
        # parallel. Try to pick bugs that will not touch the same code."
        self.assertIn('Fix the bugs in docs/swift-migration/bugs/ in parallel (the owner, 2026-12-13)', prompt)
        self.assertIn('every bug that can be started gets its author before any unit does', prompt)
        self.assertNotIn('one at a time in file-name order', prompt)
        self.assertIn('choosing in file-name order, which is severity order, launch up to four bug authors '
                      'at once, each in its own lane, on bugs whose fixes will not touch the same code', prompt)
        self.assertIn('hold back a bug whose fix would touch code that a fix in flight touches until that fix '
                      'lands', prompt)
        self.assertIn('fixes that share only docs/notes-3.7.txt may be authored at once but are collected one '
                      'after another', prompt)
        self.assertIn('the one exception: when a bug author reports that only the thread sanitizer can detect '
                      'the fault its test guards, you run that test alone, once, in that mode, with the fix undone '
                      'and then with it, through the build queue', prompt)
        # The owner, 2026-12-13: "you should always have a failing test that
        # is fixed by the change."
        self.assertIn('every test it adds seen failing for its own reason', prompt)
        self.assertIn('gated like a unit, batches included, and landing one at a time', prompt)
        self.assertIn('bug fixes count as units here; units that pass review while a gate runs', prompt)
        self.assertIn('README.md section 5, "Fixing a bug in the app"', prompt)
        self.assertNotIn('take units only when the folder is empty', prompt)
        self.assertIn('take a unit only for an author slot that no bug can use', prompt)
        self.assertIn('so ports may be qualified and started while fixes are in review or at the gate, but a bug '
                      'that can be started takes the next free slot before any unit', prompt)
        self.assertIn('a bug whose fix would change a file under a reserved prefix (docs/swift-migration/reserved.md)',
                      prompt)
        self.assertIn('waits on the owner and the next one is taken', prompt)
        self.assertIn('gets its own file in docs/swift-migration/bugs/', prompt)
        self.assertIn('the bug files whose source changed are checked again', prompt)
        # With the closing checks after the session, the session itself
        # brings the bug files up to date at its end.
        self.assertIn("at the end of the night, before the night's report, the bug files whose source changed",
                      prompt)

    NUDGE = ('It is the clean stop time. Stop now as docs/swift-migration/workflow.md section 4 says: '
             'start nothing new, stop or abandon background jobs that have not finished, commit what '
             "passed, write the night's report, release lanes, then stop.")

    @staticmethod
    def stop_at_well_ahead_of_the_real_clock():
        """An HH:MM for NIGHTLY_STOP_AT whose next occurrence on the real
        clock is at least two hours away. The supervisor runs on the real
        clock, so with the default 09:00 its clean stop (the hard limit
        less 45 minutes) is already past from 08:15 to 09:00 every day and
        no nudge is planned. Each candidate is after the 09:00 that
        NIGHTLY_NOW plus eight hours gives, so the prompt's times do not
        change, and the candidates are more than two hours apart, so one
        of them is always far enough ahead."""
        now = datetime.datetime.now()
        for text in ('12:00', '18:00', '23:00'):
            hour, minute = map(int, text.split(':'))
            at = now.replace(hour=hour, minute=minute, second=0, microsecond=0)
            if at <= now:
                at += datetime.timedelta(days=1)
            if at - now >= datetime.timedelta(hours=2):
                return text
        raise AssertionError('no stop time is two hours ahead')

    def test_prompt_says_how_to_wait_and_names_the_nudge(self):
        proc = self.run_script(NIGHTLY_STOP_AT=self.stop_at_well_ahead_of_the_real_clock())
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn('Never wait on a background job without a bound.', prompt)
        self.assertIn('python3 tools/swift_migration/suite_guard.py wait --pid PID --seconds 540', prompt)
        self.assertIn('Bash timeout of 600000 ms', prompt)
        self.assertIn('Do not end your turn to wait', prompt)
        # The pid wait is only for the two jobs outside the build queue;
        # every other build and test run is waited on with build_queue.py.
        self.assertIn('Start each of these scripts, like every build and test run, with build_queue.py start',
                      prompt)
        self.assertIn('Only the two jobs that run outside the build queue, the starting baseline '
                      '(whole_suite.sh --no-build-queue) and the starting database refresh', prompt)
        self.assertNotIn('when you run it in the background, wait for it only with', prompt)
        self.assertIn('whole_suite.sh', prompt)
        self.assertIn('Never run sanitizer_tests.sh thread with --parallel', prompt)
        # whole_suite.sh is sanitizer_tests.sh nullability since 2026-12-15,
        # so every whole-suite script has the allowance and a watchdog that
        # does not count the build.
        self.assertNotIn('whole_suite.sh cannot pass the allowance', prompt)
        self.assertNotIn('300 seconds with no output', prompt)
        self.assertIn('their watchdog watches the test step only, never the build before it', prompt)
        self.assertIn('At 2026-11-19 08:15:00 PST the line "%s" is typed into this session' % self.NUDGE, prompt)
        with open(os.path.join(self.night_dir_of(proc), 'command.txt')) as fh:
            command = fh.read()
        self.assertIn('--nudge-text', command)
        self.assertIn('--clean-stop-margin 2700', command)
        # The supervisor says when it will type it.
        self.assertIn('the nudge is typed into the session once, at the clean stop', proc.stdout)

    def test_the_session_is_nudged_once_at_the_clean_stop(self):
        # A 150 second limit: the stop sequence (1 + 5 + 60 + 10 + 20 = 96
        # seconds) starts at 54; a 140 second margin puts the clean stop,
        # and the nudge, at 10. The session reads lines until /exit.
        proc = self.run_script(STUB_HANG='1', NIGHTLY_MAX_SECONDS='150', NIGHTLY_GRACE_SECONDS='5',
                               NIGHTLY_CLEAN_STOP_MARGIN='140')
        self.assertEqual(proc.returncode, 5, proc.stdout)
        # Submitted once, as a message of its own (not left in the input as
        # a paste), and later /exit ended the session.
        lines = self.read_stub(os.path.join('tui', 'lines')).splitlines()
        self.assertEqual(lines, [self.NUDGE])
        self.assertTrue(os.path.exists(self.stub_file('session_exit')), proc.stdout)
        self.assertIn('nudge typed', proc.stdout)
        self.assertIn('clearing the input line (Ctrl-C)', proc.stdout)
        self.assertIn('typing /exit', proc.stdout)

    def test_git_state_logged_before_and_after(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        head = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=self.repo,
                              stdout=subprocess.PIPE,
                              universal_newlines=True).stdout.strip()
        for when in ('before', 'after'):
            self.assertIn('git %s: HEAD %s' % (when, head), proc.stdout)
            self.assertIn('git %s: branches master' % when, proc.stdout)
            self.assertIn('git %s: origin/master %s' % (when, head),
                          proc.stdout)
            self.assertIn('git %s: status lines 0' % when, proc.stdout)
        self.assertNotIn('NO LONGER ON', proc.stdout)

    def test_branch_change_is_loud(self):
        proc = self.run_script(STUB_SWITCH_BRANCH='elsewhere')
        self.assertIn('HEAD IS NO LONGER ON master', proc.stdout)
        self.assertIn('elsewhere', proc.stdout)

    def test_required_programs_are_logged(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        for name, path in (('git', '/usr/bin/git'),
                           ('xcodebuild', '/usr/bin/xcodebuild'),
                           ('expect', '/usr/bin/expect'),
                           ('ruby', '/usr/bin/ruby'),
                           ('python3', '/usr/bin/python3'),
                           ('claude', self.claude),
                           ('tmux', TMUX)):
            self.assertIn('program %s: %s' % (name, path), proc.stdout)

    def test_missing_required_program(self):
        proc = self.run_script(
            NIGHTLY_REQUIRED_PROGRAMS='git nightly-no-such-program')
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn('nightly-no-such-program', proc.stdout)
        self.assertFalse(self.session_started())

    # Nothing is started.

    def test_ceiling_reached(self):
        # Sunday 1am: ceiling 1/7 = 14.3%; 54% used is over it.
        proc = self.run_script(now='2026-11-15T01:00')
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertIn('ceiling', proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_usage_line_with_the_day_of_week_part_is_read(self):
        # Since 2026-12-11 Claude Code prints " · day N of 7" before the
        # reset time. Thursday 1am: ceiling 5/7 = 71.4%; 54% may start.
        self.set_usage('Current week (all models): 54% used · day 6 of 7 · '
                       'resets Nov 21 at 12pm (America/Los_Angeles)\n')
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertTrue(self.session_started())

    def test_usage_unparseable(self):
        self.set_usage('something else entirely\n')
        proc = self.run_script()
        self.assertEqual(proc.returncode, 2, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_usage_command_fails(self):
        proc = self.run_script(STUB_USAGE_EXIT='1')
        self.assertEqual(proc.returncode, 2, proc.stdout)
        self.assertFalse(self.session_started())

    def test_sigterm_during_usage_check(self):
        proc = subprocess.Popen(['/bin/bash', SCRIPT],
                                env=self.env(STUB_USAGE_HANG='1'),
                                cwd=self.tmp, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT,
                                universal_newlines=True)
        try:
            pidfile = self.stub_file('usage_pid')
            self.assertTrue(wait_until(lambda: os.path.exists(pidfile)
                                       and os.path.getsize(pidfile) > 0))
            with open(pidfile) as fh:
                usage_pid = int(fh.read())
            started = time.monotonic()
            proc.send_signal(signal.SIGTERM)
            out, _ = proc.communicate(timeout=120)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
        self.assertEqual(proc.returncode, 2, out)
        self.assertIn('signal', out)
        self.assertTrue(wait_until(lambda: not alive(usage_pid)))
        self.assertLess(time.monotonic() - started, 60)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_lock_held(self):
        holder = self.start_holder('fake_nightly_start.sh')
        self.make_lock(holder.pid)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 3, proc.stdout)
        self.assertIn(str(holder.pid), proc.stdout)
        self.assertFalse(self.session_started())
        # Usage is not even read while another run holds the lock.
        self.assertFalse(os.path.exists(self.stub_file('usage_calls')))
        # The other run's lock is left alone.
        self.assertTrue(os.path.isdir(self.lock_dir()))

    def test_stale_lock_dead_pid(self):
        dead = subprocess.Popen(['/usr/bin/true'])
        dead.wait()
        self.make_lock(dead.pid)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('stale', proc.stdout)
        self.assertTrue(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))
        leftovers = [n for n in os.listdir(self.root) if n.startswith('lock')]
        self.assertEqual(leftovers, [])

    def test_stale_lock_pid_reused_by_another_program(self):
        # A live process that is not a nightly start (the pid was reused).
        other = self.start_holder('something_else.sh')
        self.make_lock(other.pid)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('stale', proc.stdout)
        self.assertTrue(self.session_started())

    def test_lock_without_pid_file_is_held_while_young(self):
        # Another run may have made the directory and not yet written its
        # pid; a young lock without a pid is treated as held.
        os.makedirs(self.lock_dir())
        proc = self.run_script()
        self.assertEqual(proc.returncode, 3, proc.stdout)
        self.assertFalse(self.session_started())

    def test_lock_without_pid_file_is_stale_when_old(self):
        os.makedirs(self.lock_dir())
        old = 1700000000  # 2023, long ago
        os.utime(self.lock_dir(), (old, old))
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertTrue(self.session_started())

    def test_outside_the_start_window(self):
        # launchd runs a missed midnight job when the Mac wakes; at 9am the
        # owner is about, so nothing starts and usage is not read.
        proc = self.run_script(now='2026-11-19T09:00')
        self.assertEqual(proc.returncode, 6, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.stub_file('usage_calls')))

    def test_window_last_second(self):
        proc = self.run_script(now='2026-11-19T04:59:59')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertTrue(self.session_started())

    def test_window_closes_at_five(self):
        proc = self.run_script(now='2026-11-19T05:00:00')
        self.assertEqual(proc.returncode, 6, proc.stdout)
        self.assertFalse(self.session_started())

    # Preflight: the checkout must be in a state to work in.

    def assertRefused(self, why, code=8, **extra):
        proc = self.run_script(**extra)
        self.assertEqual(proc.returncode, code, proc.stdout)
        self.assertIn('preflight', proc.stdout)
        self.assertIn(why, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.stub_file('usage_calls')))
        self.assertFalse(os.path.exists(self.lock_dir()))
        return proc

    def git_dir_path(self, *parts):
        return os.path.join(self.repo, '.git', *parts)

    def test_preflight_index_lock_of_a_running_git_is_refused_and_kept(self):
        with open(self.git_dir_path('index.lock'), 'w'):
            pass
        # A process whose command line names the clone, as git working on
        # it would.
        holder = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(600)',
                                   self.repo])
        self.holders.append(holder)
        proc = self.assertRefused('index.lock')
        self.assertIn(str(holder.pid), proc.stdout)
        self.assertTrue(os.path.exists(self.git_dir_path('index.lock')))

    def test_preflight_removes_a_stale_index_lock(self):
        with open(self.git_dir_path('index.lock'), 'w'):
            pass
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('removed a stale lock %s' % self.git_dir_path('index.lock'), proc.stdout)
        self.assertFalse(os.path.exists(self.git_dir_path('index.lock')))
        self.assertTrue(self.session_started())

    def test_dry_run_keeps_a_stale_index_lock(self):
        with open(self.git_dir_path('index.lock'), 'w'):
            pass
        proc = self.run_script(['--dry-run'])
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('a real run would remove', proc.stdout)
        self.assertTrue(os.path.exists(self.git_dir_path('index.lock')))

    def stand_in_clone_tool(self, refresh_body):
        """A nightly_clone.sh that runs refresh_body for refresh and status
        and hands everything else to the real one."""
        path = os.path.join(self.stub_dir, 'clone_tool.sh')
        with open(path, 'w') as fh:
            fh.write('#!/bin/bash\ncase "$1" in refresh|status) %s ;; '
                     '*) exec /bin/bash %s "$@" ;; esac\n' % (refresh_body, CLONE_TOOL))
        os.chmod(path, 0o755)
        return path

    def test_refresh_that_hangs_is_killed_at_the_bound(self):
        pidfile = os.path.join(self.stub_dir, 'refresh_child')
        tool = self.stand_in_clone_tool('sleep 600 & echo $! > %s; wait' % pidfile)
        started = time.monotonic()
        proc = self.run_script(NIGHTLY_CLONE_TOOL=tool, NIGHTLY_REFRESH_SECONDS='3')
        self.assertLess(time.monotonic() - started, 120)
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn('the refresh did not finish within 3 seconds', proc.stdout)
        self.assertFalse(self.session_started())
        with open(pidfile) as fh:
            child = int(fh.read())
        self.assertTrue(wait_until(lambda: not alive(child)), 'the refresh child survived')
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_refresh_within_the_bound_is_untouched(self):
        tool = self.stand_in_clone_tool(
            'echo "nightly_clone: upstream-commits: none"; sleep 1; exit 0')
        proc = self.run_script(NIGHTLY_CLONE_TOOL=tool, NIGHTLY_REFRESH_SECONDS='30')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('refresh: nightly_clone: upstream-commits: none', proc.stdout)
        self.assertTrue(self.session_started())

    def test_preflight_rebase(self):
        for name in ('rebase-merge', 'rebase-apply'):
            os.mkdir(self.git_dir_path(name))
            self.assertRefused('rebase')
            self.assertTrue(os.path.isdir(self.git_dir_path(name)))
            os.rmdir(self.git_dir_path(name))

    def test_preflight_merge_cherry_pick_revert_bisect(self):
        head = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=self.repo,
                              stdout=subprocess.PIPE,
                              universal_newlines=True).stdout
        for name, why in (('MERGE_HEAD', 'merge'),
                          ('CHERRY_PICK_HEAD', 'cherry-pick'),
                          ('REVERT_HEAD', 'revert'),
                          ('BISECT_LOG', 'bisect')):
            path = self.git_dir_path(name)
            with open(path, 'w') as fh:
                fh.write(head)
            self.assertRefused(why)
            self.assertTrue(os.path.exists(path))
            os.remove(path)

    def test_preflight_detached_head(self):
        git(self.repo, 'checkout', '-q', '--detach')
        self.assertRefused('detached')

    def test_preflight_wrong_branch(self):
        git(self.repo, 'checkout', '-q', '-b', 'topic')
        self.assertRefused('topic')

    def test_preflight_branch_comes_from_the_clone_configuration(self):
        conf = os.path.join(self.repo, '.git', 'swift-migration-nightly.conf')
        git(self.tmp, 'config', '-f', conf, 'nightly.branch', 'topic')
        # The configuration is not trusted: it must agree with setup's.
        self.assertRefused('nightly.branch', code=12)

    def test_preflight_not_a_nightly_clone(self):
        plain = os.path.join(self.tmp, 'plain')
        os.mkdir(plain)
        proc = self.assertRefused('nightly clone', NIGHTLY_CLONE=plain)
        self.assertIn('nightly_clone.sh setup --clone %s' % plain, proc.stdout)

    def test_preflight_origin_is_not_the_mirror(self):
        git(self.repo, 'remote', 'set-url', 'origin', self.owner)
        self.assertRefused('not the mirror', code=12)

    def test_preflight_origin_push_url(self):
        git(self.repo, 'config', 'remote.origin.pushurl', self.remote)
        self.assertRefused('push URL', code=12)

    def test_preflight_another_remote(self):
        git(self.repo, 'remote', 'add', 'github', 'https://example.invalid/r.git')
        self.assertRefused('remote.github.url', code=12)

    def canary(self):
        self.marker = os.path.join(self.tmp, 'CANARY-RAN')
        path = os.path.join(self.tmp, 'canary.sh')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\necho "$0 $*" >> %s\nexit 0\n' % self.marker)
        os.chmod(path, 0o755)
        return path

    def test_preflight_refuses_config_that_runs_programs_and_never_runs_it(self):
        canary = self.canary()
        git(self.repo, 'config', 'core.fsmonitor', canary)
        self.assertRefused('core.fsmonitor', code=12)
        proc = self.run_script(['--dry-run'])
        self.assertIn('a real run would exit 12', proc.stdout)
        self.assertDryRunRefuses(proc, 12, 'layout or configuration')
        self.assertFalse(os.path.exists(self.marker))

    def test_config_written_by_the_session_never_runs_after_it(self):
        canary = self.canary()
        proc = self.run_script(STUB_TAMPER_CONFIG=canary)
        self.assertIn('git after: HEAD', proc.stdout)
        self.assertIn("THE CLONE'S LAYOUT OR CONFIGURATION WAS CHANGED DURING "
                      'THE NIGHT', proc.stdout)
        self.assertIn('core.fsmonitor', proc.stdout)
        if os.path.exists(self.marker):
            with open(self.marker) as fh:
                self.fail('the canary ran: ' + fh.read())

    def test_preflight_refuses_anything_under_claude_the_owner_does_not_track(self):
        # Ignored files there are invisible to git status but load into the
        # session (settings, hooks, skills, commands, a CLAUDE.md).
        for name in ('settings.json', 'settings.local.json',
                     os.path.join('hooks', 'h.sh'),
                     os.path.join('skills', 's', 'SKILL.md'), 'CLAUDE.md'):
            path = os.path.join(self.repo, '.claude', name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, 'w') as fh:
                fh.write('{}\n')
            proc = self.assertRefusedAfterRefresh(
                os.path.join('.claude', name))
            self.assertIn('not tracked upstream', proc.stdout)
            # The message says how to clear it.
            self.assertIn('remove', proc.stdout)
            os.remove(path)

    def test_preflight_refuses_rule_changes_the_owner_has_not_taken(self):
        with open(os.path.join(self.repo, 'CLAUDE.md'), 'w') as fh:
            fh.write('a new rule from the night\n')
        git(self.repo, 'add', 'CLAUDE.md')
        git(self.repo, 'commit', '-q', '-m', 'night adds CLAUDE.md')
        proc = self.assertRefusedAfterRefresh('CLAUDE.md')
        self.assertIn('not upstream', proc.stdout)
        # Once the owner has taken the commit and pushed it, it is upstream.
        git(self.owner, 'fetch', '-q', self.repo, 'master')
        git(self.owner, 'merge', '-q', '--ff-only', 'FETCH_HEAD')
        self.push_owner()
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)

    def test_preflight_refuses_agent_definition_changes_not_taken(self):
        with open(os.path.join(self.repo, '.claude', 'agents',
                               'migration-reviewer.md'), 'a') as fh:
            fh.write('\nanother rule\n')
        git(self.repo, 'commit', '-q', '-am', 'night edits the reviewer')
        self.assertRefusedAfterRefresh('.claude/agents/migration-reviewer.md')

    def assertRefusedAfterRefresh(self, why):
        # Checked after the refresh (which needs the lock and a usage
        # reading), against the owner's master as just fetched.
        proc = self.run_script()
        self.assertEqual(proc.returncode, 8, proc.stdout)
        self.assertIn('preflight', proc.stdout)
        self.assertIn(why, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))
        return proc

    def test_rule_change_hidden_by_moving_origin_master_is_still_listed(self):
        # The session commits a CLAUDE.md and moves origin/master to its
        # commit; the comparison uses the owner's master read from his
        # repository, so the change is still reported.
        proc = self.run_script(STUB_HIDE_RULES='1')
        self.assertIn('THE NIGHT CHANGED RULE FILES', proc.stdout)
        self.assertIn('A CLAUDE.md', proc.stdout)

    def test_rule_changes_made_during_the_night_are_listed_loudly(self):
        proc = self.run_script(STUB_COMMIT_RULES='1')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('THE NIGHT CHANGED RULE FILES', proc.stdout)
        self.assertIn('.claude/agents/migration-author.md', proc.stdout)

    # The owner's repositories, compared before and after.

    def test_owner_repository_change_is_reported_and_blocks_nothing(self):
        # The owner's repository is shared with his other agents and
        # worktrees, so a change overnight is reported, not a stop.
        before = git(self.owner, 'rev-parse', 'master').strip()
        proc = self.run_script(STUB_OWNER_BRANCH='made-at-night')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn("THE OWNER'S REPOSITORY CHANGED DURING THE NIGHT",
                      proc.stdout)
        self.assertIn('+ . %s refs/heads/made-at-night' % before, proc.stdout)
        self.assertEqual(os.listdir(self.root) and
                         [n for n in os.listdir(self.root)
                          if 'OWNER' in n or 'pending' in n], [])
        # The next night starts as usual.
        os.remove(self.stub_file('session_args'))
        self.assertEqual(self.run_script().returncode, 0)
        self.assertTrue(self.session_started())

    def test_no_owner_change_is_said_quietly(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('owner check: the owner\'s repositories are as they were',
                      proc.stdout)
        self.assertNotIn("THE OWNER'S REPOSITORY CHANGED", proc.stdout)

    def test_claude_worktrees_do_not_stop_the_next_night(self):
        # Claude Code may leave its agent worktrees there.
        path = os.path.join(self.repo, '.claude', 'worktrees', 'agent-1', 'x.txt')
        os.makedirs(os.path.dirname(path))
        with open(path, 'w') as fh:
            fh.write('x\n')
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)

    # The clone and its refresh.

    def test_missing_clone(self):
        gone = os.path.join(self.tmp, 'no-clone-here')
        proc = self.run_script(NIGHTLY_CLONE=gone)
        self.assertEqual(proc.returncode, 8, proc.stdout)
        self.assertIn('does not exist', proc.stdout)
        self.assertIn('nightly_clone.sh setup --clone %s' % gone, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.stub_file('usage_calls')))
        self.assertFalse(os.path.exists(gone))

    def test_dry_run_without_a_clone_says_so_and_what_it_would_do(self):
        gone = os.path.join(self.tmp, 'no-clone-here')
        proc = self.run_script(['--dry-run'], NIGHTLY_CLONE=gone)
        self.assertDryRunRefuses(proc, 8, 'does not exist')
        self.assertIn('the nightly clone %s does not exist' % gone, proc.stdout)
        self.assertIn('nightly_clone.sh setup --clone %s' % gone, proc.stdout)
        self.assertIn('trust', proc.stdout)
        self.assertIn('attach -t swift-migration', proc.stdout)
        self.assertFalse(os.path.exists(gone))
        self.assertFalse(self.session_started())

    def owner_commit(self, name, text=None):
        with open(os.path.join(self.owner, name), 'w') as fh:
            fh.write(text if text is not None else name + '\n')
        git(self.owner, 'add', name)
        git(self.owner, 'commit', '-q', '-m', name)
        self.push_owner()
        return git(self.owner, 'rev-parse', 'HEAD').strip()

    def clone_commit(self, name):
        with open(os.path.join(self.repo, name), 'w') as fh:
            fh.write(name + '\n')
        git(self.repo, 'add', name)
        git(self.repo, 'commit', '-q', '-m', name)
        return git(self.repo, 'rev-parse', 'HEAD').strip()

    def test_refresh_owner_ahead_fast_forwards_before_the_session(self):
        new = self.owner_commit('day.txt')
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(self.read_stub('session_head').strip(), new)
        self.assertIn('fast-forward', proc.stdout)

    def test_refresh_clone_ahead_continues_from_the_clone(self):
        night = self.clone_commit('night.txt')
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(self.read_stub('session_head').strip(), night)

    def test_refresh_rebase_conflict_refuses(self):
        night = self.clone_commit('same.txt')
        self.owner_commit('same.txt', 'the upstream version\n')
        proc = self.run_script()
        self.assertEqual(proc.returncode, 9, proc.stdout)
        self.assertIn('rebase-failed', proc.stdout)
        self.assertIn('rebase', proc.stdout)
        self.assertFalse(self.session_started())
        self.assertEqual(git(self.repo, 'rev-parse', 'HEAD').strip(), night)
        self.assertFalse(os.path.exists(self.lock_dir()))
        status = os.path.join(self.night_dir_of(proc), 'refresh.status')
        with open(status) as fh:
            self.assertIn('rebase-failed', fh.read())

    def night_dir_of(self, proc):
        for line in proc.stdout.splitlines():
            if 'logs in ' in line:
                return line.split('logs in ', 1)[1].strip()
        self.fail('no run directory in\n' + proc.stdout)

    def test_refresh_rebases_the_night_onto_the_upstream_before_the_session(self):
        self.clone_commit('night.txt')
        upstream = self.owner_commit('day.txt')
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        head = self.read_stub('session_head').strip()
        self.assertEqual(git(self.repo, 'rev-parse', head + '^').strip(), upstream)
        self.assertIn('nightly_clone: rebased: 1 commits onto %s' % upstream, proc.stdout)
        night_dir = self.session_env()['SWIFT_MIGRATION_NIGHT_DIR']
        with open(os.path.join(night_dir, 'refresh.status')) as fh:
            status = fh.read()
        self.assertIn('nightly_clone: rebased: 1 commits', status)
        self.assertIn('nightly_clone: upstream-commits: taken', status)
        self.assertIn('nightly_clone: upstream: refreshed', status)
        prompt = self.session_args()[-1]
        self.assertIn(os.path.join(night_dir, 'refresh.status'), prompt)
        self.assertIn('section 1, step 4', prompt)
        self.assertNotIn('could not be fetched tonight', prompt)
        # The stale-lane release comes after the refresh.
        self.assertLess(proc.stdout.index('nightly_clone: rebased'),
                        proc.stdout.index('lanes: no lanes made yet'))

    def test_unreachable_upstream_is_in_the_status_file_and_the_night_goes_on(self):
        os.rename(self.up, self.up + '.gone')
        try:
            proc = self.run_script()
        finally:
            os.rename(self.up + '.gone', self.up)
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertTrue(self.session_started())
        night_dir = self.session_env()['SWIFT_MIGRATION_NIGHT_DIR']
        with open(os.path.join(night_dir, 'refresh.status')) as fh:
            self.assertIn('nightly_clone: upstream: NOT REFRESHED', fh.read())
        self.assertIn('origin/master could not be fetched tonight', self.session_args()[-1])

    def test_dry_run_does_not_refresh(self):
        self.owner_commit('day.txt')
        before = git(self.repo, 'rev-parse', 'HEAD')
        mirror_before = git(self.remote, 'for-each-ref')
        proc = self.run_script(['--dry-run'])
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('refresh would fetch', proc.stdout)
        self.assertEqual(git(self.repo, 'rev-parse', 'HEAD'), before)
        self.assertEqual(git(self.remote, 'for-each-ref'), mirror_before)

    # The tmux socket.

    def start_squatter(self):
        subprocess.run([TMUX, '-S', self.socket, '-f', '/dev/null',
                        'new-session', '-d', '-s', 'squatter', 'sleep 600'],
                       check=True)

    def test_socket_already_in_use(self):
        self.start_squatter()
        proc = self.run_script()
        self.assertEqual(proc.returncode, 10, proc.stdout)
        self.assertIn('already listening', proc.stdout)
        self.assertFalse(self.session_started())
        # The other server is left alone.
        self.assertEqual(subprocess.run(
            [TMUX, '-S', self.socket, 'has-session', '-t', 'squatter'])
            .returncode, 0)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_dry_run_reports_a_socket_in_use(self):
        self.start_squatter()
        proc = self.run_script(['--dry-run'])
        self.assertIn('a real run would exit 10', proc.stdout)
        self.assertDryRunRefuses(proc, 10, 'tmux server')

    def test_socket_path_too_long(self):
        long_dir = os.path.join(self.tmp, 'x' * 60, 'y' * 30)
        proc = self.run_script(NIGHTLY_TMUX_SOCKET=os.path.join(long_dir, 's'))
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn('at most 103', proc.stdout)
        self.assertFalse(self.session_started())

    def test_socket_directory_is_private(self):
        sock = os.path.join(self.tmp, 'sockdir', 's')
        proc = self.run_script(NIGHTLY_TMUX_SOCKET=sock)
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(sock)).st_mode),
                         0o700)

    def test_existing_socket_directory_is_not_chmodded(self):
        directory = os.path.join(self.tmp, 'existing')
        os.mkdir(directory, 0o755)
        os.chmod(directory, 0o755)
        proc = self.run_script(NIGHTLY_TMUX_SOCKET=os.path.join(directory, 's'))
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(stat.S_IMODE(os.stat(directory).st_mode), 0o755)

    def test_socket_directory_writable_by_others_is_refused(self):
        directory = os.path.join(self.tmp, 'shared')
        os.mkdir(directory)
        os.chmod(directory, 0o777)
        proc = self.run_script(NIGHTLY_TMUX_SOCKET=os.path.join(directory, 's'))
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertEqual(stat.S_IMODE(os.stat(directory).st_mode), 0o777)
        self.assertFalse(self.session_started())

    def test_update_environment_is_empty_so_an_attach_brings_nothing(self):
        proc = self.run_script(STUB_TMUX=TMUX)
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(self.read_stub('update_env').strip(),
                         'update-environment')

    # The run directory, lock, logs and socket live outside the clone.

    def test_run_directory_and_socket_default_to_a_sibling_of_the_clone(self):
        env = self.env()
        del env['NIGHTLY_ROOT']
        del env['NIGHTLY_TMUX_SOCKET']
        proc = subprocess.run(['/bin/bash', SCRIPT], env=env, cwd=self.tmp,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              universal_newlines=True, timeout=300)
        self.assertEqual(proc.returncode, 0, proc.stdout)
        runs = self.repo + '.runs'
        self.assertEqual(stat.S_IMODE(os.stat(runs).st_mode), 0o700)
        night_dir = self.session_env()['SWIFT_MIGRATION_NIGHT_DIR']
        self.assertTrue(night_dir.startswith(runs + os.sep), night_dir)
        self.assertTrue(self.session_env()['TMUX'].startswith(
            os.path.join(runs, 'tmux.sock') + ','))
        self.assertFalse(os.path.exists(os.path.join(self.repo, 'tmp',
                                                     'nightly')))

    def test_run_directory_inside_the_clone_is_refused(self):
        proc = self.run_script(NIGHTLY_ROOT=os.path.join(self.repo, 'tmp', 'n'))
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn('outside the clone', proc.stdout)
        self.assertFalse(self.session_started())

    # The session itself.

    # The session's end (2026-11-25): a night that finished at 01:40 sat at
    # its prompt until the time limit at 05:54.

    def test_prompt_names_the_done_command_and_the_supervisor_watches_for_it(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn(os.path.join(TOOL_DIR, 'nightly_done.sh'), prompt)
        self.assertIn('your last action', prompt)
        night_dir = self.night_dir_of(proc)
        with open(os.path.join(night_dir, 'command.txt')) as fh:
            command = fh.read()
        self.assertIn('--done-file %s' % os.path.join(night_dir, 'session.done'), command)

    def test_session_that_reports_done_is_stopped_at_once_and_swept(self):
        control = subprocess.Popen(['/bin/sleep', '600'])
        self.holders.append(control)
        # A limit far past the harness's 300 second bound: only the done
        # report can end this run in time.
        proc = self.run_script(STUB_HANG='1', STUB_ESCAPE='1',
                               STUB_DONE=os.path.join(TOOL_DIR, 'nightly_done.sh'),
                               NIGHTLY_MAX_SECONDS='3600', NIGHTLY_GRACE_SECONDS='5')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('session reported done', proc.stdout)
        self.assertNotIn('session stopped at the time limit', proc.stdout)
        self.assertIn('nightly_done: wrote', self.read_stub('done_out'))
        # The normal stop sequence: /exit typed, and the session ended on it.
        self.assertTrue(os.path.exists(self.stub_file('session_exit')), proc.stdout)
        self.assertIn('typing /exit', proc.stdout)
        for name in ('newsession', 'doublefork', 'plainchild'):
            pid = int(self.read_stub(name))
            self.assertTrue(wait_until(lambda: not alive(pid)),
                            '%s %d survived\n%s' % (name, pid, proc.stdout))
        self.assertIsNone(control.poll())
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_done_command_outside_a_nightly_session_refuses(self):
        env = dict(os.environ)
        env.pop('SWIFT_MIGRATION_NIGHTLY', None)
        env.pop('SWIFT_MIGRATION_NIGHT_DIR', None)
        proc = subprocess.run(['/bin/bash', os.path.join(TOOL_DIR, 'nightly_done.sh')], env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              universal_newlines=True, timeout=60)
        self.assertEqual(proc.returncode, 2, proc.stdout)

    def test_session_fails(self):
        proc = self.run_script(STUB_EXIT='9')
        self.assertEqual(proc.returncode, 4, proc.stdout)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_deadline(self):
        proc = self.run_script(STUB_HANG='1', NIGHTLY_MAX_SECONDS='1',
                               NIGHTLY_GRACE_SECONDS='600')
        self.assertEqual(proc.returncode, 5, proc.stdout)
        # Escape, then /exit typed into the session, which ended on it.
        self.assertTrue(os.path.exists(self.stub_file('session_exit')),
                        proc.stdout)
        self.assertIn('typing /exit', proc.stdout)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_deadline_kills_escaping_children_and_spares_others(self):
        control = subprocess.Popen(['/bin/sleep', '600'])
        self.holders.append(control)
        # The stop sequence needs 1 + 5 + 60 + 10 + 20 = 96 seconds, so with
        # a 100 second limit it starts after 4.
        proc = self.run_script(STUB_HANG='1', STUB_ESCAPE='1',
                               NIGHTLY_MAX_SECONDS='100',
                               NIGHTLY_GRACE_SECONDS='5')
        self.assertEqual(proc.returncode, 5, proc.stdout)
        for name in ('newsession', 'doublefork', 'plainchild'):
            pid = int(self.read_stub(name))
            self.assertTrue(wait_until(lambda: not alive(pid)),
                            '%s %d survived\n%s' % (name, pid, proc.stdout))
            if name != 'plainchild':
                self.assertIn('killed pid %d ' % pid, proc.stdout)
        self.assertIsNone(control.poll())
        self.assertNotIn('killed pid %d ' % control.pid, proc.stdout)
        self.assertIn('session root in the pane', proc.stdout)

    def test_session_that_makes_no_progress_is_a_failed_start(self):
        proc = self.run_script(STUB_DIALOG='1', NIGHTLY_STALL_SECONDS='3')
        self.assertEqual(proc.returncode, 14, proc.stdout)
        self.assertIn('no progress', proc.stdout)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_session_waiting_at_the_trust_dialog_is_stopped(self):
        proc = self.run_script(STUB_TRUST_DIALOG='1')
        self.assertEqual(proc.returncode, 11, proc.stdout)
        self.assertIn('trust dialog', proc.stdout)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_session_cannot_start(self):
        # A tmux that fails stands in for a session that cannot start.
        fake = os.path.join(self.stub_dir, 'faketmux')
        with open(fake, 'w') as fh:
            fh.write('#!/bin/sh\ncase "$*" in *new-session*) exit 1 ;; esac\n'
                     'exec %s "$@"\n' % TMUX)
        os.chmod(fake, 0o755)
        proc = self.run_script(NIGHTLY_TMUX=fake)
        self.assertEqual(proc.returncode, 4, proc.stdout)
        self.assertIn('could not be started', proc.stdout)
        self.assertFalse(self.session_started())

    def test_missing_claude(self):
        proc = self.run_script(CLAUDE_BIN=os.path.join(self.tmp, 'nope'))
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_missing_tmux(self):
        proc = self.run_script(NIGHTLY_TMUX=os.path.join(self.tmp, 'nope'))
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn('cannot find tmux', proc.stdout)

    # Dry run.

    def test_dry_run_prints_the_command_and_starts_nothing(self):
        proc = self.run_script(['--dry-run'])
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))
        self.assertIn("--permission-mode auto", proc.stdout)
        self.assertIn("--model opus", proc.stdout)
        self.assertIn("--strict-mcp-config", proc.stdout)
        self.assertIn('deadline_run.py', proc.stdout)
        self.assertIn('--tmux-socket', proc.stdout)
        self.assertIn('new-session -d -s swift-migration', proc.stdout)
        self.assertIn('verdict: may start another agent', proc.stdout)
        self.assertIn('GIT_CONFIG_COUNT=', proc.stdout)
        self.assertIn('-u SSH_AUTH_SOCK', proc.stdout)
        self.assertIn('Bash(git push *)', proc.stdout)
        self.assertIn('attach -t swift-migration', proc.stdout)
        self.assertIn('update-environment', proc.stdout)
        self.assertNotIn('GIT_PROTOCOL_FROM_USER=0', proc.stdout)
        self.assertNotIn('protocol.file.allow', proc.stdout)
        self.assertNotEqual(subprocess.run(
            [TMUX, '-S', self.socket, 'list-sessions'],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode, 0)

    def test_dry_run_reports_a_held_lock_and_the_ceiling(self):
        holder = self.start_holder('fake_nightly_start.sh')
        self.make_lock(holder.pid)
        proc = self.run_script(['--dry-run'], now='2026-11-15T01:00')
        self.assertIn('lock: held by pid %d' % holder.pid, proc.stdout)
        self.assertIn('would not start: at or over the ceiling', proc.stdout)
        # Both are counted; the verdict names the first a real run meets.
        self.assertDryRunRefuses(proc, 3, 'the lock', others=1)
        self.assertFalse(self.session_started())
        self.assertTrue(os.path.isdir(self.lock_dir()))

    def test_bad_option(self):
        proc = self.run_script(['--bogus'])
        self.assertEqual(proc.returncode, 64, proc.stdout)

    # The dry run's verdict (2026-12-16): a dry run used to log "a real run
    # would exit N" and still exit 0, and a night was lost when that was
    # taken for a pass. Its last line is now the verdict, and it exits 0
    # only when a real run would start, DRY_RUN_REFUSED when a real run
    # would not.

    DRY_RUN_REFUSED = 13

    def dry_run_last_line(self, proc):
        return proc.stdout.rstrip('\n').split('\n')[-1]

    def assertDryRunStarts(self, proc):
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertTrue(self.dry_run_last_line(proc).endswith(
            'dry run: verdict: a real run would start'), proc.stdout)
        self.assertEqual(proc.stdout.count('dry run: verdict:'), 1, proc.stdout)

    def assertDryRunRefuses(self, proc, code, why, others=0, status=None,
                            stopped=None):
        """The dry run ended with the refusal verdict naming code and why
        (and the number of further reasons, and the status with which the
        dry run itself stopped, if it did after other reasons), and exited
        with status, by default DRY_RUN_REFUSED."""
        self.assertEqual(proc.returncode,
                         self.DRY_RUN_REFUSED if status is None else status,
                         proc.stdout)
        last = self.dry_run_last_line(proc)
        self.assertIn('dry run: verdict: a real run would NOT start (exit %d): '
                      % code, last, proc.stdout)
        self.assertIn(why, last, proc.stdout)
        tail = ''
        if stopped is not None:
            tail = '; the dry run itself stopped with exit %d' % stopped
        else:
            self.assertNotIn('the dry run itself stopped', last, proc.stdout)
        if others == 0:
            self.assertNotIn('more reason', last, proc.stdout)
            if tail:
                self.assertTrue(last.endswith(tail), last)
        elif others == 1:
            self.assertTrue(last.endswith('; 1 more reason is listed above' + tail),
                            last)
        else:
            self.assertTrue(last.endswith('; %d more reasons are listed above%s'
                                          % (others, tail)), last)
        self.assertEqual(proc.stdout.count('dry run: verdict:'), 1, proc.stdout)

    def test_dry_run_verdict_start(self):
        self.assertDryRunStarts(self.run_script(['--dry-run']))

    def test_dry_run_verdict_rule_change_not_upstream(self):
        # The case of 2026-12-15: the clone's master changed an agent
        # definition that was not upstream; two dry runs exited 0 and the
        # real run refused with exit 8.
        with open(os.path.join(self.repo, '.claude', 'agents',
                               'migration-author.md'), 'a') as fh:
            fh.write('\nanother rule\n')
        git(self.repo, 'commit', '-q', '-am', 'night edits the author')
        proc = self.run_script(['--dry-run'])
        self.assertIn('.claude/agents/migration-author.md', proc.stdout)
        self.assertDryRunRefuses(proc, 8, 'rule')
        self.assertFalse(self.session_started())

    def test_dry_run_verdict_untracked_rule_file(self):
        path = os.path.join(self.repo, '.claude', 'settings.local.json')
        with open(path, 'w') as fh:
            fh.write('{}\n')
        self.assertDryRunRefuses(self.run_script(['--dry-run']), 8, 'rule')

    def test_dry_run_verdict_outside_the_window(self):
        # A dry run by day without NIGHTLY_NOW counts the window too; the
        # rest is still checked and listed.
        proc = self.run_script(['--dry-run'], now='2026-11-19T09:00')
        self.assertIn('window: outside', proc.stdout)
        self.assertIn('dry run: the command would be', proc.stdout)
        self.assertDryRunRefuses(proc, 6, 'start window')

    def test_dry_run_verdict_preflight(self):
        git(self.repo, 'checkout', '-q', '--detach')
        self.assertDryRunRefuses(self.run_script(['--dry-run']), 8, 'HEAD is detached')

    def test_dry_run_verdict_usage_unknown(self):
        self.set_usage('something else entirely\n')
        self.assertDryRunRefuses(self.run_script(['--dry-run']), 2, 'usage')

    def test_dry_run_verdict_lanes_directory_not_private(self):
        os.mkdir(self.lanes)
        os.chmod(self.lanes, 0o777)
        self.assertDryRunRefuses(self.run_script(['--dry-run']), 7, 'lanes')

    def test_dry_run_verdict_refresh_would_fail_or_refuse(self):
        for body, code in (
                ('echo "nightly_clone: refresh would fail: error: broken"', 7),
                ('echo "nightly_clone: refresh would refuse: a rebase is in progress"', 8),
                ('exit 9', 9)):
            with self.subTest(code=code):
                tool = self.stand_in_clone_tool(body)
                proc = self.run_script(['--dry-run'], NIGHTLY_CLONE_TOOL=tool)
                self.assertDryRunRefuses(proc, code, 'refresh')

    def test_dry_run_verdict_one_unit_night_over_the_ceiling_starts(self):
        proc = self.run_script(['--dry-run'], now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertDryRunStarts(proc)

    def test_dry_run_verdict_after_a_check_that_stops_the_dry_run_too(self):
        # A bad option stops the dry run where it stops a real run, with
        # the real run's status; the verdict is still the last line.
        proc = self.run_script(['--dry-run'], NIGHTLY_MAX_AUTHORS='9')
        self.assertDryRunRefuses(proc, 64, 'NIGHTLY_MAX_AUTHORS', status=64)
        # So does a failed setup step after earlier refusals, and the
        # verdict names the first, which a real run meets first. The
        # deleted file is also an uncommitted change, which the refresh
        # would refuse.
        os.remove(os.path.join(self.repo, '.claude', 'agents',
                               'migration-reviewer.md'))
        proc = self.run_script(['--dry-run'], now='2026-11-19T09:00')
        self.assertIn('refresh would refuse: the clone has uncommitted changes',
                      proc.stdout)
        self.assertIn('agent definitions', proc.stdout)
        self.assertDryRunRefuses(proc, 6, 'start window', others=2, status=7,
                                 stopped=7)

    def owner_takes_the_clone_and_pushes(self):
        git(self.owner, 'fetch', '-q', self.repo, 'master')
        git(self.owner, 'merge', '-q', '--ff-only', 'FETCH_HEAD')
        self.push_owner()

    def test_dry_run_verdict_after_the_owner_pushed_the_rule_change(self):
        # The remedy for 2026-12-15: the owner takes the night's rule
        # change and pushes it. Only a real run's refresh updates the
        # mirror, so the dry run compares with the upstream as it is now,
        # as a real run would after its refresh. Both a changed and an
        # added file under .claude/ (the second is also checked as a file
        # the upstream does not track).
        agents = os.path.join(self.repo, '.claude', 'agents')
        with open(os.path.join(agents, 'migration-author.md'), 'a') as fh:
            fh.write('\nanother rule\n')
        with open(os.path.join(agents, 'helper.md'), 'w') as fh:
            fh.write('a new agent\n')
        git(self.repo, 'add', '-A', '.claude')
        git(self.repo, 'commit', '-q', '-m', 'night edits the agents')
        self.owner_takes_the_clone_and_pushes()
        dry = self.run_script(['--dry-run'])
        self.assertDryRunStarts(dry)
        real = self.run_script()
        self.assertEqual(real.returncode, 0, real.stdout)
        self.assertTrue(self.session_started())

    def test_dry_run_verdict_against_a_mirror_behind_says_so(self):
        # The upstream moved on with a commit the clone and the mirror do
        # not have yet, so the rule check can only use the mirror as last
        # fetched, and the reason says so.
        with open(os.path.join(self.repo, '.claude', 'agents',
                               'migration-author.md'), 'a') as fh:
            fh.write('\nanother rule\n')
        git(self.repo, 'commit', '-q', '-am', 'night edits the author')
        self.owner_commit('day.txt')
        proc = self.run_script(['--dry-run'])
        self.assertDryRunRefuses(proc, 8, 'as the mirror last fetched it')

    def test_dry_run_verdict_launchd_job_not_loaded(self):
        proc = self.run_script(['--dry-run'],
                               NIGHTLY_LAUNCHD_PROBE='/usr/bin/false')
        self.assertDryRunRefuses(proc, 15, 'the launchd job is not loaded')

    def test_real_run_never_asks_launchd(self):
        marker = os.path.join(self.tmp, 'probe-ran')
        probe = os.path.join(self.stub_dir, 'probe.sh')
        with open(probe, 'w') as fh:
            fh.write('#!/bin/sh\ntouch %s\nexit 1\n' % marker)
        os.chmod(probe, 0o755)
        proc = self.run_script(NIGHTLY_LAUNCHD_PROBE=probe)
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertFalse(os.path.exists(marker))

    def test_dry_run_verdict_setup_failure_before_the_log(self):
        proc = self.run_script(['--dry-run'],
                               NIGHTLY_ROOT=os.path.join(self.repo, 'tmp', 'n'))
        self.assertDryRunRefuses(proc, 7, 'outside the clone', status=7)

    # An "at least one unit" night (NIGHTLY_ONE_UNIT_DATE): on that local
    # date only, the weekly ceiling does not stop the start; at or over the
    # ceiling the prompt asks for exactly one unit, under it the night is
    # ordinary except that a first unit not yet landed is finished when the
    # ceiling is reached. Sunday 2026-11-15 at 01:00 has a ceiling of 1/7
    # (14.3%) and 54% is used, so without the option the night refuses with
    # exit 1.

    ONE_UNIT_MARK = 'this night does exactly one unit'
    FIRST_UNIT_MARK = 'Until one unit has landed'
    SUNDAY = '2026-11-15T01:00'

    def prompt_of(self, proc):
        with open(os.path.join(self.night_dir_of(proc), 'prompt.txt')) as fh:
            return fh.read()

    def test_one_unit_night_starts_over_the_ceiling(self):
        proc = self.run_script(now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertTrue(self.session_started())
        self.assertIn('one-unit night applies', proc.stdout)
        self.assertIn('at or over tonight', proc.stdout)
        self.assertNotIn('not starting', proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn(self.ONE_UNIT_MARK, prompt)
        self.assertIn('start no second unit', prompt)
        self.assertIn('exit status 2', prompt)
        self.assertIn('lifecycle.md section 3', prompt)
        # The rest of the prompt is still there.
        self.assertIn('docs/swift-migration/orchestration.md from the top', prompt)
        self.assertIn('Stopping cleanly', prompt)

    def test_one_unit_night_under_the_ceiling_is_ordinary_but_finishes_the_first_unit(self):
        proc = self.run_script(NIGHTLY_ONE_UNIT_DATE='2026-11-19')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('one-unit night applies', proc.stdout)
        self.assertIn('under the ceiling', proc.stdout)
        self.assertIn('an ordinary night', proc.stdout)
        prompt = self.session_args()[-1]
        self.assertNotIn(self.ONE_UNIT_MARK, prompt)
        self.assertNotIn('start no second unit', prompt)
        self.assertIn(self.FIRST_UNIT_MARK, prompt)
        self.assertIn('this night does at least one unit', prompt)
        self.assertIn('docs/swift-migration/orchestration.md from the top', prompt)

    def test_one_unit_night_over_the_ceiling_does_not_carry_the_first_unit_sentence(self):
        proc = self.run_script(now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('exactly one unit', proc.stdout)
        self.assertNotIn(self.FIRST_UNIT_MARK, self.session_args()[-1])

    def test_one_unit_night_dry_run_over_the_ceiling(self):
        proc = self.run_script(['--dry-run'], now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertIn('one-unit night applies', proc.stdout)
        self.assertIn('a real run would start anyway', proc.stdout)
        self.assertNotIn('would not start: at or over the ceiling', proc.stdout)
        self.assertIn(self.ONE_UNIT_MARK, self.prompt_of(proc))

    def test_one_unit_night_unknown_usage_still_stops(self):
        self.set_usage('something else entirely\n')
        proc = self.run_script(now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertEqual(proc.returncode, 2, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_one_unit_night_crashing_usage_check_still_stops(self):
        # A zone that names a directory: ZoneInfo raises IsADirectoryError,
        # which usage_check.py does not catch, so Python exits 1. That is
        # not the ceiling verdict and must not start the night.
        self.set_usage('Current week (all models): 54% used \u00b7 resets '
                       'Nov 21 at 12pm (America)\n')
        proc = self.run_script(now='2026-11-15T01:00',
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertIn('IsADirectoryError', proc.stdout)
        self.assertIn('taken as unknown', proc.stdout)
        self.assertEqual(proc.returncode, 2, proc.stdout)
        self.assertFalse(self.session_started())

    def test_one_unit_night_failed_usage_command_still_stops(self):
        proc = self.run_script(now=self.SUNDAY, STUB_USAGE_EXIT='1',
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertEqual(proc.returncode, 2, proc.stdout)
        self.assertFalse(self.session_started())

    def test_one_unit_night_dry_run_unknown_usage(self):
        self.set_usage('something else entirely\n')
        proc = self.run_script(['--dry-run'], now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15')
        self.assertIn('would not start: usage could not be determined',
                      proc.stdout)
        self.assertDryRunRefuses(proc, 2, 'usage')

    def test_one_unit_date_on_another_night_has_no_effect(self):
        proc = self.run_script(now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-14')
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertIn('does not apply tonight', proc.stdout)
        self.assertNotIn('one-unit night applies', proc.stdout)
        self.assertFalse(self.session_started())

    def test_one_unit_date_on_another_night_leaves_the_prompt_alone(self):
        proc = self.run_script(NIGHTLY_ONE_UNIT_DATE='2026-11-23')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('does not apply tonight', proc.stdout)
        self.assertNotIn(self.ONE_UNIT_MARK, self.session_args()[-1])
        self.assertNotIn(self.FIRST_UNIT_MARK, self.session_args()[-1])

    def test_no_one_unit_date_leaves_the_prompt_alone(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertNotIn('NIGHTLY_ONE_UNIT_DATE', proc.stdout)
        self.assertNotIn(self.ONE_UNIT_MARK, self.session_args()[-1])
        self.assertNotIn(self.FIRST_UNIT_MARK, self.session_args()[-1])

    def test_empty_one_unit_date_is_unset(self):
        # The plist template's placeholder installed empty.
        proc = self.run_script(now=self.SUNDAY, NIGHTLY_ONE_UNIT_DATE='')
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertNotIn('NIGHTLY_ONE_UNIT_DATE', proc.stdout)
        self.assertFalse(self.session_started())

    def test_malformed_one_unit_date_is_refused(self):
        for value in ('tonight', '2026-11-5', '2026-02-30', '2026-13-01',
                      ' 2026-11-15', '2026-11-15 ', '__ONE_UNIT_DATE__',
                      '2026/11/15', '2026-11-15T00:00'):
            with self.subTest(value=value):
                proc = self.run_script(now=self.SUNDAY,
                                       NIGHTLY_ONE_UNIT_DATE=value)
                self.assertEqual(proc.returncode, 64, proc.stdout)
                self.assertIn('NIGHTLY_ONE_UNIT_DATE', proc.stdout)
                self.assertFalse(self.session_started())
                self.assertFalse(os.path.exists(self.stub_file('usage_calls')))
                self.assertFalse(os.path.exists(self.lock_dir()))

    def test_nightly_prompt_still_replaces_the_one_unit_prompt(self):
        proc = self.run_script(now=self.SUNDAY,
                               NIGHTLY_ONE_UNIT_DATE='2026-11-15',
                               NIGHTLY_PROMPT='a test prompt')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(self.session_args()[-1], 'a test prompt')
        self.assertIn('one-unit night applies', proc.stdout)

    # The number of authors at once (NIGHTLY_MAX_AUTHORS, 1 to 8, default
    # 4 since 2026-12-15: six, the default from 2026-12-14, only lengthened
    # each build queue job's wait to 25 to 40 minutes on the night of
    # 2026-12-15, since the queue runs one job at a time; decisions.md).
    # The owner, 2026-12-11, with most of the weekly quota left: “Start now
    # and go until quota is exhausted.” A number other than four adds a
    # sentence saying that tonight's number overrides the four in the
    # documents.

    OVERRIDE_MARK = "comes from the owner's instruction for this night"

    def assert_authors_in_prompt(self, prompt, word):
        self.assertIn('pick up to %s eligible trivial or light units with no dependency on each other and '
                      'launch their authors together, at most %s at once' % (word, word), prompt)

    def test_default_prompt_says_four_authors_and_no_override(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assert_authors_in_prompt(prompt, 'four')
        self.assertIn("four is the migration's number", prompt)
        self.assertNotIn('up to six', prompt)
        self.assertNotIn('up to three', prompt)
        self.assertNotIn(self.OVERRIDE_MARK, prompt)
        self.assertIn('authors at once: 4 (default; NIGHTLY_MAX_AUTHORS unset)', proc.stdout)
        # Lanes for four authors, reviewers that build and the gate, on
        # every night, not only on an override.
        self.assertIn('Before launching the first author, run tools/swift_migration/lane_clone.py create --count 7 '
                      'once (four authors, two reviewers that build, and the gate\'s full-suite lane): it makes only '
                      'the lanes that do not exist, leaves held lanes alone, and makes the highest-numbered lane the '
                      'gate\'s full-suite lane; if it refuses because more lanes exist already, those are enough. '
                      'After that, when acquire finds no free lane, wait for one.', prompt)

    def test_empty_max_authors_is_unset(self):
        proc = self.run_script(NIGHTLY_MAX_AUTHORS='')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assert_authors_in_prompt(prompt, 'four')
        self.assertNotIn(self.OVERRIDE_MARK, prompt)
        self.assertIn('authors at once: 4 (default; NIGHTLY_MAX_AUTHORS unset)', proc.stdout)

    def test_explicit_four_authors_is_the_default_prompt(self):
        proc = self.run_script(NIGHTLY_MAX_AUTHORS='4')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assert_authors_in_prompt(prompt, 'four')
        self.assertIn("four is the migration's number", prompt)
        self.assertNotIn(self.OVERRIDE_MARK, prompt)

    def test_six_authors_are_now_an_override(self):
        proc = self.run_script(NIGHTLY_MAX_AUTHORS='6')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        prompt = self.session_args()[-1]
        self.assert_authors_in_prompt(prompt, 'six')
        self.assertNotIn("is the migration's number", prompt)
        self.assertIn("Tonight's number of authors at once, six, " + self.OVERRIDE_MARK +
                      ' (NIGHTLY_MAX_AUTHORS) and overrides the four stated in orchestration.md', prompt)

    def test_three_authors_are_in_the_prompt_with_the_override(self):
        proc = self.run_script(NIGHTLY_MAX_AUTHORS='3')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('authors at once: 3 (NIGHTLY_MAX_AUTHORS)', proc.stdout)
        prompt = self.session_args()[-1]
        self.assert_authors_in_prompt(prompt, 'three')
        # "up to four" alone is also the batch size of the gate, which the
        # number of authors does not change.
        self.assertNotIn('up to four bug authors', prompt)
        self.assertNotIn('up to four eligible', prompt)
        self.assertNotIn('at most four at once', prompt)
        self.assertNotIn("four is the migration's number", prompt)
        self.assertIn("Tonight's number of authors at once, three, " + self.OVERRIDE_MARK +
                      ' (NIGHTLY_MAX_AUTHORS) and overrides the four stated in orchestration.md, lifecycle.md and the'
                      ' swift-migration-unit skill', prompt)
        self.assertIn('builds and tests still run through the build queue, at most two at once', prompt)
        self.assertIn('lane_clone.py create --count 6 once (three authors, two reviewers', prompt)
        self.assertIn('a batch at the gate still holds at most four units', prompt)
        # The override is one sentence.
        start = prompt.index("Tonight's number of authors at once")
        sentence = prompt[start:prompt.index('four units.', start)]
        self.assertNotIn('. ', sentence)

    def test_one_and_eight_authors_are_accepted(self):
        for value, word, lanes in (('1', 'one', '4'), ('8', 'eight', '11')):
            with self.subTest(value=value):
                proc = self.run_script(NIGHTLY_MAX_AUTHORS=value)
                self.assertEqual(proc.returncode, 0, proc.stdout)
                prompt = self.session_args()[-1]
                self.assert_authors_in_prompt(prompt, word)
                self.assertIn(self.OVERRIDE_MARK, prompt)
                self.assertIn('lane_clone.py create --count %s' % lanes, prompt)

    def test_bad_max_authors_is_refused(self):
        for value in ('0', '9', 'x', '-1', '06', ' 6', '6 ', '3.0', '10'):
            with self.subTest(value=value):
                proc = self.run_script(NIGHTLY_MAX_AUTHORS=value)
                self.assertEqual(proc.returncode, 64, proc.stdout)
                self.assertIn('bad option: NIGHTLY_MAX_AUTHORS=', proc.stdout)
                self.assertIn('is not a whole number from 1 to 8', proc.stdout)
                self.assertFalse(self.session_started())
                self.assertFalse(os.path.exists(self.stub_file('usage_calls')))
                self.assertFalse(os.path.exists(self.lock_dir()))

    def test_bad_max_authors_is_refused_in_a_dry_run(self):
        proc = self.run_script(['--dry-run'], NIGHTLY_MAX_AUTHORS='9')
        self.assertEqual(proc.returncode, 64, proc.stdout)
        self.assertIn('bad option: NIGHTLY_MAX_AUTHORS=9', proc.stdout)

    def test_dry_run_logs_the_number_of_authors(self):
        proc = self.run_script(['--dry-run'], NIGHTLY_MAX_AUTHORS='3')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertIn('authors at once: 3 (NIGHTLY_MAX_AUTHORS)', proc.stdout)
        prompt = self.prompt_of(proc)
        self.assert_authors_in_prompt(prompt, 'three')
        self.assertIn(self.OVERRIDE_MARK, prompt)

    def test_nightly_prompt_replaces_the_number_of_authors(self):
        proc = self.run_script(NIGHTLY_MAX_AUTHORS='3', NIGHTLY_PROMPT='a test prompt')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(self.session_args()[-1], 'a test prompt')
        self.assertIn('NIGHTLY_PROMPT replaces the prompt, so it does not carry the number of authors',
                      proc.stdout)

    # The owner's weekly usage ceiling for one run (NIGHTLY_USAGE_CEILING,
    # a whole percent from 1 to 100). The owner, 2026-12-18: "You can start
    # immediately and run til 98%". The script exports it to its own usage
    # check and to the session as SWIFT_MIGRATION_USAGE_CEILING, and the
    # prompt says that it overrides the schedule. Thursday 1am (NOW): the
    # schedule gives 5/7 = 71.4%.

    CEILING_MARK = ("This run's weekly usage ceiling, 98%, comes from the owner's instruction for this run "
                    '(NIGHTLY_USAGE_CEILING) and overrides the schedule in workflow.md section 4; it reaches every '
                    'usage_check.py through the environment variable SWIFT_MIGRATION_USAGE_CEILING, which neither '
                    'you nor any agent sets, changes or removes.')

    def usage_log(self, proc):
        with open(os.path.join(self.night_dir_of(proc), 'usage.txt')) as fh:
            return fh.read()

    def test_usage_ceiling_raises_the_ceiling_and_reaches_the_session(self):
        self.set_usage(usage_text(90))
        proc = self.run_script(NIGHTLY_USAGE_CEILING='98')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertTrue(self.session_started())
        self.assertIn("usage ceiling: 98% (NIGHTLY_USAGE_CEILING, the owner's instruction for this run",
                      proc.stdout)
        self.assertIn("ceiling: 98.0% (the owner's instruction for this run", self.usage_log(proc))
        env = self.session_env()
        self.assertEqual(env['SWIFT_MIGRATION_USAGE_CEILING'], '98')
        self.assertEqual(env['SWIFT_MIGRATION_NIGHTLY'], '1')
        prompt = self.session_args()[-1]
        self.assertIn(self.CEILING_MARK, prompt)
        self.assertIn('docs/swift-migration/orchestration.md from the top', prompt)

    def test_without_the_usage_ceiling_90_percent_on_thursday_stops(self):
        # The control for the test above: the same usage under the schedule.
        self.set_usage(usage_text(90))
        proc = self.run_script()
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertFalse(self.session_started())

    def test_usage_ceiling_lowers_the_ceiling(self):
        # 54% is under the schedule's 71.4% (test_permitted_start) and at
        # the owner's 54%.
        proc = self.run_script(NIGHTLY_USAGE_CEILING='54')
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertIn('not starting: weekly usage is at or over tonight', proc.stdout)
        self.assertIn('usage: ceiling: 54.0%', proc.stdout)
        self.assertFalse(self.session_started())
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_unset_usage_ceiling_is_the_schedule_and_clears_a_stray_variable(self):
        # Only NIGHTLY_USAGE_CEILING sets the night's ceiling: a
        # SWIFT_MIGRATION_USAGE_CEILING in the script's own environment
        # reaches neither its usage check nor the session.
        self.set_usage(usage_text(90))
        for value in (None, ''):
            with self.subTest(value=value):
                extra = {'SWIFT_MIGRATION_USAGE_CEILING': '98'}
                if value is not None:
                    extra['NIGHTLY_USAGE_CEILING'] = value
                proc = self.run_script(**extra)
                self.assertEqual(proc.returncode, 1, proc.stdout)
                self.assertIn("usage ceiling: the schedule's (NIGHTLY_USAGE_CEILING unset)", proc.stdout)
                self.assertIn('usage: ceiling: 71.4% (5 of 7 local midnights', proc.stdout)
        self.set_usage(usage_text(54))
        proc = self.run_script(SWIFT_MIGRATION_USAGE_CEILING='98')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertNotIn('SWIFT_MIGRATION_USAGE_CEILING', self.session_env())
        self.assertNotIn("This run's weekly usage ceiling", self.session_args()[-1])

    def test_bad_usage_ceiling_is_refused(self):
        for value in ('0', '101', '098', '00', '98%', '9.5', ' 98', '98 ', '-5', 'x'):
            with self.subTest(value=value):
                proc = self.run_script(NIGHTLY_USAGE_CEILING=value)
                self.assertEqual(proc.returncode, 64, proc.stdout)
                self.assertIn('bad option: NIGHTLY_USAGE_CEILING=', proc.stdout)
                self.assertIn('is not a whole number from 1 to 100', proc.stdout)
                self.assertFalse(self.session_started())
                self.assertFalse(os.path.exists(self.stub_file('usage_calls')))
                self.assertFalse(os.path.exists(self.lock_dir()))
        proc = self.run_script(['--dry-run'], NIGHTLY_USAGE_CEILING='101')
        self.assertDryRunRefuses(proc, 64, 'NIGHTLY_USAGE_CEILING', status=64)

    def test_dry_run_reports_the_usage_ceiling(self):
        self.set_usage(usage_text(90))
        proc = self.run_script(['--dry-run'], NIGHTLY_USAGE_CEILING='98')
        self.assertDryRunStarts(proc)
        self.assertFalse(self.session_started())
        self.assertIn('usage ceiling: 98% (NIGHTLY_USAGE_CEILING', proc.stdout)
        self.assertIn('usage: ceiling: 98.0%', proc.stdout)
        self.assertIn('SWIFT_MIGRATION_USAGE_CEILING=98', proc.stdout)
        self.assertIn(self.CEILING_MARK, self.prompt_of(proc))

    def test_usage_ceiling_with_an_at_least_one_unit_night(self):
        # Sunday 1am: the schedule gives 1/7 = 14.3%, and 54% is over it.
        # The owner's 98% puts the start under the ceiling: an ordinary
        # night that finishes its first unit.
        proc = self.run_script(now=self.SUNDAY, NIGHTLY_ONE_UNIT_DATE='2026-11-15',
                               NIGHTLY_USAGE_CEILING='98')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('under the ceiling', proc.stdout)
        prompt = self.session_args()[-1]
        self.assertIn(self.FIRST_UNIT_MARK, prompt)
        self.assertNotIn(self.ONE_UNIT_MARK, prompt)
        self.assertIn(self.CEILING_MARK, prompt)
        # The owner's 50% on Thursday, with 54% used: at or over it, so the
        # at-least-one-unit night does exactly one unit.
        proc = self.run_script(NIGHTLY_ONE_UNIT_DATE='2026-11-19', NIGHTLY_USAGE_CEILING='50')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('exactly one unit', proc.stdout)
        self.assertIn(self.ONE_UNIT_MARK, self.session_args()[-1])

    def test_nightly_prompt_replaces_the_usage_ceiling_sentence(self):
        proc = self.run_script(NIGHTLY_USAGE_CEILING='98', NIGHTLY_PROMPT='a test prompt')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(self.session_args()[-1], 'a test prompt')
        self.assertIn('does not carry the usage ceiling sentence', proc.stdout)
        self.assertEqual(self.session_env()['SWIFT_MIGRATION_USAGE_CEILING'], '98')


class ClosingChecksTest(NightlyBase):
    """The closing checks run after the session, not in it (the owner,
    2026-12-13, approving the proposal to move them out of the night
    session: “Do all six.”): the supervisor runs closing_checks.py once,
    in the clone, with a deadline, while it still holds the lock."""

    def setUp(self):
        NightlyBase.setUp(self)
        self.closing_tool = os.path.join(self.stub_dir, 'closing_checks_stub.py')
        with open(self.closing_tool, 'w') as fh:
            fh.write(CLOSING_STUB)

    def run_night(self, args=(), now=NOW, **extra):
        return self.run_script(args, now, NIGHTLY_CLOSING_TOOL=self.closing_tool, **extra)

    def calls(self):
        path = self.stub_file('closing_calls')
        if not os.path.exists(path):
            return []
        with open(path) as fh:
            return [json.loads(line) for line in fh]

    def next_local(self, hhmm):
        """The epoch of the next local HH:MM after now, in the tests' zone."""
        import datetime
        import zoneinfo
        zone = zoneinfo.ZoneInfo('America/Los_Angeles')
        now = datetime.datetime.now(zone)
        hour, minute = (int(x) for x in hhmm.split(':'))
        target = now.replace(hour=hour, minute=minute, second=0, microsecond=0)
        if target <= now:
            target = (now + datetime.timedelta(days=1)).replace(hour=hour, minute=minute, second=0,
                                                                microsecond=0)
        return target.timestamp()

    def assert_deadline_is_next_local(self, call, hhmm):
        """The deadline the runner was given is the local time HH:MM within
        the next day. The script reads the wall clock, so the test checks
        the time of day it was given instead of comparing with a "next
        HH:MM" computed before the run, which is a day off whenever the
        run crosses HH:MM."""
        import datetime
        import zoneinfo
        seconds = int(call['argv'][call['argv'].index('--deadline') + 1])
        self.assertGreater(seconds, 0, call)
        self.assertLessEqual(seconds, 86400 + 120, call)
        minute = round((call['now'] + seconds) / 60) * 60
        local = datetime.datetime.fromtimestamp(minute, zoneinfo.ZoneInfo('America/Los_Angeles'))
        self.assertEqual(local.strftime('%H:%M'), hhmm, call)

    def test_run_once_after_the_session_in_the_clone_with_the_default_deadline(self):
        proc = self.run_night()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        calls = self.calls()
        if not calls and 'closing checks: not run: their deadline' in proc.stdout:
            # The script skips the checks when less than a minute is left
            # before the deadline, which happens when this test runs just
            # before 11:00 local time.
            self.assertLess(self.next_local('11:00') - time.time(), 120, proc.stdout)
            return
        self.assertEqual(len(calls), 1, proc.stdout)
        call = calls[0]
        self.assertEqual(call['cwd'], self.repo)
        self.assertEqual(call['argv'][call['argv'].index('--root') + 1], self.repo)
        self.assertNotIn('--dry-run', call['argv'])
        self.assert_deadline_is_next_local(call, '11:00')
        # After the session: its tmux server is gone; the lock is still
        # held, so that no other night can start in the clone meanwhile.
        self.assertTrue(call['session_gone'], call)
        self.assertTrue(call['lock_held'], call)
        self.assertFalse(call['api_key'], call)
        # The session's git and gh guards hold for the runner too: no
        # keychain credentials, pushes rewritten to a transport that does
        # not exist, an empty gh configuration, the no-push ssh wrapper.
        self.assertEqual(call['git_config'].get('credential.helper'), '', call)
        self.assertEqual(call['git_config'].get('url.nightly-push-blocked://.pushInsteadOf'), '.', call)
        self.assertTrue(call['gh_config_dir'] and call['gh_config_dir'].endswith('gh-config-empty'), call)
        self.assertTrue(call['git_ssh_command'] and call['git_ssh_command'].endswith('ssh-no-push'), call)
        self.assertFalse(os.path.exists(self.lock_dir()))
        self.assertIn('closing checks: starting', proc.stdout)
        self.assertIn('launchctl kill SIGTERM gui/', proc.stdout)
        night_dir = self.night_dir_of(proc)
        with open(os.path.join(night_dir, 'closing_checks.log')) as fh:
            self.assertIn('closing_checks stub: called with', fh.read())

    def test_the_deadline_is_the_next_given_time(self):
        # A deadline six hours from now, so that the run can neither cross
        # it nor come within the minute before it, when the script skips
        # the checks. A fixed time such as 10:30 failed when the test ran
        # at 10:30.
        import datetime
        import zoneinfo
        now = datetime.datetime.now(zoneinfo.ZoneInfo('America/Los_Angeles'))
        hhmm = (now + datetime.timedelta(hours=6)).strftime('%H:%M')
        proc = self.run_night(NIGHTLY_CLOSING_DEADLINE=hhmm)
        self.assertEqual(proc.returncode, 0, proc.stdout)
        calls = self.calls()
        self.assertEqual(len(calls), 1, proc.stdout)
        self.assert_deadline_is_next_local(calls[0], hhmm)

    def test_a_malformed_deadline_is_refused_before_anything_starts(self):
        for value in ('25:00', '7', '10:5', 'noon'):
            for args in ((), ('--dry-run',)):
                proc = self.run_night(args, NIGHTLY_CLOSING_DEADLINE=value)
                self.assertEqual(proc.returncode, 64, (value, args, proc.stdout))
                self.assertIn('NIGHTLY_CLOSING_DEADLINE', proc.stdout)
        self.assertFalse(self.session_started())
        self.assertEqual(self.calls(), [])

    def test_a_dry_run_asks_the_runner_for_its_own_dry_run_only(self):
        proc = self.run_night(['--dry-run'])
        self.assertEqual(proc.returncode, 0, proc.stdout)
        calls = self.calls()
        self.assertEqual(len(calls), 1, proc.stdout)
        self.assertIn('--dry-run', calls[0]['argv'])
        self.assertEqual(calls[0]['argv'][calls[0]['argv'].index('--root') + 1], self.repo)
        self.assertIn('closing checks (dry run): closing_checks stub: called with', proc.stdout)
        self.assertFalse(self.session_started())

    def test_failed_checks_leave_the_nights_exit_status_alone(self):
        proc = self.run_night(STUB_CLOSING_EXIT='1', STUB_CLOSING_RESULT='1')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(len(self.calls()), 1)
        self.assertIn('closing checks: FAILED', proc.stdout)
        # One line per check from the result file, and where it is; the
        # details stay in the file.
        self.assertIn('closing checks: result:   combined: fail', proc.stdout)
        self.assertIn('closing checks: result:   thread: pass', proc.stdout)
        self.assertNotIn('a frame that stays in the result file', proc.stdout)
        self.assertIn(os.path.join(self.repo, 'tmp', 'closing-checks', 'latest-result.txt'), proc.stdout)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_a_disk_below_the_floor_is_logged_as_not_run(self):
        proc = self.run_night(STUB_CLOSING_EXIT='28')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(len(self.calls()), 1)
        self.assertIn('closing checks: NOT RUN: the disk is below the free-space floor', proc.stdout)
        # The runner's own last lines, which say how much is free, are logged.
        self.assertIn('closing checks: closing_checks stub: called with', proc.stdout)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_a_signal_stops_the_checks_and_the_lock_is_released(self):
        script = subprocess.Popen(['/bin/bash', SCRIPT], env=self.env(
            NIGHTLY_CLOSING_TOOL=self.closing_tool, STUB_CLOSING_HANG='1'), cwd=self.tmp,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
        try:
            # The same bound as every other run of the script (run_script's
            # 300 seconds), since the whole night runs before the checks do.
            ready = self.stub_file('closing_ready')
            wait_until(lambda: os.path.exists(ready) or script.poll() is not None, 300)
            self.assertTrue(os.path.exists(ready))
            script.send_signal(signal.SIGTERM)
            out, _ = script.communicate(timeout=300)
        finally:
            if script.poll() is None:
                script.kill()
                script.wait()
        self.assertEqual(self.read_stub('closing_signal'), str(int(signal.SIGTERM)), out)
        # The signal goes to the runner's pid only, never its process
        # group: a TERM to the group could kill build_queue.py start while
        # it starts a job, and the job would be lost to the runner.
        self.assertFalse(os.path.exists(self.stub_file('closing_child_signal')), out)
        self.assertIn('closing checks: stopped by a signal', out)
        self.assertFalse(os.path.exists(self.lock_dir()))

    def test_not_run_when_the_session_leaves_the_tree_changed(self):
        proc = self.run_night(STUB_DIRTY='1')
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(self.calls(), [])
        self.assertIn("closing checks: not run: the clone's tree is not clean", proc.stdout)
        self.assertIn('to run them later', proc.stdout)

    def test_not_run_when_the_session_never_started(self):
        fake = os.path.join(self.stub_dir, 'faketmux')
        with open(fake, 'w') as fh:
            fh.write('#!/bin/sh\ncase "$*" in *new-session*) exit 1 ;; esac\n'
                     'exec %s "$@"\n' % TMUX)
        os.chmod(fake, 0o755)
        proc = self.run_night(NIGHTLY_TMUX=fake)
        self.assertEqual(proc.returncode, 4, proc.stdout)
        self.assertEqual(self.calls(), [])
        self.assertIn('closing checks: not run: the session did not start', proc.stdout)

    def test_not_run_when_the_session_changed_the_clones_configuration(self):
        canary = os.path.join(self.tmp, 'canary.sh')
        with open(canary, 'w') as fh:
            fh.write('#!/bin/sh\nexit 0\n')
        os.chmod(canary, 0o755)
        proc = self.run_night(STUB_TAMPER_CONFIG=canary)
        self.assertEqual(self.calls(), [])
        self.assertIn("closing checks: not run: the clone's layout or configuration changed", proc.stdout)

    def test_a_clone_without_the_runner_says_so(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('closing checks: not run: %s does not exist'
                      % os.path.join(self.repo, 'tools', 'swift_migration', 'closing_checks.py'), proc.stdout)

    def night_dir_of(self, proc):
        for line in proc.stdout.splitlines():
            if 'logs in ' in line:
                return line.split('logs in ', 1)[1].strip()
        self.fail('no run directory in the output\n' + proc.stdout)


class LanesTest(NightlyBase):
    """The nightly orchestrator's build lanes live in <clone>.lanes/,
    outside the clone, where the session may edit (claude --add-dir); lanes
    a dead session left held are released before the next one starts."""

    def test_session_may_edit_the_lanes_directory(self):
        self.assertFalse(os.path.exists(self.lanes))
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        args = self.session_args()
        self.assertEqual(self.option_values(args, '--add-dir'), [self.lanes])
        # The prompt stays last, after an option that takes one value.
        self.assertEqual(args[-3], '--session-id')
        self.assertEqual(stat.S_IMODE(os.stat(self.lanes).st_mode), 0o700)
        self.assertIn('lanes: %s' % self.lanes, proc.stdout)
        self.assertIn(self.lanes, args[-1])

    def test_lanes_directory_follows_the_clone_not_the_run_directory(self):
        # NIGHTLY_ROOT moves the logs; the lanes stay beside the clone,
        # where lane_clone.py puts them by default.
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(self.option_values(self.session_args(), '--add-dir'),
                         [self.lanes])
        self.assertFalse(os.path.exists(self.root + '.lanes'))

    def test_existing_lanes_directory_is_not_chmodded(self):
        os.mkdir(self.lanes)
        os.chmod(self.lanes, 0o755)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(stat.S_IMODE(os.stat(self.lanes).st_mode), 0o755)

    def test_lanes_directory_writable_by_others_is_refused(self):
        os.mkdir(self.lanes)
        os.chmod(self.lanes, 0o777)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn(self.lanes, proc.stdout)
        self.assertFalse(self.session_started())
        self.assertEqual(stat.S_IMODE(os.stat(self.lanes).st_mode), 0o777)

    def test_lanes_directory_that_is_a_symbolic_link_is_refused(self):
        elsewhere = os.path.join(self.tmp, 'elsewhere')
        os.mkdir(elsewhere, 0o700)
        os.symlink(elsewhere, self.lanes)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 7, proc.stdout)
        self.assertIn('symbolic link', proc.stdout)
        self.assertFalse(self.session_started())

    def test_dry_run_shows_the_add_dir_and_creates_nothing(self):
        proc = self.run_script(['--dry-run'])
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('--add-dir %s' % self.lanes, proc.stdout)
        self.assertIn('a real run would create %s' % self.lanes, proc.stdout)
        self.assertFalse(os.path.exists(self.lanes))

    def held_dirty_lane(self, holder_pid):
        self.lane_tool('create', '--count', '2')
        lane = self.lane_tool('acquire', '--purpose', 'unit author',
                              '--holder-pid', str(holder_pid)).stdout.strip()
        with open(os.path.join(lane, 'work.txt'), 'w') as fh:
            fh.write('uncollected\n')
        git(lane, 'add', 'work.txt')
        return lane

    def saved(self):
        directory = os.path.join(self.lanes, 'saved')
        return sorted(os.listdir(directory)) if os.path.isdir(directory) else []

    def test_lane_held_by_a_dead_session_is_released_and_its_work_saved(self):
        dead = subprocess.Popen(['/usr/bin/true'])
        dead.wait()
        lane = self.held_dirty_lane(dead.pid)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('lane-1  stale  pid %d' % dead.pid, proc.stdout)
        self.assertIn('released lane 1', proc.stdout)
        saved = self.saved()
        self.assertEqual(len(saved), 1, saved)
        self.assertIn(os.path.join(self.lanes, 'saved', saved[0]), proc.stdout)
        with open(os.path.join(self.lanes, 'saved', saved[0])) as fh:
            self.assertIn('uncollected', fh.read())
        self.assertFalse(os.path.exists(os.path.join(self.lanes, 'locks', 'lane-1')))
        self.assertFalse(os.path.exists(os.path.join(lane, 'work.txt')))
        # Before the session began.
        log = proc.stdout
        self.assertLess(log.index('released lane 1'), log.index('starting the session'))
        self.assertTrue(self.session_started())

    def test_lane_held_by_a_live_process_is_left_alone(self):
        holder = self.start_holder('live_session.sh')
        lane = self.held_dirty_lane(holder.pid)
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('lane-1  held  pid %d' % holder.pid, proc.stdout)
        self.assertNotIn('released lane', proc.stdout)
        self.assertEqual(self.saved(), [])
        self.assertTrue(os.path.isdir(os.path.join(self.lanes, 'locks', 'lane-1')))
        self.assertTrue(os.path.exists(os.path.join(lane, 'work.txt')))

    def test_dry_run_lists_lanes_and_releases_nothing(self):
        dead = subprocess.Popen(['/usr/bin/true'])
        dead.wait()
        lane = self.held_dirty_lane(dead.pid)
        proc = self.run_script(['--dry-run'])
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('lane-1  stale  pid %d' % dead.pid, proc.stdout)
        self.assertIn('a real run would run release --stale', proc.stdout)
        self.assertNotIn('released lane', proc.stdout)
        self.assertTrue(os.path.isdir(os.path.join(self.lanes, 'locks', 'lane-1')))
        self.assertTrue(os.path.exists(os.path.join(lane, 'work.txt')))

    def test_lanes_released_long_ago_are_pruned_before_the_session(self):
        self.lane_tool('create', '--count', '3')
        old = self.lane_tool('acquire', '--holder-pid', str(os.getpid())).stdout.strip()
        recent = self.lane_tool('acquire', '--holder-pid', str(os.getpid())).stdout.strip()
        self.lane_tool('release', '1')
        self.lane_tool('release', '2')
        state = os.path.join(self.lanes, 'state', 'lane-1.json')
        with open(state) as fh:
            data = json.load(fh)
        data['released'] = time.time() - 5 * 3600
        with open(state, 'w') as fh:
            json.dump(data, fh)
        for lane in (old, recent):
            os.makedirs(os.path.join(lane, 'tmp'), exist_ok=True)
            with open(os.path.join(lane, 'tmp', 'record.txt'), 'w') as fh:
                fh.write('a record\n')
        proc = self.run_script(['--dry-run'])
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('a real run would run lane_clone.py prune', proc.stdout)
        self.assertTrue(os.path.exists(os.path.join(old, 'tmp', 'record.txt')))
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('lanes: prune: lane-1: freed about', proc.stdout)
        self.assertIn('lanes: prune: lane-2: released', proc.stdout)
        self.assertFalse(os.path.exists(os.path.join(old, 'tmp', 'record.txt')))
        self.assertTrue(os.path.exists(os.path.join(recent, 'tmp', 'record.txt')))
        log = proc.stdout
        self.assertLess(log.index('lanes: prune:'), log.index('starting the session'))

    def test_no_lanes_made_yet_is_said_quietly(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertIn('no lanes made yet', proc.stdout)


class LaneSessionEnvironmentTest(NightlyBase):
    """lane_clone.py works in exactly the environment nightly_start.sh gives
    the session, on a clone with a submodule."""

    def prepare_owner(self):
        sub_up = os.path.join(self.tmp, 'sub-up.git')
        seed = os.path.join(self.tmp, 'sub-seed')
        git(self.tmp, 'init', '-q', '--bare', '-b', 'main', sub_up)
        git(self.tmp, 'init', '-q', '-b', 'main', seed)
        with open(os.path.join(seed, 'lib.txt'), 'w') as fh:
            fh.write('one\n')
        git(seed, 'add', 'lib.txt')
        git(seed, 'commit', '-q', '-m', 'sub one')
        git(seed, 'push', '-q', sub_up, 'main')
        git(self.owner, '-c', 'protocol.file.allow=always', 'submodule', 'add', '-q',
            sub_up, 'submodules/sub')
        # Fetching the submodule from its URL would now go to the network.
        git(self.owner, 'config', '-f', '.gitmodules', 'submodule.submodules/sub.url',
            'https://nightly-test.invalid/sub.git')
        git(self.owner, 'add', '.gitmodules')
        git(self.owner, 'commit', '-q', '-m', 'add sub')

    def test_create_acquire_collect_and_release_in_the_session_environment(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        env = self.session_env()
        # It is the session's environment, in which a local-path fetch from
        # origin (the mirror) works.
        self.assertIn('SWIFT_MIGRATION_NIGHT_ID', env)
        fetch = subprocess.run(['git', 'fetch', '-q', 'origin'], cwd=self.repo, env=env,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               universal_newlines=True)
        self.assertEqual(fetch.returncode, 0, fetch.stdout)
        owner_before = subprocess.run(['/bin/bash', CLONE_TOOL, 'owner-refs', '--source',
                                       self.owner], stdout=subprocess.PIPE,
                                      universal_newlines=True).stdout
        self.lane_tool('create', '--count', '2', env=env)
        # A reviewer's lane: the orchestrator's staged change applied.
        with open(os.path.join(self.repo, 'unit.txt'), 'w') as fh:
            fh.write('the unit\n')
        git(self.repo, 'add', 'unit.txt')
        lane = self.lane_tool('acquire', '--purpose', 'unit reviewer', '--holder-pid',
                              str(os.getpid()), '--apply-staged', 'unit.txt',
                              env=env).stdout.strip()
        self.assertEqual(lane, os.path.join(self.lanes, 'lane-1'))
        with open(os.path.join(lane, 'unit.txt')) as fh:
            self.assertEqual(fh.read(), 'the unit\n')
        self.assertTrue(os.path.exists(os.path.join(lane, 'submodules', 'sub', 'lib.txt')))
        self.assertIn('unit.txt', subprocess.run(
            ['git', 'diff', '--cached', '--name-only'], cwd=lane, env=env,
            stdout=subprocess.PIPE, universal_newlines=True).stdout)
        self.lane_tool('release', '1', env=env)
        # An author's lane: its change collected into the clone's index.
        git(self.repo, 'rm', '-q', '--cached', 'unit.txt')
        os.remove(os.path.join(self.repo, 'unit.txt'))
        lane = self.lane_tool('acquire', '--purpose', 'unit author', '--holder-pid',
                              str(os.getpid()), env=env).stdout.strip()
        with open(os.path.join(lane, 'new.txt'), 'w') as fh:
            fh.write('authored\n')
        subprocess.run(['git', 'add', 'new.txt'], cwd=lane, env=env, check=True)
        self.lane_tool('collect', '1', '--to-index', env=env)
        self.assertEqual(git(self.repo, 'diff', '--cached', '--name-only'), 'new.txt\n')
        self.lane_tool('release', '1', env=env)
        status = self.lane_tool('status', env=env).stdout
        self.assertIn('lane-1  free', status)
        # The registrations pass the clone's check, the clone shows only the
        # collected file, and the owner's repositories are untouched.
        check = subprocess.run(['/bin/bash', CLONE_TOOL, 'check', '--source', self.owner,
                                '--clone', self.repo], stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, universal_newlines=True)
        self.assertEqual(check.returncode, 0, check.stdout)
        self.assertEqual(git(self.repo, 'status', '--porcelain'), 'A  new.txt\n')
        owner_after = subprocess.run(['/bin/bash', CLONE_TOOL, 'owner-refs', '--source',
                                      self.owner], stdout=subprocess.PIPE,
                                     universal_newlines=True).stdout
        self.assertEqual(owner_before, owner_after)


class StaleLockRaceTest(NightlyBase):
    """Two starts racing on a stale lock must never both run a session."""

    def test_race_on_a_stale_lock(self):
        for attempt in range(30):
            shutil.rmtree(self.root, ignore_errors=True)
            for name in ('sessions', 'release', 'session_args'):
                if os.path.exists(self.stub_file(name)):
                    os.remove(self.stub_file(name))
            self.make_lock(99999999)  # no such pid
            barrier = os.path.join(self.tmp, 'barrier')
            shutil.rmtree(barrier, ignore_errors=True)
            os.mkdir(barrier)
            # Both runs judge the lock stale; the first to do so waits until
            # the other has replaced the lock and started its session.
            env = self.env(STUB_RACE_HOLD='1',
                           NIGHTLY_LOCK_TEST_BARRIER=barrier)
            procs = [subprocess.Popen(['/bin/bash', SCRIPT], env=env,
                                      cwd=self.tmp, stdout=subprocess.PIPE,
                                      stderr=subprocess.STDOUT,
                                      universal_newlines=True,
                                      start_new_session=True)
                     for _ in range(2)]
            try:
                def starts():
                    if not os.path.exists(self.stub_file('sessions')):
                        return 0
                    return self.read_stub('sessions').count('start')
                # One run replaces the lock and holds its session open
                # until released, so a second session can only come from a
                # broken lock. Then the waiting run acts on its stale
                # judgment; wait for it to give up (or for a second
                # session).
                self.assertTrue(wait_until(lambda: starts() >= 1, 120),
                                '\n'.join(p.stdout.read() for p in procs
                                           if p.poll() is not None))
                with open(os.path.join(barrier, 'go'), 'w'):
                    pass
                self.assertTrue(wait_until(
                    lambda: starts() >= 2 or any(p.poll() is not None
                                                 for p in procs), 120))
                self.assertLess(starts(), 2, 'attempt %d: two sessions'
                                % attempt)
                with open(self.stub_file('release'), 'w'):
                    pass
                outs = [p.communicate(timeout=120)[0] for p in procs]
            finally:
                # Release any held session first: the sessions run in their
                # own session (deadline_run.py), out of reach of killpg.
                with open(self.stub_file('release'), 'w'):
                    pass
                for p in procs:
                    if p.returncode is not None:
                        continue
                    try:
                        p.communicate(timeout=120)
                    except subprocess.TimeoutExpired:
                        os.killpg(p.pid, signal.SIGKILL)
                        p.communicate()
            codes = sorted(p.returncode for p in procs)
            self.assertLess(starts(), 2, 'attempt %d: two sessions' % attempt)
            self.assertIn(3, codes, 'attempt %d: %s\n%s' % (attempt, codes,
                                                           '\n'.join(outs)))
            self.assertTrue(set(codes) <= {0, 3}, '%s\n%s'
                            % (codes, '\n'.join(outs)))


class PlistTest(unittest.TestCase):
    def load(self):
        with open(PLIST, 'rb') as fh:
            return plistlib.load(fh)

    def test_plist_is_valid_and_runs_at_midnight(self):
        data = self.load()
        self.assertEqual(data['Label'],
                         'com.googlecode.iterm2.swift-migration-nightly')
        self.assertEqual(data['StartCalendarInterval'],
                         {'Hour': 0, 'Minute': 0})
        self.assertEqual(data['ProgramArguments'][-1],
                         '__REPO__/tools/swift_migration/nightly_start.sh')
        self.assertFalse(data.get('RunAtLoad', False))
        self.assertNotIn('KeepAlive', data)

    def test_path_covers_the_tools(self):
        path = self.load()['EnvironmentVariables']['PATH'].split(':')
        for directory in ('/opt/homebrew/opt/ruby/bin',
                          '/Library/Frameworks/Python.framework/Versions/3.9/bin',
                          '/opt/homebrew/bin', '/usr/local/bin', '/usr/bin',
                          '/bin', '/usr/sbin', '/sbin'):
            self.assertIn(directory, path)
        # Homebrew's Ruby before the system one, as in the owner's shell.
        self.assertLess(path.index('/opt/homebrew/opt/ruby/bin'),
                        path.index('/usr/bin'))

    def test_environment_names_the_clone_and_locale(self):
        env = self.load()['EnvironmentVariables']
        self.assertEqual(env['NIGHTLY_CLONE'], '__CLONE__')
        self.assertEqual(env['LANG'], 'en_US.UTF-8')
        self.assertEqual(env['PYTHON'], '/Library/Frameworks/Python.framework/'
                         'Versions/3.9/bin/python3')
        self.assertEqual(env['NIGHTLY_LAUNCHD_LOG'], self.load()['StandardOutPath'])
        # tmux is found on PATH (Homebrew's).
        self.assertIn('/opt/homebrew/bin', env['PATH'].split(':'))

    def test_log_does_not_need_the_repository_tmp(self):
        data = self.load()
        for key in ('StandardOutPath', 'StandardErrorPath'):
            self.assertNotIn('__REPO__', data[key])
            self.assertTrue(data[key].startswith('__HOME__/Library/Logs/'),
                            data[key])

    def test_plutil_lint(self):
        proc = subprocess.run(['/usr/bin/plutil', '-lint', PLIST],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              universal_newlines=True)
        self.assertEqual(proc.returncode, 0, proc.stdout)


if __name__ == '__main__':
    unittest.main()
