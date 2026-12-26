# Introspection endpoints

Every debug build serves a route listing at `/__rapina/routes` and an LLM-oriented summary at `/__rapina/llms.txt`. Apps that call `.openapi(title, version)` also serve `/__rapina/openapi.json`, and apps with `.with_health_check(true)` serve `/__rapina/health`, `/health/live`, and `/health/ready`. These routes are always public, even under auth.

## Sub-features

- `intro-routes` lists each user route with `method`, `path`, `handler_name`, and schemas where known.
- `intro-openapi` serves an OpenAPI 3.0.3 document with the app's title, version, and paths.
- `intro-llms` serves markdown headed by the app title with one `### METHOD /path` section per route.
- `intro-health` serves `{"status":"ok"}` on the three health routes.
- `intro-app-routes` shows that the listed routes really answer (`GET /`, `GET /users/:id` including its 400 and 404 branches).

## How to get to it (user POV)

- `GET /__rapina/routes`, `GET /__rapina/openapi.json`, `GET /__rapina/llms.txt`.
- `GET /__rapina/health`, `GET /__rapina/health/live`, `GET /__rapina/health/ready`.

## Driving it with verify.sh

Preconditions:

- `export VERIFY_RUN_ID=$($V launch macros)` succeeded and `$V doctor` prints `doctor: OK`. `macros` is the only single-file example that enables OpenAPI.

- **Routes.** Run `$V req intro-routes GET /__rapina/routes | jq -c '[.[]|[.method,.path]]'`. HTTP 200, exactly `[["GET","/"],["GET","/users/:id"],["GET","/me"],["POST","/users"]]`.
- **OpenAPI.** Run `$V req intro-openapi GET /__rapina/openapi.json | jq -c '{openapi,info,paths:(.paths|keys)}'`. HTTP 200, `openapi` `3.0.3`, `info` `{"title":"Rapina Test","version":"1.0.0"}`, paths `["/","/me","/users","/users/{id}"]`.
- **llms.txt.** Run `$V req intro-llms GET /__rapina/llms.txt | grep '^#'`. HTTP 200, headings `# Rapina Test`, `## Routes`, then `### GET /`, `### GET /users/:id`, `### GET /me`, `### POST /users`.
- **Health.** Run `$V req intro-health GET /__rapina/health`, `$V req intro-health-live GET /__rapina/health/live`, `$V req intro-health-ready GET /__rapina/health/ready`. Each is HTTP 200 `{"status":"ok"}`.
- **Listed routes answer.** Run `$V req intro-root GET /` (200 `Hello from Rapina Demo!`), `$V req intro-user GET /users/7` (200, `id` 7), `$V req intro-user-zero GET /users/0` (400 `id cannot be zero`), `$V req intro-user-missing GET /users/999` (404 `user not found`).
- **Proof.** Run `$V cleanup`. The evidence holds the full routes JSON, OpenAPI document, and llms.txt bodies.

## Gotchas

- `/__rapina/routes` uses `:id` and OpenAPI uses `{id}`. Compare paths with that in mind.
- Introspection and llms.txt default on only in debug builds (`cfg!(debug_assertions)`). `launch` builds debug. A release build hides them and `launch` would never see ready.
- Health and introspection routes are not in the routes listing or in llms.txt. Absence there is expected.
- On an example without `.openapi()`, `/__rapina/openapi.json` is 404, or 401 when auth is enabled (see `jwt-auth.md`).
- An unknown path on this example (no auth) is 404 with an empty body.
