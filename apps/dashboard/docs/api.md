# Server API

Two kinds of address: the public read address that apps use, and `/api`, which
only the dashboard uses and which needs a login.

## Read address (for apps)

`GET /v1/{app}/{env}/messages.json` returns the published messages, never drafts.

- `200` with the JSON document and a strong `ETag`, or `304` when
  `If-None-Match` matches. `HEAD` works too.
- Before the first publish: `{"version":1,"messages":[]}`.
- `404` for an unknown app or environment.
- `401` when the environment requires a read token and
  `Authorization: Bearer <token>` is missing or wrong. Tokens are never read
  from the query string, because addresses end up in logs.
- `Cache-Control: public, no-cache`, or `private, no-cache` when a token is required.
- `Access-Control-Allow-Origin: *`, so Flutter web apps can read it and its
  `ETag`. A preflight `OPTIONS` allows the `Authorization` and `If-None-Match`
  headers.

`GET /healthz` returns `200 {"status":"ok"}` when the database answers.

## Rules for `/api`

- JSON in, JSON out. Times are ISO-8601 UTC strings.
- The login cookie is `HttpOnly`, `SameSite=Strict`, and `Secure` when the
  dashboard is served over HTTPS.
- Every request that changes something needs `X-Requested-With: iam-dashboard`,
  and its `Origin`, when sent, must be the dashboard's own.
- An error looks like
  `{"error":{"code":"stale","message":"Plain sentence.","issues":[...]}}`.
  `issues` is only there for code `invalid`, and lists at most 100.
- A body may have 1 MB, an import 5 MB, and a login or setup 16 KB.

| Status | Codes |
|---|---|
| 400 | `bad_request` |
| 401 | `login_required`, `wrong_credentials`, `wrong_setup_token` |
| 403 | `wrong_origin` |
| 404 | `not_found` |
| 409 | `stale`, `taken`, `nothing_to_publish`, `setup_done`, `remote_changed` |
| 413 | `too_large` |
| 422 | `invalid` |
| 429 | `too_many_attempts` (with `Retry-After`) |
| 500 | `server_error` (the server's log says what) |
| 502 | `remote_config` |

## Account

| Request | Body | Answer |
|---|---|---|
| `GET /api/session` | | `{"setupRequired":bool,"user":{"username":s}\|null,"version":s}` |
| `POST /api/setup` | `{"token","username","password"}` | session, sets cookie |
| `POST /api/login` | `{"username","password"}` | session, sets cookie |
| `POST /api/logout` | | `204` |
| `POST /api/password` | `{"current","next"}` | `204`, ends all other sessions |

Passwords need 12 to 256 characters. `token` is the one-time setup code: while
there is no account, the server prints it at start as `Setup code: <code>`.

Five wrong attempts from one address (or IPv6 /64 network) block it for 15
minutes, and thirty for one username block that name at addresses where nobody
has logged in since the server started. Somebody with very many addresses can
therefore keep you from logging in at a new address or right after a restart,
but not at one you used before, and open sessions keep working.

## Apps and environments

Slugs match `^[a-z0-9][a-z0-9-]{0,62}$`. `E` below stands for `/api/apps/{app}/envs/{env}`.

| Request | Body | Answer |
|---|---|---|
| `GET /api/apps` | | `[App]` |
| `POST /api/apps` | `{"slug","name","envs":[{"slug","name"}]}` (one or more) | `201 App` |
| `PATCH /api/apps/{app}` | `{"name"}` | `App` |
| `DELETE /api/apps/{app}` | `{"confirm":"<app slug>"}` | `204` |
| `POST /api/apps/{app}/envs` | `{"slug","name"}` | `201 Env` |
| `PATCH E` | `{"name"?,"requireToken"?}` | `Env` |
| `DELETE E` | `{"confirm":"<env slug>"}` | `204` |

```text
App = {"slug","name","envs":[Env]}
Env = {"slug","name","requireToken":bool,"publishedNumber":int|null,"messageCount":int,"readPath":"/v1/shop/production/messages.json"}
```

`messageCount` counts the messages in the draft. Names need 1 to 100 characters.

## Drafts

| Request | Body | Answer |
|---|---|---|
| `GET E/draft` | | `Draft` |
| `POST E/draft/messages` | `{"json":{...}}` | `201 DraftMessage`, added at the end |
| `PUT E/draft/messages/{id}` | `{"rev":int,"json":{...}}` (a new `json.id` renames it) | `DraftMessage` |
| `DELETE E/draft/messages/{id}?rev=N` | | `204` |
| `PUT E/draft/order` | `{"draftRev":int,"ids":[...]}` (every id, once) | `Draft` |
| `POST E/draft/discard` | `{"draftRev":int}` | `Draft`, equal to the published version |
| `POST E/import?mode=replace\|append&draftRev=N` | the file's raw text | `Draft` |
| `GET E/export?source=draft\|published` or `?number=N` | | the JSON file |

```text
Draft = {"draftRev":int,"settings":{...}|null,"messages":[DraftMessage],
         "published":{"number":int,"publishedAt":s,"document":{...}|[...]}|null}
DraftMessage = {"id","rev":int,"updatedAt":s,"json":{...},"issues":[Issue]}
Issue = {"level":"error"|"warning","code","path","message"}
```

- `settings` is everything in the file outside `messages`. It is null when the
  imported file was a bare list, and the export is then a bare list too.
- Drafts may hold errors; publishing may not. Only an entry that is not an
  object, has no text `id`, reuses an id, or has the id `.` or `..`, which web
  addresses leave out, is refused with `422 invalid`.
- Discarding before the first publish is refused with `404`, because there is
  nothing to go back to.
- `draftRev` starts at a number made from the clock and grows with every change
  to the draft. `rev` belongs to one message.
  An old value gets `409 stale` and changes nothing.
- `mode=replace` replaces the messages and the settings. `mode=append` adds the
  messages at the end and keeps the current settings.
- An import without a `messages` list is refused with `422`. One that is not
  valid JSON, is nested deeper than 64 levels, or has more than 200000 objects
  and lists, with `400`.
- An import is refused with `422` when storing it would change it: a number too
  large to keep exactly, or a key used twice in one object.
- Browsers cannot hold every number (`1.0`, or integers above 2^53). On `PUT`
  the server keeps the stored number wherever the sent one is its rounded form.

## Publishing

| Request | Body | Answer |
|---|---|---|
| `POST E/publish` | `{"draftRev":int,"publishedNumber":int\|null,"note":s}` | `201 Version` |
| `GET E/versions` | | `[Version]`, newest first |
| `GET E/versions/{n}` | | `Version` plus `"document"` |
| `POST E/versions/{n}/rollback` | `{"publishedNumber":int}` | `201 Version`, a new version with the old content |
| `POST E/versions/{n}/to-draft` | `{"draftRev":int}` | `Draft` |

```text
Version = {"number":int,"kind":"publish"|"rollback","sourceNumber":int|null,"note":s,
           "createdAt":s,"createdBy":s,"messageCount":int,"current":bool}
```

Publishing refuses any error-level issue with `422`, and so does a rollback, with
the checks of today. A rollback does not touch drafts.
Both answer `409 nothing_to_publish` when apps already get the same document.

## Read tokens

| Request | Body | Answer |
|---|---|---|
| `GET E/tokens` | | `[{"id":int,"name":s,"createdAt":s}]` |
| `POST E/tokens` | `{"name"}` | `201 {"id","name","createdAt","token"}`, shown once |
| `DELETE E/tokens/{id}` | | `204` |

## Firebase Remote Config

| Request | Body | Answer |
|---|---|---|
| `GET E/remote-config` | | `{"keys":[{"name","projectId"}],"settings":{"key","parameter"}\|null,"lastPush":{"number":int,"pushedAt":s,"pushedBy":s}\|null}` |
| `PUT E/remote-config` | `{"key","parameter"}` | same as GET |
| `DELETE E/remote-config` | | `204` |
| `POST E/remote-config/preview` | `{"number":int}` | `{"key","parameter","etag","parameterExists":bool,"group":s\|null,"before":s\|null,"after":s,"conditions":[s],"totalChars":int,"limitChars":int}` |
| `POST E/remote-config/push` | `{"number":int,"etag":s,"key":s,"parameter":s}` | `{"pushedAt","templateVersion"}` |

`number` must be the current published version, otherwise `409 stale`. Without
settings, preview and push answer `404`. A push sends back the `etag`, `key` and
`parameter` of the preview, and answers `409 stale` when the settings name
another key or parameter by now. New settings forget the last push, and a push
that was under way when they changed is not shown as the last one. Service
account keys are files on the server. The API only ever returns their name and
project id. The server's log names a key file it cannot use.

## Settings

Environment variables win over the config file (`KEY=value` lines) named by
`IAM_CONFIG_FILE`. One pair of quotes around a value in that file is left out.

| Name | Default | Meaning |
|---|---|---|
| `IAM_HOST` | `127.0.0.1` | Address to listen on |
| `IAM_PORT` | `8080` | Port to listen on |
| `IAM_DATA_DIR` | `./data` | Folder for the database and keys |
| `IAM_WEB_DIR` | `../web` next to the program | Built web page |
| `IAM_PUBLIC_URL` | empty | Address people open, such as `https://iam.example.com` |
| `IAM_TRUST_PROXY` | `false` | Use the last `X-Forwarded-For` entry as the client address for login limits |
| `IAM_SESSION_DAYS` | `7` | How long a login lasts |
| `IAM_FIREBASE_KEYS_DIR` | `<data>/firebase-keys` | Service account key files |

Only one server can use a data folder at a time: a second one refuses to start.
Files the program creates can only be read by the user that runs it. Before a new
version changes the database, it saves a copy next to it, named after the new
database version and the time, such as
`dashboard.db.before-v3-2026-01-31T090000Z`.

## Commands

| Command | What it does |
|---|---|
| `iam_dashboard` or `iam_dashboard serve` | Runs the server |
| `iam_dashboard backup <file>` | Writes a safe copy of the database, also while running |
| `iam_dashboard reset-password <username>` | Reads a new password from standard input and ends that user's sessions |
| `iam_dashboard healthcheck` | Exit code 0 when the running server is healthy |
