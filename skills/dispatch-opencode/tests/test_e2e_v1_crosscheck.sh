#!/usr/bin/env bash
# test_e2e_v1_crosscheck.sh — real-v1 dispatch end-to-end against a real model.
#
# Uses the cached pinned opencode v1 binary (tests/fixtures/) with an isolated
# HOME and a minimal v1-compatible config, then drives the full dispatch loop:
# dispatch.sh → start-subagent.sh → poll → FINAL_OUTPUT.md → validate-run.sh.
#
# Verifies the v1 branch for real: `--dir`, the detected permission flag, and
# the step_finish-based completion check in validate-run.sh.
#
# Prerequisites: npm, ~/.config/opencode/opencode.json with provider
# definitions, ~/.local/share/opencode/auth.json with credentials.
#
# Usage: bash tests/test_e2e_v1_crosscheck.sh [--keep]
# Environment:
#   OPENCODE_V1_VERSION   — pinned v1 version (default 1.18.33)
#   OPENCODE_V1_TEST_MODEL — model to dispatch with
#                           (default ollama-cloud/deepseek-v4.1-flash)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SKILL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH="$SKILL_DIR/scripts/dispatch.sh"
VALIDATE="$SKILL_DIR/scripts/validate-run.sh"

KEEP=0; [ "${1:-}" = "--keep" ] && KEEP=1

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  PASS %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$*" >&2; }

WORK=$(mktemp -d /tmp/oc-v1-e2e.XXXXXX)
trap '[ "$KEEP" -eq 1 ] && echo "kept $WORK" || rm -rf "$WORK"' EXIT

echo "=== preparing opencode v1 environment ==="
if ! . "$SCRIPT_DIR/fixtures/opencode-v1-env.sh"; then
  printf 'test: FAIL could not prepare opencode v1 environment\n' >&2
  exit 1
fi
MODEL="${OPENCODE_V1_TEST_MODEL:-ollama-cloud/deepseek-v4.1-flash}"

echo "test: detected v1 binary: $OPENCODE_V1_HOME/.cache check"
"$OPENCODE_V1_BIN" --version | head -1

# Export the v1 environment for dispatch.sh and the spawned subagent.
export OPENCODE_BIN="$OPENCODE_V1_BIN"
export HOME="$OPENCODE_V1_HOME"
export OPENCODE_CONFIG="$OPENCODE_V1_CONFIG"

cd "$WORK"
git init -q -b feat/v1-e2e
git config --local commit.gpgsign false
git config user.email "v1@test"
git config user.name "v1 E2E"

mkdir prompts
printf 'Output the exact text "v1 dispatch works" and nothing else.\n' > prompts/v1-e2e.md
: > report.md

echo "test: dispatching through dispatch.sh with opencode v1..."
out=$(bash "$DISPATCH" \
  --root "$WORK" \
  --cwd "$WORK" \
  --kind headless-spike \
  --model "$MODEL" \
  --agent build \
  --prompt-file "prompts/v1-e2e.md" \
  --target "report.md" \
  --task-id "v1-e2e-1") || { printf 'dispatch stderr: %s\n' "$out" >&2; bad "dispatch returned $?" exit 1; }

TASK_ID=$(printf '%s' "$out" | python3 -c 'import sys,json; print(json.load(sys.stdin)["id"])' 2>/dev/null || echo "")
[ "$TASK_ID" = "v1-e2e-1" ] && ok "dispatch returned task id" || bad "unexpected dispatch JSON: $out"

TASK_DIR="$WORK/.subagents/v1-e2e-1"
LOCKFILE="$TASK_DIR/.lock"

echo "test: polling for completion (max 180s)..."
for _ in $(seq 1 60); do
  [ ! -f "$LOCKFILE" ] && break
  sleep 3
done

if [ -f "$LOCKFILE" ]; then
  bad ".lock still present after 180s (check $TASK_DIR/stderr.log)"
else
  ok "lockfile gone — task completed"
fi

if [ -f "$TASK_DIR/FINAL_OUTPUT.md" ]; then
  ok "FINAL_OUTPUT.md present"
else
  bad "FINAL_OUTPUT.md missing"
fi

if grep -qi "v1 dispatch works" "$TASK_DIR/FINAL_OUTPUT.md" 2>/dev/null; then
  ok "output contains expected text"
else
  bad "expected text not in FINAL_OUTPUT.md"
fi

if OPENCODE_BIN="$OPENCODE_V1_BIN" bash "$VALIDATE" "$TASK_DIR" >/dev/null 2>&1; then
  ok "validate-run.sh accepts the v1 event stream"
else
  bad "validate-run.sh rejected the v1 event stream"
fi

grep -q 'opencode_build_run_cmd "$CWD"' "$TASK_DIR/start-subagent.sh" && \
  ok "rendered script routes through opencode-version.sh" || bad "no helper call in rendered script"

echo ""
echo "opencode v1 e2e: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]