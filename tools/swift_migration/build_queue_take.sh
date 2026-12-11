# Sourced, not run, by the migration's scripts that build the app or run
# its tests: whole_suite.sh, sanitizer_tests.sh, fast_tests.sh,
# coverage_tests.sh and runtime_snapshot.sh.
#
# build_queue_take SCRIPT [ARG...] runs SCRIPT again with the same
# arguments through tools/swift_migration/build_queue.py, in its
# foreground form, and does not return: the process becomes build_queue.py,
# which waits for the checkout's build queue, runs the script holding it,
# and exits with the script's status. So the script holds the queue for
# its whole run however it was started (orchestration.md section 3, "Heavy
# jobs and the machine"). It returns at once, doing nothing, when this
# checkout's queue is already held for this run
# (SWIFT_MIGRATION_BUILD_QUEUE_HELD names this checkout's lock, as
# build_queue.py sets it for the command it runs, which is how the second
# run of the script gets past this call; a queue held in another checkout
# does not count), when an argument asks
# only for help, or when an argument is --no-build-queue (whole_suite.sh
# takes it, for the session's starting baseline, which runs outside the
# queue: orchestration.md section 1, step 4). Before the exec it prints `<script name>: pid <pid>`, the
# line such scripts print first so that a caller can wait for them with
# suite_guard.py wait.

BQ_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

build_queue_take() {
    local script="$1"
    shift
    local held="${SWIFT_MIGRATION_BUILD_QUEUE_HELD:-}"
    if [ -n "$held" ] && [ "${held#*:}" = "$(python3 -B "$BQ_HERE/build_queue.py" lock-path)" ]; then
        return 0
    fi
    local arg
    for arg in "$@"; do
        case "$arg" in
            -h|--help|--no-build-queue) return 0 ;;
        esac
    done
    # This process keeps its pid through the exec and stays until the
    # script's second run ends, so it is the pid a caller waits for. The
    # second run prints its own pid line later.
    echo "$(basename "$script"): pid $$"
    exec python3 -B "$BQ_HERE/build_queue.py" --no-pid-line --label "$(basename "$script") $*" \
        -- /bin/bash "$script" "$@"
}
