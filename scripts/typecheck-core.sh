#!/usr/bin/env bash
set -euo pipefail
SWIFTC="${SWIFTC:-/home/user/swift/swift-6.0.3-RELEASE-ubuntu22.04/usr/bin/swiftc}"
cd "$(dirname "$0")/.."
FILELIST=$(mktemp)
trap 'rm -f "$FILELIST"' EXIT
find MyMusic/Core -name '*.swift' ! -name 'LocalLibrary.swift' ! -name 'AudioPlayer.swift' ! -name 'ImageStore.swift' ! -name 'LibraryStore.swift' ! -name 'LibrarySync.swift' ! -name 'Theme.swift' -print > "$FILELIST"
"$SWIFTC" -typecheck -swift-version 5 -strict-concurrency=minimal -parse-as-library \
  $(cat "$FILELIST") 2>&1 | tee /tmp/typecheck.log
if grep -q 'error:' /tmp/typecheck.log; then
  echo "Core typecheck FAILED"; exit 1
fi
echo "Core typecheck OK"
