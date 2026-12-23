# Running the dashboard on your own server

The dashboard is one program with one data folder. It needs no other database,
no other service and no account anywhere.

- [What you need](#what-you-need)
- [Start with Docker](#start-with-docker)
- [Start without Docker](#start-without-docker)
- [First start: make your account](#first-start-make-your-account)
- [Settings](#settings)
- [HTTPS](#https)
- [Apps, environments and read tokens](#apps-environments-and-read-tokens)
- [Firebase Remote Config](#firebase-remote-config)
- [Backup](#backup)
- [Restore](#restore)
- [Upgrade, and going back](#upgrade-and-going-back)
- [Forgotten password](#forgotten-password)
- [Problems](#problems)
- [What leaves your server](#what-leaves-your-server)

## What you need

| | |
|---|---|
| Memory after start | 7 MB |
| Memory after the first publish | 29 MB |
| Memory after 2000 reads | 60 MB |
| Most memory while importing a 4 MB file | 106 MB |
| Processor time while idle | 0 to 10 ms per minute, or 43 to 68 ms with Docker's health check |
| Processor time per read of 10 messages (3 KB) | 0.1 ms |
| Time per read, on the same computer | 0.2 ms, and 99 of 100 under 0.7 ms |
| Image | 47 MB to copy with `docker save`, 101 MB unpacked. `docker images` can list 148 MB |
| Data folder with 10 messages | under 0.1 MB |
| Building the image | 4 GB of disk, and about 4 minutes in a Docker with 4 GB of memory and 4 processors |

Measured on 20 December 2026 in the arm64 container on an Apple computer, limited
to 2 processors and 256 MB. The first three rows are what `docker stats` shows. The
import was measured outside Docker. The processor, read time and image rows are from
an earlier build of the same day. Real x64 hardware was not measured.

- A computer with Linux or macOS, x64 or arm64. Without Docker, Linux needs
  glibc 2.34 or newer, such as Debian 12 or Ubuntu 22.04.
- A copy of this repository. The commands below start in `apps/dashboard`:

  ```sh
  git clone https://github.com/dwikyhardi/remote_in_app_messaging.git
  cd remote_in_app_messaging/apps/dashboard
  ```

- For anyone but yourself on the same computer: a domain name and HTTPS.

Building needs much more memory and disk than running. When your server is
small, build the image on another computer and copy it over:

```sh
docker compose build
docker save iam-dashboard | ssh you@server.example.com docker load
```

If the two have different CPUs, build with
`DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose build` (or `linux/arm64`).
Docker Desktop can do that right away. Docker on Linux first needs
[QEMU](https://docs.docker.com/build/building/multi-platform/#qemu).

## Start with Docker

You need Docker with Compose 2.24 or newer.

```sh
cp dashboard.example.env .env
docker compose up -d --build
docker compose logs dashboard
```

The first build takes a while, because it downloads Flutter and Node. The log ends
with a setup code: go on with [First start](#first-start-make-your-account). Until
you set up [HTTPS](#https), it also warns that passwords travel unprotected. That
is fine while only this computer can open the dashboard.

`compose.yaml` keeps the dashboard on `127.0.0.1:8080`, so only the same computer
can open it. All data is in the Docker volume `iam-dashboard_data`. The container
runs as user 65532 without any extra rights, and cannot change its own files.

To keep the data in a folder of your own, change `data:/data` in `compose.yaml` to
`./data:/data`, and make the folder before the first start:

```sh
mkdir -m 700 data
sudo chown 65532 data    # Linux only
```

**Only the user that runs the dashboard may read the data folder.** It holds the
password hash, your drafts, and maybe keys for Firebase. The Docker volume and
the systemd service below take care of that. For any other folder, run `chmod 700`
on it.

## Start without Docker

You need Flutter in the version named in [`.fvmrc`](../../../.fvmrc), with
[FVM](https://fvm.app) or installed directly, and [Node](https://nodejs.org) 24 or
newer. Both are needed only to build: the server runs without them. Build on the
same kind of computer (system and CPU) as the server:

```sh
tool/build.sh
```

The result is in `dist/`. Keep these three folders together:

```text
dist/
  bin/iam_dashboard   the program
  lib/                SQLite, which the program loads
  web/                the pages people see
```

To try it out, with the data in `./data`:

```sh
dist/bin/iam_dashboard
```

To keep it running on Linux, give it its own user and let systemd start it:

```sh
sudo useradd --system --shell /usr/sbin/nologin --home-dir /var/lib/iam-dashboard iam-dashboard
sudo mkdir -p /opt/iam-dashboard
sudo cp -R dist/. /opt/iam-dashboard/
sudo cp dashboard.example.env /etc/iam-dashboard.env
```

In `/etc/iam-dashboard.env`, set the data folder:

```text
IAM_DATA_DIR=/var/lib/iam-dashboard
```

Save this as `/etc/systemd/system/iam-dashboard.service`:

```ini
[Unit]
Description=In-app message dashboard
Wants=network-online.target
After=network-online.target

[Service]
User=iam-dashboard
Group=iam-dashboard
Environment=IAM_CONFIG_FILE=/etc/iam-dashboard.env
ExecStart=/opt/iam-dashboard/bin/iam_dashboard serve
Restart=always
RestartSec=5
MemoryMax=256M

# systemd creates /var/lib/iam-dashboard, the only folder it may write to.
StateDirectory=iam-dashboard
StateDirectoryMode=0700
UMask=0077
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
PrivateDevices=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectKernelLogs=true
ProtectControlGroups=true
ProtectClock=true
ProtectHostname=true
NoNewPrivileges=true
CapabilityBoundingSet=
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK
RestrictNamespaces=true
RestrictSUIDSGID=true
LockPersonality=true
SystemCallArchitectures=native

[Install]
WantedBy=multi-user.target
```

Then start it and read its log:

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now iam-dashboard
sudo journalctl -u iam-dashboard
```

## First start: make your account

While there is no account, the log shows a code at every start:

```text
There is no account yet. Open the dashboard and make the first one with this code.
Setup code: ...
```

Open the dashboard, enter the code, and choose a username and a password of at
least 12 characters. On the same computer the address is <http://localhost:8080>.

The code proves that you can read the server's log, so nobody else can take over
a fresh dashboard. It stops working once the account exists. A restart before
that prints a new one.

When the server is somewhere else and HTTPS is not ready yet, open a tunnel, and
then use <http://localhost:8080> on your own computer:

```sh
ssh -L 8080:127.0.0.1:8080 you@server.example.com
```

There is one account. Everyone who uses it can change and publish everything.

## Settings

With Docker, put settings in `.env` next to `compose.yaml`, then run
`docker compose up -d`. Without Docker, use environment variables or a file with
`KEY=value` lines named by `IAM_CONFIG_FILE`. Environment variables win.
[`dashboard.example.env`](../dashboard.example.env) lists them all.

| Name | Default | Meaning |
|---|---|---|
| `IAM_HOST` | `127.0.0.1` | Address to listen on. Docker: set by `compose.yaml` |
| `IAM_PORT` | `8080` | Port to listen on |
| `IAM_DATA_DIR` | `./data` | Folder for the database and keys. Docker: `/data` |
| `IAM_WEB_DIR` | `../web` next to the program | Folder of the built web page |
| `IAM_PUBLIC_URL` | empty | Address people open, such as `https://iam.example.com`, without a path |
| `IAM_TRUST_PROXY` | `false` | `true` when a reverse proxy is in front. See [HTTPS](#https) |
| `IAM_SESSION_DAYS` | `7` | How many days a login lasts, 1 to 365 |
| `IAM_FIREBASE_KEYS_DIR` | `firebase-keys` in the data folder | Service account keys for Remote Config |

## HTTPS

**Do not let anyone reach the dashboard over a network without HTTPS.** Without
it, everyone on the way can read your password and change the messages your users
see.

The dashboard does not do HTTPS itself. Put a reverse proxy in front: a web
server that accepts HTTPS and passes requests on. Then set these two:

```text
IAM_PUBLIC_URL=https://iam.example.com
IAM_TRUST_PROXY=true
```

- `IAM_PUBLIC_URL` limits the login cookie to HTTPS and makes the dashboard
  refuse changes sent from any other address. Once it is set, log in only through
  that address.
- `IAM_TRUST_PROXY` makes the limit on wrong passwords count per visitor.
  Without it, five wrong passwords from anyone block the login for everyone for
  15 minutes. Turn it on only when nobody can get around the proxy. The server
  uses the **last** address in `X-Forwarded-For`, the one your proxy adds.

### Caddy

Caddy gets and renews the certificate by itself. The whole `Caddyfile`:

```caddyfile
iam.example.com {
	reverse_proxy 127.0.0.1:8080
}
```

### nginx

```nginx
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name iam.example.com;
    ssl_certificate     /etc/letsencrypt/live/iam.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/iam.example.com/privkey.pem;

    # Imports can be up to 5 MB.
    client_max_body_size 6m;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
```

### Only the messages public, the dashboard private

Apps need only the addresses under `/v1/`. The safest setup is to make only those
public. With Caddy:

```caddyfile
messages.example.com {
	handle /v1/* {
		reverse_proxy 127.0.0.1:8080
	}
	handle {
		respond 404
	}
}
```

With nginx, use `location /v1/ { ... }` with the lines from above, and
`location / { return 404; }`.

Open the dashboard itself through the tunnel from
[First start](#first-start-make-your-account) or a VPN. If you use
`http://localhost:8080`, leave `IAM_PUBLIC_URL` empty. The dashboard then shows
read links that start with `http://localhost:8080`: in your app, replace that
part with `https://messages.example.com`.

## Apps, environments and read tokens

One dashboard can hold many apps. Each app has one or more environments, such as
`staging` and `production`. Every environment has its own drafts, its own
published versions and its own link:

```text
https://iam.example.com/v1/<app>/<environment>/messages.json
```

Use the staging link in test builds and the production link in store builds.
[The package's quick start](../../../packages/remote_in_app_messaging/doc/quick-start.md#load-messages-from-the-dashboard)
has the code for your app.

Anyone who knows a link can read its published messages. An environment can also
ask for a **read token**: make a token in the dashboard, where it is shown only
once, and turn on **Ask for a read token**. Check it with:

```sh
curl -H 'Authorization: Bearer <token>' https://iam.example.com/v1/shop/production/messages.json
```

A token inside an app can be taken out of the app, so it is not a secret. Never
put anything private in a message. Create a new token before you delete an old
one: installed apps that still use the old one get no new messages.

## Firebase Remote Config

This is optional, for apps that already read their messages from Remote Config.
[Sending messages through Firebase Remote Config](remote-config.md) explains it.

With Docker, remove the `#` in front of the `firebase-keys` line in
`compose.yaml`, and put the key files in `firebase-keys/` next to it. On Linux,
the user inside the container has to be able to read them:

```sh
sudo chown -R 65532 firebase-keys
sudo chmod 700 firebase-keys
docker compose up -d
```

Without Docker, using the key file `shop.json` as an example:

```sh
sudo install -d -o iam-dashboard -g iam-dashboard -m 700 /var/lib/iam-dashboard/firebase-keys
sudo install -o iam-dashboard -g iam-dashboard -m 600 shop.json /var/lib/iam-dashboard/firebase-keys/
```

## Backup

The `backup` command writes a complete copy of the database, also while the
dashboard runs. Do not copy `dashboard.db` itself while it runs: the copy can be
broken.

With Docker, remove the `#` in front of the `backups` line in `compose.yaml`
first. Then make the folder, once:

```sh
mkdir -m 700 backups
sudo chown 65532 backups    # Linux only
docker compose up -d
```

And for every backup:

```sh
docker compose exec dashboard iam_dashboard backup "/backups/$(date +%F).db"
```

Without Docker:

```sh
sudo -u iam-dashboard env IAM_CONFIG_FILE=/etc/iam-dashboard.env \
  /opt/iam-dashboard/bin/iam_dashboard backup "/var/lib/iam-dashboard/$(date +%F).db"
```

- The command never replaces a file. Delete old backups yourself.
- Keep copies on another computer, and protect them: a backup holds the password
  hash and everything in your drafts.
- Also back up what is not in the database: `.env` or `/etc/iam-dashboard.env`,
  your changes to `compose.yaml`, and the `firebase-keys` folder. You can also
  create a new key at Google instead of keeping copies.

## Restore

This replaces everything in the dashboard with the backup. Stop the dashboard
first, put the backup in place as `dashboard.db`, and delete the `-wal` and `-shm`
files next to it: they belong to the old database.

With Docker, using the file `backups/2026-01-31.db` as an example:

```sh
docker compose down
docker run --rm -v iam-dashboard_data:/data -v "$PWD/backups:/backups:ro" debian:trixie-slim sh -c '
  cp /backups/2026-01-31.db /data/dashboard.db &&
  rm -f /data/dashboard.db-wal /data/dashboard.db-shm &&
  chown 65532:65532 /data/dashboard.db'
docker compose up -d
```

Without Docker:

```sh
sudo systemctl stop iam-dashboard
sudo cp /var/lib/iam-dashboard/2026-01-31.db /var/lib/iam-dashboard/dashboard.db
sudo rm -f /var/lib/iam-dashboard/dashboard.db-wal /var/lib/iam-dashboard/dashboard.db-shm
sudo chown iam-dashboard: /var/lib/iam-dashboard/dashboard.db
sudo systemctl start iam-dashboard
```

On a new server, start the dashboard there once, then restore in the same way. No
setup code is needed: your account is in the backup.

## Upgrade, and going back

Make a [backup](#backup), then get the new version. With Docker:

```sh
git pull
docker compose up -d --build
```

Without Docker:

```sh
git pull
tool/build.sh
sudo systemctl stop iam-dashboard
sudo rm -rf /opt/iam-dashboard/bin /opt/iam-dashboard/lib /opt/iam-dashboard/web
sudo cp -R dist/. /opt/iam-dashboard/
sudo systemctl start iam-dashboard
```

When a new version needs a different database, it changes yours at the first
start. Before that it saves a copy next to it, with the time (UTC) in its name,
such as `dashboard.db.before-v3-2026-01-31T090000Z`. If the change fails, the
database stays as it was. Delete old copies yourself.

To go back to the old version, check out the old commit and build again. If the
old version says that the database was made by a newer version, also
[restore](#restore) the newest `before-` copy or your backup. The `before-` copy
is in the data folder: with Docker, copy from
`/data/dashboard.db.before-v3-2026-01-31T090000Z`, with the time in your file's
name, instead of `/backups/2026-01-31.db`. Everything changed after the upgrade is
then gone.

## Forgotten password

Anyone who may run commands on the server can set a new one. It also ends all
logins of that user. With Docker:

```sh
docker compose exec dashboard iam_dashboard reset-password <username>
```

Without Docker:

```sh
sudo -u iam-dashboard env IAM_CONFIG_FILE=/etc/iam-dashboard.env \
  /opt/iam-dashboard/bin/iam_dashboard reset-password <username>
```

Type the new password when it asks. In a script, send it to standard input, with
`docker compose exec -T` for Docker.

## Problems

Look at the log first: `docker compose logs dashboard` or
`journalctl -u iam-dashboard`.

| What you see | What to do |
|---|---|
| "This request did not come from the dashboard" | `IAM_PUBLIC_URL` is not the address in your browser. They must match exactly, with `https://` and the port if there is one |
| Login works, but you are logged out at once | `IAM_PUBLIC_URL` starts with `https://`, but you opened an `http://` address |
| "Too many wrong attempts" without your doing | Set `IAM_TRUST_PROXY=true` when a proxy is in front. Waiting 15 minutes or a restart clears the count |
| "The built web app was not found" | `IAM_WEB_DIR` is wrong, or `web/` is not next to `bin/` |
| "Cannot listen on ... port 8080", or with Docker "port is already allocated" or "address already in use" | Another program uses the port. Choose another one with `IAM_PORT` |
| `sqlite3` or a library cannot be loaded | Keep `lib/` next to `bin/`, and build on the same system and CPU as the server |
| "Cannot write to the data folder", or "SQLite error 14: unable to open database" during a backup | The dashboard may not write to the data folder or the backup folder. With Docker, both must belong to user 65532: `sudo chown -R 65532 <folder>` |
| "Another dashboard is already running with the data folder" | Only one server may use a data folder. Stop the other one first. The `backup` and `reset-password` commands work while the server runs |
| A Firebase key is not in the list | The dashboard cannot read the file, and the log does not say so. Check the owner of the `firebase-keys` folder and of the file, see [Firebase Remote Config](#firebase-remote-config) |
| `docker compose ps` keeps saying "Restarting" | The last line of the log has the reason, such as a database from a newer version |
| An app gets `401` | The environment asks for a read token, and the app sends none or a deleted one |
| An app gets `404` | The app or environment in the link is misspelled. Copy the link from the dashboard |
| A published message does not show up | Apps load messages again only after `invalidateCache()`. Then check the audience, schedule and frequency of the message |
| Is it running at all? | `curl http://127.0.0.1:8080/healthz` answers `{"status":"ok"}` |

## What leaves your server

Nothing, unless you set up Firebase Remote Config. Then the server talks to
`oauth2.googleapis.com` and `firebaseremoteconfig.googleapis.com`, and to nothing
else. There are no usage statistics and no update checks.

The browser that shows the dashboard loads everything from your server, with two
exceptions:

- Pictures in your messages, from the addresses you enter.
- For emoji and scripts that the built-in font does not have, such as Arabic or
  Chinese, it downloads a font from `fonts.gstatic.com`, a Google address. Google
  then sees the visitor's IP address, but not the text. Without that connection
  the dashboard works, and those characters show as boxes.
