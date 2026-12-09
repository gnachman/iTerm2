#!/bin/bash
function die {
  echo $1
  exit 1
}

echo Enter the notarization password
read -s NOTPASS
echo got it
COMPACTDATE=$(date +"%Y%m%d_%H%M%S")
VERSION="0.$COMPACTDATE-adhoc"
echo "$VERSION" > version.txt
NAME=$(echo $VERSION | sed -e "s/\\./_/g")
echo doing a clean build
make clean
echo doing a release build
make SIGNED=1 UNIVERSAL=1 release || die "make release failed"
[ -d build/Deployment/iTerm2.app ] || die "Build did not produce build/Deployment/iTerm2.app"
rm -rf build/Deployment/iTerm.app
mv build/Deployment/iTerm2.app build/Deployment/iTerm.app || die "Failed to rename iTerm2.app to iTerm.app"
pushd build/Deployment || die "build/Deployment directory missing"

# - notarize -
PRENOTARIZED_ZIP=iTerm2-${NAME}-prenotarized.zip
zip -ry $PRENOTARIZED_ZIP iTerm.app

# Retry notarytool submit on transient upload failures (e.g.
# HTTPClientError.deadlineExceeded, abortedUpload, connection
# reset). Real rejections (Invalid status, bad credentials)
# are not retried.
function notarize_with_retry {
  local zip="$1"
  local max_attempts=6
  local attempt=1
  local out=/tmp/upload.out
  while [ $attempt -le $max_attempts ]; do
    echo "Notarization attempt $attempt of $max_attempts..."
    xcrun notarytool submit \
      --team-id H7V7XYVQ7D \
      --apple-id "apple@georgester.com" \
      --password "$NOTPASS" \
      --wait \
      "$zip" > "$out" 2>&1
    local rc=$?
    cat "$out"
    if [ $rc -eq 0 ] && grep -q "status: Accepted" "$out"; then
      return 0
    fi
    if grep -qE "abortedUpload|deadlineExceeded|connection reset|connectionReset|timed out|Connection refused|networkConnectionLost" "$out"; then
      local backoff=$((attempt * 10))
      echo "Transient upload failure (attempt $attempt). Retrying in ${backoff}s..."
      sleep $backoff
      attempt=$((attempt + 1))
      continue
    fi
    echo "Notarization failed with non-retryable error (rc=$rc)."
    return 1
  done
  echo "Notarization failed after $max_attempts attempts."
  return 1
}

set -x
notarize_with_retry "$PRENOTARIZED_ZIP" || die "Notarization failed"
xcrun stapler staple iTerm.app || die "Stapling failed"
set +x
# - end notarize -

zip -ry iTerm2-${NAME}.zip iTerm.app
chmod a+r iTerm2-${NAME}.zip
scp iTerm2-${NAME}.zip gnachman@bryan:iterm2.com/adhocbuilds/ || \
  scp iTerm2-${NAME}.zip gnachman@bryan:iterm2.com/adhocbuilds/
BRANCH=$(git rev-parse --abbrev-ref HEAD)
git checkout -b adhoc_$VERSION
git commit -am "Adhoc build $VERSION"
git push origin adhoc_$VERSION
git checkout $BRANCH
echo ""
echo "Download linky:"
echo "https://iterm2.com/adhocbuilds/iTerm2-${NAME}.zip"
