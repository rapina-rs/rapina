# JWT auth

An API with `.with_auth(...)` rejects every request without a valid bearer token, except routes marked `#[public]` and the `/__rapina/*` introspection routes. A user logs in at a public route, gets a JWT, and uses it to reach protected routes. A handler can still refuse an authenticated user (403).

## Sub-features

- `auth-public` lets a public route through with no token (`POST /login`, `GET /__rapina/health`).
- `auth-login` returns `{token, expires_in}` for `admin`/`password`.
- `auth-login-bad` rejects wrong credentials with 401 `UNAUTHORIZED` "invalid credentials".
- `auth-missing` rejects a protected route with no header with 401 "missing authorization header".
- `auth-invalid` rejects a garbage token with 401 "invalid token".
- `auth-me` returns the current user from a valid token.
- `auth-forbidden` returns 403 `FORBIDDEN` when the token's user asks for someone else's data.

## How to get to it (user POV)

- `POST /login` with a JSON body `{"username","password"}`.
- `GET /me` and `GET /users/:id` with `Authorization: Bearer <token>`.
- `GET /__rapina/health` with no header.

## Driving it with verify.sh

Preconditions:

- `export VERIFY_RUN_ID=$($V launch auth)` succeeded and `$V doctor` prints `doctor: OK`.
- `J='Content-Type: application/json'`.

- **Public health.** Hit health without a token. Run `$V req auth-public-health GET /__rapina/health`. HTTP 200, body `{"status":"ok"}`.
- **Bad login.** Log in with a wrong password. Run `$V req auth-login-bad POST /login -H "$J" -d '{"username":"admin","password":"nope"}'`. HTTP 401, `error.code` is `UNAUTHORIZED`, `error.message` is `invalid credentials`.
- **Login.** Log in as admin. Run `TOKEN=$($V req auth-login POST /login -H "$J" -d '{"username":"admin","password":"password"}' | jq -r .token)`. HTTP 200, the body has a non-empty `token` and `expires_in` 3600.
- **Missing token.** Call a protected route bare. Run `$V req auth-missing GET /me`. HTTP 401, message `missing authorization header`.
- **Invalid token.** Send a garbage token. Run `$V req auth-invalid GET /me -H "Authorization: Bearer garbage"`. HTTP 401, message `invalid token`.
- **Current user.** Use the real token. Run `$V req auth-me GET /me -H "Authorization: Bearer $TOKEN"`. HTTP 200, body `{"id":"admin","username":"admin"}`.
- **Own data.** Run `$V req auth-self GET /users/admin -H "Authorization: Bearer $TOKEN"`. HTTP 200, `id` is `admin`.
- **Someone else's data.** Run `$V req auth-forbidden GET /users/bob -H "Authorization: Bearer $TOKEN"`. HTTP 403, `error.code` is `FORBIDDEN`, message `you can only access your own data`.
- **Proof.** Run `$V cleanup`. The evidence dir holds one file per step above, with the 200, 401, and 403 responses.

## Gotchas

- With auth enabled, a path that matches no route returns 401 `missing authorization header`, not 404. That includes `/__rapina/openapi.json` on this example, which never calls `.openapi()`. A 401 on a typo is not evidence that a route is protected. Check `GET /__rapina/routes` first.
- The `auth` example panics at startup without `JWT_SECRET`. `launch` sets one; if you override it with an empty value the server exits and launch reports it.
- The only valid login is `admin`/`password`, so there is no second user to test cross-user access with a real token. `auth-forbidden` uses a path parameter for a different user instead.
- `GET /__rapina/health` is not listed in `/__rapina/routes`, because health routes are registered after the introspection snapshot.
