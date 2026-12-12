---
name: verify-public-routes
description: Check that rapina's auth skips a request only when the route the router actually dispatches it to is registered public (or sits under the /__rapina segment). Use when a change touches rapina/src/auth/ (AuthMiddleware, PublicRoutes::is_public), rapina/src/router/ (resolve, resolve_pattern, handle, static_map, trie, freeze), Next::resolve_pattern or MiddlewareStack in rapina/src/middleware/mod.rs, Rapina::prepare or public_route in rapina/src/app.rs, or TestClient, and before shipping anything near GHSA-6p8w-qrph-3h7p.
---

# Verify public route resolution in auth

## The promise

**Property.** A request without a token reaches a handler only if that handler's route, the one `Router::handle` really dispatches to, was registered public with the exact same method and pattern, or its pattern is `/__rapina` or starts with `/__rapina/`. When it is public, the request does reach it. A request that matches no route gets 401, not 404.

**Harm if broken.** An anonymous caller runs a protected handler (this shipped once: public `GET /users/:id` let anyone call protected `GET /users/current`, and `/__rapinafoo` counted as public), or a public endpoint starts demanding a token.

## How it is checked

Property based testing with `proptest` on the real crate, not a model. A verifier that runs on the code (Kani) is the wrong fit: the property crosses string matching over a radix trie, a `HashMap`, hyper requests and async middleware, which Kani cannot explore usefully, and the bug class is about which route wins, which generated route tables reach well.

Each generated case builds a real app: `Rapina::new().with_auth(..)`, up to six routes from a small colliding alphabet (`users`, `current`, `a`, `__rapina`, `__rapinafoo`, and params `:p0`..`:p2`, optional trailing slash) over `GET`/`POST`/`DELETE`, a random subset registered with `public_route`. `TestClient::new` runs `Rapina::prepare` (auth placement, public route validation, introspection routes, `sort_routes`, `freeze`) and serves it over a real local socket. Requests are aimed at every route with params filled by values that may be another route's static segment (`current`, `curren%74`, empty), the same paths under other methods, and random paths.

The oracle is the router itself. Each request goes out once **with** a valid token; the handler that answers returns `route:<i>`, so we learn what `Router::handle` dispatched to (or 404). The same request then goes out **without** a token and must be identical if route `i` is public by the spec in `spec_public`, else 401. Two fixed tests replay the exact GHSA shapes.

Files:

- `.claude/skills/verify-public-routes/run.sh`: the one command.
- `.claude/skills/verify-public-routes/harness/tests/public_routes.rs`: generators, oracle, GHSA regressions.
- `.claude/skills/verify-public-routes/harness/Cargo.toml` and `Cargo.lock`: standalone crate (its own empty `[workspace]`), path dependency on `rapina/`, `proptest = "=1.11.0"`. Its build goes to `harness/target/`, never the workspace `target/`.

## Run it

From the repo root:

```bash
.claude/skills/verify-public-routes/run.sh
```

Install: only rustup. The script reads the channel from `rust-toolchain.toml` (currently `nightly-2026-02-15`) and forces it via `RUSTUP_TOOLCHAIN`, and builds with `--locked` against the harness lockfile. First build about 25s, then about 3s per run (1000 generated cases plus the two fixed tests, debug profile so introspection routes are on as in dev). More cases: `PROPTEST_CASES=20000 .claude/skills/verify-public-routes/run.sh`. One test: append its name, e.g. `run.sh ghsa_static_route_behind_public_param`.

Pass looks like `test result: ok. 3 passed`.

## Reading a failure

The message starts with one of these and then lists the shrunk route table (`route:<i> METHOD pattern (public|protected)`) and requests:

- `AUTH BYPASS: GET /users/current dispatches to route:1 (GET /users/current, protected), but without a token it answered 200 OK and route:1 ran`. A real security bug: a protected handler ran anonymously. Look at how `AuthMiddleware::handle` decides `is_public` versus what `Router::handle` dispatches.
- `PUBLIC ROUTE BLOCKED: ...`. A public route answered 401 without a token. Usually `Router::resolve` and `Router::handle` disagree (they are two copies of the static map then trie lookup), or `is_public` stopped matching an exact pattern.
- `UNRESOLVED NOT PROTECTED: GET / matches no route ...`. An unknown path skipped auth (404 instead of 401). Leaks which paths exist and means auth is deciding from the raw path.
- `HARNESS, NOT A FINDING: out of local TCP ports`. Every case opens a socket; wait 30 seconds and rerun.
- `harness: ... answered 200 "..." which is no generated route`. The harness alphabet collided with a built in route (for example someone added a generated segment named `routes` or `llms.txt`, which hits introspection). Fix the alphabet, not rapina.

Shrinking is capped at 512 steps, so the table can carry extra routes; the first two named in the message are the ones that matter. Replay a finding by turning it into a `fixed(...)` test next to the GHSA ones.

Real bug versus modeling error: the oracle never models routing, it asks the router. So a failure is a modeling error only if `spec_public` no longer states the intended promise (for example the team decides `/__rapina` should be protected) or a generated route is not something a user can register. Do not weaken `spec_public` or narrow the alphabet to make a failure go away; report it with the counterexample.

## Shown able to fail (at 8126b0c)

Each scratch break below made the run fail, then was reverted with `git checkout`:

1. `AuthMiddleware` also treats a request as public when any public pattern matches the raw path via `extract_path_params` (the pre #863 logic). Random search found `AUTH BYPASS: POST /users dispatches to route:1 (POST /users, protected) ... route:0 POST /:p0 (public)` in 3 of 3 runs; `ghsa_static_route_behind_public_param` failed too.
2. `PublicRoutes::is_public` uses `pattern.starts_with("/__rapina")`. Found `AUTH BYPASS: GET /__rapinafoo/a/users dispatches to route:0 (GET /__rapinafoo/a/:p2, protected)`.
3. `Router::resolve` checks the trie before the static map (so `resolve_pattern` and `handle` disagree). Found `PUBLIC ROUTE BLOCKED: GET /__rapina/__rapinafoo dispatches to route:3 ... 401`.
4. Raw path auth with a whole segment `/__rapina` check. Found `UNRESOLVED NOT PROTECTED: GET /__rapina matches no route`.

## Scope

Covered: the decision in `AuthMiddleware::handle` against the dispatch in `Router::handle`, for every route table and request in the generated space, through `Rapina::prepare` and `TestClient`.

Not covered, by design or bound:

- Only route tables of up to six routes, depth three, from the alphabet above; methods `GET`, `POST`, `DELETE`. `HEAD`, extension methods, very deep paths are not generated.
- Middleware that rewrites method or path before auth (the comment in `AuthMiddleware::handle` relies on that); none is installed here.
- `#[public]` via `inventory` and `Rapina::discover` (the harness registers with `public_route`, which feeds the same `PublicRoutes::add`); `Router::group` prefixes; relay and websocket routes.
- Release builds (introspection routes off); token validation itself (`AuthConfig::decode`); `CurrentUser` extraction.
- `RapinaService` (tower) and `server::serve` use the same `MiddlewareStack::execute`, but are not driven directly.

## Coverage record

Last confirmed that this verification describes the code at commit `8126b0cdbeaaf4b8ddf85092df2f092fbc9717eb`.

| Check | Code it covers |
| --- | --- |
| `auth_skip_matches_dispatched_route` | `rapina/src/auth/middleware.rs` `AuthMiddleware::handle`; `rapina/src/auth/mod.rs` `PublicRoutes::{add, is_public}`; `rapina/src/middleware/mod.rs` `Next::{run, resolve_pattern}`, `MiddlewareStack::execute`; `rapina/src/router/mod.rs` `Router::{resolve, resolve_pattern, prepare_request, handle, sort_routes, freeze}`; `rapina/src/router/static_map.rs`; `rapina/src/router/trie.rs`; `rapina/src/app.rs` `Rapina::{with_auth, public_route, prepare}`; `rapina/src/testing/client.rs` `TestClient` |
| `ghsa_static_route_behind_public_param` | same, GHSA shape one |
| `ghsa_rapina_prefix_is_whole_segment` | same, GHSA shape two |

To see whether the covered code moved since the sync commit:

```bash
git diff --stat 8126b0cdbeaaf4b8ddf85092df2f092fbc9717eb -- rapina/src/auth rapina/src/router rapina/src/middleware/mod.rs rapina/src/app.rs rapina/src/testing/client.rs
```

If that lists changes, read them before trusting a pass. Things that need the harness updated: a new route syntax (wildcards, suffix params; add it to `pattern_strategy` and `targeted_path`), a changed public rule (update `spec_public` and the property sentence above, deliberately), new built in routes whose segments collide with the alphabet, or `TestClient`/`prepare` signature changes.

Move the sync commit forward only after you have read the diff, confirmed the harness still describes the code, and seen `run.sh` pass (or fail only on findings you are reporting). If you changed the harness, also rerun one scratch break from the list above to show it still fails, then revert it and confirm `git diff -- rapina/` is empty.
