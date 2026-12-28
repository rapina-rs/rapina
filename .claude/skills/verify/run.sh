#!/usr/bin/env bash
# Entry point for proving a rapina change. Run from anywhere in the repo.
#   run.sh plan [base]    which checks this change needs (base: origin/main)
#   run.sh features       run the tests `just verify` compiles but never runs
#   run.sh redis          run the #[ignore] tests on a Redis this script starts
# Works with bash 3.2 and BSD tools. Needs cargo, git and jq; `redis` also
# needs redis-server and redis-cli.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
export PATH="$HOME/.cargo/bin:$PATH"
cd "$repo"

die() { echo "verify: $*" >&2; exit 1; }

# "path<TAB>feature" for each `#[cfg(feature = "x")] mod y;` in rapina/src.
# Read from the source so that a new gated module needs no edit here.
gated_modules() {
  local f
  for f in rapina/src/lib.rs rapina/src/*/mod.rs; do
    awk -v dir="$(dirname "$f")" '
      /^#\[cfg\(feature = "/ { split($0, q, "\""); feat = q[2]; next }
      feat != "" && /^(pub |pub\(crate\) )?mod [a-z_]+;/ {
        name = $0; sub(/^.*mod /, "", name); sub(/;.*/, "", name)
        print dir "/" name ".rs\t" feat
        print dir "/" name "/\t" feat
      }
      { feat = "" }' "$f"
  done
}

# Why file $1 needs the feature tests, or nothing. Default features do not
# count: Check already runs those.
feature_reason() {
  local file="$1" path feat found
  case "$file" in
    rapina/src/* | rapina/tests/* | rapina-cli/src/* | rapina-cli/tests/*)
      while IFS=$'\t' read -r path feat; do
        case "$feat" in compression | rate-limit) continue ;; esac
        case "$file" in "$path" | "$path"*) echo "behind the $feat feature"; return ;; esac
      done <<<"$GATED"
      if [ -f "$file" ]; then
        found=$(sed -n 's/.*cfg.*feature = "\([^"]*\)".*/\1/p' "$file" \
          | grep -vx -e compression -e rate-limit | sort -u | paste -sd, - || true)
        if [ -n "$found" ]; then echo "has code behind $found"; return; fi
      fi
      ;;
  esac
  case "$file" in
    rapina/Cargo.toml | rapina-cli/Cargo.toml | rapina-macros/Cargo.toml | Cargo.toml | Cargo.lock)
      echo "dependencies or features of gated code may move" ;;
    rapina-macros/src/*) echo "#[job], #[relay] and the schema macros expand into gated code" ;;
    rapina/src/router/* | rapina/src/state.rs | rapina/src/context.rs | rapina/src/server.rs | rapina/src/testing/client.rs)
      echo "relay, websocket and metrics run on top of it" ;;
  esac
}

# The verify-rapina recipe that reaches file $1, or nothing.
http_reason() {
  case "$1" in
    rapina/src/auth/*) echo "features/jwt-auth.md" ;;
    rapina/src/router/* | rapina/src/handler.rs | rapina/src/server.rs | rapina/src/state.rs | rapina/src/context.rs)
      echo "features/todo-crud.md" ;;
    rapina/src/extract/multipart.rs) echo "launch multipart --features multipart" ;;
    rapina/src/extract/* | rapina/src/error.rs) echo "features/validation.md and features/todo-crud.md" ;;
    rapina/src/introspection/* | rapina/src/openapi/* | rapina/src/health/*)
      echo "features/introspection.md, features/cli-introspection.md" ;;
    rapina/src/app.rs | rapina/src/discovery.rs | rapina/src/response/* | rapina-macros/src/route/* | rapina-macros/src/lib.rs)
      echo "the recipe that shows the behavior you changed" ;;
    rapina/src/middleware/otel.rs | rapina/src/middleware/tower.rs) ;;
    rapina/src/middleware/*) echo "launch middleware" ;;
    rapina-cli/src/commands/routes.rs | rapina-cli/src/commands/doctor.rs | rapina-cli/src/commands/openapi.rs | rapina-cli/src/commands/llms.rs | rapina-cli/src/commands/schema_source.rs)
      echo "features/cli-introspection.md" ;;
    rapina/examples/*/*) echo "standalone crate, verify-rapina cannot launch it: cargo run it from its directory" ;;
    rapina/examples/*.rs) echo "launch $(basename "$1" .rs)" ;;
  esac
}

public_routes_reason() {
  case "$1" in
    rapina/src/auth/* | rapina/src/router/* | rapina/src/middleware/mod.rs | rapina/src/app.rs | rapina/src/testing/client.rs)
      echo "decides or dispatches what is public" ;;
    .claude/skills/verify-public-routes/*) echo "the harness itself" ;;
  esac
}

redis_reason() {
  case "$1" in
    rapina/src/cache_redis.rs | rapina/src/relay/redis.rs | rapina/src/relay/backend.rs | rapina/tests/relay.rs)
      echo "its live tests are #[ignore]" ;;
    Cargo.lock)
      if git diff "$BASE" -- Cargo.lock | grep -q '^.name = "redis"'; then echo "moves the redis client"; fi ;;
  esac
}

project_reason() {
  case "$1" in
    rapina-cli/src/commands/templates/* | rapina-cli/src/commands/new.rs | rapina-cli/src/commands/add.rs | rapina-cli/src/commands/codegen.rs)
      echo "writes code that nothing else compiles" ;;
  esac
}

# Print one check with the files that ask for it, or that nothing does.
lane() {
  local title="$1" command="$2" reason_of="$3" file why hits=""
  while IFS= read -r file; do
    why=$($reason_of "$file")
    [ -z "$why" ] || hits="$hits       $file: $why"$'\n'
  done <<<"$FILES"
  if [ -n "$hits" ]; then
    printf 'RUN    %s\n       $ %s\n%s' "$title" "$command" "$hits"
  else
    printf 'skip   %s\n' "$title"
  fi
}

cmd_plan() {
  local ref="${1:-origin/main}"
  BASE=$(git merge-base "$ref" HEAD) || die "no merge base with $ref; fetch it or pass another base"
  FILES=$({ git diff --name-only --no-renames "$BASE"; git ls-files --others --exclude-standard; } | sort -u)
  [ -n "$FILES" ] || die "nothing changed since $ref ($(git rev-parse --short "$BASE")); pass another base"
  GATED=$(gated_modules)
  [ -n "$GATED" ] || die "found no feature gated modules in rapina/src; gated_modules needs a fix"

  echo "Changed since $(git rev-parse --short "$BASE"), uncommitted files included:"
  while IFS= read -r file; do echo "       $file"; done <<<"$FILES"
  echo
  printf 'RUN    just verify\n       always, it is the Check job\n'
  lane "feature tests" ".claude/skills/verify/run.sh features" feature_reason
  lane "live Redis tests" ".claude/skills/verify/run.sh redis" redis_reason
  lane "verify-rapina" ".claude/skills/verify-rapina/verify.sh" http_reason
  lane "verify-public-routes" ".claude/skills/verify-public-routes/run.sh" public_routes_reason
  lane "generated project" "see Generated projects in SKILL.md" project_reason
}

# Every feature in rapina/Cargo.toml but jwks, comma separated.
features_but_jwks() {
  cargo metadata --locked --no-deps --format-version 1 | jq -er '
    .packages[] | select(.name == "rapina") | .features | to_entries
    | map(select(.key != "default" and .key != "jwks" and .value != ["dep:" + .key]) | .key)
    | join(",")'
}

# jwks runs on its own because with database on too, rustls finds two crypto
# providers and every jwt test panics (#746). Once that is fixed, one
# --all-features run replaces the first two.
cmd_features() {
  local list failed=0
  list=$(features_but_jwks)
  step cargo test --locked -p rapina --no-fail-fast --features "$list"
  step cargo test --locked -p rapina --no-fail-fast --features jwks --lib jwt::
  step cargo test --locked -p rapina-cli --no-fail-fast --all-features
  [ "$failed" = 0 ] || die "feature tests FAILED"
  echo "verify: feature tests ok"
}

step() {
  echo "\$ $*"
  "$@" || failed=1
}

# The tests hardcode redis://127.0.0.1:6379, so the port has to be ours.
cmd_redis() {
  local failed=0 i=0
  command -v redis-server >/dev/null || die "redis-server is not installed"
  if redis-cli -p 6379 ping >/dev/null 2>&1; then
    die "something already listens on 6379 and the tests hardcode it; stop it first"
  fi
  redis_dir=$(mktemp -d "${TMPDIR:-/tmp}/verify-redis.XXXXXX")
  redis-server --port 6379 --bind 127.0.0.1 --save '' --appendonly no --dir "$redis_dir" \
    >"$redis_dir/log" 2>&1 &
  redis_pid=$!
  trap 'kill "$redis_pid" 2>/dev/null || true; rm -rf "$redis_dir"' EXIT
  until redis-cli -p 6379 ping >/dev/null 2>&1; do
    i=$((i + 1))
    [ $i -lt 50 ] && kill -0 "$redis_pid" 2>/dev/null || { cat "$redis_dir/log" >&2; die "redis did not start"; }
    sleep 0.1
  done
  step cargo test --locked -p rapina --no-fail-fast --features cache-redis,relay-redis --lib --test relay -- --ignored
  [ "$failed" = 0 ] || die "live Redis tests FAILED"
  echo "verify: live Redis tests ok"
}

case "${1:-}" in
  plan) shift; cmd_plan "$@" ;;
  features) cmd_features ;;
  redis) cmd_redis ;;
  *) sed -n '2,7p' "$0"; exit 2 ;;
esac
