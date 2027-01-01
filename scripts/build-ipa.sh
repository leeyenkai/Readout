#!/bin/bash
#
# Builds the IPA that goes on a GitHub release.
#
# It is deliberately unsigned. An IPA signed with a personal development certificate only
# installs on the devices in that certificate's profile, and carries the signer's name and
# email to everyone who downloads it. Whoever installs this one signs it with their own
# Apple ID, which is what AltStore, SideStore and Sideloadly do — see docs/RELEASE.md §2.
#
# The source is exported from git rather than taken from the working tree, so what is in
# the IPA is exactly what is at the tag, whatever happens to be uncommitted.
#
# Usage: scripts/build-ipa.sh [git ref]      (default: HEAD)
#        scripts/build-ipa.sh v0.6.0

set -euo pipefail

cd "$(dirname "$0")/.."

REF="${1:-HEAD}"
OUTPUT="${OUTPUT:-build/ipa}"

git rev-parse --verify --quiet "$REF^{commit}" >/dev/null || { echo "No such ref: $REF" >&2; exit 1; }

mkdir -p "$OUTPUT"
OUTPUT=$(cd "$OUTPUT" && pwd)

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/source" "$WORK/Payload"

echo "==> Exporting $REF ($(git rev-parse --short "$REF^{commit}"))"
git archive "$REF" | tar -x -C "$WORK/source"

echo "==> Archiving for iOS, unsigned"
if ! xcodebuild \
  -project "$WORK/source/Readout.xcodeproj" \
  -scheme Readout \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$WORK/dd" \
  -archivePath "$WORK/Readout.xcarchive" \
  CODE_SIGNING_ALLOWED=NO \
  archive >"$WORK/build.log" 2>&1; then
  grep -E "error:" "$WORK/build.log" >&2 || tail -40 "$WORK/build.log" >&2
  exit 1
fi

APP="$WORK/Readout.xcarchive/Products/Applications/Readout.app"
[ -d "$APP" ] || { echo "The archive has no app in it" >&2; exit 1; }
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")

# A tag names the version it claims to be, so a mismatch means the wrong thing was tagged.
case "$REF" in
  v[0-9]*) [ "$REF" = "v$VERSION" ] || { echo "$REF contains version $VERSION" >&2; exit 1; } ;;
esac

# An IPA is a zip with the app inside a top-level Payload folder.
IPA="$OUTPUT/Readout-$VERSION-unsigned.ipa"
echo "==> Packaging"
ditto "$APP" "$WORK/Payload/Readout.app"
rm -f "$IPA"
(cd "$WORK" && zip -qry -X "$IPA" Payload)

echo
echo "$IPA"
shasum -a 256 "$IPA"
