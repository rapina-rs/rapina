# Rapina verification map

This directory is the maintained source for verifying what a Rapina user sees: the HTTP behavior of an API built with the framework, and the `rapina` CLI pointed at it. Every journey runs against an example in `rapina/examples/` launched by `../verify.sh`. Read this index first, then use the matching feature file as the recipe.

## Baseline preconditions

- Run from the repo root with `V=.claude/skills/verify-rapina/verify.sh`.
- Launch the example the feature file names: `export VERIFY_RUN_ID=$($V launch <example>)`. It picks a free port in 47810..47899 and starts with empty in-memory state.
- `$V doctor` prints `doctor: OK` before the first request.
- `JWT_SECRET` is `verify-rapina-secret` unless you set it before launch.
- `jq` is on `PATH`.
- Never drive a server that this run did not launch.

## Driving conventions

- Send every HTTP step through `$V req <label> <METHOD> <path> [curl args]` and every CLI step through `$V cli <label> <rapina args>`, so each one lands in the evidence dir.
- Use the feature's sub-feature ID as the label prefix, for example `auth-login`, `auth-me-no-token`.
- The Bash tool forgets env vars between calls. Run a whole journey in one call, or put `VERIFY_RUN_ID=<id>` before each `$V`.
- `req` prints the body alone on stdout. Capture tokens and IDs with `| jq -r .token` or `| jq -r .id`.
- Assert on status codes, error `code` values, and body fields. Never assert on `trace_id`, token strings, or generated UUIDs.
- Finish every journey with `$V cleanup`, pass or fail.

## Proof and skip reporting

- Evidence lives in `target/verify-evidence/verify-rapina/<run id>/` and survives cleanup.
- Pair each mutation with a later read that shows the stored result.
- Prove each failure path the feature lists (401, 403, 404, 400, 422) as well as the happy path.
- CLI proof is the recorded command, exit code, stdout, and stderr, plus any written file under `cli-files/`.
- When a journey cannot run, report the attempted command and the unmet precondition. Do not report it as verified through some other path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order.

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify.sh` starts with `Preconditions:` and uses labeled bullets that pair each user action with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

## Features

- [JWT auth](./jwt-auth.md) covers public versus protected routes, login, bearer tokens, and the 401 and 403 paths (`auth` example).
- [Todo CRUD](./todo-crud.md) covers authenticated JSON create, list, update, delete, and the not found path (`todo_api` example).
- [Request validation](./validation.md) covers `Validated<Json<T>>` 422 errors, malformed JSON 400s, and the accepted path (`validation` example).
- [Introspection endpoints](./introspection.md) covers `/__rapina/routes`, `/__rapina/openapi.json`, `/__rapina/llms.txt`, and health checks (`macros` example).
- [CLI against a running API](./cli-introspection.md) covers `rapina routes`, `rapina doctor`, `rapina openapi export|check`, and `rapina llms export` (`macros` and `auth` examples).

Not mapped yet: `rapina new`, `rapina dev`, `rapina migrate`, `rapina jobs`, `rapina seed`, the standalone crates in `rapina/examples/todo-app` and `websocket-chat`, and the feature-gated examples (`middleware`, `multipart`, `telemetry`, `pagination`, `sse`).
