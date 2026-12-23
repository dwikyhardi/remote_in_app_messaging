# In-app message dashboard

A web page you host yourself to write, check, preview and publish the messages
that the [`remote_in_app_messaging`](../../packages/remote_in_app_messaging)
Flutter package shows. Your app reads the published messages from a link, or
through Firebase Remote Config.

![The message editor, with a live preview on a phone](docs/images/editor.png)

| All messages of an app | Who sees which message, and why |
|---|---|
| ![The list of messages](docs/images/messages.png) | ![The page that checks who sees a message](docs/images/who-sees-it.png) |

## Quick start

With Docker running, in this folder or at the top of the repository:

```sh
docker compose up --build
```

The first start takes a few minutes, because it downloads Flutter and Node. When
the terminal shows a setup code, open <http://localhost:8080> and enter it. Ctrl+C
stops the dashboard, and the same command starts it again with your messages.
Only this computer can open it until you set up HTTPS.

Is port 8080 in use? Choose another one, and open that address instead:

```sh
IAM_PORT=8090 docker compose up --build
```

## Documentation

- [Running it on your own server](docs/self-hosting.md): with or without Docker,
  HTTPS, settings, backup, upgrade, problems
- [Loading the messages in your app](../../packages/remote_in_app_messaging/doc/quick-start.md#load-messages-from-the-dashboard)
- [Sending messages through Firebase Remote Config](docs/remote-config.md)
- [Server API](docs/api.md)

## Development

| Folder | What it is |
|---|---|
| `shared/` | Checks and comparisons of messages, used by both sides |
| `server/` | The server: API, database, and the link apps read |
| `web/` | The web page, in React and TypeScript |
| `flutter/` | The phone preview, and the checks of `shared/` as JavaScript for the page |
| `samples/` | Message files the tests use |
| `tool/` | `build.sh` builds all into `dist/`, `measure.dart` measures it |

Run every Dart and Flutter command through [FVM](https://fvm.app), after
`fvm flutter pub get` (`fvm dart pub get` in `shared/` and `server/`). The web page
needs [Node](https://nodejs.org) 24 or newer: run `npm ci` in `web/` first.

| In | Check | Test |
|---|---|---|
| `shared/`, `server/` | `fvm dart analyze` | `fvm dart test` |
| `flutter/` | `fvm flutter analyze` | `fvm flutter test` |
| `web/` | `npm run check` | `npm test` |

To see your changes in the browser, build and start everything:

```sh
tool/build.sh
dist/bin/iam_dashboard
```

After a change to only one side, `tool/build.sh server` or `tool/build.sh web` is
enough. The data is in `data/`, which Git ignores.

While you work on the page, `npm run dev` in `web/` shows every change at once, at
the address it prints. It needs the server above, and what `tool/build.sh web`
put into `web/public/`.

`npm test` opens the page in Google Chrome, which must be installed, with the real
server. It uses `dist/bin` and `web/dist`: run `tool/build.sh` once, and
`npm run build` after a change to the page. `HEADED=1 npm test` shows the browser.
To compare the speed of two builds, see the first lines of
`web/tests/bench/bench.ts`.
