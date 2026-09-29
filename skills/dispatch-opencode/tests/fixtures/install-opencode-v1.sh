#!/usr/bin/env bash
# install-opencode-v1.sh — install a pinned opencode v1 binary into a local
# cache so tests can exercise the v1 syntax branch against the real CLI.
#
# Installs opencode-ai@<version> (default 1.18.33) via npm into
#   tests/.cache/opencode-<version>/
# and verifies the binary reports the pinned version.
#
# Usage: bash tests/fixtures/install-opencode-v1.sh
# Environment:
#   OPENCODE_V1_VERSION — pinned version (default 1.18.33)

set -euo pipefail

err() { printf 'install-opencode-v1: %s\n' "$*" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CACHE_DIR="$SCRIPT_DIR/../.cache"
VERSION="${OPENCODE_V1_VERSION:-1.18.33}"
TARGET="$CACHE_DIR/opencode-$VERSION"

command -v npm >/dev/null 2>&1 || err "npm is required to install opencode v1 but was not found on PATH"

if [ ! -x "$TARGET/node_modules/.bin/opencode" ]; then
  mkdir -p "$TARGET"
  if ! npm install --prefix "$TARGET" "opencode-ai@$VERSION" --no-save >/dev/null 2>&1; then
    err "npm install opencode-ai@$VERSION failed — check network access"
  fi
fi

BIN="$TARGET/node_modules/.bin/opencode"
[ -x "$BIN" ] || err "opencode binary missing after install: $BIN"

INSTALLED="$("$BIN" --version 2>/dev/null || true)"
[ "$INSTALLED" = "$VERSION" ] || err "version mismatch: expected $VERSION, got '$INSTALLED'"

printf 'install-opencode-v1: ready %s\n' "$BIN"