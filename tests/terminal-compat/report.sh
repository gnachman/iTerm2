#!/bin/bash
# Runs TerminalCompatTests, which compares iTerm2's terminal emulation with
# kitty's goldens, and prints the report it writes. The test's own result
# (pass or fail) is printed after the report and is this script's exit status.
#
# Usage:
#   tests/terminal-compat/report.sh
#   tests/terminal-compat/report.sh --regenerate-iterm2
#
# --regenerate-iterm2 rewrites ModernTests/Resources/TerminalCompat/iterm2/,
# iTerm2's expected rendering of every case listed in
# TerminalCompatKnownDifferences.txt, from iTerm2's current behavior. Use it
# after reviewing a change in iTerm2's behavior, or after adding or removing a
# listed case, and look at the diff before committing.
#
# This builds and runs ModernTests, so do not run it while another build or
# test run is using the same checkout.

set -u
repo="$(cd "$(dirname "$0")/../.." && pwd)" || exit 1
cd "$repo" || exit 1

regenerate=no
for arg in "$@"; do
    case "$arg" in
        --regenerate-iterm2) regenerate=yes ;;
        *) echo "Usage: $0 [--regenerate-iterm2]" >&2; exit 2 ;;
    esac
done

dir="$repo/tmp/terminal-compat"
report="$dir/report.txt"
log="$dir/test.log"
# TerminalCompatTests regenerates instead of comparing while this file exists,
# and deletes it when it starts. It is also deleted here so that it can never
# outlive this run.
marker="$dir/REGENERATE_ITERM2_EXPECTATIONS"
mkdir -p "$dir" || exit 1
rm -f "$report" "$marker"
trap 'rm -f "$marker"' EXIT
if [ "$regenerate" = yes ]; then
    touch "$marker" || exit 1
    echo "Regenerating iTerm2's expected renderings of the listed cases."
fi

tools/run_tests.expect ModernTests/TerminalCompatTests > "$log" 2>&1
status=$?

if [ -f "$report" ]; then
    cat "$report"
else
    echo "The test did not write a report. The end of the test log ($log):"
    tail -40 "$log"
fi
echo
if [ "$regenerate" = yes ]; then
    echo "Regenerated files (review with git diff ModernTests/Resources/TerminalCompat/iterm2):"
    /usr/bin/grep -E "^(Wrote|Deleted) " "$log" | sort -u
    echo
fi
if [ "$status" -eq 0 ]; then
    echo "TerminalCompatTests passed: every difference from kitty is listed in TerminalCompatKnownDifferences.txt, and iTerm2's renderings of the listed cases are as expected."
else
    echo "TerminalCompatTests failed (exit status $status). Its failures, from $log:"
    /usr/bin/grep -E "error: |failed" "$log" | head -40
fi
exit "$status"
