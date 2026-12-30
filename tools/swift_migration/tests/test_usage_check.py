"""Tests for tools/swift_migration/usage_check.py, the nightly usage check.

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_usage_check.py'

fixtures/usage_check/real_2026-11-20.txt is the verbatim output of
`claude /usage 2>&1` on the build machine on 2026-11-20 (Claude Code
2.1.329), and fixtures/usage_check/real_2026-12-11.txt is the same on
2026-12-11, when the "all models" line had gained " · day N of 7" before
the reset time. real_2026-12-29_fullscreen.bin and
real_2026-12-29_classic.bin are the raw bytes that `claude /usage` (Claude
Code 2.1.337) wrote to a 60 by 120 pseudo-terminal on 2026-12-29 up to the
moment the usage check would have read the figures, once with the
fullscreen renderer and once with the classic one. In both captures the
personal details (the home directory and checkout path, the host name in
the window title, and the plan name) were replaced with neutral stand-ins;
every escape sequence and the usage figures are as captured. Every other
input is written in the test, in the shapes that Claude Code's own
formatter produces: "<title>: <N>% used" followed by
" · resets <date>" when a reset time is known, where the date is
"Mon D at H[:MM]am|pm", with ", YYYY" after the day when the reset falls
in another year than the current one, and " (<IANA zone>)" at the end.

Every "now" is injected with --now, and every expected ceiling is worked
out by hand in the comment next to it. The ceiling is the number of local
midnights in [previous reset, now], divided by 7, where the previous reset
is the printed reset minus 168 hours.

Reference week, unless a test says otherwise: the reset is Saturday
2026-11-21 at 12pm in America/Los_Angeles, so the previous reset was
Saturday 2026-11-14 at 12pm. Nov 15 2026 is a Sunday.
"""

import io
import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL_DIR = os.path.dirname(HERE)
TOOL = os.path.join(TOOL_DIR, 'usage_check.py')
FIXTURES = os.path.join(HERE, 'fixtures', 'usage_check')
if TOOL_DIR not in sys.path:
    sys.path.insert(0, TOOL_DIR)
sys.dont_write_bytecode = True

import usage_check as uc  # noqa: E402

LA = 'America/Los_Angeles'

# A nightly session exports the owner's ceiling for the run to everything it
# starts, these tests included. Every test runs without it unless it sets it.
_ENV_PATCH = mock.patch.dict(os.environ)


def setUpModule():
    _ENV_PATCH.start()
    os.environ.pop(uc.CEILING_ENV, None)


def tearDownModule():
    _ENV_PATCH.stop()


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


def wait_for(predicate, bound=60.0):
    end = time.monotonic() + bound
    while time.monotonic() < end:
        if predicate():
            return True
        time.sleep(0.05)
    return predicate()


def week_line(used, reset):
    return 'Current week (all models): %s%% used · resets %s\n' % (used, reset)


def week_line_with_day(used, day, reset):
    return ('Current week (all models): %s%% used · day %s of 7 · resets %s\n'
            % (used, day, reset))


def run_main(args, stdin_text=None):
    out = io.StringIO()
    err = io.StringIO()
    old_stdin = sys.stdin
    if stdin_text is not None:
        sys.stdin = io.StringIO(stdin_text)
    try:
        with redirect_stdout(out), redirect_stderr(err):
            code = uc.main(args)
    finally:
        sys.stdin = old_stdin
    return code, out.getvalue(), err.getvalue()


class TempFileMixin:
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='usage_check_test.')

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def write(self, name, text):
        path = os.path.join(self.tmp, name)
        with open(path, 'w', encoding='utf-8') as fh:
            fh.write(text)
        return path


class CheckTextTest(TempFileMixin, unittest.TestCase):
    """Drives main() with --file and --now, as the nightly script does."""

    def check(self, text, now, tz=LA):
        path = self.write('usage.txt', text)
        return run_main(['--file', path, '--now', now, '--tz', tz])

    def assertVerdict(self, text, now, code, used, midnights, tz=LA):
        got_code, out, err = self.check(text, now, tz)
        self.assertEqual(got_code, code, out + err)
        self.assertIn('used: %d%%' % used, out)
        self.assertIn('%d of 7 local midnights' % midnights, out)
        return out

    # Each night of the reference week at 1am, with 54% used.

    def test_sunday(self):
        # Midnights in [Sat 11-14 12pm, Sun 11-15 1am]: Nov 15. 1/7 = 14.3%.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                 '2026-11-15T01:00', 1, 54, 1)
        self.assertIn('ceiling: 14.3%', out)
        self.assertIn('verdict: at or over the ceiling', out)

    def test_monday(self):
        # Nov 15, 16. 2/7 = 28.6%.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                 '2026-11-16T01:00', 1, 54, 2)
        self.assertIn('ceiling: 28.6%', out)

    def test_tuesday(self):
        # Nov 15, 16, 17. 3/7 = 42.9%.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                 '2026-11-17T01:00', 1, 54, 3)
        self.assertIn('ceiling: 42.9%', out)

    def test_wednesday(self):
        # Nov 15 to 18. 4/7 = 57.1%, and 54 < 57.1.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                 '2026-11-18T01:00', 0, 54, 4)
        self.assertIn('ceiling: 57.1%', out)
        self.assertIn('verdict: may start another agent', out)

    def test_thursday(self):
        # Nov 15 to 19. 5/7 = 71.4%.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                 '2026-11-19T01:00', 0, 54, 5)
        self.assertIn('ceiling: 71.4%', out)

    def test_friday(self):
        # Nov 15 to 20. 6/7 = 85.7%. This is the real reading of 2026-11-20.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                 '2026-11-20T01:00', 0, 54, 6)
        self.assertIn('ceiling: 85.7%', out)

    def test_saturday_before_the_reset(self):
        # Nov 15 to 21: the reset day itself, at 11:59am, before the reset.
        # 7/7 = 100%.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                 '2026-11-21T11:59', 0, 54, 7)
        self.assertIn('ceiling: 100.0%', out)

    def test_saturday_after_the_reset(self):
        # Sat 11-14 at 11pm, after that day's noon reset: the next reset is
        # Nov 21, the previous one was 11 hours ago, and no midnight has
        # passed since. 0/7 = 0%, so even 0% used is at the ceiling.
        self.assertVerdict(week_line(0, 'Nov 21 at 12pm (%s)' % LA),
                           '2026-11-14T23:00', 1, 0, 0)

    def test_reset_day_after_the_reset_hour_with_stale_output(self):
        # At 12:30pm on the reset day, output that still names the reset
        # that has just passed describes the week that ended. It cannot be
        # trusted, so the answer is "could not determine".
        code, out, err = self.check(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                                    '2026-11-21T12:30')
        self.assertEqual(code, 2, out + err)
        self.assertIn('verdict: could not determine', out)

    def test_reset_day_after_the_reset_hour_with_new_week(self):
        # 12:30pm on Sat 11-21, output already naming Nov 28: the previous
        # reset was 30 minutes ago; no midnight since. 0/7.
        self.assertVerdict(week_line(1, 'Nov 28 at 12pm (%s)' % LA),
                           '2026-11-21T12:30', 1, 1, 0)

    def test_exactly_at_the_ceiling_is_over(self):
        # Wednesday: ceiling 4/7 = 57.14%. 57 < 57.14 may start; 58 may not.
        self.assertVerdict(week_line(57, 'Nov 21 at 12pm (%s)' % LA),
                           '2026-11-18T03:00', 0, 57, 4)
        self.assertVerdict(week_line(58, 'Nov 21 at 12pm (%s)' % LA),
                           '2026-11-18T03:00', 1, 58, 4)
        # Saturday: 7/7 = 100%, and 100% used is at the ceiling.
        self.assertVerdict(week_line(100, 'Nov 21 at 12pm (%s)' % LA),
                           '2026-11-21T02:00', 1, 100, 7)

    def test_midnight_itself_counts(self):
        # At exactly 00:00 on Wednesday 11-18 that midnight has started the
        # night: Nov 15 to 18. 4/7.
        self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                           '2026-11-18T00:00', 0, 54, 4)
        # One minute earlier it has not: Nov 15 to 17. 3/7.
        self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                           '2026-11-17T23:59', 1, 54, 3)

    # Forms of the reset time.

    def test_twelve_am(self):
        # Reset Sunday 11-22 at 12am. The previous reset was Sunday 11-15 at
        # 00:00, which is itself a midnight; it counts, so the first night
        # after the reset is 1/7 and the last (Saturday) is 7/7.
        self.assertVerdict(week_line(5, 'Nov 22 at 12am (%s)' % LA),
                           '2026-11-15T00:30', 0, 5, 1)
        self.assertVerdict(week_line(90, 'Nov 22 at 12am (%s)' % LA),
                           '2026-11-21T23:00', 0, 90, 7)

    def test_minutes_in_the_time(self):
        # Reset Sat 11-21 at 12:30pm; previous reset Sat 11-14 at 12:30pm.
        # At 12:45pm on 11-14, no midnight yet: 0/7.
        self.assertVerdict(week_line(0, 'Nov 21 at 12:30pm (%s)' % LA),
                           '2026-11-14T12:45', 1, 0, 0)
        # At 1am Sunday 11-15: 1/7.
        self.assertVerdict(week_line(10, 'Nov 21 at 12:30pm (%s)' % LA),
                           '2026-11-15T01:00', 0, 10, 1)

    def test_pm_hour_other_than_twelve(self):
        # Reset Fri 11-20 at 5pm; previous Fri 11-13 at 5pm. At 2am Mon
        # 11-16: Nov 14, 15, 16. 3/7.
        self.assertVerdict(week_line(40, 'Nov 20 at 5pm (%s)' % LA),
                           '2026-11-16T02:00', 0, 40, 3)

    def test_year_printed(self):
        # Claude Code prints the year when the reset is in another year than
        # now. Reset Sat 2027-01-02 at 12pm; previous Sat 2026-12-26 at
        # 12pm. At 1am Thu 2026-12-31: Dec 27 to 31. 5/7 = 71.4%.
        out = self.assertVerdict(
            week_line(60, 'Jan 2, 2027 at 12pm (%s)' % LA),
            '2026-12-31T01:00', 0, 60, 5)
        self.assertIn('ceiling: 71.4%', out)

    def test_year_boundary_without_year(self):
        # The same reset without the year: it is inferred as the next
        # occurrence. At 00:00 Fri 2027-01-01: Dec 27 to Jan 1. 6/7.
        self.assertVerdict(week_line(60, 'Jan 2 at 12pm (%s)' % LA),
                           '2027-01-01T00:00', 0, 60, 6)
        # And from the other side, at 3am Sat 2027-01-02, before the
        # reset: Dec 27 to Jan 2. 7/7.
        self.assertVerdict(week_line(60, 'Jan 2 at 12pm (%s)' % LA),
                           '2027-01-02T03:00', 0, 60, 7)

    def test_year_boundary_previous_reset_in_old_year(self):
        # Reset Sat 2027-01-09; previous Sat 2027-01-02 at 12pm. Read on
        # Sun 2027-01-03 at 1am: Jan 3. 1/7. Nothing about the old year
        # leaks in.
        self.assertVerdict(week_line(3, 'Jan 9 at 12pm (%s)' % LA),
                           '2027-01-03T01:00', 0, 3, 1)

    def test_daylight_saving_ends_in_the_week(self):
        # US daylight saving ends Sun 2026-11-01 at 2am. Reset Sat 11-07 at
        # 12pm PST = 20:00 UTC; minus 168 hours is Sat 10-31 at 20:00 UTC =
        # 1pm PDT. Midnights after that: Nov 1 (Sunday) first.
        self.assertVerdict(week_line(10, 'Nov 7 at 12pm (%s)' % LA),
                           '2026-11-01T03:00', 0, 10, 1)
        # At 1am Sat 11-07: Nov 1 to 7. 7/7.
        self.assertVerdict(week_line(10, 'Nov 7 at 12pm (%s)' % LA),
                           '2026-11-07T01:00', 0, 10, 7)
        # At 12:30pm Sat 10-31 (PDT), before the previous reset at 1pm PDT,
        # the output would name Oct 31, not Nov 7: 168h + 30min is more
        # than a week ahead, which cannot be, so it is refused.
        code, out, err = self.check(week_line(10, 'Nov 7 at 12pm (%s)' % LA),
                                    '2026-10-31T12:30')
        self.assertEqual(code, 2, out + err)

    def test_daylight_saving_starts_in_the_week(self):
        # US daylight saving starts Sun 2027-03-14 at 2am. Reset Sat 03-20 at
        # 12pm PDT = 19:00 UTC; previous Sat 03-13 at 19:00 UTC = 11am PST.
        # At 3am PDT Sun 03-14: Mar 14. 1/7. At 1am Sat 03-20: Mar 14 to 20.
        self.assertVerdict(week_line(10, 'Mar 20 at 12pm (%s)' % LA),
                           '2027-03-14T03:00', 0, 10, 1)
        self.assertVerdict(week_line(10, 'Mar 20 at 12pm (%s)' % LA),
                           '2027-03-20T01:00', 0, 10, 7)

    def test_zone_where_midnight_does_not_exist(self):
        # America/Santiago moved its clocks from 00:00 to 01:00 on Sun
        # 2026-09-06, so that day has no 00:00; its first instant (01:00)
        # is its midnight. Reset Sat 09-12 at 12pm; previous Sat 09-05 at
        # 12pm. At 02:00 Sun 09-06: Sep 6. 1/7.
        self.assertVerdict(
            week_line(1, 'Sep 12 at 12pm (America/Santiago)'),
            '2026-09-06T02:00', 0, 1, 1, tz='America/Santiago')

    def test_missing_zone_uses_the_local_zone(self):
        # No "(zone)": the reset is read in the --tz zone, and the output
        # says so. Same as test_thursday.
        out = self.assertVerdict(week_line(54, 'Nov 21 at 12pm'),
                                 '2026-11-19T01:00', 0, 54, 5)
        self.assertIn('no zone', out)

    def test_zone_on_the_line_differs_from_local(self):
        # Reset printed in UTC: Sat 11-21 at 8pm UTC = 12pm PST. Midnights
        # are counted in the local zone (Los Angeles). Thu 11-19 at 1am
        # PST: Nov 15 to 19. 5/7.
        self.assertVerdict(week_line(54, 'Nov 21 at 8pm (UTC)'),
                           '2026-11-19T01:00', 0, 54, 5)

    def test_narrow_no_break_space_and_capital_meridiem(self):
        self.assertVerdict(week_line(54, 'Nov 21 at 12 PM (%s)' % LA),
                           '2026-11-19T01:00', 0, 54, 5)

    def test_comma_form_without_at(self):
        # Older ICU data prints "Nov 21, 12pm" instead of "Nov 21 at 12pm".
        self.assertVerdict(week_line(54, 'Nov 21, 12pm (%s)' % LA),
                           '2026-11-19T01:00', 0, 54, 5)
        self.assertVerdict(week_line(60, 'Jan 2, 2027, 12pm (%s)' % LA),
                           '2026-12-31T01:00', 0, 60, 5)

    def test_now_with_offset(self):
        # --now with an explicit offset: 09:00 UTC on Thu 11-19 is 1am PST.
        self.assertVerdict(week_line(54, 'Nov 21 at 12pm (%s)' % LA),
                           '2026-11-19T09:00+00:00', 0, 54, 5)

    def test_ansi_escapes_are_ignored(self):
        text = ('\x1b[1mCurrent week (all models)\x1b[0m: 54% used '
                + '· resets Nov 21 at 12pm (%s)\n' % LA)
        self.assertVerdict(text, '2026-11-19T01:00', 0, 54, 5)

    # The " · day N of 7" part that Claude Code prints before the reset
    # time since 2026-12-11. The script counts midnights itself and does
    # not use N.

    def test_day_of_week_part_is_skipped(self):
        # The real line of 2026-12-11, read on Thu 11-19 at 1am in the
        # reference week: Nov 15 to 19, 5/7, as in test_thursday.
        reset = 'Nov 21 at 12pm (%s)' % LA
        for day in (1, 6, 7):
            self.assertVerdict(week_line_with_day(54, day, reset),
                               '2026-11-19T01:00', 0, 54, 5)

    def test_day_of_week_part_with_spacing_and_escapes(self):
        text = ('\x1b[1mCurrent week (all models)\x1b[0m: 54%% used  ·  day '
                '6  of  7  ·  resets Nov 21 at 12pm (%s)  \n' % LA)
        self.assertVerdict(text, '2026-11-19T01:00', 0, 54, 5)

    def test_unreadable_day_of_week_part(self):
        reset = 'Nov 21 at 12pm (%s)' % LA
        for middle in ('day 0 of 7', 'day 8 of 7', 'day 6 of 8',
                       'day six of 7', 'day 6', 'day 6 of 7 · day 6 of 7',
                       'week 6 of 7', 'something else entirely'):
            text = ('Current week (all models): 54%% used · %s · resets %s\n'
                    % (middle, reset))
            out = self.assertUnknown(text)
            self.assertIn('no reset time', out)
        # The part without its separator before the reset.
        self.assertUnknown('Current week (all models): 54%% used · day 6 of '
                           '7 resets %s\n' % reset)

    # Shapes that must never be read as permission.

    def assertUnknown(self, text, now='2026-11-19T01:00'):
        code, out, err = self.check(text, now)
        self.assertEqual(code, 2, out + err)
        self.assertIn('verdict: could not determine', out)
        return out

    def test_empty_output(self):
        self.assertUnknown('')

    def test_no_all_models_line(self):
        self.assertUnknown('You are currently using your subscription\n\n'
                           + 'Current week (Fable): 15% used · resets '
                           + 'Nov 21 at 12pm (%s)\n' % LA)

    def test_line_without_reset(self):
        # Claude Code omits " · resets ..." when it has no reset time. The
        # ceiling cannot be computed without it.
        self.assertUnknown('Current week (all models): 20% used\n')

    def test_time_only_reset(self):
        self.assertUnknown(week_line(20, '3pm (%s)' % LA))

    def test_unknown_zone(self):
        self.assertUnknown(week_line(20, 'Nov 21 at 12pm (Mars/Olympus_Mons)'))

    def test_bad_month(self):
        self.assertUnknown(week_line(20, 'Foo 21 at 12pm (%s)' % LA))

    def test_bad_hour(self):
        self.assertUnknown(week_line(20, 'Nov 21 at 13pm (%s)' % LA))

    def test_impossible_date(self):
        self.assertUnknown(week_line(20, 'Feb 30 at 12pm (%s)' % LA))

    def test_two_different_all_models_lines(self):
        self.assertUnknown(week_line(20, 'Nov 21 at 12pm (%s)' % LA)
                           + week_line(30, 'Nov 21 at 12pm (%s)' % LA))

    def test_identical_repeated_line_is_fine(self):
        line = week_line(20, 'Nov 21 at 12pm (%s)' % LA)
        self.assertVerdict(line + line, '2026-11-19T01:00', 0, 20, 5)

    def test_reset_more_than_a_week_ahead(self):
        # Sun 11-15 at 1am, reset named as Sat 11-28: 13 days ahead.
        self.assertUnknown(week_line(20, 'Nov 28 at 12pm (%s)' % LA),
                           now='2026-11-15T01:00')

    def test_error_text(self):
        self.assertUnknown('Error: failed to fetch usage\n')

    def test_error_line_with_a_valid_line(self):
        # Output that reports an error is not trusted even when it also
        # carries an "all models" line, which may be stale or partial.
        good = week_line(20, 'Nov 21 at 12pm (%s)' % LA)
        for bad in ('Error: failed to refresh usage\n',
                    'error: request timed out\n',
                    '  ERROR fetching limits\n',
                    'fatal: cannot read credentials\n',
                    'Request failed with exit code 1\n',
                    'process exited with status 2\n'):
            out = self.assertUnknown(good + bad)
            self.assertIn('error', out.lower())
            self.assertUnknown(bad + good)

    def test_words_that_are_not_errors(self):
        # The fixture's advice lines and ordinary words must not trip it.
        line = week_line(20, 'Nov 21 at 12pm (%s)' % LA)
        self.assertVerdict(line + 'No errors in the last 24h\n'
                           + 'exit code 0\n', '2026-11-19T01:00', 0, 20, 5)

    def test_api_key_output(self):
        self.assertUnknown('You are currently using an API key. /usage shows '
                           'subscription limits only.\n')

    def test_missing_file(self):
        code, out, err = run_main(['--file', os.path.join(self.tmp, 'nope'),
                                   '--now', '2026-11-19T01:00', '--tz', LA])
        self.assertEqual(code, 2)
        self.assertIn('verdict: could not determine', out)

    def test_bad_now(self):
        path = self.write('u.txt', week_line(20, 'Nov 21 at 12pm (%s)' % LA))
        code, out, err = run_main(['--file', path, '--now', 'yesterday',
                                   '--tz', LA])
        self.assertEqual(code, 2)

    def test_bad_tz(self):
        path = self.write('u.txt', week_line(20, 'Nov 21 at 12pm (%s)' % LA))
        code, out, err = run_main(['--file', path, '--now', '2026-11-19T01:00',
                                   '--tz', 'Nowhere/Nothing'])
        self.assertEqual(code, 2)


class CeilingOverrideTest(TempFileMixin, unittest.TestCase):
    """SWIFT_MIGRATION_USAGE_CEILING, the owner's ceiling for one run
    (2026-12-18: "You can start immediately and run til 98%"), replaces the
    scheduled ceiling. Reference week as above."""

    RESET = 'Nov 21 at 12pm (%s)' % LA

    def check(self, used, now, ceiling):
        path = self.write('usage.txt', week_line(used, self.RESET))
        env = {} if ceiling is None else {uc.CEILING_ENV: ceiling}
        with mock.patch.dict(os.environ, env):
            return run_main(['--file', path, '--now', now, '--tz', LA])

    def test_override_raises_the_ceiling(self):
        # Friday: the schedule gives 6/7 = 85.7%, and 90% is over it.
        code, out, err = self.check(90, '2026-11-20T01:00', None)
        self.assertEqual(code, 1, out + err)
        # The owner's 98% lets the run go on.
        code, out, err = self.check(90, '2026-11-20T01:00', '98')
        self.assertEqual(code, 0, out + err)
        self.assertIn('used: 90%', out)
        self.assertIn("ceiling: 98.0% (the owner's instruction for this run, "
                      'SWIFT_MIGRATION_USAGE_CEILING; the schedule would '
                      'give 85.7%: 6 of 7 local midnights since the reset',
                      out)
        self.assertIn('verdict: may start another agent (exit 0)', out)

    def test_override_lowers_the_ceiling(self):
        # Saturday before the reset: the schedule gives 7/7 = 100%, and 98%
        # used may start; a ceiling of 98% stops it.
        code, out, err = self.check(98, '2026-11-21T02:00', None)
        self.assertEqual(code, 0, out + err)
        code, out, err = self.check(98, '2026-11-21T02:00', '98')
        self.assertEqual(code, 1, out + err)
        self.assertIn('ceiling: 98.0%', out)
        self.assertIn('the schedule would give 100.0%', out)
        self.assertIn('verdict: at or over the ceiling (exit 1)', out)

    def test_used_equal_to_the_override_is_at_the_ceiling(self):
        for ceiling, below, at in (('98', 97, 98), ('100', 99, 100),
                                   ('1', 0, 1), ('50', 49, 50)):
            code, out, err = self.check(below, '2026-11-19T01:00', ceiling)
            self.assertEqual(code, 0, ceiling + out + err)
            code, out, err = self.check(at, '2026-11-19T01:00', ceiling)
            self.assertEqual(code, 1, ceiling + out + err)
            code, out, err = self.check(at + 1, '2026-11-19T01:00', ceiling)
            self.assertEqual(code, 1, ceiling + out + err)

    def test_override_applies_on_a_night_whose_schedule_is_zero(self):
        # Saturday 11pm after the noon reset: no midnight yet, 0/7, which
        # stops even 0% used. The owner's ceiling replaces that too.
        code, out, err = self.check(0, '2026-11-14T23:00', '98')
        self.assertEqual(code, 0, out + err)
        self.assertIn('the schedule would give 0.0%', out)

    def test_invalid_override_is_unknown(self):
        for value in ('0', '101', '098', '00', '9.5', '98%', ' 98', '98 ',
                      '98\n', '-5', '+5', 'ninety', '1e2', '٩٨'):
            code, out, err = self.check(54, '2026-11-19T01:00', value)
            self.assertEqual(code, 2, repr(value) + out + err)
            self.assertIn('ceiling: unknown', out)
            self.assertIn('SWIFT_MIGRATION_USAGE_CEILING=%r is not a whole '
                          'number from 1 to 100' % value, out)
            self.assertIn('verdict: could not determine (exit 2)', out)

    def test_empty_override_is_the_schedule(self):
        unset = self.check(54, '2026-11-19T01:00', None)
        empty = self.check(54, '2026-11-19T01:00', '')
        self.assertEqual(unset, empty)
        code, out, err = unset
        self.assertEqual(code, 0, out + err)
        self.assertIn('ceiling: 71.4% (5 of 7 local midnights', out)
        self.assertNotIn('instruction', out)

    def test_override_does_not_make_unknown_usage_known(self):
        path = self.write('usage.txt', 'something else entirely\n')
        with mock.patch.dict(os.environ, {uc.CEILING_ENV: '98'}):
            code, out, err = run_main(['--file', path, '--now',
                                       '2026-11-19T01:00', '--tz', LA])
        self.assertEqual(code, 2, out + err)

    def test_override_reaches_the_script_through_its_environment(self):
        path = self.write('usage.txt', week_line(90, self.RESET))
        proc = subprocess.run([sys.executable, '-B', TOOL, '--file', path,
                               '--now', '2026-11-20T01:00', '--tz', LA],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              universal_newlines=True,
                              env=dict(os.environ, **{uc.CEILING_ENV: '98'}))
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn('ceiling: 98.0%', proc.stdout)


class RealFixtureTest(unittest.TestCase):
    def test_real_output_of_2026_11_20(self):
        # 54% used, resets Sat Nov 21 at 12pm. Read on Fri 11-20 at 1am:
        # Nov 15 to 20, 6/7 = 85.7%; 54 < 85.7.
        path = os.path.join(FIXTURES, 'real_2026-11-20.txt')
        code, out, err = run_main(['--file', path, '--now', '2026-11-20T01:00',
                                   '--tz', LA])
        self.assertEqual(code, 0, out + err)
        self.assertIn('used: 54%', out)
        self.assertIn('ceiling: 85.7%', out)
        self.assertIn('6 of 7 local midnights', out)

    def test_real_output_of_2026_12_11(self):
        # 80% used, day 6 of 7, resets Sat Dec 12 at 12pm, so the previous
        # reset was Sat Dec 5 at 12pm. Read on Fri 12-11 at 1am: Dec 6 to
        # 11, 6/7 = 85.7%; 80 < 85.7.
        path = os.path.join(FIXTURES, 'real_2026-12-11.txt')
        code, out, err = run_main(['--file', path, '--now', '2026-12-11T01:00',
                                   '--tz', LA])
        self.assertEqual(code, 0, out + err)
        self.assertIn('used: 80%', out)
        self.assertIn('ceiling: 85.7%', out)
        self.assertIn('6 of 7 local midnights', out)
        # Read later the same day at 9pm the answer is the same.
        code, out, err = run_main(['--file', path, '--now', '2026-12-11T21:00',
                                   '--tz', LA])
        self.assertEqual(code, 0, out + err)
        self.assertIn('6 of 7 local midnights', out)

    def test_fable_line_is_ignored(self):
        # The fixture's Fable line (33%) must not be taken for the all
        # models line.
        with open(os.path.join(FIXTURES, 'real_2026-11-20.txt'),
                  encoding='utf-8') as fh:
            reading = uc.parse_usage(fh.read())
        self.assertEqual(reading.used_percent, 54)


class StdinTest(unittest.TestCase):
    def test_reads_stdin_by_default(self):
        code, out, err = run_main(
            ['--now', '2026-11-19T01:00', '--tz', LA],
            stdin_text=week_line(54, 'Nov 21 at 12pm (%s)' % LA))
        self.assertEqual(code, 0, out + err)
        self.assertIn('5 of 7 local midnights', out)


class RunCommandTest(TempFileMixin, unittest.TestCase):
    """--run starts the command itself. A stub stands in for claude."""

    def stub(self, body):
        path = os.path.join(self.tmp, 'claude')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\n' + body)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        return path

    def test_run_success_records_arguments_and_drops_api_key(self):
        record = os.path.join(self.tmp, 'args')
        stub = self.stub('echo "$@" > %s\n'
                         'echo "key=${ANTHROPIC_API_KEY-unset}" >> %s\n'
                         "printf 'Current week (all models): 54%%%% used "
                         "\\302\\267 resets Nov 21 at 12pm (%s)\\n'\n"
                         % (record, record, LA))
        old = os.environ.get('ANTHROPIC_API_KEY')
        os.environ['ANTHROPIC_API_KEY'] = 'should-not-reach-claude'
        try:
            code, out, err = run_main(['--run', '--claude', stub, '--now',
                                       '2026-11-19T01:00', '--tz', LA])
        finally:
            if old is None:
                del os.environ['ANTHROPIC_API_KEY']
            else:
                os.environ['ANTHROPIC_API_KEY'] = old
        self.assertEqual(code, 0, out + err)
        with open(record) as fh:
            self.assertEqual(fh.read(), '/usage\nkey=unset\n')

    def test_run_command_fails(self):
        stub = self.stub('echo "Current week (all models): 1% used"\nexit 3\n')
        code, out, err = run_main(['--run', '--claude', stub, '--now',
                                   '2026-11-19T01:00', '--tz', LA])
        self.assertEqual(code, 2)
        self.assertIn('exit status 3', out)

    def test_run_command_times_out(self):
        # The stub never finishes on its own; the check must give up after
        # its timeout and kill it. A pass does not depend on speed: a slow
        # machine only makes the stub later still.
        pidfile = os.path.join(self.tmp, 'pid')
        stub = self.stub('echo $$ > %s\nexec sleep 600\n' % pidfile)
        code, out, err = run_main(['--run', '--claude', stub, '--timeout',
                                   '1', '--now', '2026-11-19T01:00', '--tz',
                                   LA])
        self.assertEqual(code, 2)
        self.assertIn('timed out', out)
        with open(pidfile) as fh:
            pid = int(fh.read())
        # The killed process must be gone (reaped), not left running.
        with self.assertRaises(ProcessLookupError):
            os.kill(pid, 0)

    def test_sigterm_kills_the_usage_child_at_once(self):
        # launchctl kill SIGTERM during the check must not leave `claude
        # /usage` running for the rest of its timeout.
        pidfile = os.path.join(self.tmp, 'pid')
        stub = self.stub('echo $$ > %s\nexec sleep 600\n' % pidfile)
        proc = subprocess.Popen([sys.executable, '-B', TOOL, '--run',
                                 '--claude', stub, '--timeout', '600',
                                 '--now', '2026-11-19T01:00', '--tz', LA],
                                stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT,
                                universal_newlines=True)
        try:
            self.assertTrue(wait_for(lambda: os.path.exists(pidfile)
                                     and os.path.getsize(pidfile) > 0))
            with open(pidfile) as fh:
                pid = int(fh.read())
            started = time.monotonic()
            proc.terminate()
            out, _ = proc.communicate(timeout=120)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
        self.assertEqual(proc.returncode, 2, out)
        self.assertIn('signal', out)
        self.assertTrue(wait_for(lambda: not alive(pid)), 'child %d left' % pid)
        # Far less than the 600-second timeout.
        self.assertLess(time.monotonic() - started, 60)

    def test_run_command_missing(self):
        code, out, err = run_main(['--run', '--claude',
                                   os.path.join(self.tmp, 'no-such-claude'),
                                   '--now', '2026-11-19T01:00', '--tz', LA])
        self.assertEqual(code, 2)


# The interactive screen that `claude /usage` draws on a terminal, in the
# shape of Claude Code 2.1.337's classic renderer on 2026-12-29: words
# placed by column (CSI G), colours, a window title (OSC 0), saved and
# restored cursor, keyboard mode queries, a block for one model after the
# "all models" block, and the session scan that never ends.
SCREEN = (
    '\x1b7\x1b8\x1b[<u\x1b[>5u\x1b]0;Claude Code\x07\x1b(B'
    '\x1b[2C\x1b[1B\x1b[1mSettings\x1b[13G\x1b[22mStatus\x1b[30G Usage \r\r\n'
    '\x1b[3G\x1b[1mCurrent\x1b[11Gweek\x1b[16G(all\x1b[21Gmodels)\x1b[22m\r\r\n'
    '\x1b[3G\x1b[48;2;69;92;115m\u2588\u2588\u2588\u2588\u2588\u2588      '
    '\x1b[38;2;255;255;255m\u2503\x1b[38;2;153;204;255m      \x1b[54G'
    '\x1b[39m\x1b[49m12%\x1b[58Gused\r\r\n'
    '\x1b[3G\x1b[38;2;153;153;153mResets\x1b[10GJan\x1b[14G2,\x1b[17G2027'
    '\x1b[22Gat\x1b[25G12pm\x1b[30G(America/Los_Angeles)\x1b[52G\u00b7'
    '\x1b[54Gday\x1b[58G4\x1b[60Gof\x1b[63G7\x1b[39m\r\r\n\r\r\n'
    '\x1b[3G\x1b[1mCurrent\x1b[11Gweek\x1b[16G(Fable)\x1b[22m\r\r\n'
    '\x1b[3G\u258c      \u2503      \x1b[54G1%\x1b[58Gused\r\r\n'
    '\x1b[3GResets\x1b[10GJan\x1b[14G2,\x1b[17G2027\x1b[22Gat\x1b[25G12pm'
    '\x1b[30G(America/Los_Angeles)\r\r\n\r\r\n'
    '\x1b[3G\u00b7\x1b[5GScanning\x1b[14Glocal\x1b[20Gsessions\u2026\r\r\n'
    '\x1b[3G\u2190/\u2192\x1b[7Gto\x1b[10Gswitch\x1b[17G\u00b7\x1b[19GEsc'
    '\x1b[23Gto\x1b[26Gclose\x1b[39m\r\r\n\x1b[30C\x1b[29A\x1b]9;4;0;\x07')
# Read on Tue 2026-12-29 at 9pm: the reset is Sat Jan 2, 2027 at 12pm, so
# the previous one was Sat Dec 26 at 12pm; midnights Dec 27 to 29 are
# 3/7 = 42.9%, and 12 < 42.9.
SCREEN_NOW = '2026-12-29T21:00'


class CleanTerminalTest(unittest.TestCase):
    def test_columns_become_spaces_and_moves_become_lines(self):
        text = uc.clean_terminal(b'a\x1b[5Gb\x1b[2Cc\x1b[1Ad\x1b[3;4He')
        self.assertEqual(text, 'a b c\nd\ne')

    def test_colours_osc_and_charsets_are_removed(self):
        text = uc.clean_terminal(b'\x1b[1;38;2;1;2;3mx\x1b[m\x1b(By'
                                 b'\x1b]0;title\x07z\x1b]8;;u\x1b\\w')
        self.assertEqual(text, 'xy\nz\nw')

    def test_carriage_returns_and_private_sequences(self):
        text = uc.clean_terminal(b'a\r\r\nb\rc\x1b[<u\x1b[>4;2md\x1b7e\x07')
        self.assertEqual(text, 'a\n\nb\nc\nd\ne')


class ScreenParseTest(unittest.TestCase):
    def test_screen_reads_the_all_models_block(self):
        reading = uc.parse_usage(uc.clean_terminal(SCREEN.encode('utf-8')))
        self.assertEqual((reading.used_percent, reading.month, reading.day,
                          reading.year, reading.hour, reading.zone),
                         (12, 1, 2, 2027, 12, LA))

    def test_heading_without_reset_is_not_read(self):
        text = 'Current week (all models)\n  ███ ┃ 12% used\n'
        with self.assertRaisesRegex(uc.UsageError, 'reset time'):
            uc.parse_usage(text)

    def test_reset_from_the_next_block_is_not_borrowed(self):
        text = ('Current week (all models)\n 12%% used\n\n'
                'Current week (Fable)\n 1%% used\n'
                'Resets Jan 2, 2027 at 12pm (%s)\n' % LA)
        with self.assertRaisesRegex(uc.UsageError, 'reset time'):
            uc.parse_usage(text)

    def test_screen_drawn_twice_with_different_figures(self):
        block = ('Current week (all models)\n %d%% used\n'
                 'Resets Jan 2, 2027 at 12pm (%s)\n')
        with self.assertRaisesRegex(uc.UsageError, 'more than one'):
            uc.parse_usage(block % (12, LA) + block % (13, LA))
        self.assertEqual(
            uc.parse_usage(block % (12, LA) + block % (12, LA)).used_percent,
            12)

    def test_one_line_form_is_preferred(self):
        text = (week_line(54, 'Nov 21 at 12pm (%s)' % LA)
                + 'Current week (all models)\n 12% used\n')
        self.assertEqual(uc.parse_usage(text).used_percent, 54)


class RunScreenTest(TempFileMixin, unittest.TestCase):
    """--run on a pseudo-terminal, with a stub that draws the screen."""

    def stub(self, after):
        screen = os.path.join(self.tmp, 'screen')
        with open(screen, 'w', encoding='utf-8') as fh:
            fh.write(SCREEN)
        self.pidfile = os.path.join(self.tmp, 'pid')
        path = os.path.join(self.tmp, 'claude')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\necho $$ > %s\n'
                     '[ -t 1 ] || { echo "not a terminal"; exit 4; }\n'
                     'cat %s\n%s' % (self.pidfile, screen, after))
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        return path

    def pid(self):
        with open(self.pidfile) as fh:
            return int(fh.read())

    def check_figures(self, code, out, err):
        self.assertEqual(code, 0, out + err)
        self.assertIn('used: 12%', out)
        self.assertIn('3 of 7 local midnights', out)
        self.assertIn('next reset 2027-01-02 12:00 PST', out)

    def test_screen_that_never_exits_is_read_and_killed(self):
        # The stub stays at the session scan for ten minutes. The check
        # must read the figures from the screen and kill the stub, not wait
        # for its timeout of 600 seconds.
        stub = self.stub('exec sleep 600\n')
        started = time.monotonic()
        code, out, err = run_main(['--run', '--claude', stub, '--timeout',
                                   '600', '--now', SCREEN_NOW, '--tz', LA])
        self.check_figures(code, out, err)
        self.assertLess(time.monotonic() - started, 300)
        self.assertTrue(wait_for(lambda: not alive(self.pid())))

    def test_lingering_killed_process_is_not_waited_for(self):
        # A killed claude can linger in the exiting state for hours. Here
        # every wait for it times out at once, as such a process would at
        # the end of the bound; the check must still answer.
        stub = self.stub('exec sleep 600\n')
        timeouts = []

        def never_reaped(proc, timeout=None):
            timeouts.append(timeout)
            raise subprocess.TimeoutExpired(proc.args, timeout)

        with mock.patch.object(subprocess.Popen, 'wait', never_reaped):
            code, out, err = run_main(['--run', '--claude', stub, '--timeout',
                                       '600', '--now', SCREEN_NOW, '--tz', LA])
        self.check_figures(code, out, err)
        self.assertTrue(timeouts)
        self.assertTrue(all(t is not None and t <= uc.REAP_SECONDS
                            for t in timeouts), timeouts)
        # The stub was killed. Reap it here, unless the subprocess module
        # already has when it cleans up abandoned children.
        pid = self.pid()

        def reaped():
            try:
                return os.waitpid(pid, os.WNOHANG)[0] == pid
            except ChildProcessError:
                return True

        self.assertTrue(wait_for(reaped))

    def test_screen_then_exit_is_read(self):
        stub = self.stub('exit 0\n')
        code, out, err = run_main(['--run', '--claude', stub, '--timeout',
                                   '600', '--now', SCREEN_NOW, '--tz', LA])
        self.check_figures(code, out, err)

    def test_nothing_printed_times_out(self):
        path = os.path.join(self.tmp, 'claude')
        self.pidfile = os.path.join(self.tmp, 'pid')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\necho $$ > %s\nexec sleep 600\n'
                     % self.pidfile)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        code, out, err = run_main(['--run', '--claude', path, '--timeout',
                                   '2', '--now', SCREEN_NOW, '--tz', LA])
        self.assertEqual(code, 2, out + err)
        self.assertIn('timed out after 2.0 seconds', out)
        self.assertTrue(wait_for(lambda: not alive(self.pid())))

    def test_error_screen_that_exits(self):
        path = os.path.join(self.tmp, 'claude')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\nprintf "\\033[1mError: not logged in'
                     '\\033[0m\\r\\n"\nexit 0\n')
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        code, out, err = run_main(['--run', '--claude', path, '--now',
                                   SCREEN_NOW, '--tz', LA])
        self.assertEqual(code, 2, out + err)
        self.assertIn('reports an error', out)
        self.assertIn('not logged in', out)

    def test_error_screen_that_hangs_is_answered_at_once(self):
        # An error line makes the usage unknown whatever follows it, so
        # the check stops reading there instead of waiting for its timeout
        # of 600 seconds, and kills the command.
        path = os.path.join(self.tmp, 'claude')
        self.pidfile = os.path.join(self.tmp, 'pid')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\necho $$ > %s\n'
                     'printf "Error: not logged in\\r\\n"\n'
                     'exec sleep 600\n' % self.pidfile)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        started = time.monotonic()
        code, out, err = run_main(['--run', '--claude', path, '--timeout',
                                   '600', '--now', SCREEN_NOW, '--tz', LA])
        self.assertEqual(code, 2, out + err)
        self.assertIn('reports an error', out)
        self.assertIn('not logged in', out)
        self.assertLess(time.monotonic() - started, 300)
        self.assertTrue(wait_for(lambda: not alive(self.pid())))

    def test_reset_line_cut_before_its_zone_is_not_read(self):
        # The screen arrives only up to "12pm", with the zone still to
        # come. Read as it stands, the reset would be taken in the local
        # zone; the check must wait for the line to end instead.
        cut = SCREEN.index('\x1b[30G(America')
        screen = os.path.join(self.tmp, 'screen')
        with open(screen, 'w', encoding='utf-8') as fh:
            fh.write(SCREEN[:cut])
        path = os.path.join(self.tmp, 'claude')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\ncat %s\nexec sleep 600\n' % screen)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        code, out, err = run_main(['--run', '--claude', path, '--timeout',
                                   '2', '--now', SCREEN_NOW, '--tz', 'UTC'])
        self.assertEqual(code, 2, out + err)
        self.assertIn('timed out', out)

    def test_real_fullscreen_and_classic_screens(self):
        for name in ('fullscreen', 'classic'):
            fixture = os.path.join(FIXTURES, 'real_2026-12-29_%s.bin' % name)
            path = os.path.join(self.tmp, 'claude-' + name)
            with open(path, 'w') as fh:
                fh.write('#!/bin/sh\ncat %s\nexec sleep 600\n' % fixture)
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
            code, out, err = run_main(['--run', '--claude', path, '--timeout',
                                       '600', '--now', SCREEN_NOW, '--tz',
                                       LA])
            with self.subTest(name):
                self.check_figures(code, out, err)

    def test_sigterm_while_unreadable_screen_keeps_arriving(self):
        # The stub draws a heading with no figures without end, so the
        # check is parsing when the signal arrives. The signal must still
        # kill the command and end the check with exit status 2.
        self.pidfile = os.path.join(self.tmp, 'pid')
        path = os.path.join(self.tmp, 'claude')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\necho $$ > %s\n'
                     'while :; do printf "Current week (all models)\\r\\n";'
                     ' done\n' % self.pidfile)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        proc = subprocess.Popen([sys.executable, '-B', TOOL, '--run',
                                 '--claude', path, '--timeout', '600',
                                 '--now', SCREEN_NOW, '--tz', LA],
                                stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT,
                                universal_newlines=True)
        try:
            self.assertTrue(wait_for(lambda: os.path.exists(self.pidfile)
                                     and os.path.getsize(self.pidfile) > 0))
            pid = self.pid()
            started = time.monotonic()
            proc.terminate()
            out, _ = proc.communicate(timeout=120)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
        self.assertEqual(proc.returncode, 2, out)
        self.assertIn('received signal %d' % signal.SIGTERM, out)
        self.assertTrue(wait_for(lambda: not alive(pid)), 'child %d left' % pid)
        self.assertLess(time.monotonic() - started, 60)

    def test_early_exit_without_usage(self):
        path = os.path.join(self.tmp, 'claude')
        with open(path, 'w') as fh:
            fh.write('#!/bin/sh\necho "Welcome"\nexit 0\n')
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        code, out, err = run_main(['--run', '--claude', path, '--now',
                                   SCREEN_NOW, '--tz', LA])
        self.assertEqual(code, 2, out + err)
        self.assertIn('no "Current week (all models)" line', out)


class ScriptEntryTest(unittest.TestCase):
    def test_runs_as_a_script(self):
        path = os.path.join(FIXTURES, 'real_2026-11-20.txt')
        proc = subprocess.run([sys.executable, '-B', TOOL, '--file', path,
                               '--now', '2026-11-20T01:00', '--tz', LA],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              universal_newlines=True)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn('ceiling: 85.7%', proc.stdout)


if __name__ == '__main__':
    unittest.main()
