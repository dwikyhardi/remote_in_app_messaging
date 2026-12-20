# In-app message dashboard

A web page you host yourself to write, check, preview and publish the messages
that the [`remote_in_app_messaging`](../../packages/remote_in_app_messaging)
Flutter package shows. Your app reads the published messages from a link, or
through Firebase Remote Config.

## Quick start

With Docker running, in this folder or at the top of the repository:

```sh
docker compose up --build
```

The first start takes a few minutes, because it downloads Flutter. When the
terminal shows a setup code, open <http://localhost:8080> and enter it. Ctrl+C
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
| `app/` | The web page, in Flutter |
| `samples/` | Message files the tests use |
| `tool/` | `build.sh` builds all into `dist/`, `measure.dart` measures it |

Run every command through [FVM](https://fvm.app), after `fvm flutter pub get`
(`fvm dart pub get` in `shared/` and `server/`):

| In | Check | Test |
|---|---|---|
| `shared/`, `server/` | `fvm dart analyze` | `fvm dart test` |
| `app/` | `fvm flutter analyze` | `fvm flutter test` |

To see your changes in the browser, build and start everything:

```sh
tool/build.sh
dist/bin/iam_dashboard
```

After a change to only one side, `tool/build.sh server` or `tool/build.sh web` is
enough. The data is in `data/`, which Git ignores.
