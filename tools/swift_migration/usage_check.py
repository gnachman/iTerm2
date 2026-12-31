#!/usr/bin/env python3
"""Decide whether the nightly migration run may start another agent.

Part of the Objective-C to Swift migration tooling. Python 3 standard
library only (3.9 or later, for zoneinfo).

The rule, from docs/swift-migration/workflow.md section 4:

    "They stop when the owner's weekly Claude Code usage reaches the
    fraction of the week that the night represents. The quota resets on
    Saturday at noon, so the first midnight after a reset is Sunday's"
    ... "In general the cap is the number of midnights since the last
    reset, divided by seven. If the reset time changes, the table follows
    it." ... "If usage is already at or above the night's cap at midnight,
    no work is done that night."

and docs/swift-migration/orchestration.md section 1, step 2:

    "run `claude /usage`, read the "all models" line, and compute tonight's
    cap from the reset time. If usage is at or above the cap, or the line
    does not parse, write the report (section 8) and stop."

workflow.md also says: "The orchestrator runs that command and reads the
percentage and the reset time from the "all models" line" and "if the line
is missing or does not parse, the orchestrator treats usage as unknown and
stops."

How this script applies it:

- The input is the text of `claude /usage`. Only the line
  "Current week (all models): NN% used · resets <date>" is read, which
  since 2026-12-11 may carry " · day N of 7" (N from 1 to 7) before the
  reset; that part is skipped and N is not used. Lines for
  single models (Fable, Sonnet) and the session line are ignored. When
  no such line is present, the interactive screen's three-line form is
  read instead (see --run below).
- The printed reset is the next reset. The previous reset is 168 hours
  (one week) earlier, as an absolute instant, so a daylight saving change
  in the week moves its wall-clock time and nothing else.
- The ceiling is (local midnights in [previous reset, now]) / 7. "Local
  midnight" is the first instant of a calendar day in the local zone (on a
  day whose 00:00 is skipped by a clock change, the instant the day
  begins). A midnight at exactly "now" counts, since it starts the current
  night. A midnight at exactly the previous reset counts too, so that a
  reset at midnight still gives 1/7 on its first night and 7/7 on its last.
  The count is at most 7.
- "At or above": used * 7 >= midnights * 100, computed in integers, so 57%
  on a 4/7 night (57.14%) may start and 58% may not.
- Anything that cannot be read is exit status 2, never permission: no "all
  models" line, two that disagree, no reset time, a reset that is not in
  the future or is more than a week ahead, an unknown zone, a command that
  fails or times out, and output with a line that reports an error (a line
  that begins with "error" or "fatal", or that mentions a non-zero exit
  code or status), even when an "all models" line is also present.
- The owner may set the ceiling for one run instead (2026-12-18: "You
  can start immediately and run til 98%"): when the environment variable
  SWIFT_MIGRATION_USAGE_CEILING is set and not empty, it must be a whole
  number from 1 to 100 with no leading zero, and the ceiling is that
  percent instead of the scheduled one. "At or above" is then used >=
  that number. The ceiling line names the variable and still gives the
  scheduled ceiling. A value that is set and not such a number is exit
  status 2, never ignored and never read as "no ceiling". nightly_start.sh
  sets it from NIGHTLY_USAGE_CEILING; a session never sets or changes it.
- SIGTERM, SIGINT or SIGHUP during --run kills the `claude /usage` process
  group at once, waits a bounded time for it, and exits 2.

Exit status: 0 = may start another agent; 1 = at or over the ceiling;
2 = could not determine.

Usage:
    claude /usage 2>&1 | usage_check.py
    usage_check.py --file usage.txt
    usage_check.py --run [--timeout SECONDS] [--claude PATH]
Testing and replay:
    --now 2026-11-19T01:00     the current time (local, or with an offset)
    --tz America/Los_Angeles   the local zone (default: TZ, else /etc/localtime)

--run starts `claude /usage` itself, with ANTHROPIC_API_KEY removed from its
environment as the owner's shell does, in its own session and process
group, on a pseudo-terminal of 60 rows by 120 columns with TERM set to
xterm-256color. Since 2026-12-29 the command no longer finishes when it is
not on a terminal: it fetches the usage and then scans every local session
without end, printing nothing. On a terminal it draws an interactive
screen at once, in which the "all models" figures are three screen lines:

    Current week (all models)
    ██████                  ┃                          12% used
    Resets Jan 2, 2027 at 12pm (America/Los_Angeles) · day 4 of 7

Claude Code draws this screen with one of two renderers, a fullscreen
one (on the alternate screen) and a classic one that places each word by
column; both are read. The script reads the terminal as the screen
arrives and turns it into plain lines (clean_terminal). Only output up to
the last line end (a carriage return or newline) or the end of a
synchronized frame (CSI ?2026l) is cleaned and read, so that a line cut
by a read, such as a reset time without its zone, is never taken for a
whole one; each completed piece is cleaned once, and parse_usage is tried
only when a piece mentions the figures or an error. Reading stops as soon
as parse_usage reads a usage, or the output reports an error (which
parse_usage would refuse whatever came after), or the command closes the
terminal, or at the timeout.

On the screen, the heading line must read exactly "Current week (all
models)". Within the SCREEN_BLOCK_LINES lines after it, the first line that
holds "N% used" gives the percent, and after that line the first line that
begins with "Resets" gives the reset time, whose " · day N of 7" is
skipped; a Resets line before the percent line is not used. Another
"Current week" heading ends the search, so blocks for single models, such
as "Current week (Fable)", are ignored. The one-line form above is still
read first, so text piped in or given with --file reads as before.

The script then closes its side of the terminal, kills the process group
with SIGKILL and waits at most REAP_SECONDS for it to be reaped, and goes
on without it if it lingers: killed claude processes have been seen to
stay in the exiting state for hours, and no wait after a kill is
unbounded. A command that closes the terminal and exits with a non-zero
status is an error; one that exits with status 0, or is killed, without a
readable usage gives the parse error. SIGTERM, SIGINT and SIGHUP kill the
process group at once, in the signal handler itself, and exit 2.
"""

import argparse
import datetime as dt
import fcntl
import os
import re
import select
import signal
import struct
import subprocess
import sys
import termios
import time
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

EXIT_PERMITTED = 0
EXIT_AT_CEILING = 1
EXIT_UNKNOWN = 2

WEEK = dt.timedelta(hours=168)

# The owner's ceiling for one run, a whole percent; see the docstring.
CEILING_ENV = 'SWIFT_MIGRATION_USAGE_CEILING'
CEILING_RE = re.compile(r'(?:100|[1-9][0-9]?)')

MONTHS = {name: i + 1 for i, name in enumerate(
    ['jan', 'feb', 'mar', 'apr', 'may', 'jun',
     'jul', 'aug', 'sep', 'oct', 'nov', 'dec'])}

ANSI_RE = re.compile(r'\x1b\[[0-9;?]*[A-Za-z]')

# The pseudo-terminal --run reads from: its window size, and the longest
# that a killed `claude /usage` is waited for before it is left behind.
PTY_ROWS = 60
PTY_COLUMNS = 120
REAP_SECONDS = 3.0
# More terminal output than this without a readable usage is an error,
# so that a command that keeps drawing cannot fill memory.
MAX_OUTPUT_BYTES = 4 * 1024 * 1024

# Terminal control sequences in the output of a program on a terminal: a
# CSI sequence with any parameters and any final byte, an OSC sequence
# ended by BEL or ST, and the two-byte and three-byte escapes for saving
# and restoring the cursor, keypad modes and character sets.
TERMINAL_RE = re.compile(
    r'\x1b\[(?P<params>[0-?]*)[ -/]*(?P<final>[@-~])'
    r'|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)'
    r'|\x1b(?P<cursor>[78])'
    r'|\x1b[=>]'
    r'|\x1b[()*+][0-9A-Za-z]?')
# Control characters other than newline and tab, removed after the
# sequences above are replaced.
CONTROL_RE = re.compile(r'[\x00-\x08\x0b-\x1f\x7f]')

# The interactive screen's form of the "all models" figures; see the
# docstring. The heading is compared after runs of spaces become one.
SCREEN_HEADING = 'Current week (all models)'
SCREEN_USED_RE = re.compile(r'(?<!\d)(?P<used>\d+)%\s*used\b')
SCREEN_RESETS_RE = re.compile(
    r'^Resets\s+(?P<when>.+?)(?:\s*·\s*day\s+[1-7]\s+of\s+7)?\s*$')
# How many lines after the heading the percent and reset lines are
# looked for, to keep a later block from being read as this one.
SCREEN_BLOCK_LINES = 6
# Where a piece of terminal output may be cut without cutting a screen
# line: after a newline, a carriage return, or the end of a synchronized
# frame.
LINE_END_RE = re.compile(rb'[\r\n]|\x1b\[\?2026l')
# A cleaned piece is worth a parse only when it mentions the figures or
# could hold an error line.
WORTH_PARSING_RE = re.compile(r'Current week|% *used|[Rr]esets|error|fatal|exit',
                              re.IGNORECASE)
SIGNALS = (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)

# "Current week (all models): 54% used · resets Nov 21 at 12pm (Zone)",
# or, since 2026-12-11, the same with " · day 6 of 7" before "resets"
# (RESETS_RE reads both). Claude Code writes the middle dot as U+00B7.
LINE_RE = re.compile(
    r'^\s*Current week \(all models\):\s*(?P<used>\d+)%\s*used'
    r'(?P<rest>.*)$', re.MULTILINE)
# A line that reports an error: it begins with "error" or "fatal" (any
# case), or mentions a non-zero exit code or status.
ERROR_RE = re.compile(
    r'^\s*(?:error|fatal)\b|\bexit(?:ed)?\s+(?:with\s+)?(?:code|status)\s+'
    r'(?:[1-9]\d*|-\d+)', re.IGNORECASE | re.MULTILINE)
# What follows "used": " · resets <date>", or since 2026-12-11
# " · day N of 7 · resets <date>", where N is 1 to 7. The day number is
# skipped, not used: the ceiling comes from counting local midnights since
# the reset, which this script does itself.
RESETS_RE = re.compile(
    r'^\s*(?:·\s*day\s+[1-7]\s+of\s+7\s*)?'
    r'·\s*resets\s+(?P<when>.+?)\s*$')

# "Nov 21 at 12pm", "Nov 21 at 12:30pm", "Jan 2, 2027 at 12pm",
# "Nov 21, 12pm", "Jan 2, 2027, 12pm", each optionally followed by
# " (America/Los_Angeles)". \s also matches U+202F, which ICU puts before
# AM and PM.
WHEN_RE = re.compile(
    r'^(?P<mon>[A-Za-z]{3})\s+(?P<day>\d{1,2})'
    r'(?:,\s*(?P<year>\d{4}))?'
    r'(?:\s+at\s+|,\s*)'
    r'(?P<hour>\d{1,2})(?::(?P<minute>\d{2}))?\s*(?P<ampm>[AaPp][Mm])'
    r'(?:\s*\((?P<zone>[^()]+)\))?$')


class UsageError(Exception):
    """The usage could not be determined."""


class ErrorReported(UsageError):
    """The output has a line that reports an error."""


class Interrupted(UsageError):
    """A signal arrived while `claude /usage` ran."""


class Reading:
    def __init__(self, used_percent, month, day, year, hour, minute, zone):
        self.used_percent = used_percent
        self.month = month
        self.day = day
        self.year = year
        self.hour = hour
        self.minute = minute
        self.zone = zone


def parse_usage(text):
    """Return the Reading from the "all models" line, or raise UsageError."""
    text = ANSI_RE.sub('', text)
    error = ERROR_RE.search(text)
    if error:
        line_start = text.rfind('\n', 0, error.start()) + 1
        line_end = text.find('\n', error.start())
        line = text[line_start:line_end if line_end >= 0 else None].strip()
        raise ErrorReported('the output reports an error: %r' % line)
    matches = list(LINE_RE.finditer(text))
    if matches:
        lines = {m.group(0).strip() for m in matches}
        if len(lines) > 1:
            raise UsageError('more than one different "all models" line: %s'
                             % ' | '.join(sorted(lines)))
        m = matches[0]
        used = int(m.group('used'))
        rest = RESETS_RE.match(m.group('rest'))
        if not rest:
            raise UsageError('the "all models" line has no reset time: %r'
                             % m.group(0).strip())
        when_text = rest.group('when')
    else:
        used, when_text = parse_screen(text)
    when = WHEN_RE.match(when_text)
    if not when:
        raise UsageError('cannot read the reset time %r' % when_text)
    month = MONTHS.get(when.group('mon').lower())
    if month is None:
        raise UsageError('unknown month %r' % when.group('mon'))
    hour12 = int(when.group('hour'))
    if not 1 <= hour12 <= 12:
        raise UsageError('hour %d is not a 12-hour clock hour' % hour12)
    minute = int(when.group('minute') or 0)
    if minute > 59:
        raise UsageError('minute %d is out of range' % minute)
    pm = when.group('ampm').lower() == 'pm'
    hour = (hour12 % 12) + (12 if pm else 0)
    year = int(when.group('year')) if when.group('year') else None
    zone = when.group('zone').strip() if when.group('zone') else None
    return Reading(used, month, int(when.group('day')), year, hour, minute,
                   zone)


def parse_screen(text):
    """The percent and the reset text from the interactive screen's form.

    Every "Current week (all models)" heading must be followed by both a
    percent line and a reset line, and when the screen was drawn more than
    once every copy must agree. Raises UsageError otherwise."""
    lines = [' '.join(line.split()) for line in text.split('\n')]
    readings = set()
    for index, line in enumerate(lines):
        if line != SCREEN_HEADING:
            continue
        used = None
        when_text = None
        for following in lines[index + 1:index + 1 + SCREEN_BLOCK_LINES]:
            if following.startswith('Current week'):
                break
            if used is None:
                found = SCREEN_USED_RE.search(following)
                if found:
                    used = int(found.group('used'))
                    continue
            resets = SCREEN_RESETS_RE.match(following)
            if used is not None and resets:
                when_text = resets.group('when')
                break
        if used is None or when_text is None:
            raise UsageError('the "%s" block has no %s'
                             % (SCREEN_HEADING,
                                'percent' if used is None else 'reset time'))
        readings.add((used, when_text))
    if not readings:
        raise UsageError('no "Current week (all models)" line in the output')
    if len(readings) > 1:
        raise UsageError('more than one different "all models" block: %s'
                         % ' | '.join('%d%% used, resets %s' % r
                                      for r in sorted(readings)))
    return readings.pop()


def load_zone(name):
    try:
        return ZoneInfo(name)
    except (ZoneInfoNotFoundError, ValueError) as e:
        raise UsageError('unknown time zone %r (%s)' % (name, e))


def local_zone_name():
    tz = os.environ.get('TZ')
    if tz:
        return tz.lstrip(':')
    try:
        target = os.path.realpath('/etc/localtime')
    except OSError:
        target = ''
    marker = 'zoneinfo/'
    if marker in target:
        return target.split(marker, 1)[1]
    raise UsageError('cannot find the local time zone; pass --tz')


def resolve_reset(reading, now, reset_zone):
    """The next reset as an aware datetime, choosing the year if absent."""
    years = [reading.year] if reading.year else [now.year - 1, now.year,
                                                 now.year + 1]
    candidates = []
    for year in years:
        try:
            naive = dt.datetime(year, reading.month, reading.day,
                                reading.hour, reading.minute)
        except ValueError as e:
            raise UsageError('impossible reset date: %s' % e)
        candidates.append(naive.replace(tzinfo=reset_zone))
    if reading.year:
        return candidates[0]
    # The printed reset is the next one, so it is the candidate nearest to
    # now. Whether it is acceptable is checked by the caller.
    return min(candidates, key=lambda c: abs(
        (c.astimezone(dt.timezone.utc) - now).total_seconds()))


def day_start(date, zone):
    """The first instant of a local calendar day.

    For a day whose 00:00 is skipped by a clock change, zoneinfo resolves
    the missing 00:00 with the offset in force before the change, which is
    the instant of the change: the day's real start."""
    return dt.datetime(date.year, date.month, date.day,
                       tzinfo=zone).astimezone(dt.timezone.utc)


def count_midnights(previous_reset, now, local):
    """Local midnights m with previous_reset <= m <= now, at most 7.

    previous_reset and now are in UTC."""
    first = previous_reset.astimezone(local).date()
    last = now.astimezone(local).date()
    count = 0
    date = first
    while date <= last:
        start = day_start(date, local)
        if previous_reset <= start <= now:
            count += 1
        date += dt.timedelta(days=1)
    return min(count, 7)


def ceiling_override(environ):
    """The owner's ceiling for this run as a whole percent, or None.

    None when SWIFT_MIGRATION_USAGE_CEILING is unset or empty. Any other
    value that is not a whole number from 1 to 100 raises UsageError, so
    that a mistyped ceiling stops the run instead of being ignored."""
    value = environ.get(CEILING_ENV, '')
    if value == '':
        return None
    if not CEILING_RE.fullmatch(value):
        raise UsageError('%s=%r is not a whole number from 1 to 100 (empty '
                         'or unset means the schedule\'s ceiling)'
                         % (CEILING_ENV, value))
    return int(value)


class Verdict:
    def __init__(self, used, midnights, previous_reset, next_reset, notes,
                 override=None):
        self.used = used
        self.midnights = midnights
        self.previous_reset = previous_reset
        self.next_reset = next_reset
        self.notes = notes
        # The owner's ceiling for this run in whole percent, or None for
        # the scheduled ceiling.
        self.override = override

    @property
    def scheduled_percent(self):
        return self.midnights * 100.0 / 7

    @property
    def ceiling_percent(self):
        if self.override is not None:
            return float(self.override)
        return self.scheduled_percent

    @property
    def permitted(self):
        if self.override is not None:
            return self.used < self.override
        return self.used * 7 < self.midnights * 100


def evaluate(text, now, local, override=None):
    reading = parse_usage(text)
    notes = []
    if reading.zone:
        reset_zone = load_zone(reading.zone)
    else:
        reset_zone = local
        notes.append('the reset time has no zone; read it in %s' % local.key)
    # Aware datetimes that share a tzinfo add, subtract and compare by wall
    # clock in Python, which is wrong across a clock change. Everything is
    # done in UTC and converted only for display.
    now = now.astimezone(dt.timezone.utc)
    next_reset = resolve_reset(reading, now, reset_zone).astimezone(
        dt.timezone.utc)
    if next_reset <= now:
        raise UsageError('the reset time %s is not after now (%s); the output '
                         'describes a week that has ended'
                         % (fmt(next_reset, local), fmt(now, local)))
    if next_reset - now > WEEK:
        raise UsageError('the reset time %s is more than a week after now '
                         '(%s)' % (fmt(next_reset, local), fmt(now, local)))
    previous_reset = next_reset - WEEK
    midnights = count_midnights(previous_reset, now, local)
    return Verdict(reading.used_percent, midnights, previous_reset,
                   next_reset, notes, override)


def fmt(when, zone):
    return when.astimezone(zone).strftime('%Y-%m-%d %H:%M %Z')


def parse_now(value, local):
    if value is None:
        return dt.datetime.now(dt.timezone.utc)
    try:
        parsed = dt.datetime.fromisoformat(value)
    except ValueError:
        raise UsageError('cannot read --now %r; use YYYY-MM-DDTHH:MM' % value)
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=local)
    return parsed


def clean_terminal(data):
    """Plain text with one line per screen line from terminal output.

    Moving the cursor to the right, or to a column, becomes a space, so
    that words a program places by column stay apart; colours and erasing
    to the end of a line are removed; every other cursor movement, every
    OSC sequence and every carriage return becomes a line break, so that
    text on different screen lines is never joined."""
    text = data.decode('utf-8', errors='replace')

    def replace(match):
        final = match.group('final')
        if final is not None:
            if final in 'mK':
                return ''
            if final in 'CG':
                return ' '
            return '\n'
        if match.group('cursor') is not None:
            return '\n'
        if match.group(0)[1] in '=>()*+':
            return ''
        return '\n'

    text = TERMINAL_RE.sub(replace, text)
    text = text.replace('\r\n', '\n').replace('\r', '\n')
    return CONTROL_RE.sub('', text)


def kill_group(proc):
    """Send SIGKILL to the process group of proc, if it still exists."""
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


def kill_and_reap(proc):
    """SIGKILL the process group and wait for it at most REAP_SECONDS.

    A killed claude can stay in the exiting state for hours, so the wait
    is bounded and the script goes on without the process if it lingers.
    Returns the exit status, or None if the process was not reaped."""
    kill_group(proc)
    try:
        return proc.wait(timeout=REAP_SECONDS)
    except subprocess.TimeoutExpired:
        return None


def run_claude(claude, timeout):
    """The cleaned screen text of `claude /usage` run on a pseudo-terminal."""
    env = dict(os.environ)
    env.pop('ANTHROPIC_API_KEY', None)
    env['TERM'] = 'xterm-256color'
    env['LINES'] = str(PTY_ROWS)
    env['COLUMNS'] = str(PTY_COLUMNS)
    master, slave = os.openpty()
    try:
        fcntl.ioctl(slave, termios.TIOCSWINSZ,
                    struct.pack('HHHH', PTY_ROWS, PTY_COLUMNS, 0, 0))
        try:
            proc = subprocess.Popen([claude, '/usage'], stdin=slave,
                                    stdout=slave, stderr=slave, env=env,
                                    start_new_session=True)
        except OSError as e:
            raise UsageError('cannot run %s: %s' % (claude, e))
    except BaseException:
        os.close(master)
        raise
    finally:
        os.close(slave)

    signals = []

    def message():
        return ('received signal %d while `%s /usage` ran; killed it'
                % (signals[0], claude))

    def stop(signum, frame):
        # The group is killed here, before anything else runs, so that no
        # later code can keep the child alive by catching the exception.
        kill_group(proc)
        signals.append(signum)
        raise Interrupted(message())

    def note(signum, frame):
        kill_group(proc)
        signals.append(signum)

    previous = {sig: signal.signal(sig, stop) for sig in SIGNALS}
    try:
        text, closed = _read_screen(master, claude, timeout)
    finally:
        # While cleaning up, a signal only kills the group and is noted;
        # it is reported once the cleanup is done. The terminal is closed
        # before the wait, since a killed child with unread output to
        # write is reaped sooner when nothing holds the terminal open.
        for sig in SIGNALS:
            signal.signal(sig, note)
        os.close(master)
        status = proc.returncode
        if status is None:
            status = kill_and_reap(proc)
        for sig, handler in previous.items():
            signal.signal(sig, handler)
    if signals:
        raise Interrupted(message())
    if closed and status is not None and status > 0:
        tail = text.strip().splitlines()[-3:]
        raise UsageError('`%s /usage` failed with exit status %d: %s'
                         % (claude, status, ' / '.join(tail)))
    return text


def _read_screen(master, claude, timeout):
    """Read the terminal until it holds a usage or an error, the command
    closes it, or the timeout passes.

    Returns the cleaned text and whether the command closed the terminal.
    Raises UsageError at the timeout or when the output grows too large."""
    pending = b''
    pieces = []
    total = 0
    problem = 'it printed nothing'
    deadline = time.monotonic() + timeout
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise UsageError('`%s /usage` timed out after %s seconds without '
                             'a readable usage (%s)'
                             % (claude, timeout, problem))
        ready, _, _ = select.select([master], [], [], remaining)
        if not ready:
            continue
        try:
            chunk = os.read(master, 65536)
        except OSError:
            # macOS reports the end of a pseudo-terminal whose program has
            # closed it as an error rather than as an empty read.
            chunk = b''
        if not chunk:
            pieces.append(clean_terminal(pending))
            return ''.join(pieces), True
        total += len(chunk)
        if total > MAX_OUTPUT_BYTES:
            raise UsageError('`%s /usage` wrote more than %d bytes without a '
                             'readable usage (%s)'
                             % (claude, MAX_OUTPUT_BYTES, problem))
        pending += chunk
        ends = list(LINE_END_RE.finditer(pending))
        if not ends:
            continue
        cut = ends[-1].end()
        piece = clean_terminal(pending[:cut])
        pending = pending[cut:]
        pieces.append(piece)
        if not WORTH_PARSING_RE.search(piece):
            continue
        text = ''.join(pieces)
        try:
            parse_usage(text)
        except ErrorReported:
            return text, False
        except Interrupted:
            raise
        except UsageError as e:
            problem = str(e)
            continue
        return text, False


def main(argv=None):
    parser = argparse.ArgumentParser(
        description='Compare weekly Claude Code usage with tonight\'s ceiling.')
    source = parser.add_mutually_exclusive_group()
    source.add_argument('--file', help='read the /usage text from this file')
    source.add_argument('--run', action='store_true',
                        help='run `claude /usage` and read its output')
    parser.add_argument('--claude', default=os.environ.get('CLAUDE_BIN',
                                                           'claude'),
                        help='the claude executable for --run')
    parser.add_argument('--timeout', type=float, default=120,
                        help='seconds to wait for --run (default 120)')
    parser.add_argument('--now', help='the current time, for tests')
    parser.add_argument('--tz', help='the local time zone')
    args = parser.parse_args(argv)

    try:
        # Read first, so that a bad value stops the check before the
        # possibly slow `claude /usage`.
        override = ceiling_override(os.environ)
        local = load_zone(args.tz or local_zone_name())
        now = parse_now(args.now, local)
        if args.run:
            text = run_claude(args.claude, args.timeout)
        elif args.file:
            try:
                with open(args.file, encoding='utf-8',
                          errors='replace') as fh:
                    text = fh.read()
            except OSError as e:
                raise UsageError('cannot read %s: %s' % (args.file, e))
        else:
            text = sys.stdin.read()
        verdict = evaluate(text, now, local, override)
    except UsageError as e:
        print('used: unknown')
        print('ceiling: unknown')
        print('reason: %s' % e)
        print('verdict: could not determine (exit %d)' % EXIT_UNKNOWN)
        return EXIT_UNKNOWN

    print('used: %d%%' % verdict.used)
    schedule = ('%d of 7 local midnights since the reset at %s; next reset %s'
                % (verdict.midnights, fmt(verdict.previous_reset, local),
                   fmt(verdict.next_reset, local)))
    if verdict.override is None:
        print('ceiling: %.1f%% (%s)' % (verdict.ceiling_percent, schedule))
    else:
        print("ceiling: %.1f%% (the owner's instruction for this run, %s; the "
              'schedule would give %.1f%%: %s)'
              % (verdict.ceiling_percent, CEILING_ENV,
                 verdict.scheduled_percent, schedule))
    for note in verdict.notes:
        print('note: %s' % note)
    if verdict.permitted:
        print('verdict: may start another agent (exit %d)' % EXIT_PERMITTED)
        return EXIT_PERMITTED
    print('verdict: at or over the ceiling (exit %d)' % EXIT_AT_CEILING)
    return EXIT_AT_CEILING


if __name__ == '__main__':
    sys.exit(main())
