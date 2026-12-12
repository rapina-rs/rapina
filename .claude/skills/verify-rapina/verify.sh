#!/usr/bin/env bash
# verify-rapina harness: launch a rapina example server, check it, drive it with
# curl and the rapina CLI, record evidence, and tear down only what it started.
#
# Usage (run from anywhere; paths resolve to the repo that holds this skill):
#   verify.sh launch <example> [--port N] [--features F] [--env KEY=VALUE]...
#   VERIFY_RUN_ID=<id> verify.sh doctor
#   VERIFY_RUN_ID=<id> verify.sh req <label> <METHOD> <path> [extra curl args...]
#   VERIFY_RUN_ID=<id> verify.sh cli <label> <rapina subcommand args...>
#   VERIFY_RUN_ID=<id> verify.sh note <text...>
#   VERIFY_RUN_ID=<id> verify.sh cleanup
#
# launch prints only the run id on stdout. Every later call needs it:
#   export VERIFY_RUN_ID=$(verify.sh launch todo_api)
# req and cli print a status line on stderr and the body alone on stdout.
# Scratch state:  ${TMPDIR:-/tmp}/verify-rapina/<run id>/   (removed by cleanup)
# Evidence:       <repo>/target/verify-evidence/verify-rapina/<run id>/ (kept)

set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SKILL_DIR/../../.." && pwd)"
SCRATCH_ROOT="${TMPDIR:-/tmp}"
SCRATCH_ROOT="${SCRATCH_ROOT%/}/verify-rapina"
EVIDENCE_ROOT="$REPO/target/verify-evidence/verify-rapina"
PORT_FIRST=47810
PORT_LAST=47899

export PATH="$HOME/.cargo/bin:$PATH"

die() { echo "verify-rapina: $*" >&2; exit 1; }

port_in_use() { lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; }

pick_port() {
  local p=$PORT_FIRST
  while [ "$p" -le "$PORT_LAST" ]; do
    if ! port_in_use "$p"; then echo "$p"; return 0; fi
    p=$((p + 1))
  done
  die "no free port in $PORT_FIRST-$PORT_LAST"
}

load_run() {
  [ -n "${VERIFY_RUN_ID:-}" ] || die "VERIFY_RUN_ID is not set (launch prints it)"
  RUN_DIR="$SCRATCH_ROOT/$VERIFY_RUN_ID"
  EVIDENCE="$EVIDENCE_ROOT/$VERIFY_RUN_ID"
  [ -f "$RUN_DIR/state" ] || die "no state for run $VERIFY_RUN_ID at $RUN_DIR (already cleaned up?)"
  # shellcheck disable=SC1091
  . "$RUN_DIR/state"
}

next_seq() {
  local n
  n=$(find "$EVIDENCE" -maxdepth 1 -name '[0-9][0-9][0-9]-*' | wc -l | tr -d ' ')
  printf '%03d' $((n + 1))
}

cmd_launch() {
  local example="" port="" features="" envs=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --port) port="$2"; shift 2 ;;
      --features) features="$2"; shift 2 ;;
      --env) envs+=("$2"); shift 2 ;;
      -*) die "unknown flag $1" ;;
      *) [ -z "$example" ] || die "one example per launch"; example="$1"; shift ;;
    esac
  done
  [ -n "$example" ] || die "usage: verify.sh launch <example> [--port N] [--features F] [--env K=V]"
  [ -f "$REPO/rapina/examples/$example.rs" ] || die "no rapina/examples/$example.rs"

  if [ -z "$port" ]; then port=$(pick_port); fi
  port_in_use "$port" && die "port $port is already in use by someone else; refusing to share it"

  local run_id
  run_id="$example-$(date +%Y%m%d-%H%M%S)-$$"
  local run_dir="$SCRATCH_ROOT/$run_id"
  local evidence="$EVIDENCE_ROOT/$run_id"
  mkdir -p "$run_dir/cwd" "$evidence"

  echo "verify-rapina: building example $example" >&2
  local build_args=(build -p rapina --example "$example")
  [ -n "$features" ] && build_args+=(--features "$features")
  (cd "$REPO" && cargo "${build_args[@]}") >"$evidence/build.log" 2>&1 \
    || { tail -30 "$evidence/build.log" >&2; die "build failed, see $evidence/build.log"; }
  echo "verify-rapina: building rapina CLI" >&2
  (cd "$REPO" && cargo build -p rapina-cli) >>"$evidence/build.log" 2>&1 \
    || { tail -30 "$evidence/build.log" >&2; die "CLI build failed, see $evidence/build.log"; }

  local target_dir
  target_dir=$(cd "$REPO" && cargo metadata --format-version 1 --no-deps 2>/dev/null \
    | sed -n 's/.*"target_directory":"\([^"]*\)".*/\1/p')
  [ -n "$target_dir" ] || target_dir="$REPO/target"
  local bin="$target_dir/debug/examples/$example"
  local cli="$target_dir/debug/rapina"
  [ -x "$bin" ] || die "built binary missing at $bin"

  # RAPINA_HOST + RAPINA_PORT override the address passed to listen() in every
  # example (resolve_listen_addr in rapina/src/app.rs), including ones that
  # hardcode 127.0.0.1:3000. HOST/PORT cover examples that read AppConfig.
  # JWT_SECRET is required by the auth example and used by todo_api.
  (
    cd "$run_dir/cwd"
    export RAPINA_HOST=127.0.0.1 RAPINA_PORT="$port" HOST=127.0.0.1 PORT="$port"
    export JWT_SECRET="${JWT_SECRET:-verify-rapina-secret}"
    for kv in ${envs[@]+"${envs[@]}"}; do export "${kv?}"; done
    exec "$bin"
  ) >"$evidence/server.log" 2>&1 &
  local pid=$!

  cat >"$run_dir/state" <<EOF
EXAMPLE='$example'
PORT='$port'
PID='$pid'
BASE_URL='http://127.0.0.1:$port'
BIN='$bin'
CLI='$cli'
GIT_REV='$(cd "$REPO" && git rev-parse --short HEAD)'
STARTED='$(date -u +%Y-%m-%dT%H:%M:%SZ)'
EOF
  cp "$run_dir/state" "$evidence/state.txt"

  # Ready means the router answers, not just that the socket is bound.
  local i=0
  while [ $i -lt 100 ]; do
    if ! kill -0 "$pid" 2>/dev/null; then
      tail -30 "$evidence/server.log" >&2
      rm -rf "$run_dir"
      die "server exited during startup, see $evidence/server.log"
    fi
    if curl -fsS -o /dev/null "http://127.0.0.1:$port/__rapina/routes" 2>/dev/null; then
      echo "verify-rapina: ready example=$example pid=$pid url=http://127.0.0.1:$port" >&2
      echo "verify-rapina: evidence $evidence" >&2
      # stdout carries only the run id: export VERIFY_RUN_ID=$(verify.sh launch X)
      echo "$run_id"
      return 0
    fi
    sleep 0.2
    i=$((i + 1))
  done
  kill "$pid" 2>/dev/null || true
  rm -rf "$run_dir"
  die "server not ready after 20s, see $evidence/server.log"
}

cmd_doctor() {
  load_run
  local ok=1
  echo "run:      $VERIFY_RUN_ID"
  echo "example:  $EXAMPLE  (built at git $GIT_REV, now $(cd "$REPO" && git rev-parse --short HEAD))"
  if kill -0 "$PID" 2>/dev/null; then echo "process:  pid $PID alive"; else echo "process:  pid $PID DEAD"; ok=0; fi
  local owner
  owner=$(lsof -nP -t -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | head -1 || true)
  if [ "$owner" = "$PID" ]; then echo "port:     $PORT owned by our pid"; else echo "port:     $PORT owned by '${owner:-nobody}', expected $PID"; ok=0; fi
  local code
  code=$(curl -sS -o /dev/null -w '%{http_code}' "$BASE_URL/__rapina/routes" 2>/dev/null || echo 000)
  if [ "$code" = "200" ]; then echo "routes:   GET /__rapina/routes -> 200"; else echo "routes:   GET /__rapina/routes -> $code"; ok=0; fi
  local stale
  stale=$(find "$REPO/rapina/src" "$REPO/rapina-macros/src" "$REPO/rapina/examples/$EXAMPLE.rs" \
    -newer "$BIN" -type f 2>/dev/null | head -3 || true)
  if [ -z "$stale" ]; then echo "build:    binary newer than rapina sources and the example"; else echo "build:    STALE, sources changed after the build:"; echo "$stale" | sed 's/^/            /'; ok=0; fi
  if [ $ok = 1 ]; then echo "doctor:   OK"; else echo "doctor:   NOT OK (cleanup and relaunch)"; return 1; fi
}

cmd_req() {
  load_run
  [ $# -ge 3 ] || die "usage: verify.sh req <label> <METHOD> <path> [curl args...]"
  local label="$1" method="$2" path="$3"; shift 3
  local seq out hdr body
  seq=$(next_seq)
  out="$EVIDENCE/$seq-$label.txt"
  hdr=$(mktemp "$RUN_DIR/hdr.XXXXXX"); body=$(mktemp "$RUN_DIR/body.XXXXXX")
  local code
  code=$(curl -sS -X "$method" -D "$hdr" -o "$body" -w '%{http_code}' "$@" "$BASE_URL$path" || echo 000)
  {
    echo "# feature step: $label"
    echo "# time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "> $method $BASE_URL$path"
    for a in "$@"; do printf '>   %s\n' "$a"; done
    echo
    tr -d '\r' <"$hdr"
    cat "$body"; echo
  } >"$out"
  # Status line on stderr, body alone on stdout, so `| jq` works.
  echo "HTTP $code  ($out)" >&2
  cat "$body"; echo
  rm -f "$hdr" "$body"
}

cmd_cli() {
  load_run
  [ $# -ge 2 ] || die "usage: verify.sh cli <label> <rapina args...>"
  local label="$1"; shift
  local seq out rc=0
  seq=$(next_seq)
  out="$EVIDENCE/$seq-$label.txt"
  # Run from the scratch cwd so file-writing subcommands never touch the repo.
  local so se
  so=$(mktemp "$RUN_DIR/so.XXXXXX"); se=$(mktemp "$RUN_DIR/se.XXXXXX")
  # RAPINA_PORT points every server-facing subcommand (routes, doctor, openapi,
  # llms) at this run's server; clap reads it as the --port default.
  (cd "$RUN_DIR/cwd" && NO_COLOR=1 RAPINA_PORT="$PORT" "$CLI" "$@") >"$so" 2>"$se" || rc=$?
  {
    echo "# feature step: $label"
    echo "# time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "\$ rapina $*"
    echo "# exit: $rc"
    echo "## stdout"; cat "$so"
    echo "## stderr"; cat "$se"
  } >"$out"
  # Files a subcommand wrote (openapi export -o, llms export -o) are evidence too.
  if [ -n "$(ls -A "$RUN_DIR/cwd")" ]; then
    mkdir -p "$EVIDENCE/cli-files"
    cp -R "$RUN_DIR/cwd/." "$EVIDENCE/cli-files/"
  fi
  echo "exit $rc  ($out)" >&2
  cat "$so"; cat "$se" >&2
  rm -f "$so" "$se"
  return 0
}

cmd_note() {
  load_run
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*" >>"$EVIDENCE/notes.txt"
}

cmd_cleanup() {
  load_run
  if kill -0 "$PID" 2>/dev/null; then
    kill "$PID"
    local i=0
    while kill -0 "$PID" 2>/dev/null && [ $i -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
    kill -0 "$PID" 2>/dev/null && kill -9 "$PID"
    echo "stopped pid $PID"
  else
    echo "pid $PID already gone"
  fi
  if port_in_use "$PORT"; then echo "WARNING: port $PORT still has a listener (not ours, left alone)"; fi
  rm -rf "$RUN_DIR"
  echo "removed scratch $RUN_DIR"
  echo "evidence kept at $EVIDENCE:"
  ls -1 "$EVIDENCE"
}

case "${1:-}" in
  launch) shift; cmd_launch "$@" ;;
  doctor) shift; cmd_doctor ;;
  req) shift; cmd_req "$@" ;;
  cli) shift; cmd_cli "$@" ;;
  note) shift; cmd_note "$@" ;;
  cleanup) shift; cmd_cleanup ;;
  *) sed -n '2,16p' "$0"; exit 2 ;;
esac
