#!/usr/bin/env bash
# test_opencode_version.sh — unit tests for scripts/opencode-version.sh and the
# version-aware completion check in scripts/validate-run.sh.
#
# Uses shim "opencode" binaries (via OPENCODE_BIN); never calls a real model.
#
# Failure-expecting cases (written before the helper existed):
#   missing binary, empty output, garbage output, unsupported major,
#   v1 server mode without a password.
#
# Usage: bash tests/test_opencode_version.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SKILL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
HELPER="$SKILL_DIR/scripts/opencode-version.sh"
VALIDATE="$SKILL_DIR/scripts/validate-run.sh"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  PASS %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$*" >&2; }

WORK=$(mktemp -d /tmp/oc-version.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

# make_shim <name> <version-output> -> path of a fake opencode
make_shim() {
  local p="$WORK/$1"
  printf '#!/bin/sh\nprintf "%%s\\n" %q\n' "$2" > "$p"
  chmod +x "$p"
  printf '%s' "$p"
}

# detect <shim-path> -> runs helper in a subshell, prints "rc|stderr|vars"
detect() {
  ( export OPENCODE_BIN="$1"
    # shellcheck disable=SC1090
    . "$HELPER" 2>/dev/null || exit 99
    opencode_detect 2>"$WORK/err"; rc=$?
    printf '%s|%s|%s.%s.%s' "$rc" "$(cat "$WORK/err")" \
      "${OPENCODE_MAJOR:-}" "${OPENCODE_MINOR:-}" "${OPENCODE_PATCH:-}" )
}

echo "=== version detection: failure cases ==="

out=$(detect "$WORK/does-not-exist")
[ "${out%%|*}" != "0" ] && [[ "$out" == *"not found"* || "$out" == *"not executable"* ]] \
  && ok "missing binary fails loudly" || bad "missing binary: $out"

out=$(detect "$(make_shim empty '')")
[ "${out%%|*}" != "0" ] && [[ "$out" == *"cannot parse"* ]] \
  && ok "empty version output fails loudly" || bad "empty output: $out"

out=$(detect "$(make_shim garbage 'banana-latest')")
[ "${out%%|*}" != "0" ] && [[ "$out" == *"cannot parse"* ]] \
  && ok "garbage version string fails loudly" || bad "garbage: $out"

out=$(detect "$(make_shim v0 '0.9.1')")
[ "${out%%|*}" != "0" ] && [[ "$out" == *"unsupported"* ]] \
  && ok "major 0 rejected as unsupported" || bad "v0: $out"

out=$(detect "$(make_shim v3 '3.0.0')")
[ "${out%%|*}" != "0" ] && [[ "$out" == *"unsupported"* ]] \
  && ok "major 3 rejected as unsupported" || bad "v3: $out"

echo "=== version detection: success cases ==="

out=$(detect "$(make_shim v2 'opencode v2.0.18')")
[ "$out" = "0||2.0.18" ] && ok "parses 'opencode v2.0.18'" || bad "v2 banner: $out"

out=$(detect "$(make_shim v1 '1.18.33')")
[ "$out" = "0||1.18.33" ] && ok "parses bare '1.18.33'" || bad "v1 bare: $out"

out=$(detect "$(make_shim pre 'v1.17.5-beta.2')")
[ "$out" = "0||1.17.5" ] && ok "parses prerelease suffix" || bad "prerelease: $out"

echo "=== run command construction ==="

# build <shim> <cwd> <mode> [env...] -> prints the argv, one arg per line
build() {
  local shim="$1" cwd="$2" mode="$3"; shift 3
  ( export OPENCODE_BIN="$shim"
    for kv in "$@"; do export "$kv"; done
    # shellcheck disable=SC1090
    . "$HELPER" 2>/dev/null || exit 99
    opencode_build_run_cmd "$cwd" "$mode" 2>"$WORK/err" || { cat "$WORK/err" >&2; exit 1; }
    printf '%s\n' "${OPENCODE_RUN_CMD[@]}" )
}

V1_OLD=$(make_shim v1old '1.17.5')
V1_NEW=$(make_shim v1new '1.18.33')
V2=$(make_shim v2b 'v2.0.18')

argv=$(build "$V1_OLD" /work local)
grep -qx -- '--dir' <<<"$argv" && grep -qx -- '/work' <<<"$argv" \
  && grep -qx -- '--dangerously-skip-permissions' <<<"$argv" \
  && ! grep -qx -- '--auto' <<<"$argv" \
  && ok "v1.17 local: --dir + --dangerously-skip-permissions" || bad "v1.17 local: $argv"

argv=$(build "$V1_NEW" /work local)
grep -qx -- '--auto' <<<"$argv" && ! grep -qx -- '--dangerously-skip-permissions' <<<"$argv" \
  && grep -qx -- '--dir' <<<"$argv" \
  && ok "v1.18 local: --auto (permission flag renamed)" || bad "v1.18 local: $argv"

argv=$(build "$V2" /work local)
grep -qx -- '--auto' <<<"$argv" && ! grep -qx -- '--dir' <<<"$argv" \
  && ! grep -qx -- '--dangerously-skip-permissions' <<<"$argv" \
  && grep -qx -- '/work' <<<"$argv" \
  && ok "v2 local: --auto, no --dir, cwd via wrapper" || bad "v2 local: $argv"

argv=$(build "$V1_NEW" /work auto OPENCODE_SERVER_URL=http://h:1 OPENCODE_SERVER_PASSWORD=pw)
grep -qx -- '--attach' <<<"$argv" && grep -qx -- '--password' <<<"$argv" \
  && ok "v1 server mode: --attach + --password" || bad "v1 server: $argv"

argv=$(build "$V2" /work auto OPENCODE_SERVER_URL=http://h:1 OPENCODE_SERVER_PASSWORD=pw)
grep -qx -- '--server' <<<"$argv" && ! grep -qx -- '--attach' <<<"$argv" \
  && ! grep -qx -- '--password' <<<"$argv" && ! grep -qx -- '--dir' <<<"$argv" \
  && ok "v2 server mode: --server only" || bad "v2 server: $argv"

argv=$(build "$V2" /work auto)
grep -qx -- '--server' <<<"$argv" \
  && bad "v2 auto without URL must be local: $argv" || ok "auto mode without URL falls to local (v2)"

if build "$V1_NEW" /work auto OPENCODE_SERVER_URL=http://h:1 >/dev/null 2>&1; then
  bad "v1 server mode without password should fail"
else
  ok "v1 server mode without OPENCODE_SERVER_PASSWORD fails loudly"
fi

if build "$V2" /work sideways >/dev/null 2>&1; then
  bad "unknown mode should fail"
else
  ok "unknown mode rejected"
fi

echo "=== validate-run.sh completion signal ==="

mk_task() { # <dir> <events-jsonl-content>
  mkdir -p "$1"
  printf '%s\n' "$2" > "$1/events.jsonl"
  : > "$1/stdout.log"
}
START='{"type":"step_start","sessionID":"ses_x","part":{"type":"step-start"}}'
TEXT='{"type":"text","sessionID":"ses_x","part":{"type":"text","text":"ok"}}'
FINISH='{"type":"step_finish","sessionID":"ses_x","part":{"reason":"stop"}}'

mk_task "$WORK/t-v2" "$START
$TEXT"
OPENCODE_BIN="$V2" bash "$VALIDATE" "$WORK/t-v2" >/dev/null 2>&1 \
  && ok "v2 stream (no step_finish) validates" || bad "v2 stream rejected"

mk_task "$WORK/t-v2-empty" "$START"
OPENCODE_BIN="$V2" bash "$VALIDATE" "$WORK/t-v2-empty" >/dev/null 2>&1 \
  && bad "v2 stream without text should fail" || ok "v2 stream without any text event fails"

mk_task "$WORK/t-v1" "$START
$TEXT
$FINISH"
OPENCODE_BIN="$V1_NEW" bash "$VALIDATE" "$WORK/t-v1" >/dev/null 2>&1 \
  && ok "v1 stream with step_finish=stop validates" || bad "v1 stream rejected"

mk_task "$WORK/t-v1-nofinish" "$START
$TEXT"
OPENCODE_BIN="$V1_NEW" bash "$VALIDATE" "$WORK/t-v1-nofinish" >/dev/null 2>&1 \
  && bad "v1 stream without step_finish should fail" || ok "v1 stream without step_finish fails"

OPENCODE_BIN="$WORK/does-not-exist" bash "$VALIDATE" "$WORK/t-v1" >/dev/null 2>&1 \
  && bad "validate-run must fail when opencode is missing" || ok "validate-run fails loudly without opencode"

echo ""
echo "opencode-version: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
