# HTTP benchmarks

Run `bash benchmarks/http/run.sh` from the repository root. Install Rust through rustup
and install curl, jq and oha (tested with 1.17.0) with `brew install curl jq oha`
or your package manager and `cargo install oha --version 1.17.0 --locked`.

Each server runs on one Tokio worker (override with `SERVER_THREADS`). The script
checks status, content type and exact body before each HTTP/1.1 keep-alive workload.
Defaults are PORT=38080, CONCURRENCY=50, WARMUP=5s, TRIALS=3 and DURATION=15s per trial.
For a smoke test run `WARMUP=1s TRIALS=1 DURATION=1s bash benchmarks/http/run.sh`.

## Workloads

| Request | Work and expected response (HTTP 200) |
|---|---|
| GET /plaintext | Route and return static `Hello, World!` as `text/plain; charset=utf-8`. |
| GET /json | Serialize a struct as `{"message":"Hello, World!"}`. |
| GET /users/42 | Extract a `u64` path parameter and serialize `{"id":42}`. |
| POST /echo | Deserialize `{"message":"Hello, World!"}` into a struct and serialize it back. |

All JSON requests and responses use `application/json`. The standalone workspace
builds both release binaries together using its own lockfile. Rapina discovers
annotated handlers and uses its protocol-detecting server and cached Date header.
axum uses explicit routes and `axum::serve` with HTTP/1 enabled. Neither app
adds middleware or logging. Server and runtime defaults can affect these numbers.

## Method

The runner starts Rapina first, stops it, then starts axum on the same loopback
port. Each workload gets a separate warm-up. oha waits for in-flight requests at
the deadline. The runner rejects errors, non-200 responses and missing metrics,
including during warm-up. It prints Markdown to stdout and diagnostics to stderr.
Redirect stdout to save a table.

Set PORT to a free TCP port, CONCURRENCY to the number of connections and TRIALS
to a positive count. WARMUP and DURATION accept oha durations such as `500ms`
or `10s`. The default run takes about 6 minutes 40 seconds after compilation.
Each column reports its own median across measured trials (mean of the two
middle values for even counts), rounded to whole requests per second or
microseconds. The latency columns summarize per-trial percentiles.

Each cell shows the median followed by the observed minimum and maximum in brackets.
With one trial the range has no information about run-to-run variability.

oha gets four threads by default (override with `THREADS`), so the server is the
limit: in a check on an 18-core Mac the server kept its one core busy while oha used
under half of its four. With one client thread, oha was the limit and both servers
reached the same ceiling.
It visits routes in table order for each server. Keep the settings, tool versions,
source, and host comparable across runs. Each invocation creates a fresh directory
under `TMPDIR` (default `/tmp`) or an existing `RESULTS_DIR`. Its path is printed
to stderr. It contains environment and build details and the raw oha JSON for
each warm-up and measured trial. Interrupted trials may leave incomplete files.

Loopback excludes real network latency and physical link behaviour. The client
and server compete for CPU time, and scheduling, background work, and thermal
changes during the fixed workload order can affect the measurements. Repeat
the full sequence on an idle host and inspect the ranges. Small gaps between
routes or frameworks may be noise. These workloads do not establish a route
speed ranking or predict database-backed application performance.
