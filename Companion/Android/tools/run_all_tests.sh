#!/bin/bash
# Runs every Android check that needs no device: the unit tests of all modules,
# the app's lint (warnings are errors), and, when COMPANION_RELAY_DIR names a
# checkout of the Node relay, the live relay test against a local relay.
#
# Usage: Companion/Android/tools/run_all_tests.sh
#        COMPANION_RELAY_DIR=~/git/iterm2-companion-relay Companion/Android/tools/run_all_tests.sh
#
# The Swift side of the golden fixtures is checked by ModernTests
# (AndroidWireGoldenTests, AndroidMediaGoldenTests) and by the CompanionCore
# package (AndroidGoldenVectorTests). Run those after changing the protocol.
set -euo pipefail

ANDROID_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ANDROID_DIR"

./gradlew --console=plain \
    :core:test :wire:test :relay:test :media:test :app:testDebugUnitTest \
    :app:assembleDebug :app:lintDebug

if [ -n "${COMPANION_RELAY_DIR:-}" ]; then
    "$ANDROID_DIR/tools/run_relay_live.sh"
else
    echo "Skipping the live relay test: set COMPANION_RELAY_DIR to a Node relay checkout to run it."
fi
