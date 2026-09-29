#!/usr/bin/env bash
# opencode-v1-env.sh — prepare a self-contained environment for running the
# cached opencode v1 binary against a real model. Source it; do not execute.
#
# The installed v2 CLI rejects v1 because this machine's operator config
# (~/.config/opencode/opencode.json) uses v2-only "permissions" syntax, and v1
# resolves bare model IDs against a shared auth/config. The helper therefore:
#   1. installs the pinned v1 binary (tests/fixtures/install-opencode-v1.sh),
#   2. builds a minimal v1-compatible config from the operator config's
#      provider definitions (dropping v2-only keys),
#   3. isolates HOME so v1 does not read the invalid global config.
#
# Exports after sourcing:
#   OPENCODE_V1_BIN, OPENCODE_V1_HOME, OPENCODE_V1_CONFIG, OPENCODE_V1_ENV_OK=1
#   unset of OPENCODE_* runtime vars that would leak into the v1 process.
#
# Sourcing failure = loud error (exit 1). Callers should SKIP (not silently
# pass) when they cannot obtain the cache.

v1_env_err() { printf 'opencode-v1-env: %s\n' "$*" >&2; exit 1; }

V1_ENV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$V1_ENV_DIR/install-opencode-v1.sh" || v1_env_err "v1 binary install failed"

OPENCODE_V1_VERSION="${OPENCODE_V1_VERSION:-1.18.33}"
OPENCODE_V1_BIN="$V1_ENV_DIR/../.cache/opencode-$OPENCODE_V1_VERSION/node_modules/.bin/opencode"
OPENCODE_V1_HOME="$V1_ENV_DIR/../.cache/v1-home"

# Config: reuse the operator's provider definitions, minus v2-only blocks.
if [ -z "${OPENCODE_V1_CONFIG:-}" ]; then
  OPERATOR_CONFIG="$HOME/.config/opencode/opencode.json"
  [ -f "$OPERATOR_CONFIG" ] || v1_env_err "no operator config at $OPERATOR_CONFIG to derive a v1 config from"
  OPENCODE_V1_CONFIG="$V1_ENV_DIR/../.cache/v1-config.json"
  python3 - "$OPERATOR_CONFIG" "$OPENCODE_V1_CONFIG" <<'PY' || v1_env_err "could not derive v1 config"
import json, sys
src, dst = sys.argv[1], sys.argv[2]
c = json.load(open(src))
out = {"$schema": "$schema/https://opencode.ai/config.json"}
if c.get("model"): out["model"] = c["model"]
out["providers"] = c.get("providers", {})
json.dump(out, open(dst, "w"))
PY
fi

# Isolated HOME; copy auth.json so stored provider keys are available.
mkdir -p "$OPENCODE_V1_HOME/.local/share/opencode"
if [ -f "$HOME/.local/share/opencode/auth.json" ]; then
  cp "$HOME/.local/share/opencode/auth.json" "$OPENCODE_V1_HOME/.local/share/opencode/auth.json"
else
  v1_env_err "$HOME/.local/share/opencode/auth.json not found — no stored provider credentials"
fi

# Export for child processes; drop runtime vars that would conflict.
export OPENCODE_V1_BIN OPENCODE_V1_HOME OPENCODE_V1_CONFIG
unset OPENCODE_CONFIG OPENCODE_CONFIG_CONTENT || true