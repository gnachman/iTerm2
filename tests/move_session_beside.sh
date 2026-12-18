#!/bin/sh
# Tests iterm2.move_session_beside and the deprecated move_session against the
# running development build (start it with `make run`).
#
# Sets up a venv in tmp/ that installs the iterm2 Python module from this repo
# in editable mode, so the test uses the module source here, not the one from
# PyPI.
set -e

REPO=$(cd "$(dirname "$0")/.." && pwd)
SUITE=$(basename "$REPO")
VENV="$REPO/tmp/move-session-venv"

if [ ! -x "$VENV/bin/python" ]; then
    echo "Creating venv in $VENV"
    python3 -m venv "$VENV"
fi
"$VENV/bin/pip" install --quiet --upgrade pip
"$VENV/bin/pip" install --quiet -e "$REPO/api/library/python/iterm2"

# Find the development build that is running with this checkout's suite.
APP_BINARY=$(ps -axo command= | sed -n "s|^\(.*/iTerm2\.app/Contents/MacOS/iTerm2\) -suite $SUITE\( .*\)\{0,1\}$|\1|p" | head -n 1)
if [ -z "$APP_BINARY" ]; then
    echo "No iTerm2 is running with -suite $SUITE. Start one with: make run" >&2
    exit 1
fi
APP_PATH=${APP_BINARY%/Contents/MacOS/iTerm2}
echo "Testing $APP_PATH"

# IT2_SUITE picks the suite's API socket; IT2_APP_PATH sends the cookie
# request to the development build instead of your main iTerm2.
export IT2_SUITE="$SUITE"
export IT2_APP_PATH="$APP_PATH"
unset ITERM2_COOKIE ITERM2_KEY

exec "$VENV/bin/python" "$REPO/tests/move_session_beside_check.py"
