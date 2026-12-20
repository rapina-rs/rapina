#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

die() { echo "$*" >&2; exit 1; }
for tool in cargo oha curl jq; do
    command -v "$tool" >/dev/null || die "Install $tool (see benchmarks/http/README.md)"
done

port=${PORT:-38080}
warmup=${WARMUP:-5s}
duration=${DURATION:-15s}
trials=${TRIALS:-3}
concurrency=${CONCURRENCY:-50}
[[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || die "Invalid PORT"
for n in "$trials" "$concurrency"; do
    [[ $n =~ ^[1-9][0-9]*$ ]] || die "TRIALS and CONCURRENCY must be positive integers"
done
addr=127.0.0.1:$port
base=http://$addr
payload='{"message":"Hello, World!"}'
export CARGO_TARGET_DIR="$PWD/target"
cargo build --manifest-path Cargo.toml --workspace --release --locked >&2

tmp=$(mktemp -d)
server=
load=
stop() {
    if [[ -n $1 ]]; then
        kill "$1" 2>/dev/null || true
        wait "$1" 2>/dev/null || true
    fi
}
cleanup() {
    stop "$load"
    stop "$server"
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

probe=(curl -q --noproxy '*' --http1.1 -s --max-time 1)
start() {
    # Even an unrelated listener that never replies owns the port.
    local peer
    peer=$("${probe[@]}" -o /dev/null -w '%{remote_ip}' "$base/plaintext" || true)
    [[ -z $peer ]] || die "$addr already in use"
    RAPINA_HOST=127.0.0.1 RAPINA_PORT=$port RUST_LOG=off "target/release/$1-app" "$addr" >&2 &
    server=$!
    for ((i=0; i<50; i++)); do
        kill -0 "$server" 2>/dev/null || die "$1 exited during startup"
        if "${probe[@]}" -f -o /dev/null "$base/plaintext" && kill -0 "$server" 2>/dev/null; then
            return
        fi
        sleep 0.1
    done
    die "$1 readiness timed out"
}

measure() {
    local time=$1
    shift
    oha --no-tui --output-format json --http-version 1.1 -w -c "$concurrency" -z "$time" "$@" > "$tmp/run" &
    load=$!
    wait "$load"
    load=
    kill -0 "$server" || die "Server exited"
    jq -ce '
        if .summary.successRate == 1 and .errorDistribution == {}
           and (.statusCodeDistribution | keys == ["200"] and .["200"] > 0)
        then [.summary.requestsPerSec, .latencyPercentiles.p50, .latencyPercentiles.p99]
             | if all(.[]; type == "number" and . > 0) then . else error("Missing or invalid metrics") end
        else error({statusCodeDistribution, errorDistribution} | tostring) end
    ' "$tmp/run"
}

benchmark() {
    local method=$1 route=$2 type=$3 body=$4 actual trial
    local args=("$base$route")
    if [[ $method == POST ]]; then
        args+=(-H 'Content-Type: application/json' -d "$payload")
    fi
    echo "$app $method $route" >&2
    actual=$("${probe[@]}" -S -X "$method" -o "$tmp/body" -w '%{http_code} %{content_type}' "${args[@]}")
    [[ $actual == "200 $type" ]] || die "Unexpected response: $actual"
    printf '%s' "$body" > "$tmp/expected"
    cmp "$tmp/expected" "$tmp/body" >&2 || die "Unexpected body"

    measure "$warmup" -m "$method" "${args[@]}" >/dev/null
    for ((trial=0; trial<trials; trial++)); do
        measure "$duration" -m "$method" "${args[@]}"
    done > "$tmp/trials"
    jq -sr --arg app "$app" --arg request "$method $route" '
        def median: sort | length as $n | (.[($n/2 | floor)] + .[(($n-1)/2 | floor)]) / 2;
        transpose | map(median) |
        "| \($app) | \($request) | \(.[0]|round) | \(.[1]*1000000|round) | \(.[2]*1000000|round) |"
    ' "$tmp/trials"
}

echo '| Framework | Request | Requests/s | p50 (µs) | p99 (µs) |'
echo '|---|---|---:|---:|---:|'
for app in rapina axum; do
    start "$app"
    benchmark GET /plaintext 'text/plain; charset=utf-8' 'Hello, World!'
    benchmark GET /json application/json "$payload"
    benchmark GET /users/42 application/json '{"id":42}'
    benchmark POST /echo application/json "$payload"
    stop "$server"
    server=
done
