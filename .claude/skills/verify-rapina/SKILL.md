---
name: verify-rapina
description: Drive a real Rapina HTTP API the way a user does. Launches one of the runnable examples in rapina/examples (auth, todo_api, validation, macros, hello, json, ...) on a private port, hits its routes with curl, runs the rapina CLI (routes, doctor, openapi, llms) against it, and keeps the request/response evidence. Use when you need to prove framework behavior (routing, JWT auth, extractors, validation errors, introspection under /__rapina, CLI output) in a running server, not just in `just verify`.
---

# verify-rapina

Rapina is a Rust web framework. What its users touch is the HTTP API they build with it, plus the `rapina` CLI that inspects a running app. `just verify` is the test gate (fmt, clippy, build, tests). This skill is different: it starts a real server from `rapina/examples/<name>.rs`, drives it over HTTP, and records what happened.

Primary surface: an example server driven with curl. Secondary surface: the `rapina` CLI (`rapina-cli`, binary `rapina`) pointed at that server. Not covered yet: `rapina new`/`dev`/`migrate`/`jobs`/`seed`, the standalone example crates (`rapina/examples/todo-app`, `websocket-chat`, `url-shortener`), and feature-gated examples (`middleware`, `multipart`, `telemetry`, `pagination`).

Everything goes through one helper, `.claude/skills/verify-rapina/verify.sh` (call it `$V` below). Run commands from the repo root:

```bash
V=.claude/skills/verify-rapina/verify.sh
```

The Bash tool does not keep env vars between calls, so either chain a whole journey in one call or put `VERIFY_RUN_ID=<id>` in front of every `$V` call.

## Launch

```bash
export VERIFY_RUN_ID=$($V launch todo_api)
```

What it does:

- Builds the example (`cargo build -p rapina --example <name>`) and the CLI (`cargo build -p rapina-cli`), plain `cargo`, which picks up the nightly pinned in `rust-toolchain.toml`. A cold build takes minutes; warm is seconds. Build output goes to `build.log` in the evidence dir.
- Picks the first free port in 47810..47899 (checked with `lsof`), or takes `--port N`. It refuses a port that already has a listener.
- Starts the built binary directly (not `cargo run`, so the recorded PID is the server itself) with `RAPINA_HOST=127.0.0.1 RAPINA_PORT=<port>`. Those two override the address passed to `listen()` in every example, including those that hardcode `127.0.0.1:3000` (`resolve_listen_addr` in `rapina/src/app.rs`). It also sets `HOST`/`PORT` and `JWT_SECRET=verify-rapina-secret` (override with `JWT_SECRET=... $V launch ...` or `--env KEY=VALUE`).
- Ready means usable: it polls `GET /__rapina/routes` until it returns 200. Introspection is on in every debug build, and that route is public even when auth is enabled. If the process exits first, launch fails and prints the server log tail.
- stdout is only the run id (`<example>-<date>-<time>-<pid>`). The ready line and the evidence path go to stderr.

Examples need no database, migrations, or seed data. State lives in memory and starts empty on every launch. Feature-gated examples need `--features`, for example `$V launch multipart --features multipart`.

Several runs can go side by side: each one gets its own port, scratch dir, and evidence dir. Never drive a server this skill did not start, such as something a human left on port 3000.

Teardown is `$V cleanup` (see Cleanup).

## Doctor

```bash
VERIFY_RUN_ID=<id> $V doctor
```

Read-only. It checks that the PID is alive, that the port's listener is that PID, that `GET /__rapina/routes` answers 200, and that the binary is newer than `rapina/src`, `rapina-macros/src`, and the example file (otherwise you are driving a stale build). It also prints the git rev at launch and now. It exits non-zero with `doctor: NOT OK` on any failure. When it does, run cleanup and launch again rather than poking the instance. Run doctor first whenever a response looks wrong.

`rapina doctor` (the CLI command) is something different: a product feature that lints the running API's routes and OpenAPI. It is mapped in `features/cli-introspection.md`. It is not this health check.

## Drive

HTTP, recorded:

```bash
$V req <label> <METHOD> <path> [extra curl args...]
```

This runs curl against the run's base URL, prints `HTTP <code>  (<evidence file>)` on stderr and the response body alone on stdout, so `| jq` works. It writes `NNN-<label>.txt` in the evidence dir with the request line, curl args, response headers, and body. Example JWT journey, all in one Bash call:

```bash
V=.claude/skills/verify-rapina/verify.sh
export VERIFY_RUN_ID=$($V launch auth)
J='Content-Type: application/json'
TOKEN=$($V req login POST /login -H "$J" -d '{"username":"admin","password":"password"}' | jq -r .token)
$V req me GET /me -H "Authorization: Bearer $TOKEN"
$V req me-no-token GET /me
$V cleanup
```

CLI, recorded:

```bash
$V cli <label> <rapina args...>
```

This runs `target/debug/rapina <args>` with `RAPINA_PORT` set to the run's port, so `routes`, `doctor`, `openapi export|check` and `llms export` hit this server without `-p`. It runs in a scratch cwd so nothing is written into the repo, and sets `NO_COLOR=1`. It records the command, exit code, stdout and stderr in `NNN-<label>.txt`, and copies any files the command wrote (for example `openapi export -o openapi.json`) to `cli-files/` in the evidence dir. It always returns 0, so check the `exit N` it prints on stderr.

Free-form note in the evidence trail: `$V note "todo-update: PUT changed completed to true"`.

Stable handles: route paths and methods (from `GET /__rapina/routes`), JSON error `code` values (`UNAUTHORIZED`, `FORBIDDEN`, `NOT_FOUND`, `BAD_REQUEST`, `VALIDATION_ERROR`), and HTTP status codes. Never assert on `trace_id` or tokens; they change every request.

Feature recipes live in `features/`. Read `features/README.md` first.

## Evidence

Location: `<repo>/target/verify-evidence/verify-rapina/<run id>/`. `target/` is gitignored. The directory survives `$V cleanup`, but `cargo clean` deletes it, so copy it out if the proof must outlive the build dir. Contents:

- `state.txt`: example, port, PID, binary path, git rev, start time.
- `build.log`, `server.log`: build output and the server's stdout/stderr for the whole run.
- `NNN-<label>.txt`: one file per `req` or `cli` step, in order.
- `cli-files/`: files written by CLI steps.
- `notes.txt`: anything recorded with `$V note`.

Proof standards:

- Go through the real user path: HTTP requests to the example's routes and the real `rapina` binary. Do not call handlers from test code, mint JWTs with the secret, or add debug routes.
- Capture the action and the resulting state. A `POST` that returns 201 is not proof by itself. Follow it with a read (`GET /todos`) that shows the stored change, and after a `DELETE`, a read that shows it gone.
- Capture the failure paths a feature claims (401, 403, 404, 422) as well as the happy path.
- CLI proof is the command, exit code, stdout and stderr. When it writes a file, the file itself (in `cli-files/`).
- When a journey cannot run because the example lacks something (only one user, no OpenAPI enabled), record it as a failure with the reason. Do not swap in an easier path and call it verified.

## Cleanup

```bash
VERIFY_RUN_ID=<id> $V cleanup
```

Sends SIGTERM to the recorded PID (SIGKILL after 10 s), warns if something else still listens on the port (it never touches that process), deletes the scratch dir `${TMPDIR:-/tmp}/verify-rapina/<run id>/`, and lists the evidence it kept. Run it after every journey, including failed ones. It never kills by process name and never runs `cargo clean`. If you lost the run id, run `ls ${TMPDIR:-/tmp}/verify-rapina/`; each leftover dir has a `state` file with the PID.

## Helpers

- `verify.sh` (executable). Subcommands: `launch <example> [--port N] [--features F] [--env K=V]...`, `doctor`, `req <label> <METHOD> <path> [curl args]`, `cli <label> <rapina args>`, `note <text>`, `cleanup`. Running it with no arguments prints usage. It needs `cargo`, `curl` and `lsof`; recipes also use `jq`.
