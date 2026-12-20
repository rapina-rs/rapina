# HTTP benchmarks

Run `bash benchmarks/http/run.sh` from the repository root. Install Rust through rustup
and install curl, jq and oha (tested with 1.17.0) with `brew install curl jq oha`
or your package manager and `cargo install oha --version 1.17.0 --locked`.

Both apps use four Tokio workers. The script checks status, content type and exact
body before each HTTP/1.1 keep-alive workload. Defaults are PORT=38080,
CONCURRENCY=50, WARMUP=5s, TRIALS=3 and DURATION=15s per trial.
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

The load generator and server share CPU resources on loopback. Repeat on an idle
machine to assess variability. These small handlers do not predict performance
for database-backed applications.

## Measured results

One run with the defaults above, using Rapina source revision
`e5e25db06b7a83d7c20a6377f5870a98d3560f11` and benchmark revision
`914ad16a2dab421a8d93e82838c71e2289fbcd83`.

- Apple M5 Max, 18 available cores, 64 GiB RAM, macOS 27.2 (arm64)
- rustc 1.95.0-nightly (a33907a7a 2026-02-14), oha 1.17.0
- Rapina 0.14.0, axum 0.8.9, Tokio 1.54.2, Hyper 1.13.1,
  serde 1.0.230 and serde_json 1.0.157. See [Cargo.lock](Cargo.lock) for the full set.

| Framework | Request | Requests/s | p50 (µs) | p99 (µs) |
|---|---|---:|---:|---:|
| rapina | GET /plaintext | 69368 | 509 | 3546 |
| rapina | GET /json | 56545 | 595 | 5382 |
| rapina | GET /users/42 | 71572 | 520 | 3677 |
| rapina | POST /echo | 83373 | 488 | 2238 |
| axum | GET /plaintext | 91193 | 446 | 1804 |
| axum | GET /json | 58447 | 598 | 4505 |
| axum | GET /users/42 | 40430 | 688 | 8600 |
| axum | POST /echo | 56541 | 564 | 4760 |
