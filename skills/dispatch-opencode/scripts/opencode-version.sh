#!/usr/bin/env bash
# opencode-version.sh — single source of truth for opencode CLI version
# detection and version-specific command syntax. Source it; do not execute.
#
#   . "$SKILL_DIR/scripts/opencode-version.sh"
#   opencode_detect                        # sets/exports OPENCODE_* below
#   opencode_build_run_cmd "$CWD" auto     # fills OPENCODE_RUN_CMD array
#   "${OPENCODE_RUN_CMD[@]}" --model m --format json < prompt.md
#
# Exports after opencode_detect:
#   OPENCODE_BIN      resolved binary (honours a pre-set OPENCODE_BIN)
#   OPENCODE_VERSION  full version as parsed, e.g. 2.0.18
#   OPENCODE_MAJOR / OPENCODE_MINOR / OPENCODE_PATCH
#
# Supported majors: 1 and 2. Anything else, a missing binary, or an
# unparseable `--version` output is an error (return 1, message on stderr).
#
# Syntax differences handled here (verified against `opencode run --help` for
# v1.2.27, v1.4.0, v1.16.0, v1.17.x, v1.18.x and v2.0.18):
#   remote server   v1: --attach URL --password PW    v2: --server URL
#   working dir     v1: --dir PATH                    v2: no flag; use process cwd
#   auto-approve    v1 <1.18: --dangerously-skip-permissions
#                   v1 >=1.18 and v2: --auto

opencode_detect() {
  local bin="${OPENCODE_BIN:-}" raw
  if [ -z "$bin" ]; then
    bin="$(command -v opencode 2>/dev/null || true)"
    if [ -z "$bin" ]; then
      echo "opencode-version: opencode not found on PATH (set OPENCODE_BIN to override)" >&2
      return 1
    fi
  fi
  if [ ! -x "$bin" ]; then
    echo "opencode-version: opencode binary not found or not executable: $bin" >&2
    return 1
  fi
  if ! raw="$("$bin" --version 2>/dev/null)"; then
    echo "opencode-version: '$bin --version' exited non-zero" >&2
    return 1
  fi
  if [[ "$raw" =~ v?([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
    OPENCODE_MAJOR="${BASH_REMATCH[1]}"
    OPENCODE_MINOR="${BASH_REMATCH[2]}"
    OPENCODE_PATCH="${BASH_REMATCH[3]}"
  else
    echo "opencode-version: cannot parse version from '$bin --version' output: '$raw'" >&2
    return 1
  fi
  case "$OPENCODE_MAJOR" in
    1|2) ;;
    *) echo "opencode-version: unsupported opencode major version $OPENCODE_MAJOR (supported: 1, 2); got '$raw'" >&2
       return 1 ;;
  esac
  OPENCODE_BIN="$bin"
  OPENCODE_VERSION="$OPENCODE_MAJOR.$OPENCODE_MINOR.$OPENCODE_PATCH"
  export OPENCODE_BIN OPENCODE_VERSION OPENCODE_MAJOR OPENCODE_MINOR OPENCODE_PATCH
}

# opencode_permission_flag — prints the auto-approve flag for the detected version.
opencode_permission_flag() {
  if [ "$OPENCODE_MAJOR" -eq 1 ] && [ "$OPENCODE_MINOR" -lt 18 ]; then
    printf '%s' '--dangerously-skip-permissions'
  else
    printf '%s' '--auto'
  fi
}

# opencode_build_run_cmd <cwd> <mode>
#   mode "server": talk to OPENCODE_SERVER_URL (required)
#   mode "local":  run against <cwd> with no remote server
#   mode "auto":   "server" when OPENCODE_SERVER_URL is set, else "local"
# Fills the OPENCODE_RUN_CMD array with the binary, `run`, connection flags,
# and the auto-approve flag. Callers append --model/--agent/--format/--file.
# Runs opencode_detect if it has not run yet.
opencode_build_run_cmd() {
  local cwd="${1:-}" mode="${2:-}"
  [ -n "$cwd" ] || { echo "opencode-version: opencode_build_run_cmd needs <cwd>" >&2; return 1; }
  [ -n "${OPENCODE_MAJOR:-}" ] || opencode_detect || return 1
  case "$mode" in
    auto)   if [ -n "${OPENCODE_SERVER_URL:-}" ]; then mode=server; else mode=local; fi ;;
    server) [ -n "${OPENCODE_SERVER_URL:-}" ] || {
              echo "opencode-version: server mode requires OPENCODE_SERVER_URL" >&2; return 1; } ;;
    local)  ;;
    *) echo "opencode-version: unknown mode '$mode' (server|local|auto)" >&2; return 1 ;;
  esac

  if [ "$OPENCODE_MAJOR" -eq 1 ]; then
    OPENCODE_RUN_CMD=("$OPENCODE_BIN" run)
    if [ "$mode" = server ]; then
      [ -n "${OPENCODE_SERVER_PASSWORD:-}" ] || {
        echo "opencode-version: OPENCODE_SERVER_PASSWORD is required with OPENCODE_SERVER_URL on opencode v1" >&2
        return 1; }
      OPENCODE_RUN_CMD+=(--attach "$OPENCODE_SERVER_URL" --password "$OPENCODE_SERVER_PASSWORD")
    else
      OPENCODE_RUN_CMD+=(--dir "$cwd")
    fi
  else
    # v2 has no --dir; a wrapper sets the process cwd and stays a plain argv,
    # so callers can still prefix it with timeout(1).
    # shellcheck disable=SC2016  # $1/$@ must expand in the child shell
    OPENCODE_RUN_CMD=(bash -c 'cd "$1" && shift && exec "$@"' opencode-cwd "$cwd" "$OPENCODE_BIN" run)
    [ "$mode" != server ] || OPENCODE_RUN_CMD+=(--server "$OPENCODE_SERVER_URL")
  fi
  OPENCODE_RUN_CMD+=("$(opencode_permission_flag)")
}
