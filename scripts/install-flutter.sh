#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
SDK="${FLUTTER_SDK_DIR:-$PWD/.cache/flutter-sdk}"
REV=ae9b586f34a8443573f82ef57c3bf914a908cbf7
if [ ! -d "$SDK/.git" ]; then
  mkdir -p "$SDK"
  git -C "$SDK" init
  git -C "$SDK" remote add origin https://github.com/flutter/flutter.git
  git -C "$SDK" fetch --depth 1 origin "$REV"
  git -C "$SDK" checkout --detach FETCH_HEAD
fi
actual="$(git -C "$SDK" rev-parse HEAD)"
if [[ "$actual" != "$REV"* ]]; then
  echo "Refusing to alter an existing Flutter checkout at a different revision: $actual" >&2
  exit 1
fi
export PUB_CACHE="${PUB_CACHE:-$HOME/.cache/dart-pub}"
"$SDK/bin/flutter" --version
printf '\nExport PATH="%s/bin:$PATH" before running the native guide.\n' "$SDK"
