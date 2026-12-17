#!/bin/bash
# Regenerates the golden fixtures for the Android `media` module from the real
# Swift sources, so the Kotlin port cannot drift from the Mac and iOS formats.
#
# Compiles the platform-neutral shared Swift files (plus the Mac's HEVC encoder
# and pixel buffer pool) together with tools/media-goldens/MediaVectors.swift and
# main.swift using swiftc. No Xcode project is involved. Must run on a Mac with
# VideoToolbox HEVC and H.264 encoders.
#
# ModernTests/AndroidMediaGoldenTests.swift also compiles MediaVectors.swift and
# fails when media-vectors.json is stale.
#
# Writes:
#   media/src/test/resources/golden/media-vectors.json
#   media/src/test/resources/golden/encoded-samples.json
#
# If ffprobe is installed, also checks that the Annex-B streams built from the
# encoded samples decode with a real decoder.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
android="$(cd "$here/.." && pwd)"
repo="$(cd "$android/../.." && pwd)"
shared="$repo/sources/Companion/Shared"
out="$android/media/src/test/resources/golden"
work="$(mktemp -d "${TMPDIR:-/tmp}/media-goldens.XXXXXX")"
trap 'rm -rf "$work"' EXIT

mkdir -p "$out"

# CompanionTouchMapper needs CompanionCellGeometry and CompanionSelectionPoint,
# which live in CompanionMessages.swift. That file imports modules that are not
# available standalone, so lift just those two declarations out of it.
messages="$shared/CompanionMessages.swift"
extracted="$work/ExtractedMessages.swift"
{
    echo "import Foundation"
    for name in CompanionCellGeometry CompanionSelectionPoint; do
        decl="$(awk -v name="$name" '
            $0 ~ "^struct " name ":" { printing = 1 }
            printing { print }
            printing && /^}/ { exit }
        ' "$messages")"
        if [ -z "$decl" ]; then
            echo "generate_media_goldens.sh: cannot find struct $name in $messages" >&2
            exit 1
        fi
        echo "$decl"
    done
} > "$extracted"

swiftc -O \
    -module-name MediaGoldens \
    -o "$work/media-goldens" \
    "$repo/sources/Categories/Data+BigEndian.swift" \
    "$shared/CompanionFrameChannel.swift" \
    "$shared/CompanionMediaFrame.swift" \
    "$shared/CompanionHEVCFraming.swift" \
    "$shared/CompanionHEVCSampleBuilder.swift" \
    "$shared/CompanionTouchMapper.swift" \
    "$shared/CompanionHistoryWindow.swift" \
    "$repo/sources/Companion/CompanionVideoEncoder.swift" \
    "$repo/sources/Companion/CompanionPixelBufferPool.swift" \
    "$extracted" \
    "$here/media-goldens/MediaVectors.swift" \
    "$here/media-goldens/main.swift"

"$work/media-goldens" "$out" "$work"

if command -v ffprobe > /dev/null; then
    for codec in hevc h264; do
        result="$(ffprobe -v error -f "$codec" -count_frames -select_streams v:0 \
            -show_entries stream=width,height,nb_read_frames -of csv=p=0 "$work/$codec.annexb")"
        if [ "$result" != "320,240,2" ]; then
            echo "generate_media_goldens.sh: ffprobe could not decode the $codec Annex-B stream: $result" >&2
            exit 1
        fi
        echo "ffprobe: $codec Annex-B stream decodes ($result)"
    done
else
    echo "ffprobe not found; skipped the Annex-B decode check"
fi
