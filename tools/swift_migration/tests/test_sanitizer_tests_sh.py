"""Tests for tools/swift_migration/sanitizer_tests.sh: the mode logic (the
integer and integer-sign build flags and run), the exit status of the
thread mode with its baseline comparison, and the suite options (--skip,
--workers, --jobs, the two-worker default of --parallel); and the --jobs
option of tools/swift_migration/sanitizer_app.sh.

Run from the repository root:
    python3 -B -m unittest discover -s tools/swift_migration/tests -p 'test_sanitizer*.py'

The script is run for real, in a copy of the files it uses placed in a
temporary root (it finds its root from its own path), with stand-ins first
on PATH. Nothing is built and nothing outside the temporary directory is
written.

- xcodebuild: records its arguments and the UBSan options it was given (one
  JSON line per call in $FAKE_RECORD) and creates the test host under
  SYMROOT. For `test` it writes the report files the test asks for into the
  log_path directory of the mode (for UBSan, the fixture
  fixtures/sanitizer_sign/ubsan.probe-integer-sign with its paths moved under
  the temporary root, when $FAKE_FIXTURE is set; for TSan, the files named
  by $STUB_REPORTS), prints one passing test in the serial log format, and
  exits with $STUB_TEST_STATUS (default 0).
- otool: says the binary links the UBSan, TSan and ASan runtimes, so the
  runtime check of every sanitizer mode passes.
- nm: lists a nullability and an integer UBSan handler among the binary's
  undefined symbols (none with $FAKE_NM_EMPTY), for the combined mode's
  check that both groups were compiled in.
- pkill: does nothing, so no real process is ever matched.
- atos: prints each address back, as atos does for an address it cannot
  name.
With $FAKE_HANG set, the stand-in xcodebuild's test step prints a test's
start line and then goes silent (it sleeps), for the stall watchdog. The
whole-suite lock is a file in the test's temporary directory
(SWIFT_MIGRATION_SUITE_LOCK), never the machine's real one; the stand-in
records whether its test step ran under it.
"""

import json
import os
import shutil
import stat
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(os.path.dirname(TOOLS))
SIGN_FIXTURE = os.path.join(HERE, "fixtures", "sanitizer_sign", "ubsan.probe-integer-sign")
THREAD_FIXTURES = os.path.join(HERE, "fixtures", "sanitizer_thread")

COPIED = (
    "sanitizer_tests.sh",
    "sanitizer_common.sh",
    "sanitizer_summary.py",
    "test_timing.py",
    "sanitizer_ignorelist.txt",
    "sanitizer_nullability_suppressions.txt",
    "suite_guard.py",
    "deadline_run.py",
    "test_load_profile.py",
    "build_queue.py",
    "build_queue_take.sh",
    "built_tree.py",
    "scratch_prune.py",
)

INTEGER_GROUP = "signed-integer-overflow,implicit-conversion,float-cast-overflow,integer-divide-by-zero,shift,bounds"
SIGN_CFLAGS = ("-Xclang -fsanitize=implicit-integer-sign-change "
               "-Xclang -fsanitize-recover=implicit-integer-sign-change")

FAKE_XCODEBUILD = r'''#!/bin/bash
python3 - "$@" <<'EOF'
import json, os, shutil, sys
args = sys.argv[1:]
with open(os.environ["FAKE_RECORD"], "a") as f:
    f.write(json.dumps({"args": args,
                        "ubsan": os.environ.get("TEST_RUNNER_UBSAN_OPTIONS", ""),
                        "held": os.environ.get("SWIFT_MIGRATION_SUITE_LOCK_HELD", ""),
                        "queue": os.environ.get("SWIFT_MIGRATION_BUILD_QUEUE_HELD", "")}) + "\n")
symroot = [a.split("=", 1)[1] for a in args if a.startswith("SYMROOT=")][0]
macos = os.path.join(symroot, "Development", "iTerm2.app", "Contents", "MacOS")
os.makedirs(macos, exist_ok=True)
open(os.path.join(macos, "iTerm2.debug.dylib"), "w").close()
if args and args[0] == "build-for-testing" and os.environ.get("FAKE_BUILD_STATUS"):
    print("error: the stand-in build failed")
    sys.exit(int(os.environ["FAKE_BUILD_STATUS"]))
if args and args[0] == "test":
    def log_path(variable):
        options = os.environ.get(variable, "")
        paths = [o.split("=", 1)[1] for o in options.split(":") if o.startswith("log_path=")]
        return paths[0] if paths else None
    ubsan = log_path("TEST_RUNNER_UBSAN_OPTIONS")
    if ubsan and os.environ.get("FAKE_FIXTURE"):
        with open(os.environ["FAKE_FIXTURE"]) as src, open(ubsan + ".4242", "w") as dst:
            dst.write(src.read().replace("/Users/example/iterm2", os.environ["FAKE_ROOT"]))
    tsan = log_path("TEST_RUNNER_TSAN_OPTIONS")
    for report in os.environ.get("STUB_REPORTS", "").split():
        shutil.copy(report, os.path.dirname(tsan))
    print("Test Suite 'Selected tests' started at 2026-11-20 01:08:28.898.")
    if os.environ.get("FAKE_HANG"):
        import time
        with open(os.path.join(os.path.dirname(os.environ["FAKE_RECORD"]), "hang.pid"), "w") as f:
            f.write(str(os.getpid()))
        print("Test Case '-[ProbeTests testHang]' started.", flush=True)
        time.sleep(600)
    print("Test Case '-[ProbeTests testA]' started.")
    if os.environ.get("FAKE_TIMEOUT"):
        # What XCTest printed in a real run on 2026-11-24 for a test over
        # its allowance, which it still reported as passed.
        print("\x1b[1mTest Case '-[ProbeTests testA]' exceeded execution time allowance of 1 minute. "
              "The test may have hung; check Xcode's test report for additional diagnostics.\x1b[0m")
    print("Test Case '-[ProbeTests testA]' passed (0.001 seconds).")
    print("** TEST SUCCEEDED ** [1.000 sec]")
    sys.stdout.flush()
    sys.exit(int(os.environ.get("STUB_TEST_STATUS", "0")))
EOF
'''

# The runtime check once read otool through `grep -q` under pipefail, where
# a write after grep quit failed with SIGPIPE; RuntimeCheckTests covers that.
FAKE_OTOOL = '''#!/bin/bash
printf '%s:\n\t@rpath/libclang_rt.ubsan_osx_dynamic.dylib (compatibility version 0.0.0)\n\t@rpath/libclang_rt.tsan_osx_dynamic.dylib (compatibility version 0.0.0)\n\t@rpath/libclang_rt.asan_osx_dynamic.dylib (compatibility version 0.0.0)\n' "$2"
'''
# nm -u: the UBSan handlers a binary built with both groups calls (the
# combined mode checks that both groups were compiled in). $FAKE_NM_EMPTY
# makes it list none.
FAKE_NM = '''#!/bin/bash
[ -n "${FAKE_NM_EMPTY:-}" ] && exit 0
printf '___asan_init\\n___ubsan_handle_nullability_arg_v1\\n___ubsan_handle_nullability_arg\\n___ubsan_handle_implicit_conversion\\n'
'''
FAKE_PKILL = "#!/bin/sh\nexit 1\n"
FAKE_ATOS = ("#!/bin/sh\nskip=0\nfor a in \"$@\"; do\n  if [ $skip = 1 ]; then skip=0; continue; fi\n"
             "  case \"$a\" in -o|-l|-arch) skip=1;; 0x*) echo \"$a\";; esac\ndone\n")


class ScriptTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="sanitizer-tests-script-")
        self.addCleanup(shutil.rmtree, self.tmp)
        self.root = os.path.join(self.tmp, "root")
        tools = os.path.join(self.root, "tools", "swift_migration")
        os.makedirs(tools)
        for name in COPIED:
            shutil.copy2(os.path.join(TOOLS, name), tools)
        docs = os.path.join(self.root, "docs", "swift-migration")
        os.makedirs(docs)
        shutil.copy2(os.path.join(REPO, "docs", "swift-migration", "thread-baseline.tsv"), docs)
        # An empty baseline with the checked-in file's header: these tests
        # must not depend on which entries the real baseline holds.
        with open(os.path.join(REPO, "docs", "swift-migration", "nullability-baseline.tsv")) as f:
            lines = f.read().split("\n")
        header = next(i for i, line in enumerate(lines) if line and not line.startswith("#"))
        with open(os.path.join(docs, "nullability-baseline.tsv"), "w") as f:
            f.write("\n".join(lines[:header + 1]) + "\n")
        for d in ("xcstrings", "sources"):
            os.makedirs(os.path.join(self.root, d))
            with open(os.path.join(self.root, d, "Localizable.xcstrings"), "w") as f:
                f.write("{}\n")
        self.bin = os.path.join(self.tmp, "bin")
        os.makedirs(self.bin)
        for name, text in (("xcodebuild", FAKE_XCODEBUILD), ("otool", FAKE_OTOOL),
                           ("pkill", FAKE_PKILL), ("atos", FAKE_ATOS), ("nm", FAKE_NM)):
            path = os.path.join(self.bin, name)
            with open(path, "w") as f:
                f.write(text)
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        self.record = os.path.join(self.tmp, "record.jsonl")
        self.script = os.path.join(tools, "sanitizer_tests.sh")

    def run_script(self, *args, fixture=None, reports=(), test_status=0, hang=False, extra_env=None):
        """Runs the script; returns (exit status, output, recorded xcodebuild calls)."""
        env = self.script_env(fixture=fixture, reports=reports, test_status=test_status, hang=hang)
        env.update(extra_env or {})
        p = subprocess.run(["bash", self.script] + list(args), env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           universal_newlines=True, timeout=120)
        return p.returncode, p.stdout, self.calls()

    def calls(self):
        calls = []
        if os.path.exists(self.record):
            with open(self.record) as f:
                calls = [json.loads(line) for line in f]
        return calls

    def script_env(self, fixture=None, reports=(), test_status=0, hang=False):
        env = dict(os.environ)
        env["PATH"] = self.bin + os.pathsep + env["PATH"]
        env["FAKE_RECORD"] = self.record
        env["FAKE_ROOT"] = self.root
        env.pop("FAKE_FIXTURE", None)
        if fixture:
            env["FAKE_FIXTURE"] = fixture
        env["STUB_REPORTS"] = " ".join(os.path.join(THREAD_FIXTURES, r) for r in reports)
        env["STUB_TEST_STATUS"] = str(test_status)
        env.pop("SIGNED", None)
        env.pop("FAKE_HANG", None)
        env.pop("FAKE_NM_EMPTY", None)
        env.pop("FAKE_BUILD_STATUS", None)
        env.pop("TEST_RUNNER_ITERM2_SANITIZER_PROBE", None)
        if hang:
            env["FAKE_HANG"] = "1"
        self.lock = os.path.join(self.tmp, "locks", "whole-suite.lock")
        env["SWIFT_MIGRATION_SUITE_LOCK"] = self.lock
        env.pop("SWIFT_MIGRATION_SUITE_LOCK_HELD", None)
        # The build queue's lock, also in the temporary directory, never a
        # real checkout's.
        self.queue_lock = os.path.join(self.tmp, "lanes", "build-queue.lock")
        env["SWIFT_MIGRATION_BUILD_QUEUE_LOCK"] = self.queue_lock
        env.pop("SWIFT_MIGRATION_BUILD_QUEUE_HELD", None)
        # The free-space floor is off unless a test sets it, so that no test
        # depends on how full the machine's disk is.
        env["SWIFT_MIGRATION_MIN_FREE_GB"] = "0"
        return env

    @staticmethod
    def setting(call, name):
        values = [a.split("=", 1)[1] for a in call["args"] if a.startswith(name + "=")]
        assert len(values) == 1, (name, values)
        return values[0]


class IntegerModeTests(ScriptTestCase):
    """The integer and integer-sign modes: build flags and a run."""

    def test_integer_sign_build_flags(self):
        status, out, calls = self.run_script("integer-sign", "--build-only")
        self.assertEqual(status, 0, out)
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0]["args"][0], "build-for-testing")
        cflags = self.setting(calls[0], "OTHER_CFLAGS")
        self.assertIn("-fsanitize=" + INTEGER_GROUP + " -fsanitize-recover=" + INTEGER_GROUP, cflags)
        self.assertIn(SIGN_CFLAGS, cflags)
        self.assertIn("-fsanitize-ignorelist=", cflags)
        # The runtime is the same UBSan runtime the integer group links.
        self.assertEqual(self.setting(calls[0], "OTHER_LDFLAGS"), "$(inherited) -fsanitize=" + INTEGER_GROUP)
        # Its own build directory, so the integer mode's build is not rebuilt.
        self.assertEqual(self.setting(calls[0], "SYMROOT"),
                         os.path.join(self.root, "tmp", "sanitizers", "integer-sign", "Build"))

    def test_integer_mode_is_unchanged(self):
        status, out, calls = self.run_script("integer", "--build-only")
        self.assertEqual(status, 0, out)
        cflags = self.setting(calls[0], "OTHER_CFLAGS")
        self.assertIn("-fsanitize=" + INTEGER_GROUP, cflags)
        self.assertNotIn("implicit-integer-sign-change", cflags)
        self.assertEqual(self.setting(calls[0], "SYMROOT"),
                         os.path.join(self.root, "tmp", "sanitizers", "integer", "Build"))

    def test_integer_sign_run_collects_and_summarizes(self):
        status, out, calls = self.run_script("integer-sign", "ModernTests/SignProbeTests", fixture=SIGN_FIXTURE)
        self.assertEqual(status, 0, out)
        self.assertEqual([c["args"][0] for c in calls], ["build-for-testing", "test"])
        self.assertIn("-only-testing:ModernTests/SignProbeTests", calls[1]["args"])
        ubsan = calls[1]["ubsan"].split(":")
        self.assertIn("halt_on_error=0", ubsan)
        self.assertIn("report_error_type=1", ubsan)
        self.assertTrue(any(o.startswith("log_path=" + os.path.join(self.root, "tmp", "sanitizers", "runs",
                                                                    "integer-sign-"))
                            for o in ubsan), ubsan)
        self.assertIn("Reports: 4 at 4 location(s): 4 in scope, 0 in other code.", out)
        self.assertIn("implicit-integer-sign-change", out)
        runs = os.path.join(self.root, "tmp", "sanitizers", "runs")
        (run_dir,) = os.listdir(runs)
        with open(os.path.join(runs, run_dir, "summary.txt")) as f:
            summary = f.read()
        self.assertIn("Sign-change check: -fsanitize=implicit-integer-sign-change (through -Xclang)", summary)
        self.assertIn("Reports: 4 at 4 location(s)", summary)

    def test_unknown_mode_is_a_usage_error(self):
        status, out, calls = self.run_script("integer-signs", "--build-only")
        self.assertEqual(status, 2)
        self.assertEqual(calls, [])


class BuiltTreeRecordTests(ScriptTestCase):
    """The record of the tree a build compiled (built_tree.py), which gate_lints.py reads: written after a
    build that succeeded, and absent after one that failed and after a --no-build run."""

    def setUp(self):
        super().setUp()
        for args in (["init", "-q"], ["add", "-A"], ["commit", "-q", "-m", "start"]):
            subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t"] + args, cwd=self.root,
                           check=True, stdout=subprocess.DEVNULL)
        with open(os.path.join(self.root, "New.swift"), "w") as f:
            f.write("let x = 1\n")
        self.record_path = os.path.join(self.root, "tmp", "sanitizers", "nullability", "Build", "built-tree.json")

    def head(self):
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=self.root, check=True, stdout=subprocess.PIPE,
                              universal_newlines=True).stdout.strip()

    def test_a_build_that_succeeds_records_its_tree(self):
        status, out, _ = self.run_script("nullability", "--build-only")
        self.assertEqual(status, 0, out)
        with open(self.record_path) as f:
            record = json.load(f)
        self.assertEqual(record["head"], self.head())
        self.assertEqual(list(record["dirty"]), ["New.swift"])

    def test_a_build_that_fails_or_a_no_build_run_leaves_no_record(self):
        status, out, _ = self.run_script("nullability", "--build-only")
        self.assertTrue(os.path.exists(self.record_path), out)
        status, out, _ = self.run_script("nullability", "--build-only", extra_env={"FAKE_BUILD_STATUS": "65"})
        self.assertEqual(status, 65, out)
        self.assertFalse(os.path.exists(self.record_path), out)
        status, out, _ = self.run_script("nullability", "--build-only")
        self.assertTrue(os.path.exists(self.record_path), out)
        status, out, _ = self.run_script("nullability", "--no-build", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertFalse(os.path.exists(self.record_path), out)


class CollectTests(ScriptTestCase):
    """--collect applies to the nullability and thread modes only."""

    def test_collect_is_refused_for_integer_sign(self):
        status, out, calls = self.run_script("integer-sign", "--collect", "--build-only")
        self.assertEqual(status, 2)
        self.assertEqual(calls, [])

    def test_collect_is_refused_for_integer_and_plain(self):
        for mode in ("integer", "plain"):
            status, out, calls = self.run_script(mode, "--collect", "ModernTests/ProbeTests")
            self.assertEqual(status, 2, out)
            self.assertIn("--collect applies to the nullability and thread modes", out)
            self.assertEqual(calls, [])


class ThreadModeStatusTests(ScriptTestCase):
    """The thread mode exits 0 only if the tests passed and every report is
    in the baseline (docs/swift-migration/thread-baseline.tsv)."""

    def test_baseline_report_only_passes(self):
        status, out, _ = self.run_script("thread", "ModernTests/ProbeTests", reports=["tsan.metal"])
        self.assertEqual(status, 0, out)
        self.assertIn("Baseline: ", out)
        self.assertIn("Verdict: PASS: 0 report(s) outside the baseline, 0 unmatchable; 1 accepted.", out)

    def test_report_outside_baseline_fails(self):
        status, out, _ = self.run_script("thread", "ModernTests/ProbeTests",
                                         reports=["tsan.flag-across-writes-other-build"])
        self.assertEqual(status, 1, out)
        self.assertIn("Verdict: FAIL: 2 report(s) outside the baseline", out)
        self.assertIn("error: the thread sanitizer reported races outside the baseline", out)

    def test_unsymbolized_report_fails(self):
        status, out, _ = self.run_script("thread", "ModernTests/ProbeTests", reports=["tsan.metal-unsymbolized"])
        self.assertEqual(status, 1, out)
        self.assertIn("Unmatchable (these fail): 1 group(s)", out)

    def test_collect_does_not_fail_on_reports(self):
        status, out, _ = self.run_script("thread", "--collect", "ModernTests/ProbeTests",
                                         reports=["tsan.flag-across-writes-other-build"])
        self.assertEqual(status, 0, out)
        self.assertIn("Verdict (--collect, does not fail the run): FAIL", out)

    def test_test_failure_status_is_kept(self):
        status, out, _ = self.run_script("thread", "ModernTests/ProbeTests", reports=["tsan.metal"], test_status=65)
        self.assertEqual(status, 65, out)

    def test_no_reports_passes(self):
        status, out, _ = self.run_script("thread", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertIn("Verdict: PASS", out)


class SuiteOptionTests(ScriptTestCase):
    """--skip, --workers and --jobs, and the two-worker default of
    --parallel (the same cap as tools/run_tests.expect -parallel). The
    integer mode stands for all: the options do not depend on the mode."""

    @staticmethod
    def follows(call, flag):
        """The values that follow each occurrence of flag in call's arguments."""
        args = call["args"]
        return [args[i + 1] for i, a in enumerate(args) if a == flag and i + 1 < len(args)]

    def test_skip_is_passed_to_the_test_step_only(self):
        status, out, calls = self.run_script("integer", "--skip", "ModernTests/SlowTests",
                                             "--skip", "ModernTests/OtherTests/testHog")
        self.assertEqual(status, 0, out)
        build, test = calls
        self.assertEqual(build["args"][0], "build-for-testing")
        self.assertFalse([a for a in build["args"] if a.startswith("-skip-testing:")], build["args"])
        self.assertEqual([a for a in test["args"] if a.startswith("-skip-testing:")],
                         ["-skip-testing:ModernTests/SlowTests", "-skip-testing:ModernTests/OtherTests/testHog"])
        # No TEST: the whole suite, minus the skipped.
        self.assertFalse([a for a in test["args"] if a.startswith("-only-testing:")], test["args"])
        self.assertIn("Skipped: ModernTests/SlowTests ModernTests/OtherTests/testHog", out)

    def test_skip_combines_with_test_names(self):
        status, out, calls = self.run_script("integer", "ModernTests/ProbeTests", "--skip", "ModernTests/ProbeTests/testB")
        self.assertEqual(status, 0, out)
        test = calls[-1]["args"]
        self.assertIn("-only-testing:ModernTests/ProbeTests", test)
        self.assertIn("-skip-testing:ModernTests/ProbeTests/testB", test)

    def test_skip_works_with_no_build_and_collect(self):
        status, out, _ = self.run_script("nullability", "--build-only")
        self.assertEqual(status, 0, out)
        status, out, calls = self.run_script("nullability", "--no-build", "--collect", "--skip", "ModernTests/A")
        self.assertEqual(status, 0, out)
        self.assertEqual(calls[-1]["args"][0], "test")
        self.assertIn("-skip-testing:ModernTests/A", calls[-1]["args"])

    def test_bad_skip_is_a_usage_error(self):
        for args in (("--skip",), ("--skip", "SlowTests"), ("--skip", "ModernTests/"),
                     ("--skip", "ModernTests/A/b/c"), ("--skip", "--parallel")):
            status, out, calls = self.run_script("integer", *args)
            self.assertEqual(status, 2, (args, out))
            self.assertEqual(calls, [], args)

    def test_skip_with_build_only_is_a_usage_error(self):
        status, out, calls = self.run_script("integer", "--build-only", "--skip", "ModernTests/A")
        self.assertEqual(status, 2, out)
        self.assertIn("--skip and --workers apply to the test step", out)
        self.assertEqual(calls, [])

    def test_parallel_defaults_to_two_workers(self):
        status, out, calls = self.run_script("integer", "--parallel", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        test = calls[-1]
        self.assertEqual(self.follows(test, "-parallel-testing-enabled"), ["YES"])
        self.assertEqual(self.follows(test, "-parallel-testing-worker-count"), ["2"])
        self.assertEqual(self.follows(test, "-maximum-parallel-testing-workers"), ["2"])
        self.assertIn("Parallel: 2 workers.", out)

    def test_workers_changes_the_count(self):
        status, out, calls = self.run_script("integer", "--parallel", "--workers", "3", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        test = calls[-1]
        self.assertEqual(self.follows(test, "-parallel-testing-worker-count"), ["3"])
        self.assertEqual(self.follows(test, "-maximum-parallel-testing-workers"), ["3"])
        self.assertNotIn("-parallel-testing-worker-count", calls[0]["args"])

    def test_serial_run_has_no_worker_count(self):
        status, out, calls = self.run_script("integer", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        test = calls[-1]
        self.assertEqual(self.follows(test, "-parallel-testing-enabled"), ["NO"])
        self.assertNotIn("-parallel-testing-worker-count", test["args"])
        self.assertNotIn("-maximum-parallel-testing-workers", test["args"])

    def test_workers_without_parallel_is_a_usage_error(self):
        status, out, calls = self.run_script("integer", "--workers", "2", "ModernTests/ProbeTests")
        self.assertEqual(status, 2, out)
        self.assertIn("--workers needs --parallel", out)
        self.assertEqual(calls, [])

    def test_bad_counts_are_usage_errors(self):
        for option in ("--workers", "--jobs"):
            for value in ("0", "-1", "two", "2x", ""):
                status, out, calls = self.run_script("integer", "--parallel", option, value, "ModernTests/A")
                self.assertEqual(status, 2, (option, value, out))
                self.assertEqual(calls, [], (option, value))
            status, out, calls = self.run_script("integer", "--parallel", option)
            self.assertEqual(status, 2, (option, out))
            self.assertEqual(calls, [], option)

    def test_jobs_limits_the_build_and_the_test_step(self):
        status, out, calls = self.run_script("integer", "--jobs", "4", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertEqual([c["args"][0] for c in calls], ["build-for-testing", "test"])
        for call in calls:
            self.assertEqual(self.follows(call, "-jobs"), ["4"], call["args"])
        self.assertIn("Build jobs: at most 4.", out)

    def test_jobs_with_build_only(self):
        status, out, calls = self.run_script("thread", "--build-only", "--jobs", "2")
        self.assertEqual(status, 0, out)
        self.assertEqual(self.follows(calls[0], "-jobs"), ["2"])

    def test_no_jobs_by_default(self):
        status, out, calls = self.run_script("integer", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        for call in calls:
            self.assertNotIn("-jobs", call["args"])


NULLABILITY_FIXTURE = os.path.join(HERE, "fixtures", "sanitizer_summary", "ubsan.launch-nullability")


class NullabilityFailureTests(ScriptTestCase):
    """How the nullability mode behaves on a violation. A whole-suite run
    (no TEST names) never aborts: the runtime recovers, every report goes to
    a file, and the run fails on any report the suppressions do not hide,
    naming the tests. A targeted run aborts the test host on the first such
    report, unless --recover, and exits with _exit (abort_on_error=0), not
    abort, so that macOS writes no crash report."""

    @staticmethod
    def options(call):
        return call["ubsan"].split(":")

    def test_whole_suite_does_not_abort(self):
        status, out, calls = self.run_script("nullability")
        self.assertEqual(status, 0, out)
        options = self.options(calls[-1])
        self.assertIn("halt_on_error=0", options)
        self.assertTrue(any(o.startswith("suppressions=") for o in options), options)
        self.assertIn("Verdict: PASS: no report outside the baseline; 0 report(s) accepted by it.", out)
        self.assertIn("Whole suite: violations do not abort the test host", out)

    def test_a_bare_target_name_is_the_whole_suite(self):
        for tests in (("ModernTests",), ("ModernTests", "ModernTests/ProbeTests")):
            status, out, calls = self.run_script("nullability", *tests)
            self.assertEqual(status, 0, (tests, out))
            self.assertIn("halt_on_error=0", self.options(calls[-1]), tests)
            self.assertIn("Whole suite: violations do not abort the test host", out)
            os.remove(self.record)

    def test_whole_suite_minus_skips_does_not_abort(self):
        status, out, calls = self.run_script("nullability", "--skip", "ModernTests/SlowTests")
        self.assertEqual(status, 0, out)
        self.assertIn("halt_on_error=0", self.options(calls[-1]))

    def test_targeted_run_aborts_without_a_crash_report(self):
        status, out, calls = self.run_script("nullability", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        options = self.options(calls[-1])
        self.assertIn("halt_on_error=1", options)
        self.assertIn("abort_on_error=0", options)
        self.assertTrue(any(o.startswith("suppressions=") for o in options), options)

    def test_recover_for_a_targeted_run(self):
        status, out, calls = self.run_script("nullability", "--recover", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        options = self.options(calls[-1])
        self.assertIn("halt_on_error=0", options)
        self.assertNotIn("halt_on_error=1", options)
        self.assertTrue(any(o.startswith("suppressions=") for o in options), options)

    def test_reports_fail_the_run_and_name_their_tests(self):
        status, out, _ = self.run_script("nullability", fixture=NULLABILITY_FIXTURE)
        self.assertEqual(status, 1, out)
        self.assertIn("Verdict: FAIL: 9 report(s) at 9 location(s) outside the baseline; 0 report(s) accepted by it.", out)
        self.assertIn("tests:    SanitizerProbeTests.testNullabilityProbe", out)
        self.assertIn("error: the nullability run failed its verdict: reports outside the baseline", out)

    def test_a_baseline_written_from_a_collect_run_accepts_its_reports(self):
        status, out, _ = self.run_script("nullability", "--collect", fixture=NULLABILITY_FIXTURE)
        self.assertEqual(status, 0, out)
        runs = os.path.join(self.root, "tmp", "sanitizers", "runs")
        (run_dir,) = os.listdir(runs)
        baseline = os.path.join(self.root, "docs", "swift-migration", "nullability-baseline.tsv")
        p = subprocess.run(["python3", "-B", os.path.join(self.root, "tools", "swift_migration", "sanitizer_summary.py"),
                            "--root", self.root, "--write-nullability-baseline", baseline,
                            os.path.join(runs, run_dir, "reports")],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, timeout=60)
        self.assertEqual(p.returncode, 0, p.stdout)
        # Nine locations, six keys: several are in one function with one
        # message (iTermVariables.m lines 422 and 442, for example).
        self.assertIn("Wrote 6 entries", p.stdout)
        status, out, _ = self.run_script("nullability", fixture=NULLABILITY_FIXTURE)
        self.assertEqual(status, 0, out)
        self.assertIn("Baseline: %s (6 entries)" % baseline, out)
        self.assertIn("Verdict: PASS: no report outside the baseline; 9 report(s) accepted by it.", out)

    def test_reports_fail_a_targeted_aborting_run_too(self):
        status, out, _ = self.run_script("nullability", "ModernTests/ProbeTests", fixture=NULLABILITY_FIXTURE)
        self.assertEqual(status, 1, out)
        self.assertIn("Verdict: FAIL: 9 report(s)", out)

    def test_collect_keeps_its_meaning(self):
        status, out, calls = self.run_script("nullability", "--collect", fixture=NULLABILITY_FIXTURE)
        self.assertEqual(status, 0, out)
        options = self.options(calls[-1])
        self.assertIn("halt_on_error=0", options)
        self.assertFalse(any(o.startswith("suppressions=") for o in options), options)
        self.assertIn("Verdict (--collect, does not fail the run): FAIL: 9 report(s)", out)

    def test_recover_is_refused_elsewhere(self):
        for args in (("integer", "--recover", "ModernTests/A"), ("nullability", "--recover", "--collect"),
                     ("thread", "--recover")):
            status, out, calls = self.run_script(*args)
            self.assertEqual(status, 2, (args, out))
            self.assertEqual(calls, [], args)

    def test_integer_mode_does_not_fail_on_reports(self):
        # Only the nullability mode fails on a report; integer collects.
        status, out, _ = self.run_script("integer-sign", "ModernTests/SignProbeTests", fixture=SIGN_FIXTURE)
        self.assertEqual(status, 0, out)
        self.assertNotIn("Verdict:", out)


COMBINED_FIXTURE = os.path.join(HERE, "fixtures", "sanitizer_combined", "ubsan.4101")
INTEGER_FIXTURE = os.path.join(HERE, "fixtures", "sanitizer_summary", "ubsan.probe-integer")
COMBINED_GROUPS = "nullability," + INTEGER_GROUP


class CombinedModeTests(ScriptTestCase):
    """The combined mode (the owner, 2026-11-26): the test plan's normal
    configuration, address sanitizer on, plus the nullability and integer
    groups, recovering, in one build and one run, with three verdicts."""

    def run_dir(self):
        runs = os.path.join(self.root, "tmp", "sanitizers", "runs")
        (run_dir,) = os.listdir(runs)
        return os.path.join(runs, run_dir)

    def test_build_keeps_the_address_sanitizer_and_adds_both_groups(self):
        status, out, calls = self.run_script("combined", "--build-only")
        self.assertEqual(status, 0, out)
        (call,) = calls
        args = call["args"]
        self.assertEqual(args[0], "build-for-testing")
        # The address sanitizer is on, as tools/run_tests.expect -asan has
        # it; build-for-testing does not take it from the plan (a real build
        # on 2026-11-26 linked no ASan runtime without these), so it is
        # given on both steps.
        self.assertEqual(SuiteOptionTests.follows(call, "-enableAddressSanitizer"), ["YES"])
        self.assertEqual(self.setting(call, "ENABLE_ADDRESS_SANITIZER"), "YES")
        self.assertEqual(SuiteOptionTests.follows(call, "-enableUndefinedBehaviorSanitizer"), ["NO"])
        cflags = self.setting(call, "OTHER_CFLAGS")
        self.assertIn("-fsanitize=%s -fsanitize-recover=%s" % (COMBINED_GROUPS, COMBINED_GROUPS), cflags)
        self.assertEqual(self.setting(call, "OTHER_LDFLAGS"), "$(inherited) -fsanitize=" + COMBINED_GROUPS)
        build = os.path.join(self.root, "tmp", "sanitizers", "combined")
        self.assertEqual(self.setting(call, "SYMROOT"), os.path.join(build, "Build"))
        self.assertIn("Runtime check: iTerm2.debug.dylib links ", out)
        self.assertIn("UBSan check: iTerm2.debug.dylib calls ___ubsan_handle_nullability_arg and "
                      "___ubsan_handle_implicit_conversion", out)

    def test_the_ignore_list_exempts_files_from_the_ubsan_groups_only(self):
        status, out, calls = self.run_script("combined", "--build-only")
        self.assertEqual(status, 0, out)
        cflags = self.setting(calls[0], "OTHER_CFLAGS")
        generated = os.path.join(self.root, "tmp", "sanitizers", "combined", "sanitizer_ignorelist_ubsan_only.txt")
        self.assertIn("-fsanitize-ignorelist=" + generated, cflags)
        with open(generated) as f:
            lines = [l.rstrip("\n") for l in f]
        entries = [l for l in lines if l.strip() and not l.startswith("#")]
        self.assertEqual(entries[0], "[{%s}]" % COMBINED_GROUPS)
        with open(os.path.join(self.root, "tools", "swift_migration", "sanitizer_ignorelist.txt")) as f:
            original = [l.rstrip("\n") for l in f if l.strip() and not l.startswith("#")]
        self.assertEqual(entries[1:], original)
        # Rewritten only when it would change, so an incremental build
        # sees the same file.
        before = os.stat(generated).st_mtime_ns
        time.sleep(0.01)
        status, out, _ = self.run_script("combined", "--build-only")
        self.assertEqual(status, 0, out)
        self.assertEqual(os.stat(generated).st_mtime_ns, before)

    def test_other_modes_still_turn_the_address_sanitizer_off(self):
        for mode in ("nullability", "integer", "thread", "plain"):
            if os.path.exists(self.record):
                os.remove(self.record)
            self.run_script(mode, "--build-only")
            call = self.calls()[0]
            self.assertEqual(SuiteOptionTests.follows(call, "-enableAddressSanitizer"), ["NO"], mode)
            self.assertEqual(self.setting(call, "ENABLE_ADDRESS_SANITIZER"), "NO", mode)

    def test_missing_ubsan_handlers_fail_the_build_check(self):
        status, out, _ = self.run_script("combined", "--build-only", extra_env={"FAKE_NM_EMPTY": "1"})
        self.assertEqual(status, 1, out)
        self.assertIn("does not call ___ubsan_handle_nullability_arg", out)

    def test_a_whole_suite_recovers_and_passes(self):
        status, out, calls = self.run_script("combined", "--parallel", fixture=INTEGER_FIXTURE)
        self.assertEqual(status, 0, out)
        test = calls[-1]
        options = test["ubsan"].split(":")
        self.assertIn("halt_on_error=0", options)
        self.assertIn("report_error_type=1", options)
        self.assertTrue(any(o.startswith("suppressions=") for o in options), options)
        self.assertTrue(any(o.startswith("log_path=" + os.path.join(self.root, "tmp", "sanitizers", "runs",
                                                                    "combined-")) for o in options), options)
        self.assertTrue(test["held"].endswith(":" + self.lock), test)
        self.assertEqual(SuiteOptionTests.follows(test, "-parallel-testing-worker-count"), ["2"])
        self.assertEqual(SuiteOptionTests.follows(test, "-default-test-execution-time-allowance"), ["120"])
        self.assertIn("Verdict: PASS: no nullability report outside the baseline; 0 report(s) accepted by it.", out)
        self.assertIn("  tests:       PASS (xcodebuild status 0)", out)
        self.assertIn("  nullability: PASS", out)
        self.assertIn("  integer:     informational: 2 report(s) at 2 location(s), 0 in the migration's scope", out)
        self.assertEqual(out.rstrip("\n").splitlines()[-1], "Combined verdict: PASS")
        with open(os.path.join(self.run_dir(), "verdicts.txt")) as f:
            self.assertEqual(f.read().splitlines()[:3], ["tests=PASS", "nullability=PASS", "integer=2"])
        with open(os.path.join(self.run_dir(), "summary.txt")) as f:
            self.assertIn("Combined verdict: PASS", f.read())

    def test_a_targeted_run_recovers_too(self):
        status, out, calls = self.run_script("combined", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertIn("halt_on_error=0", calls[-1]["ubsan"].split(":"))
        self.assertEqual(calls[-1]["held"], "")

    def test_a_nullability_report_fails_with_status_1(self):
        status, out, _ = self.run_script("combined", fixture=COMBINED_FIXTURE)
        self.assertEqual(status, 1, out)
        self.assertIn("Verdict: FAIL: 3 nullability report(s) at 3 location(s) outside the baseline", out)
        self.assertIn("  nullability: FAIL", out)
        self.assertIn("  integer:     informational: 7 report(s) at 7 location(s), 7 in the migration's scope", out)
        self.assertEqual(out.rstrip("\n").splitlines()[-1], "Combined verdict: FAIL (nullability)")

    def test_a_test_failure_keeps_xcodebuilds_status(self):
        status, out, _ = self.run_script("combined", fixture=INTEGER_FIXTURE, test_status=65)
        self.assertEqual(status, 65, out)
        self.assertIn("  tests:       FAIL (xcodebuild status 65)", out)
        self.assertEqual(out.rstrip("\n").splitlines()[-1], "Combined verdict: FAIL (tests)")

    def test_both_failing_is_status_4(self):
        status, out, _ = self.run_script("combined", fixture=COMBINED_FIXTURE, test_status=65)
        self.assertEqual(status, 4, out)
        self.assertEqual(out.rstrip("\n").splitlines()[-1], "Combined verdict: FAIL (tests and nullability)")
        with open(os.path.join(self.run_dir(), "verdicts.txt")) as f:
            self.assertEqual(f.read().splitlines()[:3], ["tests=FAIL", "nullability=FAIL", "integer=7"])

    def test_collect_makes_the_nullability_verdict_informational(self):
        status, out, _ = self.run_script("combined", "--collect", fixture=COMBINED_FIXTURE)
        self.assertEqual(status, 0, out)
        self.assertIn("Verdict (--collect, does not fail the run): FAIL: 3 nullability report(s)", out)
        self.assertIn("  nullability: FAIL (--collect: informational)", out)
        self.assertEqual(out.rstrip("\n").splitlines()[-1], "Combined verdict: PASS (--collect)")

    def test_recover_and_probe_are_refused(self):
        for args in (("combined", "--recover"), ("combined", "--probe", "ModernTests/SanitizerProbeTests")):
            status, out, calls = self.run_script(*args)
            self.assertEqual(status, 2, (args, out))
            self.assertEqual(calls, [], args)

    def test_the_header_says_how_to_isolate_a_failure(self):
        status, out, _ = self.run_script("--help")
        self.assertEqual(status, 0)
        self.assertIn("rerun that test class under one sanitizer alone", " ".join(out.split()))


class StallAndLockTests(ScriptTestCase):
    """The stall watchdog of the test step (2026-11-24: five test hosts in
    three sanitized whole suites hung, each in a test that waits with no
    deadline, and nothing stopped them) and the whole-suite lock (one whole
    suite at a time on the machine)."""

    def hold_lock(self, label):
        """Takes the test's whole-suite lock in this process, as another run
        would; released at cleanup (release twice is harmless)."""
        import sys
        if TOOLS not in sys.path:
            sys.path.insert(0, TOOLS)
        import suite_guard
        self.script_env()  # sets self.lock
        lock = suite_guard.SuiteLock(self.lock)
        self.assertTrue(lock.acquire(label, ["xcodebuild", "test"], wait=False))
        self.addCleanup(lock.release)
        return lock

    def run_dir(self):
        runs = os.path.join(self.root, "tmp", "sanitizers", "runs")
        (run_dir,) = os.listdir(runs)
        return os.path.join(runs, run_dir)

    def test_a_silent_test_step_is_stopped_and_reported(self):
        status, out, calls = self.run_script("thread", "--stall-seconds", "2", "ModernTests/ProbeTests", hang=True)
        self.assertEqual(status, 124, out)
        self.assertIn("looks stalled (--stall-seconds 2): no test progress for 2 seconds", out)
        self.assertIn("stalled and was stopped by the watchdog (status 124)", out)
        with open(os.path.join(self.run_dir(), "summary.txt")) as f:
            summary = f.read()
        self.assertIn("STALLED", summary)
        self.assertIn("in progress (log): -[ProbeTests testHang]", summary)
        self.assertIn("The sanitizer summary was not made", summary)
        self.assertNotIn("Verdict:", summary)
        for name in ("stall.txt", "processes.txt", "memory.txt", "log-tail.txt", "in-progress.txt", "hosts.txt"):
            self.assertTrue(os.path.exists(os.path.join(self.run_dir(), "stall", name)), name)
        # The silent xcodebuild was killed.
        with open(os.path.join(self.tmp, "hang.pid")) as f:
            pid = int(f.read())
        for _ in range(200):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                break
            time.sleep(0.05)
        else:
            self.fail("the stand-in xcodebuild %d is still running" % pid)

    def test_the_allowance_and_the_watchdog_behind_it_by_default(self):
        # A per-test allowance of 120 seconds (300 under the thread
        # sanitizer), and the watchdog 300 seconds behind it.
        for mode, allowance, stall in (("integer", "120", "420"), ("thread", "300", "600")):
            if os.path.exists(self.record):
                os.remove(self.record)
            status, out, calls = self.run_script(mode, "ModernTests/ProbeTests")
            self.assertEqual(status, 0, out)
            test = calls[-1]["args"]
            self.assertEqual(SuiteOptionTests.follows({"args": test}, "-test-timeouts-enabled"), ["YES"])
            self.assertEqual(SuiteOptionTests.follows({"args": test}, "-default-test-execution-time-allowance"),
                             [allowance])
            self.assertEqual(SuiteOptionTests.follows({"args": test}, "-maximum-test-execution-time-allowance"),
                             [allowance])
            self.assertNotIn("-test-timeouts-enabled", calls[0]["args"])
            self.assertIn("Test time allowance: %s seconds per test" % allowance, out)
            self.assertIn("Stall watchdog: the test step is stopped after %s seconds with no test progress." % stall,
                          out)

    def test_the_allowances_are_options(self):
        status, out, calls = self.run_script("integer", "--test-allowance-seconds", "120",
                                             "--max-test-allowance-seconds", "240", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        test = {"args": calls[-1]["args"]}
        self.assertEqual(SuiteOptionTests.follows(test, "-default-test-execution-time-allowance"), ["120"])
        self.assertEqual(SuiteOptionTests.follows(test, "-maximum-test-execution-time-allowance"), ["240"])
        self.assertIn("Stall watchdog: the test step is stopped after 540 seconds", out)
        os.remove(self.record)
        status, out, calls = self.run_script("integer", "--test-allowance-seconds", "0", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertNotIn("-test-timeouts-enabled", calls[-1]["args"])
        self.assertIn("Test time allowance: off", out)
        self.assertIn("stopped after 600 seconds", out)
        status, out, calls = self.run_script("integer", "--test-allowance-seconds", "300",
                                             "--max-test-allowance-seconds", "60", "ModernTests/A")
        self.assertEqual(status, 2, out)

    def test_the_test_step_writes_its_result_bundle_into_the_run(self):
        status, out, calls = self.run_script("integer", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        (bundle,) = SuiteOptionTests.follows({"args": calls[-1]["args"]}, "-resultBundlePath")
        self.assertEqual(bundle, os.path.join(self.run_dir(), "results", "test.xcresult"))

    def test_the_script_holds_the_build_queue(self):
        # sanitizer_tests.sh puts itself through build_queue.py, so its
        # builds and test runs hold the checkout's queue however it was
        # started (orchestration.md section 3).
        status, out, calls = self.run_script("integer", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertTrue(calls)
        for call in calls:
            self.assertTrue(call["queue"].endswith(":" + self.queue_lock), call)

    def test_no_build_queue_runs_outside_the_queue(self):
        # The session's starting baseline, whole_suite.sh --no-build-queue,
        # runs beside the authors' queued builds (orchestration.md section
        # 1, step 4).
        status, out, calls = self.run_script("integer", "--no-build-queue", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertTrue(calls)
        for call in calls:
            self.assertEqual(call["queue"], "", call)

    def test_tests_over_the_allowance_are_counted_apart(self):
        env = self.script_env()
        env["FAKE_TIMEOUT"] = "1"
        p = subprocess.run(["bash", self.script, "integer", "ModernTests/ProbeTests"], env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, timeout=120)
        heading = "Tests that exceeded or probably exceeded their time allowance: 1 (1 exceeded, 0 probably)"
        self.assertIn(heading, p.stdout)
        self.assertIn("-[ProbeTests testA] (exceeded its allowance of 1 minute)", p.stdout)
        with open(os.path.join(self.run_dir(), "summary.txt")) as f:
            self.assertIn(heading, f.read())
        os.remove(self.record)
        import shutil as _shutil
        _shutil.rmtree(os.path.join(self.root, "tmp", "sanitizers", "runs"))
        status, out, _ = self.run_script("integer", "ModernTests/ProbeTests")
        self.assertNotIn("exceeded their time allowance", out)

    def test_thread_with_parallel_is_refused(self):
        for args in (("thread", "--parallel"), ("thread", "--parallel", "ModernTests/A"),
                     ("thread", "--parallel", "--workers", "2")):
            status, out, calls = self.run_script(*args)
            self.assertEqual(status, 2, (args, out))
            self.assertIn("the thread mode runs serially", out)
            self.assertIn("thread-baseline.md section 4", out)
            self.assertEqual(calls, [], args)

    def test_stall_seconds_zero_turns_it_off(self):
        status, out, _ = self.run_script("integer", "--stall-seconds", "0", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertIn("Stall watchdog: off (--stall-seconds 0).", out)

    def test_bad_stall_seconds_are_usage_errors(self):
        for option in ("--stall-seconds", "--test-allowance-seconds", "--max-test-allowance-seconds"):
            for value in ("x", "-1", "1.5"):
                status, out, calls = self.run_script("integer", option, value, "ModernTests/A")
                self.assertEqual(status, 2, (option, value, out))
                self.assertEqual(calls, [], (option, value))

    def test_the_pid_comes_first(self):
        status, out, _ = self.run_script("integer", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertRegex(out.splitlines()[0], r"^sanitizer_tests\.sh: pid [0-9]+$")

    def test_a_whole_suite_holds_the_lock_and_a_targeted_run_does_not(self):
        status, out, calls = self.run_script("nullability")
        self.assertEqual(status, 0, out)
        self.assertEqual(calls[0]["held"], "", "the build step does not take the lock")
        self.assertTrue(calls[-1]["held"].endswith(":" + self.lock), calls[-1])
        self.assertIn("Whole-suite lock: held for the test step", out)
        os.remove(self.record)
        status, out, calls = self.run_script("nullability", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        self.assertEqual(calls[-1]["held"], "")
        self.assertNotIn("Whole-suite lock", out)

    def test_no_wait_fails_naming_the_holder(self):
        self.hold_lock("another lane's thread suite")
        status, out, calls = self.run_script("thread", "--no-wait")
        self.assertEqual(status, 75, out)
        self.assertIn("another lane's thread suite", out)
        self.assertIn("pid %d" % os.getpid(), out)
        self.assertEqual([c["args"][0] for c in calls], ["build-for-testing"])

    def test_a_whole_suite_waits_for_the_holder(self):
        lock = self.hold_lock("the first suite")
        out_path = os.path.join(self.tmp, "second.out")
        with open(out_path, "w") as out:
            p = subprocess.Popen(["bash", self.script, "integer"], env=self.script_env(),
                                 stdout=out, stderr=subprocess.STDOUT)
        self.addCleanup(lambda: p.poll() is None and (p.kill(), p.wait()))

        def text():
            with open(out_path) as f:
                return f.read()
        for _ in range(1200):
            if "waiting for the whole-suite lock" in text() or p.poll() is not None:
                break
            time.sleep(0.05)
        self.assertIn("waiting for the whole-suite lock", text())
        self.assertIn("the first suite", text())
        self.assertEqual([c["args"][0] for c in self.calls()], ["build-for-testing"])
        lock.release()
        self.assertEqual(p.wait(timeout=120), 0, text())
        self.assertEqual([c["args"][0] for c in self.calls()], ["build-for-testing", "test"])


class WholeSuiteLedgerTests(ScriptTestCase):
    """A nullability whole suite started by whole_suite.sh (which sets
    SWIFT_MIGRATION_RECORD_WHOLE_SUITE=1) records its result in the closing
    checks' ledger by the content of the checkout's index, so that a later
    session may skip its starting baseline on the same code. The temporary
    root is made a throwaway repository here, with the owner's git
    configuration ignored, and the ledger is a file in the test's temporary
    directory."""

    GIT_ENV = {"GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
               "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
               "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid"}

    def setUp(self):
        super().setUp()
        shutil.copy2(os.path.join(TOOLS, "closing_ledger.py"), os.path.join(self.root, "tools", "swift_migration"))
        with open(os.path.join(self.root, ".gitignore"), "w") as f:
            f.write("/tmp/\n")
        self.git("init", "-q", "-b", "master")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "Start")
        self.ledger = os.path.join(self.tmp, "state", "ledger.jsonl")

    def git(self, *args):
        env = dict(os.environ, **self.GIT_ENV)
        return subprocess.run(["git", "-C", self.root] + list(args), env=env, check=True,
                              stdout=subprocess.PIPE, universal_newlines=True).stdout.strip()

    def run_recorded(self, *args, record="1", **kw):
        extra = {"SWIFT_MIGRATION_CLOSING_LEDGER": self.ledger}
        if record:
            extra["SWIFT_MIGRATION_RECORD_WHOLE_SUITE"] = record
        return self.run_script(*args, extra_env=extra, **kw)

    def records(self):
        if not os.path.exists(self.ledger):
            return []
        with open(self.ledger) as f:
            return [json.loads(line) for line in f]

    def code(self):
        import sys
        if TOOLS not in sys.path:
            sys.path.insert(0, TOOLS)
        import closing_ledger
        return closing_ledger.code_fingerprint(self.root, "HEAD")

    def test_a_passing_whole_suite_records_a_pass_on_the_checkout_code(self):
        status, out, _ = self.run_recorded("nullability", "--parallel")
        self.assertEqual(status, 0, out)
        (rec,) = self.records()
        self.assertEqual((rec["check"], rec["verdict"], rec["source"]), ("whole_suite", "pass", "whole_suite.sh"))
        self.assertEqual(rec["code"], self.code())
        self.assertEqual(rec["counts"]["tests_executed"], 1)
        self.assertTrue(rec["log"].endswith("summary.txt"), rec["log"])

    def test_a_staged_change_is_recorded_by_its_content(self):
        # The gate's assembled tree in the full-suite lane is staged, not committed.
        with open(os.path.join(self.root, "sources", "New.m"), "w") as f:
            f.write("int n;\n")
        self.git("add", "-A")
        status, out, _ = self.run_recorded("nullability", "--parallel")
        self.assertEqual(status, 0, out)
        (rec,) = self.records()
        self.assertEqual(rec["verdict"], "pass")
        self.git("commit", "-q", "-m", "Land it")
        self.assertEqual(rec["code"], self.code())

    def test_failed_tests_record_a_failure(self):
        status, out, _ = self.run_recorded("nullability", "--parallel", test_status=65)
        self.assertEqual(status, 65, out)
        self.assertEqual([r["verdict"] for r in self.records()], ["fail"])

    def test_a_stall_records_a_stall(self):
        status, out, _ = self.run_recorded("nullability", "--stall-seconds", "2", hang=True)
        self.assertEqual(status, 124, out)
        self.assertEqual([r["verdict"] for r in self.records()], ["stalled"])

    def test_an_unstaged_change_records_nothing(self):
        with open(os.path.join(self.root, "sources", "Localizable.xcstrings"), "a") as f:
            f.write("\n")
        with open(os.path.join(self.root, "xcstrings", "Localizable.xcstrings"), "a") as f:
            f.write("\n")
        status, out, _ = self.run_recorded("nullability", "--parallel")
        self.assertEqual(status, 0, out)
        self.assertEqual(self.records(), [])
        self.assertIn("will not be recorded in the closing checks' ledger", out)

    def test_only_a_whole_suite_run_for_whole_suite_sh_is_recorded(self):
        for args, record in ((("nullability", "--parallel"), ""),
                             (("nullability", "ModernTests/ProbeTests"), "1"),
                             (("nullability", "ModernTests"), "1"),
                             (("nullability", "--skip", "ModernTests/SlowTests"), "1"),
                             (("nullability", "--collect"), "1"),
                             (("nullability", "--parallel", "--no-build"), "1"),
                             (("integer", "--parallel"), "1")):
            with self.subTest(args=args, record=record):
                status, out, _ = self.run_recorded(*args, record=record)
                self.assertEqual(status, 0, out)
                self.assertEqual(self.records(), [])


class SanitizerAppJobsTests(ScriptTestCase):
    """sanitizer_app.sh --jobs N: xcodebuild -jobs N."""

    def setUp(self):
        super().setUp()
        tools = os.path.dirname(self.script)
        shutil.copy2(os.path.join(TOOLS, "sanitizer_app.sh"), tools)
        os.makedirs(os.path.join(self.root, "plists"))
        with open(os.path.join(self.root, "plists", "dev-iTerm2.plist"), "w") as f:
            f.write("dev\n")
        self.script = os.path.join(tools, "sanitizer_app.sh")

    def test_jobs(self):
        status, out, calls = self.run_script("--jobs", "3")
        self.assertEqual(status, 0, out)
        (call,) = calls
        self.assertEqual(call["args"][0], "build")
        self.assertEqual(SuiteOptionTests.follows(call, "-jobs"), ["3"])

    def test_no_jobs_by_default(self):
        status, out, calls = self.run_script()
        self.assertEqual(status, 0, out)
        self.assertNotIn("-jobs", calls[0]["args"])

    def test_bad_jobs_and_unknown_arguments(self):
        for args in (("--jobs",), ("--jobs", "0"), ("--frob",)):
            status, out, calls = self.run_script(*args)
            self.assertEqual(status, 2, (args, out))
            self.assertEqual(calls, [], args)

    def test_default_build_has_both_groups_and_no_sign_change(self):
        status, out, calls = self.run_script()
        self.assertEqual(status, 0, out)
        (call,) = calls
        cflags = self.setting(call, "OTHER_CFLAGS")
        both = "nullability," + INTEGER_GROUP
        self.assertIn("-fsanitize=" + both + " -fsanitize-recover=" + both, cflags)
        self.assertNotIn("implicit-integer-sign-change", cflags)
        self.assertEqual(self.setting(call, "SYMROOT"),
                         os.path.join(self.root, "tmp", "sanitizers", "app", "Build"))

    def test_integer_sign_builds_the_integer_sign_modes_checks(self):
        # The flags of sanitizer_tests.sh's integer-sign mode, for the iTerm2
        # scheme, in a build directory of its own, without the nullability
        # group.
        status, out, calls = self.run_script("--integer-sign", "--jobs", "2")
        self.assertEqual(status, 0, out)
        (call,) = calls
        self.assertEqual(call["args"][0], "build")
        self.assertEqual(SuiteOptionTests.follows(call, "-scheme"), ["iTerm2"])
        self.assertEqual(SuiteOptionTests.follows(call, "-jobs"), ["2"])
        cflags = self.setting(call, "OTHER_CFLAGS")
        self.assertIn("-fsanitize=" + INTEGER_GROUP + " -fsanitize-recover=" + INTEGER_GROUP, cflags)
        self.assertIn(SIGN_CFLAGS, cflags)
        self.assertIn("-fsanitize-ignorelist=", cflags)
        self.assertNotIn("nullability", cflags)
        self.assertEqual(self.setting(call, "OTHER_LDFLAGS"), "$(inherited) -fsanitize=" + INTEGER_GROUP)
        self.assertEqual(self.setting(call, "SYMROOT"),
                         os.path.join(self.root, "tmp", "sanitizers", "app-integer-sign", "Build"))
        self.assertIn(os.path.join("app-integer-sign", "Build", "Development", "iTerm2.app"), out)


# An otool that writes its lines one at a time, the matching line first, then
# about a megabyte more: far more than a pipe holds, so once a reader that
# stopped at the first match (grep -q) has gone, the later writes fail with
# SIGPIPE every time. This is what exposed the race in san_check_runtime.
SLOW_OTOOL = '''#!/bin/bash
echo "$2:"
echo "	@rpath/libclang_rt.%s_osx_dynamic.dylib (compatibility version 0.0.0)"
for i in $(seq 1 20000); do
    echo "	/usr/lib/libfiller$i.dylib (compatibility version 1.0.0, current version 1.0.0)"
done
'''


class RuntimeCheckTests(ScriptTestCase):
    """The runtime checks of sanitizer_common.sh read all of otool's output:
    a check must not depend on whether otool finished writing before grep
    found its line (pipefail would turn otool's SIGPIPE into the pipeline's
    status)."""

    def use_otool(self, runtime):
        path = os.path.join(self.bin, "otool")
        with open(path, "w") as f:
            f.write(SLOW_OTOOL % runtime)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)

    def test_runtime_found_first_is_found(self):
        self.use_otool("tsan")
        status, out, _ = self.run_script("thread", "--build-only")
        self.assertEqual(status, 0, out)
        self.assertIn("Runtime check: iTerm2.debug.dylib links libclang_rt.tsan_osx_dynamic.dylib", out)

    def test_plain_build_linking_a_runtime_is_refused(self):
        self.use_otool("ubsan")
        status, out, _ = self.run_script("plain", "--build-only")
        self.assertEqual(status, 1, out)
        self.assertIn("links a sanitizer runtime: libclang_rt.ubsan_osx_dynamic.dylib", out)


class ScratchTests(ScriptTestCase):
    """Old run folders are pruned when a run starts, and a whole suite does
    not start below the free-space floor (decisions.md, 2027-01-01)."""

    def test_a_run_keeps_the_newest_three_earlier_runs_of_each_mode(self):
        runs = os.path.join(self.root, "tmp", "sanitizers", "runs")
        old = ["nullability-2026122%d-010000" % i for i in range(1, 6)]
        other = ["thread-2026120%d-010000" % i for i in range(1, 6)]
        for name in old + other:
            os.makedirs(os.path.join(runs, name, "reports"))
        status, out, _ = self.run_script("nullability", "ModernTests/ProbeTests")
        self.assertEqual(status, 0, out)
        left = sorted(os.listdir(runs))
        new = [n for n in left if n not in old + other]
        self.assertEqual(len(new), 1, left)
        self.assertTrue(new[0].startswith("nullability-"), new)
        self.assertEqual(left, sorted(old[2:] + other[2:] + new))

    def test_a_whole_suite_below_the_floor_does_not_start(self):
        status, out, calls = self.run_script("nullability", extra_env={"SWIFT_MIGRATION_MIN_FREE_GB": "1000000000"})
        self.assertEqual(status, 28, out)
        self.assertIn("below the floor", out)
        self.assertEqual(calls, [])

    def test_a_targeted_run_below_the_floor_still_runs(self):
        status, out, calls = self.run_script("nullability", "ModernTests/ProbeTests",
                                             extra_env={"SWIFT_MIGRATION_MIN_FREE_GB": "1000000000"})
        self.assertEqual(status, 0, out)
        self.assertTrue(calls)


if __name__ == "__main__":
    unittest.main()
