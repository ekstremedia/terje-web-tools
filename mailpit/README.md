# mailpit: one mail catcher for every Docker project on this Mac

Set up 2026-12-17. One Mailpit catches the mail of every local project, instead of one per stack.

| | |
|---|---|
| Web UI | http://localhost:8025/mailpit/ (`/` alone is a 404: the webroot is `mailpit`) |
| SMTP from a container | `host.docker.internal:1025` |
| SMTP from the Mac itself | `127.0.0.1:1025` |
| Container | `mailpit` (compose project `dev-mailpit`, the name from before it moved here, kept so the mail volume stays the same), `restart: always`, so it starts with Docker Desktop |
| Mail kept | in the volume `dev-mailpit_mailpit_data`, through restarts, **until you delete it** (no automatic pruning) |

It starts by itself whenever Docker Desktop starts. By hand, in this folder:

| command | what it does |
|---|---|
| `make up` | start it (or apply a change to `docker-compose.yml`); the mail is kept |
| `make down` | stop it; the mail is kept |
| `make open` | open the UI in the browser |
| `make logs` | follow its log |
| `make update` | pull a newer Mailpit image and restart on it |
| `make clear` | delete every message (the same as "Delete all" in the UI) |

Without make: `docker compose up -d` / `docker compose down` here.

## Telling the projects apart

Mailpit accepts any SMTP username and password, and tags each message with the username
(`MP_TAGS_USERNAME`). Each project logs in with its own name, so its mail carries that tag:
click it in the sidebar, or search `tag:nesthus`.

## Who sends here

| project | how it is switched over (all in files that are not committed) |
|---|---|
| nesthus_2026 | `.env`: `DOCKER_MAIL_HOST=host.docker.internal`, `DOCKER_MAIL_USERNAME=nesthus`, `MAILPIT_REPLICAS=0` |
| vestfold-info | `.env`: the same three with username `vestfold`, plus `MAILPIT_URL` for `make up`'s banner |
| huskeapp | `.env`: `MAIL_HOST=host.docker.internal`, `MAIL_USERNAME=huskeapp`, `MAILPIT_URL`; `docker-compose.override.yml` sets its `mailpit` to `replicas: 0` (after ekstremedia/huskeapp#281 merges, `MAILPIT_REPLICAS=0` in `.env` can do that instead) |
| turlink-web | being wired up by its own session (2026-12-17): `host.docker.internal:1025`, username `turlink` |

nesthus_2026 and vestfold-info read `DOCKER_MAIL_HOST`, `DOCKER_MAIL_PORT`, `DOCKER_MAIL_USERNAME` and
`MAILPIT_REPLICAS` in their committed `docker-compose.yml`; huskeapp reads only `MAILPIT_REPLICAS` there,
because its mail settings already live in `.env`. The defaults are each stack's own `mailpit` service, so
other machines (the NUC) are unchanged.

## A new project

1. Do not add a `mailpit` service, or give it `deploy: replicas: ${MAILPIT_REPLICAS:-1}` so this Mac can turn it off.
2. SMTP host `host.docker.internal`, port `1025`, no encryption, username = the project's short name
   (a tag), any password. For Laravel: `MAIL_MAILER=smtp`, `MAIL_HOST=host.docker.internal`, `MAIL_PORT=1025`,
   `MAIL_USERNAME=<project>`. Docker Desktop resolves `host.docker.internal` by itself;
   `extra_hosts: ['host.docker.internal:host-gateway']` makes it work on Linux Docker too.
3. Send one message and check that it shows up with its tag.

Nothing else may bind 127.0.0.1:8025 or :1025 on this Mac.
