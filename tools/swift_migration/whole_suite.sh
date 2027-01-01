#!/bin/bash
# Run the whole ModernTests suite for the Objective-C to Swift migration's
# gate (docs/swift-migration/README.md section 5, gate step 3;
# orchestration.md section 3, "Heavy jobs and the machine") and the
# session's starting baseline (orchestration.md section 1, step 4).
#
# Usage:
#   tools/swift_migration/whole_suite.sh [--serial] [--no-wait] [--no-build-queue]
#
# It runs, from the checkout it is in,
#   tools/swift_migration/sanitizer_tests.sh nullability --parallel
# (without --parallel with --serial), the whole suite as
# `tools/run_tests.expect -parallel -nullability -all` runs it (every area of
# tools/test_areas.txt included, changed or not): the Objective-C,
# C and C++ built with the nullability sanitizer, and the run failing on a
# report outside docs/swift-migration/nullability-baseline.tsv by the same
# criterion as the closing checks' combined run (lifecycle.md section 5),
# so that the gate catches what they catch (the owner, 2026-12-15;
# decisions.md). It builds into tmp/sanitizers/nullability, the tree the
# targeted `run_tests.expect -nullability` runs and gate_lints.py's
# default --build-dir use, so a gate builds that tree once. The address
# sanitizer is not in it: the closing checks' combined run keeps it.
# sanitizer_tests.sh's header is the manual; its summary, with every
# report outside the baseline and the tests it came from, is in
# tmp/sanitizers/runs/nullability-<time>/summary.txt.
#
# Taken from sanitizer_tests.sh, and so the same as in the closing checks:
#   - The build queue: the run holds this checkout's build queue for its
#     whole run (build_queue.py, through build_queue_take.sh), so that no
#     build or test run of an author in the same checkout or its lanes runs
#     beside it, unless --no-build-queue.
#   - The machine-wide whole-suite lock of suite_guard.py, for the test
#     step: at most one whole suite, plain or sanitized, runs at a time on
#     the machine, across every checkout and lane (the orchestrator's
#     decision of 2026-11-24, in decisions.md). It waits for the lock,
#     saying who holds it; with --no-wait it fails at once (status 75).
#   - XCTest's time allowance for every test (120 seconds), and the stall
#     watchdog behind it, which watches the test step only: the build is a
#     step of its own before it, with no watchdog, so a cold build on a
#     loaded machine is not taken for a hung run (bugs.md, "`whole_suite.sh`
#     is stopped by the 300-second watchdog while it is still building").
#
#   --serial    Run the test classes one at a time (no --parallel): readable
#               failures, slower.
#   --no-wait   Fail at once when another whole-suite run holds the lock
#               (after taking the build queue, which it waits for).
#   --no-build-queue
#               Do not take the build queue: only for the session's starting
#               baseline (orchestration.md section 1, step 4), which runs
#               beside the authors' queued builds.
#   -h, --help  Print this text.
#
# The result goes into the closing checks' ledger: sanitizer_tests.sh,
# asked by SWIFT_MIGRATION_RECORD_WHOLE_SUITE=1, records it as a whole_suite
# record by the content of the checkout's index (closing_ledger.py's
# header), unless the checkout's files are not its index. So a gate's whole
# suite on its assembled tree and a starting baseline both let a later
# session skip its starting baseline on the same code.
#
# The script prints its pid first, so that a caller that runs it in the
# background can wait for it with a bound:
#   python3 tools/swift_migration/suite_guard.py wait --pid PID --seconds 540
# An agent starts it with build_queue.py start and waits with
# build_queue.py wait instead (orchestration.md section 3), except for the
# session's starting baseline, run with --no-build-queue. An interruption
# (INT, TERM, HUP) stops the build or the tests and this run's test hosts,
# as sanitizer_tests.sh's header says.
#
# Exit status, sanitizer_tests.sh's in the nullability mode: 0 the tests
# and the nullability verdict passed; xcodebuild's status (65 for failed
# tests) when the tests failed, whatever the verdict says (the summary
# prints it either way); 1 when the tests passed but the nullability
# verdict failed, no test ran, or the summary could not be made; 124 when
# the stall watchdog stopped the run; 75 when --no-wait found the lock
# held; 28 when the volume holding the checkout had less free space than
# SWIFT_MIGRATION_MIN_FREE_GB (default 50) after old run folders were
# pruned, so the suite did not start (sanitizer_tests.sh's header, "Free
# space"); 2 for a usage error. Test
# names are refused (status 2): for a targeted run, use
# `tools/run_tests.expect -nullability <tests>`.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)" || exit 2
ROOT="$(cd "$HERE/../.." && pwd)" || exit 2

usage() {
    sed -n '2,/^$/s/^# \{0,1\}//p' "$0"
}

PARALLEL=(--parallel)
PASS=()
for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
        --serial) PARALLEL=() ;;
        --no-wait|--no-build-queue) PASS+=("$arg") ;;
        *) echo "error: whole_suite.sh runs the whole suite and takes no test names or other arguments: $arg" >&2
           echo "(for a targeted run, use tools/run_tests.expect -nullability <tests> directly)" >&2
           exit 2 ;;
    esac
done

# WHOLE_SUITE_SANITIZER_TESTS: the tests' stand-in for sanitizer_tests.sh.
SANITIZER="${WHOLE_SUITE_SANITIZER_TESTS:-$HERE/sanitizer_tests.sh}"
cd "$ROOT" || exit 2
echo "whole_suite.sh: pid $$"
export SWIFT_MIGRATION_RECORD_WHOLE_SUITE=1
exec "$SANITIZER" nullability ${PARALLEL[@]+"${PARALLEL[@]}"} ${PASS[@]+"${PASS[@]}"}
