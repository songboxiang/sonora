#!/bin/bash
# Archive the current dist artifacts under archive/<version> on the build host.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(awk '/^version:/ {print $2}' "$ROOT/pubspec.yaml")"
RELEASE="${VERSION%%+*}"
if [ -z "$VERSION" ]; then
  echo "version not found in pubspec.yaml" >&2
  exit 1
fi

DIST="$ROOT/dist"
DEST="$ROOT/archive/$VERSION"
mkdir -p "$DEST"

for f in "Sonora-$RELEASE.zip" "Sonora-$RELEASE.dmg" "SHA256SUMS"; do
  if [ ! -f "$DIST/$f" ]; then
    echo "missing artifact: $DIST/$f" >&2
    exit 1
  fi
  cp "$DIST/$f" "$DEST/"
done

printf '%s\n' "$VERSION" > "$ROOT/archive/LATEST"
echo "Archived $VERSION ($RELEASE) -> $DEST"
