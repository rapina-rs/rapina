# Todo CRUD

The `todo_api` example is a JSON CRUD API behind JWT auth with an in-memory store. A logged-in user creates todos, lists their own, updates title or completion, and deletes them. Missing todos answer 404.

## Sub-features

- `todo-list-empty` returns `[]` for a fresh server.
- `todo-create` returns 201 with a new todo (`id`, `user_id`, `title`, `completed: false`).
- `todo-update` changes `completed` and/or `title` and returns the updated todo.
- `todo-list` shows the stored todo with its updated fields.
- `todo-delete` returns 204 with an empty body.
- `todo-not-found` returns 404 `NOT_FOUND` "todo not found" for a deleted or unknown id.
- `todo-unauth` returns 401 without a token.

## How to get to it (user POV)

- `POST /login` with `{"username":"admin","password":"password"}` for a token.
- `GET /todos`, `POST /todos`, `PUT /todos/:id`, `DELETE /todos/:id` with `Authorization: Bearer <token>`.

## Driving it with verify.sh

Preconditions:

- `export VERIFY_RUN_ID=$($V launch todo_api)` succeeded and `$V doctor` prints `doctor: OK`.
- `J='Content-Type: application/json'`.
- `TOKEN=$($V req todo-login POST /login -H "$J" -d '{"username":"admin","password":"password"}' | jq -r .token)` and `A="Authorization: Bearer $TOKEN"`.

- **Unauthenticated.** List without a token. Run `$V req todo-unauth GET /todos`. HTTP 401, `UNAUTHORIZED`.
- **Empty list.** Run `$V req todo-list-empty GET /todos -H "$A"`. HTTP 200, body `[]`.
- **Create.** Run `ID=$($V req todo-create POST /todos -H "$A" -H "$J" -d '{"title":"Write verify skill"}' | jq -r .id)`. HTTP 201 Created in the evidence file, body has `title` `Write verify skill`, `completed` false, `user_id` `admin`.
- **Update.** Mark it done. Run `$V req todo-update PUT /todos/$ID -H "$A" -H "$J" -d '{"completed":true}'`. HTTP 200, `completed` true, `title` unchanged.
- **Read back.** Run `$V req todo-list GET /todos -H "$A"`. HTTP 200, one element with that `id` and `completed` true.
- **Delete.** Run `$V req todo-delete DELETE /todos/$ID -H "$A"`. HTTP 204, empty body.
- **Gone.** Run `$V req todo-not-found DELETE /todos/$ID -H "$A"`. HTTP 404, `error.code` `NOT_FOUND`, message `todo not found`. Then `$V req todo-list-after GET /todos -H "$A"` returns `[]`.
- **Proof.** Run `$V cleanup`. The evidence shows create, update, read back, delete, and the empty list after.

## Gotchas

- State is in memory. Every launch starts empty, and cleanup throws it away. Do not expect todos to survive a relaunch.
- Ownership checks (403 "you can only update your own todos") need a second user, and the login only accepts `admin`. The 403 path cannot be reached from the user side with this example; report it as unverified rather than minting a token with the secret.
- `PUT` with an empty object `{}` succeeds and changes nothing. Assert the field you meant to change.
- Without `JWT_SECRET` the example falls back to `dev-secret` with a warning. `launch` always sets one.
