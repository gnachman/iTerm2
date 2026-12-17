#!/bin/bash
# Runs the relay module's live end-to-end test (RelayLiveTest) against a real
# relay started locally, then stops it. By default that is the Node relay that
# production runs, from a checkout named by COMPANION_RELAY_DIR; without it, the
# older Cloudflare Worker in submodules/iterm2-companion-relay runs under
# `wrangler dev`. Two instances run: one in open mode (ATTEST_REQUIRED=false), which is what
# Android supports and what most of the test uses, and one with attestation
# required, to check that the client recognizes such a relay.
#
# Usage: Companion/Android/tools/run_relay_live.sh [extra gradle args]
#
# Usage: COMPANION_RELAY_DIR=~/git/iterm2-companion-relay Companion/Android/tools/run_relay_live.sh
#
# Needs node and the relay's dependencies: run `npm ci` once in the relay
# checkout. Nothing tracked in it is modified; the relays' state goes to a
# temporary directory.
set -euo pipefail

ANDROID_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "${COMPANION_RELAY_DIR:-}" ]; then
    RELAY_DIR="$(cd "$COMPANION_RELAY_DIR" && pwd)"
    if [ ! -f "$RELAY_DIR/bin/relay.js" ]; then
        echo "$RELAY_DIR is not a checkout of the Node relay (no bin/relay.js)." >&2
        exit 1
    fi
    RELAY_KIND=node
else
    RELAY_DIR="$(cd "$ANDROID_DIR/../../submodules/iterm2-companion-relay" && pwd)"
    RELAY_KIND=wrangler
fi

if [ ! -d "$RELAY_DIR/node_modules" ]; then
    echo "Run 'npm ci' in $RELAY_DIR first." >&2
    exit 1
fi

free_port() {
    python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

STATE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/relay-live.XXXXXX")"
PIDS=()

cleanup() {
    local status=$?
    if [ "$status" != 0 ]; then
        for log in "$STATE_DIR"/*.log; do
            [ -f "$log" ] || continue
            echo "--- last lines of $(basename "$log") ---" >&2
            tail -n 80 "$log" >&2
        done
    fi
    for pid in "${PIDS[@]+"${PIDS[@]}"}"; do
        # Stop the whole process group: wrangler runs workerd as a child.
        kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    done
    rm -rf "$STATE_DIR"
}
trap cleanup EXIT

# start_relay NAME PORT ATTEST_REQUIRED: starts a relay and waits until it answers.
start_relay() {
    local name="$1" port="$2" attest="$3"
    local origin="http://127.0.0.1:$port"
    local log="$STATE_DIR/$name.log"
    echo "Starting the $name relay at $origin (log: $log)"
    # RELAY_ORIGIN must match the origin clients connect to: joins are signed over it.
    # set -m gives wrangler its own process group so cleanup can stop workerd too.
    set -m
    if [ "$RELAY_KIND" = node ]; then
        (
            cd "$RELAY_DIR"
            RELAY_HOST=127.0.0.1 \
            RELAY_PORT="$port" \
            RELAY_DB="$STATE_DIR/$name.db" \
            RELAY_ORIGIN="$origin" \
            ATTEST_REQUIRED="$attest" \
            exec node bin/relay.js
        ) >"$log" 2>&1 &
    else
        (
            cd "$RELAY_DIR"
            WRANGLER_SEND_METRICS=false exec npx wrangler dev \
                --local \
                --ip 127.0.0.1 \
                --port "$port" \
                --inspector-port "$(free_port)" \
                --persist-to "$STATE_DIR/$name-state" \
                --show-interactive-dev-session=false \
                --var "RELAY_ORIGIN:$origin" \
                --var "ATTEST_REQUIRED:$attest"
        ) >"$log" 2>&1 &
    fi
    local pid=$!
    set +m
    PIDS+=("$pid")

    # Poll until the Worker answers: a request with no room header gets 400 “bad room”.
    for _ in $(seq 1 120); do
        if ! kill -0 "$pid" 2>/dev/null; then
            echo "The $name relay exited early:" >&2
            cat "$log" >&2
            exit 1
        fi
        if [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "$origin/" || true)" = "400" ]; then
            return 0
        fi
        sleep 1
    done
    echo "The $name relay did not come up:" >&2
    cat "$log" >&2
    exit 1
}

OPEN_PORT="${RELAY_LIVE_PORT:-$(free_port)}"
ATTESTED_PORT="$(free_port)"
start_relay open "$OPEN_PORT" false
start_relay attested "$ATTESTED_PORT" true

echo "Relays are up; running the live test"
cd "$ANDROID_DIR"
./gradlew :relay:liveTest \
    -PrelayTestOrigin="http://127.0.0.1:$OPEN_PORT" \
    -PrelayTestAttestedOrigin="http://127.0.0.1:$ATTESTED_PORT" \
    "$@"
