#!/usr/bin/env bash
# Sonora v2 — publish the current dist artifacts as a GitHub Release.
# Prereq: bash tool/package.sh && bash tool/archive_release.sh
# Token is read from ~/tocken (single line); it is never printed.
# Usage: bash tool/publish_release.sh [--dry-run]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DRY=0
for a in "$@"; do [ "$a" = "--dry-run" ] && DRY=1; done

VERSION="$(python3 -c 'import re,pathlib; m=re.search(r"^version:\s*([0-9.]+)\+(\d+)", pathlib.Path("pubspec.yaml").read_text(), re.M); print(m.group(0).splitlines()[0].split(":")[1].strip())')"
REL="${VERSION%%+*}"
TAG="v$REL"
REPO="songboxiang/sonora"
DIST="$ROOT/dist"
FILES=("Sonora-$REL.zip" "Sonora-$REL.dmg" "SHA256SUMS")

step() { echo; echo "=== $1 ==="; }
fail() { echo "FAILED: $1" >&2; exit 1; }

step "1/5 verify artifacts"
for f in "${FILES[@]}"; do
  [ -f "$DIST/$f" ] || fail "missing artifact: $DIST/$f"
  echo "found $f ($(stat -f%z "$DIST/$f") bytes)"
done
( cd "$DIST" && shasum -a 256 -c SHA256SUMS ) || fail "SHA256SUMS mismatch"

step "2/5 archive locally"
bash "$ROOT/tool/archive_release.sh" || fail "archive"

if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] would tag $TAG and publish $VERSION with ${#FILES[@]} assets"
  echo "[dry-run] release notes preview:"
  python3 - "$ROOT/docs/RELEASE_NOTES.md" "$VERSION" <<'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text()
ver = sys.argv[2]

def section_for(v):
    pat = re.compile(r"^##\s+" + re.escape(v) + r"\b[^\n]*\n(.*?)(?=^##\s|\Z)", re.M | re.S)
    m = pat.search(text)
    return (m.group(1).strip() if m else "")

body = section_for(ver)
if not body:
    m = re.search(r"^##\s+[^\n]+\n(.*?)(?=^##\s|\Z)", text, re.M | re.S)
    body = m.group(1).strip() if m else ""
print(body[:600] if body else "(empty)")
PY
  echo "DRY RUN OK"
  exit 0
fi

TOKEN="$(tr -d '\n' < "$HOME/tocken")"
[ -n "$TOKEN" ] || fail "empty token in ~/tocken"

step "3/5 create and push tag $TAG"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo "tag $TAG exists locally"
else
  git tag -a "$TAG" -m "Sonora $VERSION" || fail "git tag"
fi
git -c url."https://x-access-token:${TOKEN}@github.com/".insteadOf="https://github.com/" \
  push origin "$TAG" || fail "push tag"

step "4/5 create or update GitHub Release"
BODY="$(python3 - "$ROOT/docs/RELEASE_NOTES.md" "$VERSION" <<'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text()
ver = sys.argv[2]
def section_for(v):
    pat = re.compile(r"^##\s+" + re.escape(v) + r"\b[^\n]*\n(.*?)(?=^##\s|\Z)", re.M | re.S)
    m = pat.search(text)
    return m.group(1).strip() if m else ""
body = section_for(ver)
if not body:
    m = re.search(r"^##\s+[^\n]+\n(.*?)(?=^##\s|\Z)", text, re.M | re.S)
    body = m.group(1).strip() if m else ""
print(body)
PY
)"

RELEASE_JSON="$(mktemp)"
HTTP="$(curl -sS -o "$RELEASE_JSON" -w '%{http_code}' \
  -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/$REPO/releases/tags/$TAG")"
if [ "$HTTP" = "200" ]; then
  echo "release $TAG already exists, reusing"
else
  python3 - "$RELEASE_JSON" "$TAG" "$VERSION" <<'PY' > /tmp/sonora_release_body.json
import json, sys
body = open(sys.argv[1]).read().strip()
payload = {
  "tag_name": sys.argv[2],
  "name": f"Sonora {sys.argv[3]}",
  "body": body,
  "draft": False,
  "prerelease": False,
}
print(json.dumps(payload, ensure_ascii=False))
PY
  HTTP="$(curl -sS -o "$RELEASE_JSON" -w '%{http_code}' -X POST \
    -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -H "Content-Type: application/json" \
    --data-binary @/tmp/sonora_release_body.json \
    "https://api.github.com/repos/$REPO/releases")"
  [ "$HTTP" = "201" ] || { echo "create release HTTP $HTTP"; head -c 400 "$RELEASE_JSON"; exit 1; }
fi
rm -f /tmp/sonora_release_body.json

UPLOAD_URL="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["upload_url"].split("{")[0])' "$RELEASE_JSON")"
RELEASE_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$RELEASE_JSON")"

step "5/5 upload assets"
ASSETS="$(mktemp)"
curl -sS -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/$REPO/releases/$RELEASE_ID/assets" > "$ASSETS"
for f in "${FILES[@]}"; do
  AID="$(python3 - "$ASSETS" "$f" <<'PY'
import json, sys
items = json.load(open(sys.argv[1]))
name = sys.argv[2]
print(next((str(x["id"]) for x in items if x["name"] == name), ""))
PY
)"
  if [ -n "$AID" ]; then
    curl -sS -X DELETE -H "Authorization: Bearer $TOKEN" \
      "https://api.github.com/repos/$REPO/releases/assets/$AID" >/dev/null
    echo "removed old asset $f"
  fi
  HTTP="$(curl -sS -o /dev/null -w '%{http_code}' -X POST \
    -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -H "Content-Type: application/octet-stream" \
    --data-binary @"$DIST/$f" \
    "$UPLOAD_URL?name=$f")"
  [ "$HTTP" = "201" ] || fail "upload $f HTTP $HTTP"
  echo "uploaded $f"
done
rm -f "$RELEASE_JSON" "$ASSETS"

echo
echo "PUBLISHED $TAG -> https://github.com/$REPO/releases/tag/$TAG"
