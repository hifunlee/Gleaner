#!/bin/bash
# Offline checks for an assembled, locally signed app. No installation or live requests.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist.noindex/拾文.app"
EXT="$APP/Contents/PlugIns/ForwardShare.appex"
BIN="$APP/Contents/MacOS/WeChatZipReader"
for bundle in "$APP" "$EXT"; do
  plutil -lint "$bundle/Contents/Info.plist"
  codesign --verify --strict "$bundle"
done
"$BIN" --self-test

temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
cp examples/reading-list.txt "$temp/Chat History.txt"
(cd "$temp" && /usr/bin/zip -q "sample.zip" "Chat History.txt")
"$BIN" --parse examples/reading-list.txt > "$temp/plain"
"$BIN" --parse "$temp/sample.zip" > "$temp/compressed"
diff -u "$temp/plain" "$temp/compressed"
grep -F '阿青' "$temp/plain" >/dev/null
grep -F '3 个链接' "$temp/plain" >/dev/null
printf 'PK\003\004invalid' > "$temp/invalid.zip"
if "$BIN" --parse "$temp/invalid.zip" > /dev/null 2>&1; then
  echo "Expected invalid ZIP to be rejected" >&2
  exit 1
fi
echo "Passed bundle, text, compressed ZIP and invalid input checks."
