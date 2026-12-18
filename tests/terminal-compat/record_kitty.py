#!/usr/bin/env python3
"""Record kitty's screen for every terminal compatibility case.

Usage:
    tests/terminal-compat/record_kitty.py [--kitty PATH] [CASE ...]

With no CASE, every case in ModernTests/Resources/TerminalCompat/cases is
recorded. A CASE is a case name (the file name without .case) or a path to a
.case file. For each case the script writes
ModernTests/Resources/TerminalCompat/kitty/<name>.kitty, the golden file that
TerminalCompatTests compares iTerm2 against.

How kitty is run: one private kitty instance is started for the whole run,
hidden and in the background (open -g -j -n with --start-as=hidden on macOS),
with --config NONE, explicit -o settings, and a remote control socket in a
fresh temporary directory. Each case runs in a new kitty window of that
instance, executing this same script in its --run-case mode. That mode waits
until the window has the case's size, sends RIS, the case's bytes, and a
Primary Device Attributes request, and reports completion through a file once
kitty's reply arrives. Because kitty answers the request only after it has
parsed every byte before it, the screen is final at that point; nothing waits
for a fixed time. The screen is then read with kitty @ get-text, the window is
closed, and at the end the instance is told to quit through its own socket.
Only that instance's process is ever signalled, and only if it fails to quit.

Normalization of kitty's get-text output, so that goldens are plain grids:
- Rows are split at kitty's line-end markers (--add-wrap-markers), so a soft
  wrapped line becomes two rows, each marked "wrapped" when it continues on
  the next row.
- Every row is padded with spaces to the screen's width. kitty trims trailing
  blank cells, so a blank cell and a space look the same in a golden; the
  iTerm2 side renders both as a space too.
- kitty stores a tab that moved over blank cells as one tab character. Each
  tab character is expanded to spaces up to the next default tab stop (every
  8 columns, and at most the last column), so cases must not change tab stops.
- The cursor comes from --add-cursor, as 1-based row and column. A column one
  past the width means that a wrap is pending, which is also how iTerm2 holds
  its cursor in that state.

Standard library only.
"""

import argparse
import fcntl
import hashlib
import json
import os
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import tty

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
COMPAT_DIR = os.path.join(REPO, "ModernTests", "Resources", "TerminalCompat")
CASES_DIR = os.path.join(COMPAT_DIR, "cases")
GOLDEN_DIR = os.path.join(COMPAT_DIR, "kitty")

DEFAULT_WIDTH = 20
DEFAULT_HEIGHT = 6

# How long to wait for each step before giving up. These are deadlines for
# conditions that are checked repeatedly, not fixed delays.
STARTUP_DEADLINE = 30.0
CASE_DEADLINE = 60.0
QUIT_DEADLINE = 15.0


class CompatError(Exception):
    pass


# ---------------------------------------------------------------------------
# Case files. TerminalCompatTests.swift parses the same format; keep the two
# in step.
# ---------------------------------------------------------------------------

def decode_escaped(text, where):
    """Decodes the escaped form used in send: and repeat lines into bytes.

    Literal text must be printable ASCII, because wide and combining characters
    are rendered differently by the two sides of the comparison.
    """
    out = bytearray()
    i = 0
    simple = {"e": 0x1B, "r": 0x0D, "n": 0x0A, "t": 0x09, "b": 0x08, "a": 0x07, "\\": 0x5C}
    while i < len(text):
        c = text[i]
        if c != "\\":
            if not (0x20 <= ord(c) <= 0x7E):
                raise CompatError(f"{where}: only printable ASCII may appear as text; write other bytes with \\xNN")
            out.append(ord(c))
            i += 1
            continue
        if i + 1 >= len(text):
            raise CompatError(f"{where}: a backslash ends the line")
        e = text[i + 1]
        if e in simple:
            out.append(simple[e])
            i += 2
        elif e == "x":
            digits = text[i + 2:i + 4]
            if not re.fullmatch(r"[0-9A-Fa-f]{2}", digits):
                raise CompatError(f"{where}: \\x needs two hex digits")
            out.append(int(digits, 16))
            i += 4
        else:
            raise CompatError(f"{where}: unknown escape \\{e}")
    return bytes(out)


class Case:
    def __init__(self, name, path):
        self.name = name
        self.path = path
        self.description = None
        self.width = DEFAULT_WIDTH
        self.height = DEFAULT_HEIGHT
        self.data = b""

    def hash(self):
        """SHA-256 of "WxH", a line feed, and the case's bytes, as TerminalCompatTests computes it."""
        return hashlib.sha256(f"{self.width}x{self.height}\n".encode("ascii") + self.data).hexdigest()


def parse_case(path):
    name = os.path.splitext(os.path.basename(path))[0]
    case = Case(name, path)
    # newline="" keeps carriage returns, so that they can be rejected here
    # exactly as the Swift parser rejects them.
    with open(path, "r", encoding="utf-8", newline="") as f:
        text = f.read()
    if text.startswith("\ufeff"):
        raise CompatError(f"{path}: the file starts with a byte order mark")
    if "\r" in text:
        raise CompatError(f"{path}: the file contains a carriage return; use \\r in a send line instead")
    lines = text.split("\n")
    chunks = []
    for number, line in enumerate(lines, start=1):
        where = f"{path}:{number}"
        if line.strip(" \t") == "" or line.lstrip(" \t").startswith("#"):
            continue
        key, sep, value = line.partition(":")
        if not sep:
            raise CompatError(f"{where}: expected key: value")
        key = key.strip(" \t")
        # Exactly one space follows the colon; everything after it is the value.
        if value.startswith(" "):
            value = value[1:]
        if key == "description":
            case.description = value.strip(" \t")
        elif key == "size":
            m = re.fullmatch(r"[ \t]*([0-9]+)x([0-9]+)[ \t]*", value)
            if not m or int(m.group(1)) == 0 or int(m.group(2)) == 0:
                raise CompatError(f"{where}: size must be COLUMNSxROWS, both positive")
            case.width, case.height = int(m.group(1)), int(m.group(2))
        elif key == "send":
            chunks.append(decode_escaped(value, where))
        elif key.startswith("repeat "):
            count = key[len("repeat "):].strip(" \t")
            if not re.fullmatch(r"[0-9]+", count):
                raise CompatError(f"{where}: repeat needs a count, as in repeat 3: text")
            chunks.append(decode_escaped(value, where) * int(count))
        else:
            raise CompatError(f"{where}: unknown key {key!r}")
    if not case.description:
        raise CompatError(f"{path}: missing description")
    case.data = b"".join(chunks)
    return case


def all_case_paths():
    return sorted(os.path.join(CASES_DIR, n) for n in os.listdir(CASES_DIR) if n.endswith(".case"))


# ---------------------------------------------------------------------------
# Inside a kitty window: --run-case.
# ---------------------------------------------------------------------------

def run_case_in_window(data_path, done_path, width, height):
    """Runs in a kitty window. Writes "ok" or "error: ..." to done_path."""
    def finish(message):
        tmp = done_path + ".tmp"
        with open(tmp, "w") as f:
            f.write(message + "\n")
        os.rename(tmp, done_path)

    try:
        with open(data_path, "rb") as f:
            data = f.read()
        fd = os.open("/dev/tty", os.O_RDWR)
        # Raw mode: no echo of kitty's reply, and no output processing, so a
        # line feed in the case is sent as a line feed and not as CR LF.
        tty.setraw(fd)

        wake_r, wake_w = os.pipe()
        signal.signal(signal.SIGWINCH, lambda *_: os.write(wake_w, b"."))
        deadline = time.monotonic() + CASE_DEADLINE
        while True:
            rows, cols, _, _ = struct.unpack("HHHH", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))
            if (cols, rows) == (width, height):
                break
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                finish(f"error: the window is {cols}x{rows}, not {width}x{height}")
                return
            # Wait for SIGWINCH, checking the size again at least twice a second.
            r, _, _ = select.select([wake_r], [], [], min(0.5, remaining))
            if r:
                os.read(wake_r, 100)

        payload = b"\x1bc" + data + b"\x1b[c"
        view = memoryview(payload)
        while view:
            n = os.write(fd, view)
            view = view[n:]

        reply = b""
        while not re.search(rb"\x1b\[\?[0-9;]*c", reply):
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                finish(f"error: no reply to the device attributes request; got {reply!r}")
                return
            r, _, _ = select.select([fd], [], [], remaining)
            if r:
                reply += os.read(fd, 1024)
        finish("ok")
        # Keep the window open until the recorder has read the screen and closes it.
        while True:
            if not os.read(fd, 1024):
                break
    except Exception as e:  # Report anything to the recorder instead of dying silently.
        finish(f"error: {e!r}")


def idle_in_window(pid_path):
    """The first window of the instance: reports kitty's pid and waits."""
    tmp = pid_path + ".tmp"
    with open(tmp, "w") as f:
        f.write(os.environ.get("KITTY_PID", "") + "\n")
    os.rename(tmp, pid_path)
    signal.pause()


# ---------------------------------------------------------------------------
# The recorder.
# ---------------------------------------------------------------------------

def find_kitty(explicit):
    candidates = [explicit] if explicit else [
        shutil.which("kitty"),
        "/opt/homebrew/bin/kitty",
        "/Applications/kitty.app/Contents/MacOS/kitty",
    ]
    for c in candidates:
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    raise CompatError("kitty was not found. Install it (brew install --cask kitty) or pass --kitty PATH.")


def find_kitty_app(kitty):
    """Returns the kitty.app bundle to start with open(1), or None to start the binary."""
    real = os.path.realpath(kitty)
    m = re.match(r"(.*?/kitty\.app)/", real)
    if m:
        return m.group(1)
    if os.path.isdir("/Applications/kitty.app"):
        return "/Applications/kitty.app"
    return None


def wait_for(predicate, deadline_seconds, what):
    deadline = time.monotonic() + deadline_seconds
    interval = 0.02
    while True:
        result = predicate()
        if result:
            return result
        if time.monotonic() >= deadline:
            raise CompatError(f"timed out waiting for {what}")
        time.sleep(interval)
        interval = min(interval * 2, 0.25)


class KittyInstance:
    def __init__(self, kitty, workdir):
        self.kitty = kitty
        self.workdir = workdir
        self.address = "unix:" + os.path.join(workdir, "s")
        self.pid = None
        # The kitty process when it was started directly rather than through
        # open(1); polling it reaps it once it exits.
        self.process = None
        self.width = DEFAULT_WIDTH
        self.height = DEFAULT_HEIGHT

    def remote(self, *args, check=True):
        cmd = [self.kitty, "@", "--to", self.address] + list(args)
        # Read bytes and decode them here: text mode would turn the carriage
        # returns that mark line ends in get-text's output into line feeds.
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=CASE_DEADLINE)
        if check and p.returncode != 0:
            stderr = p.stderr.decode("utf-8", "replace").strip()
            raise CompatError(f"kitty remote control failed: {' '.join(args)}: {stderr}")
        return p.stdout.decode("utf-8")

    def start(self):
        pid_path = os.path.join(self.workdir, "pid")
        kitty_args = [
            "--config", "NONE",
            "-o", "allow_remote_control=yes",
            "-o", f"initial_window_width={self.width}c",
            "-o", f"initial_window_height={self.height}c",
            "-o", "remember_window_size=no",
            "-o", "confirm_os_window_close=0",
            "-o", "enabled_layouts=stack",
            "-o", "tab_bar_min_tabs=2",
            "-o", "window_padding_width=0",
            "-o", "scrollback_lines=1000",
            "-o", "enable_audio_bell=no",
            "-o", "macos_quit_when_last_window_closed=yes",
            "-o", "shell_integration=disabled",
            "-o", "update_check_interval=0",
            "--start-as=hidden",
            "--listen-on", self.address,
            sys.executable, os.path.abspath(__file__), "--idle", pid_path,
        ]
        app = find_kitty_app(self.kitty) if sys.platform == "darwin" else None
        if app:
            # -g: do not bring kitty to the front. -j: launch hidden. -n: a new
            # instance, never the owner's running kitty.
            subprocess.run(["open", "-g", "-j", "-n", "-a", app, "--args"] + kitty_args, check=True)
        else:
            self.process = subprocess.Popen([self.kitty] + kitty_args, start_new_session=True,
                                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

        def read_pid():
            try:
                with open(pid_path) as f:
                    text = f.read().strip()
            except FileNotFoundError:
                return None
            return int(text) if text.isdigit() else -1

        pid = wait_for(read_pid, STARTUP_DEADLINE, "kitty to start")
        if pid <= 0:
            raise CompatError("kitty started but did not report its pid")
        self.pid = pid

    def window_sizes(self):
        """Returns the (columns, lines) of every window in the instance."""
        listing = json.loads(self.remote("ls"))
        return {(w["columns"], w["lines"])
                for os_window in listing for tab in os_window["tabs"] for w in tab["windows"]}

    def resize(self, width, height):
        # The instance's window was once seen at kitty's default size in the
        # middle of a run, so the size is checked before every case rather
        # than remembered.
        if self.window_sizes() == {(width, height)}:
            return
        self.remote("resize-os-window", "--unit", "cells", "--width", str(width), "--height", str(height))
        self.width, self.height = width, height

    def run(self, case, index):
        self.resize(case.width, case.height)
        data_path = os.path.join(self.workdir, f"case{index}.bin")
        done_path = os.path.join(self.workdir, f"case{index}.done")
        with open(data_path, "wb") as f:
            f.write(case.data)
        window_id = self.remote(
            "launch", "--type=window", "--keep-focus",
            sys.executable, os.path.abspath(__file__), "--run-case",
            data_path, done_path, str(case.width), str(case.height)).strip()
        if not window_id.isdigit():
            raise CompatError(f"kitty did not report a window id: {window_id!r}")
        try:
            wait_for(lambda: os.path.exists(done_path), CASE_DEADLINE, f"case {case.name}")
            with open(done_path) as f:
                status = f.read().strip()
            if status != "ok":
                raise CompatError(f"case {case.name}: {status}")
            text = self.remote("get-text", "--match", f"id:{window_id}", "--extent=screen",
                               "--add-cursor", "--add-wrap-markers")
        finally:
            self.remote("close-window", "--match", f"id:{window_id}", check=False)
        return text

    def version(self):
        p = subprocess.run([self.kitty, "--version"], stdout=subprocess.PIPE, text=True, check=True)
        # "kitty 0.48.2 created by Kovid Goyal" becomes "kitty 0.48.2".
        return " ".join(p.stdout.split()[:2])

    def stop(self):
        """Quits this instance through its own socket, then makes sure it is gone.

        Never raises, so that the caller's cleanup always runs.
        """
        # Ask to quit even when the pid was never learned: the instance may be
        # running and listening although its first window failed to report.
        try:
            self.remote("action", "quit", check=False)
        except (subprocess.TimeoutExpired, OSError, CompatError, UnicodeDecodeError) as e:
            print(f"warning: could not ask kitty to quit: {e}", file=sys.stderr)
        pid = self.process.pid if self.process else self.pid
        if pid is None:
            return

        def gone():
            if self.process:
                # poll() reaps the child once it exits, so no zombie is left
                # for os.kill to find.
                return self.process.poll() is not None
            try:
                os.kill(pid, 0)
                return False
            except ProcessLookupError:
                return True
            except PermissionError:
                # The pid now belongs to a process of another user, so ours is gone.
                return True
        try:
            wait_for(gone, QUIT_DEADLINE, "kitty to quit")
        except CompatError:
            # Only the instance this script started, by its own pid.
            try:
                os.kill(pid, signal.SIGTERM)
                print(f"warning: kitty (pid {pid}) did not quit; sent it SIGTERM", file=sys.stderr)
            except OSError as e:
                print(f"warning: kitty (pid {pid}) did not quit and could not be signalled: {e}", file=sys.stderr)


def expand_tabs(row, width):
    out = ""
    for ch in row:
        if ch == "\t":
            stop = min((len(out) // 8 + 1) * 8, width - 1)
            out += " " * max(stop - len(out), 0)
        else:
            out += ch
    return out


def normalize(text, case):
    """Turns kitty's get-text output into the golden's body lines."""
    starts = [m.start() for m in re.finditer(r"\x1b\[\?25[hl]", text)]
    if not starts:
        raise CompatError(f"case {case.name}: get-text gave no cursor: {text!r}")
    body, tail = text[:starts[-1]], text[starts[-1]:]
    m = re.search(r"\x1b\[(\d+);(\d+)H", tail)
    if not m:
        raise CompatError(f"case {case.name}: no cursor position in {tail!r}")
    cursor_row, cursor_col = int(m.group(1)), int(m.group(2))

    pieces = body.split("\r")
    if pieces[-1] != "":
        raise CompatError(f"case {case.name}: unexpected text after the last row: {pieces[-1]!r}")
    pieces = pieces[:-1]
    rows = []
    wrapped = []
    for i, piece in enumerate(pieces):
        if i > 0:
            if piece.startswith("\n"):
                piece = piece[1:]
                wrapped.append(False)
            else:
                wrapped.append(True)
        rows.append(piece)
    wrapped.append(False)
    if len(rows) != case.height:
        raise CompatError(f"case {case.name}: got {len(rows)} rows, expected {case.height}: {body!r}")
    lines = [f"size {case.width}x{case.height}"]
    for row, w in zip(rows, wrapped):
        row = expand_tabs(row, case.width)
        if len(row) > case.width:
            raise CompatError(f"case {case.name}: row wider than the screen: {row!r}")
        lines.append("|" + row.ljust(case.width) + "|" + (" wrapped" if w else ""))
    lines.append(f"cursor row {cursor_row} col {cursor_col}")
    return lines


def record(args):
    if not os.path.isdir(CASES_DIR):
        raise CompatError(f"no cases directory at {CASES_DIR}")
    paths = []
    for c in args.cases or []:
        p = c if c.endswith(".case") else os.path.join(CASES_DIR, c + ".case")
        if not os.path.isfile(p):
            raise CompatError(f"no such case: {c}")
        paths.append(p)
    if not paths:
        paths = all_case_paths()
    cases = [parse_case(p) for p in paths]
    # Group by size so the window is resized as rarely as possible.
    cases.sort(key=lambda c: ((c.width, c.height) != (DEFAULT_WIDTH, DEFAULT_HEIGHT), c.width, c.height, c.name))

    kitty = find_kitty(args.kitty)
    os.makedirs(GOLDEN_DIR, exist_ok=True)
    workdir = tempfile.mkdtemp(prefix="kcompat")
    instance = KittyInstance(kitty, workdir)
    try:
        version = instance.version()
        instance.start()
        listing = json.loads(instance.remote("ls"))
        if not listing:
            raise CompatError("kitty remote control answered but lists no windows")
        for index, case in enumerate(cases):
            text = instance.run(case, index)
            lines = normalize(text, case)
            golden = os.path.join(GOLDEN_DIR, case.name + ".kitty")
            with open(golden, "w", encoding="utf-8") as f:
                f.write(f"# {version}\n")
                f.write(f"# Recorded by tests/terminal-compat/record_kitty.py from cases/{case.name}.case. Do not edit by hand.\n")
                # TerminalCompatTests recomputes this to catch a case edited
                # without being rerecorded.
                f.write(f"# case-sha256: {case.hash()}\n")
                f.write(f"# {case.description}\n")
                for line in lines:
                    f.write(line + "\n")
            print(f"{case.name}: {lines[-1]}")
    finally:
        instance.stop()
        shutil.rmtree(workdir, ignore_errors=True)


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == "--run-case":
        data_path, done_path, width, height = sys.argv[2:6]
        run_case_in_window(data_path, done_path, int(width), int(height))
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--idle":
        idle_in_window(sys.argv[2])
        return 0
    parser = argparse.ArgumentParser(description="Record kitty goldens for the terminal compatibility cases.")
    parser.add_argument("--kitty", help="path to the kitty executable")
    parser.add_argument("cases", nargs="*", help="case names or .case paths (default: all)")
    args = parser.parse_args()
    try:
        record(args)
    except CompatError as e:
        print(f"record_kitty.py: {e}", file=sys.stderr)
        return 1
    except subprocess.TimeoutExpired as e:
        print(f"record_kitty.py: kitty did not answer: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
