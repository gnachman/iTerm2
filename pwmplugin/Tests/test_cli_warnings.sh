#!/bin/bash

set -e

echo "Testing that keepassxc-cli warnings stay out of a password..."

TEST_DIR=$(mktemp -d)
trap 'rm -rf "$TEST_DIR"' EXIT

TEST_DB="$TEST_DIR/test_db.kdbx"
TEST_PASSWORD="test123"
ENTRY_PASSWORD="mySecretPassword456"

keepassxc-cli db-create "$TEST_DB" --set-password <<EOF
$TEST_PASSWORD
$TEST_PASSWORD
EOF

keepassxc-cli mkdir "$TEST_DB" iTerm2 <<EOF
$TEST_PASSWORD
EOF

keepassxc-cli add -p -u testuser1 "$TEST_DB" iTerm2/TestEntry1 <<EOF
$TEST_PASSWORD
$ENTRY_PASSWORD
$ENTRY_PASSWORD
EOF

# A keepassxc-cli that warns on standard error and then succeeds, as the real one does
# when a YubiKey is busy
NOISY_CLI="$TEST_DIR/noisy-keepassxc-cli"
cat > "$NOISY_CLI" <<'EOF'
#!/bin/bash
echo "Hardware key error: timeout" >&2
exec /opt/homebrew/bin/keepassxc-cli "$@"
EOF
chmod +x "$NOISY_CLI"

HEADER='"header": {"pathToDatabase": "'"$TEST_DB"'", "pathToExecutable": "'"$NOISY_CLI"'", "mode": "terminal"}'

TOKEN=$(echo '{'"$HEADER"', "masterPassword": "'"$TEST_PASSWORD"'"}' | ../iterm2-keepassxc-adapter login 2>/dev/null \
    | python3 -c "import sys, json; print(json.load(sys.stdin).get('token', ''))" 2>/dev/null)
if [ -z "$TOKEN" ]; then
    echo "ERROR: Failed to get token from login"
    exit 1
fi

RETRIEVED_PASSWORD=$(echo '{'"$HEADER"', "token": "'"$TOKEN"'", "accountIdentifier": {"accountID": "iTerm2/TestEntry1"}}' | ../iterm2-keepassxc-adapter get-password 2>/dev/null \
    | python3 -c "import sys, json; print(json.load(sys.stdin).get('password', ''))" 2>/dev/null)
if [ "$RETRIEVED_PASSWORD" != "$ENTRY_PASSWORD" ]; then
    echo "ERROR: Password mismatch. Expected '$ENTRY_PASSWORD', got '$RETRIEVED_PASSWORD'"
    exit 1
fi

echo "✓ CLI warnings test passed!"
