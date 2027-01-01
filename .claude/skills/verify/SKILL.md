---
name: verify
description: Entry point for proving that a rapina change works, end to end, without help. Reads the diff and says which checks it needs, from just verify alone to the feature gated tests CI never runs (jobs, metrics, relay, multipart, websocket, jwks), live Redis tests, a running example driven over HTTP (verify-rapina), the public route property check (verify-public-routes) and a generated CLI project. Use before calling any change in this repo done, before opening a PR, and when checking a contributor PR.
---

# verify

Start here. This skill picks the checks a change needs and sends you to the right one. Run everything from the repo root.

## 1. Ask for the plan

```bash
.claude/skills/verify/run.sh plan          # against origin/main
.claude/skills/verify/run.sh plan HEAD~1   # against something else
```

It reads the changed files, uncommitted and untracked ones included, and prints `RUN` or `skip` for each check, with the files that asked for it. Run every `RUN`. A `skip` is a default, not a verdict: if you know the change reaches further than its file paths show, run the check anyway and say why.

| Check | What it proves | When |
| --- | --- | --- |
| `just verify` | pins, fmt, clippy on all features, build, tests on **default features** | always |
| `run.sh features` | the tests behind database (jobs, migrations, pagination), metrics, websocket, relay, multipart, tower, otel, graphql, cron and jwks, plus the CLI's import, seed and jobs | gated code, code it runs on (router, macros, state), a manifest or `Cargo.lock` |
| `run.sh redis` | the `#[ignore]` tests of the Redis cache and relay, on a real Redis | those backends, or a `redis` bump |
| `verify-rapina` | what a client sees from a running server, and the CLI pointed at it | behavior visible over HTTP |
| `verify-public-routes` | no request without a token reaches a protected handler | auth, router, middleware chain, `app.rs`, `TestClient` |
| Generated project | the code the CLI writes compiles and serves | templates, `new`, `add`, codegen |

`just verify` alone is enough when nothing else says `RUN`: docs, CHANGELOG, comments, or default feature code that no client can see. Green there says nothing about gated code. Clippy type checks it and no test runs it, and no CI job runs those tests either.

## 2. Run the checks

Run `just verify` first. Nothing else is worth reading while it is red.

**Feature tests.** `run.sh features` takes its list from `rapina/Cargo.toml`, so a new feature is included on its own. It runs jwks separately: with `database` on as well, rustls finds two crypto providers and every jwt test panics ([#746](https://github.com/rapina-rs/rapina/issues/746)). A change that claims to fix that is proven by the combination itself:

```bash
cargo test --locked -p rapina --all-features --lib jwt::
```

Postgres and MySQL only compile here. The database tests run on SQLite.

**A running server.** Read the `verify-rapina` skill and follow the recipe the plan names. When no recipe shows the behavior you changed, launch the closest example and send the requests that do, failure paths included. If no example reaches it, write a small one as `rapina/examples/probe.rs`, launch it with `verify.sh launch probe` on the change and on the base, compare the evidence, and delete it. Then make sure a `TestClient` test holds the same behavior in place, because the probe does not ship.

**Public routes.** Read the `verify-public-routes` skill before you interpret a failure. `AUTH BYPASS` is a security bug: stop and report it privately, not in a public issue or PR.

**Generated projects.** Build what the CLI writes against this checkout, not the published crate:

```bash
cargo build -p rapina-cli
repo=$PWD; dir=$(mktemp -d); cd "$dir"
"$repo/target/debug/rapina" new demo --template crud --db sqlite --no-ai
cd demo
printf '\n[patch.crates-io]\nrapina = { path = "%s/rapina" }\nrapina-macros = { path = "%s/rapina-macros" }\n' "$repo" "$repo" >>Cargo.toml
CARGO_TARGET_DIR="$repo/target/generated" cargo build
```

Use the template you changed, and run `add` or `import` in it when that is what changed. Then start the binary with `RAPINA_HOST=127.0.0.1` and `RAPINA_PORT` set to a free port (it needs both) and request a route. The crud handlers are `TODO` stubs that never touch the table, so a list that stays empty after a create is not a bug.

## 3. Show that the proof can fail

A pass counts only if the check would have failed without the change. Take the one check that covers the change and run it on the base too, or undo the fix in a scratch worktree, and keep both results:

```bash
git worktree add --detach ../rapina-base origin/main
```

If it passes on both sides, it does not cover the change. Find or write one that does.

## 4. Report

For each `RUN`: the command, its summary line, and where the evidence is. For the change itself: before and after. Then what stayed unproven and why. A check that could not run is reported as not run, never as passed.

A failure is old only if it also happens on a clean `origin/main`, checked now. Do not trust a remembered list of known failures.

## Not covered by any check here

Live Postgres and MySQL, the export to a real OTLP collector, `rapina dev`, and the standalone crates in `rapina/examples/*/`, which have to be started by hand from their own directory. The MSRV, stable, cargo deny, doc test and publish dry run jobs stay in CI.

## Disk

All the feature builds together take tens of GB with debug info. On a small disk, export `CARGO_INCREMENTAL=0 CARGO_PROFILE_DEV_DEBUG=0` before you start.
