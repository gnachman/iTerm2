#!/bin/bash

set -e

echo "Testing a database unlocked with a key file..."

TEST_DIR=$(mktemp -d)
trap 'rm -rf "$TEST_DIR"' EXIT

KEY_FILE="$TEST_DIR/test.keyx"
TEST_PASSWORD="test-password-123"
ENTRY_PASSWORD="mySecretPassword456"
CLI="/opt/homebrew/bin/keepassxc-cli"

# Prints the request header. $1 is the database and $2 the key file setting, which may be empty.
header() {
    local settings=""
    if [ -n "$2" ]; then
        settings=', "settings": {"keyFile": "'"$2"'"}'
    fi
    echo '"header": {"pathToDatabase": "'"$1"'", "pathToExecutable": "'"$CLI"'", "mode": "terminal"'"$settings"'}'
}

# Prints the value of the field $1 of the JSON on stdin, or nothing.
field() {
    python3 -c "import sys, json; print(json.load(sys.stdin).get('$1', ''))" 2>/dev/null
}

# Logs in to the database $1 with the password $2 and the key file $3, adds an entry and
# reads its password back.
round_trip() {
    local db=$1
    local token
    token=$(echo '{'"$(header "$db" "$3")"', "masterPassword": "'"$2"'"}' | ../iterm2-keepassxc-adapter login 2>/dev/null | field token)
    if [ -z "$token" ]; then
        echo "ERROR: login to $db returned no token"
        exit 1
    fi

    echo '{'"$(header "$db" "$3")"', "token": "'"$token"'", "userName": "testuser1", "accountName": "TestEntry1", "password": "'"$ENTRY_PASSWORD"'"}' \
        | ../iterm2-keepassxc-adapter add-account > /dev/null 2>&1 || {
        echo "ERROR: add-account failed on $db"
        exit 1
    }

    local listed
    listed=$(echo '{'"$(header "$db" "$3")"', "token": "'"$token"'"}' | ../iterm2-keepassxc-adapter list-accounts 2>/dev/null)
    if ! echo "$listed" | grep -q '"TestEntry1"'; then
        echo "ERROR: list-accounts on $db does not list the entry: $listed"
        exit 1
    fi

    local retrieved
    retrieved=$(echo '{'"$(header "$db" "$3")"', "token": "'"$token"'", "accountIdentifier": {"accountID": "iTerm2/TestEntry1"}}' \
        | ../iterm2-keepassxc-adapter get-password 2>/dev/null | field password)
    if [ "$retrieved" != "$ENTRY_PASSWORD" ]; then
        echo "ERROR: Password mismatch on $db. Expected '$ENTRY_PASSWORD', got '$retrieved'"
        exit 1
    fi
}

# A database with a password and a key file
BOTH_DB="$TEST_DIR/both.kdbx"
keepassxc-cli db-create "$BOTH_DB" --set-password --set-key-file "$KEY_FILE" <<EOF
$TEST_PASSWORD
$TEST_PASSWORD
EOF

# Without the key file setting, the password alone must not open it
if ! echo '{'"$(header "$BOTH_DB" "")"', "masterPassword": "'"$TEST_PASSWORD"'"}' | ../iterm2-keepassxc-adapter login 2>/dev/null | grep -q '"error"'; then
    echo "ERROR: Login without the key file should return an error"
    exit 1
fi

round_trip "$BOTH_DB" "$TEST_PASSWORD" "$KEY_FILE"

# A database with a key file and no password
KEY_ONLY_DB="$TEST_DIR/key_only.kdbx"
keepassxc-cli db-create "$KEY_ONLY_DB" --set-key-file "$KEY_FILE"

round_trip "$KEY_ONLY_DB" "" "$KEY_FILE"

# An empty password is still refused when nothing else unlocks the database
if ! echo '{'"$(header "$KEY_ONLY_DB" "")"', "masterPassword": ""}' | ../iterm2-keepassxc-adapter login 2>/dev/null | grep -q 'Master password is required'; then
    echo "ERROR: Login with no password and no key should ask for a master password"
    exit 1
fi

echo "✓ Key file test passed!"
