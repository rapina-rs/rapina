# CLI against a running API

The `rapina` CLI inspects a running app over HTTP. `rapina routes` prints the route table, `rapina doctor` lints routes, schemas, error docs, OpenAPI, and llms.txt, `rapina openapi export` writes the spec, `rapina openapi check` compares a saved spec with the live one, and `rapina llms export` writes llms.txt. All of them find the server through `--port`, or `RAPINA_PORT`, which `$V cli` sets.

## Sub-features

- `cli-routes` prints a `METHOD PATH HANDLER` table and `N route(s) registered`.
- `cli-doctor` prints passed checks and warnings and a `Summary:` line, exit 0 when there are no errors.
- `cli-openapi-export` writes `openapi.json`.
- `cli-openapi-check` reports `OpenAPI spec is up to date` against a just-exported file.
- `cli-llms-export` writes `llms.txt`.
- `cli-doctor-no-openapi` warns `OpenAPI endpoint: not enabled` on an app without `.openapi()`.

## How to get to it (user POV)

- `rapina routes [-p PORT]`
- `rapina doctor [-p PORT]`
- `rapina openapi export [-o FILE] [-p PORT]` and `rapina openapi check [FILE] [-p PORT]`
- `rapina llms export [-o FILE] [-p PORT]`

## Driving it with verify.sh

Preconditions:

- `export VERIFY_RUN_ID=$($V launch macros)` succeeded and `$V doctor` prints `doctor: OK`. `launch` also built `target/debug/rapina`.

- **Route table.** Run `$V cli cli-routes routes`. Exit 0, stdout lists `GET /`, `GET /users/:id`, `GET /me`, `POST /users` and `4 route(s) registered`.
- **Doctor.** Run `$V cli cli-doctor doctor`. Exit 0, stdout has `llms.txt is enabled and reachable`, `All operations have descriptions`, and `Summary: 3 passed, 5 warnings, 0 errors`.
- **Export spec.** Run `$V cli cli-openapi-export openapi export -o openapi.json`. Exit 0, `OpenAPI spec exported to openapi.json`, and `cli-files/openapi.json` in the evidence dir has `"title": "Rapina Test"`.
- **Check spec.** Run `$V cli cli-openapi-check openapi check`. Exit 0, `OpenAPI spec is up to date`.
- **Export llms.txt.** Run `$V cli cli-llms-export llms export -o llms.txt`. Exit 0, and `cli-files/llms.txt` starts with `# Rapina Test`.
- **No OpenAPI.** Run `$V cleanup`, then `export VERIFY_RUN_ID=$($V launch auth)` and `$V cli cli-doctor-no-openapi doctor`. Exit 0, stdout has `OpenAPI endpoint: not enabled` and `Summary: 3 passed, 4 warnings, 0 errors`.
- **Proof.** Run `$V cleanup`. Each step's command, exit code, stdout, and stderr are in the evidence dir, with the written files in `cli-files/`.

## Gotchas

- `rapina doctor` first checks `AGENTS.md` in the current directory. `$V cli` runs in an empty scratch dir, so it always warns `AGENTS.md not found`. That warning is about the cwd, not the API. Never run `doctor --fix-agents` from the repo root during verification, because it rewrites `AGENTS.md`.
- `rapina openapi check` with no file argument reads `openapi.json` from the cwd. Export first, in the same run.
- `$V cli` always returns 0. Read the `exit N` line, or `# exit:` in the evidence file.
- Without `RAPINA_PORT` or `-p`, every command defaults to port 3000, and on this machine something else may be listening there. Always go through `$V cli`.
- The warning counts in `Summary:` depend on the example's handlers. If they change, compare them with the example source before calling it a regression.
