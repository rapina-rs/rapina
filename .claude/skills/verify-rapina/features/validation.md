# Request validation

Handlers that take `Validated<Json<T>>` reject bodies that parse but break field rules with 422 `VALIDATION_ERROR` and per-field details. Bodies that are not valid JSON for the type are 400 `BAD_REQUEST` before validation runs. Valid bodies reach the handler.

## Sub-features

- `validation-422` returns 422 with `error.details` keyed by field (`name`, `email`, `password`, `age`), each with a rule `code` and `params`.
- `validation-ok` accepts a valid body and returns the created user.
- `validation-malformed` returns 400 "Invalid JSON in request body: ..." for broken JSON.
- `validation-missing-field` returns 400 naming the missing field.
- `validation-list` returns the fixed user list from `GET /users`.

## How to get to it (user POV)

- `POST /users` with a JSON body `{"name","email","password","age"}`.
- `GET /users`.

## Driving it with verify.sh

Preconditions:

- `export VERIFY_RUN_ID=$($V launch validation)` succeeded and `$V doctor` prints `doctor: OK`.
- `J='Content-Type: application/json'`.

- **List.** Run `$V req validation-list GET /users`. HTTP 200, two users `Alice` and `Bob`.
- **Every rule broken.** Run `$V req validation-422 POST /users -H "$J" -d '{"name":"","email":"bad","password":"short","age":10}'`. HTTP 422, `error.code` `VALIDATION_ERROR`, `error.message` `validation failed`, and `error.details` has `name[0].code` `length`, `email[0].code` `email`, `password[0].code` `length`, `age[0].code` `range` with `params.min` 18.
- **Valid body.** Run `$V req validation-ok POST /users -H "$J" -d '{"name":"Ana","email":"ana@example.com","password":"longenough","age":30}'`. HTTP 200, body `{"id":1,"name":"Ana","email":"ana@example.com"}`.
- **Malformed JSON.** Run `$V req validation-malformed POST /users -H "$J" -d '{"name":'`. HTTP 400, `BAD_REQUEST`, message starts with `Invalid JSON in request body`.
- **Missing field.** Run `$V req validation-missing-field POST /users -H "$J" -d '{"name":"Ana"}'`. HTTP 400, message contains ``missing field `email` ``.
- **Proof.** Run `$V cleanup`. The evidence shows the 422 details, the 400s, and the accepted body.

## Gotchas

- A missing field is a deserialization error (400), not a validation error (422). Use present but invalid values to reach 422.
- The handler does not check `Content-Type`. A body sent without the header is still accepted, so a missing header is not a negative test here.
- The example hardcodes `127.0.0.1:3000` in `listen()`. `launch` overrides it with `RAPINA_HOST`/`RAPINA_PORT`; if a request lands on port 3000, something else is answering.
- `POST /users` always returns `id` 1. Nothing is stored, so there is no read back to do.
