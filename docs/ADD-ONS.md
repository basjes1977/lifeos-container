# Add-ons: lifeos-imap and Commonbook

Two projects work with this container:

- [lifeos-imap](https://github.com/basjes1977/lifeos-imap) gives LifeOS mail over IMAP and SMTP. It installs into the
  container's LifeOS the same way as on any other machine.
- [Commonbook](https://github.com/getcommonbook/commonbook) indexes your git repositories and lets an agent ask, with
  the MCP tool `find_existing`, what already exists before it builds something. Its server runs outside the container;
  the container is a client.

Each can be used without the other. [Together](#together-commonbook-finds-lifeos-imap) shows how they meet.

> [!IMPORTANT]
> **Status.** The two boot test checks in [Testing this guide](#testing-this-guide) passed on Linux amd64 (Docker
> Engine, the base image this repository pins, LifeOS 10.0.215.1, the container's own Bun) on 2026-12-13, and on a Mac
> with Apple Silicon (arm64, Colima 0.10.3, Docker 29.5.2) the same day. A step marked "measured on Linux amd64" was
> run by one of them, in the form the label says. Not run: Docker Desktop, the override that puts only `mcp` on this container's network, a Commonbook server of your own
> outside the test, and an `https://` URL; those stay **not tested**. What the guide says about lifeos-imap and
> Commonbook beyond that is read in their own documentation and source (the version is named where it matters).

## lifeos-imap

`imap.ts` is not a standalone program: it lives in `~/.claude/LIFEOS/TOOLS/Imap/` and imports LifeOS's own mail
helpers and send gate (`../gmail.ts`, `../lib/SendGate.ts`, `../LifeosConfig`), per its
[INSTALL.md](https://github.com/basjes1977/lifeos-imap/blob/main/INSTALL.md). In this container, `~/.claude` is a link
into the volume, so the tool, its account file and the password survive a recreate. The boot test checks that: after
a recreate on the same volume, `profile` and `list` must work again with nothing set up anew (measured on Linux
amd64, 2026-12-13).

### Before you start

- LifeOS Core must be installed. The LifeOS installer that the container runs only places the LifeOS skill;
  `~/.claude/LIFEOS/TOOLS`, with the `gmail.ts`, `lib/SendGate.ts` and `Secrets.ts` that lifeos-imap uses, comes
  with Core (read in the LifeOS 10.0.215.1 installer and in `Tools/InstallAll.ts` of that release).
  - **The normal way:** log in to Claude and run the LifeOS first run, `/LifeOS setup`
    ([INSTALL.md](../INSTALL.md#8-the-lifeos-first-run)). That this places Core in the container was seen on the Intel
    Mac (the `lifeos` command worked after it); lifeos-imap after `/LifeOS setup` is **not tested**.
  - **What the boot test did instead**, because it has no Claude login: it ran the mechanical half of setup,
    `bun ~/.claude/skills/LifeOS/Tools/InstallAll.ts --yes --json --config-root ~/.claude`, as the agent. Measured on
    Linux amd64 (2026-12-13): it **exited 1**. Only its DeployComponents step failed, on the statusline component:
    it could not schedule `statusline-refresh`, because the container has neither launchd nor systemd (this
    repository's `statusline` feature runs its own refresher loop for that reason). Every other step exited 0, Core
    was placed, and lifeos-imap's tests, `profile` and `list` all worked afterwards. This is a test shortcut, not a
    replacement for `/LifeOS setup`, which also asks its questions and wires what you choose.
- The container needs to reach `github.com` and the npm registry, which it can: outgoing traffic is open
  ([What is not safe](WHAT-IS-NOT-SAFE.md#outgoing-traffic-is-not-filtered)). Nothing extra is needed from this
  repository: `git` and `bun` are already in the container.

### 1. Put it in place (measured on Linux amd64, boot test imap-addon, 2026-12-13)

Log in with `ssh -p 2222 agent@127.0.0.1`, then:

```sh
cd ~/.claude/LIFEOS/TOOLS
git clone https://github.com/basjes1977/lifeos-imap.git Imap
cd Imap
git checkout --detach 6f961f7      # optional: the one commit the boot test pins; leave it out for the newest
bun install --frozen-lockfile
bun test imap.test.ts              # lifeos-imap's own tests; they need no mail server
```

The test ran these with the full commit hash (`6f961f7a97c44802614e4cfb98469ea4ba2d7062`); the newest commit without
the pin is **not tested**.

### 2. Describe your mailbox (measured on Linux amd64, boot test imap-addon, 2026-12-13)

The account file goes in a folder that `imap.ts` derives from your LifeOS configuration. Ask the tool where that is,
instead of guessing:

```sh
cd ~/.claude/LIFEOS/TOOLS/Imap
dir=$(bun -e 'import { credentialDir } from "./imap.ts"; console.log(credentialDir())')
mkdir -p -m 700 "$dir"
cp account.example.json "$dir/main.json"
chmod 600 "$dir/main.json"
```

Edit `main.json`: your address and your server's IMAP and SMTP host and port. Leave `"password"` as
`{ "env": "IMAP_PASSWORD" }`. `imap.ts` refuses a literal password, an account file that group or others can read,
and a connection without TLS or with a certificate it cannot verify (lifeos-imap
[REFERENCE.md](https://github.com/basjes1977/lifeos-imap/blob/main/docs/REFERENCE.md#account-file)).

Measured: the folder from `credentialDir()`, `mkdir -m 700` and an account file with mode 600 holding the test
server's host and the ports 3993 and 3465 with `"secure": true`. The test wrote that file directly instead of
copying and editing `account.example.json`. Without a password, `imap.ts profile` failed, as it should; the check
that it fails with imap.ts's own reason, `password env IMAP_PASSWORD is not set`, and not with some other error,
passed too (measured on Linux amd64, 2026-12-13).

### 3. The password, from a source (measured on Linux amd64, boot test imap-addon, 2026-12-13)

The password never goes on a command line. Store it in the LifeOS secrets file with LifeOS's own tool, inside the
container:

```sh
cd ~/.claude && bun LIFEOS/TOOLS/Secrets.ts set IMAP_PASSWORD     # type or paste it at the prompt
bun LIFEOS/TOOLS/Secrets.ts has IMAP_PASSWORD                       # prints "IMAP_PASSWORD yes", never the value
```

Per the source of `Secrets.ts` in LifeOS 10.0.215.1, `set` reads the value from the terminal with echo off, or from
stdin when it is piped, and writes `~/.claude/.env` with mode 600. Off macOS it does not seal that file. The other
sources `imap.ts` accepts (a file with mode 600, or a password manager behind warden-mcp) are in its
[REFERENCE.md](https://github.com/basjes1977/lifeos-imap/blob/main/docs/REFERENCE.md#password-sources).

Measured: the value piped on stdin to `Secrets.ts set` (from the test host, over ssh), then `has` printed
`IMAP_PASSWORD yes`. Typing it at the prompt with echo off is **not tested**. To pipe it in from your own machine
without putting it on a command line, read it from a file there:
`ssh -p 2222 agent@127.0.0.1 'cd ~/.claude && bun LIFEOS/TOOLS/Secrets.ts set IMAP_PASSWORD' < password-file`
(that exact command is **not tested**; the test sent the same thing on stdin).

What that means here: `~/.claude/.env` is on the volume, so the agent can read it, and the
[backup holds it unencrypted](WHAT-IS-NOT-SAFE.md#the-backup-holds-secrets). Many providers let you make an app
password for one mailbox; use one of those, not the password of your account.

### 4. Check it, read-only (measured on Linux amd64, boot test imap-addon, 2026-12-13)

```sh
cd ~/.claude/LIFEOS/TOOLS/Imap
bun imap.ts profile           # server, capabilities, special folders
bun imap.ts list "" 5         # the five newest messages in INBOX
```

Both open the mailbox read-only (lifeos-imap's REFERENCE.md). If your mail server's certificate comes from your own
certificate authority, give Bun that CA in `SSL_CERT_FILE` (Bun's docs: "a PEM file of CA certificates that Bun
trusts in addition to its bundled root certificates",
[environment variables](https://bun.com/docs/runtime/environment-variables)). Verification stays on.

Measured: against GreenMail 2.1.18 over implicit TLS (IMAPS 3993), with a certificate for the test server's name
from a CA that Bun knew only through `SSL_CERT_FILE`; `profile` answered and `list` showed a message delivered over
SMTP just before. A real provider's mail server is **not tested**.

What stops the agent from sending mail unasked is in lifeos-imap's own
[INSTALL.md, step 5](https://github.com/basjes1977/lifeos-imap/blob/main/INSTALL.md#5-know-what-guards-it); it applies
in the container unchanged.

## Commonbook

### Where the server runs

Outside the container: as its own compose stack on the same machine, or on another machine. The server is Postgres
with pgvector, a sync loop that clones your repositories, and the MCP server (Commonbook's `compose.yaml`). The forge
tokens stay in its `sync` container and the MCP server never sees them (Commonbook's docs, *Configure*), so the agent
in this container never holds them either. Install the server with Commonbook's own guide,
`docs-site/src/content/docs/start/install.md` in its repository.

What the server needs, read in Commonbook's docs and source at commit `defbe7d` (0.1.0):

- **No API key and no external embedding service.** The embedding models run on the server's CPU with fastembed:
  `sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2` and `Qdrant/bm25`, downloaded once from Hugging Face
  (about 240 MB; `COMMONBOOK_DENSE_MODEL`, `COMMONBOOK_SPARSE_MODEL`).
- **A client token.** `COMMONBOOK_MCP_TOKEN` (at least 32 characters; every client is then called `default`), or one
  token per agent in `COMMONBOOK_MCP_TOKENS` as `name:sha256hex`, made with
  `docker compose run --rm -T --no-deps mcp commonbook-mcp --hash-token < token-file`.
- **Forge tokens only where needed.** A GitHub source works without `GITHUB_TOKEN` for public repositories (the code
  sends a token only when the variable is set); GitHub then allows 60 API requests an hour per address
  ([GitHub's rate limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api)).
- **Ports.** Only the MCP server is published, on `127.0.0.1:8080`: `POST /mcp` (MCP over streamable HTTP, bearer
  token), `POST /hint` and `POST /signal` (the hook), `GET /healthz` (answers `ok`, no token) and `GET /metrics`.

### The client packages: the `commonbook` feature

Commonbook's installer for Claude Code needs `jq` and `python3`. The container has neither, and the agent has no
sudo. Add `commonbook` to `AGENT_FEATURES` in `.env` and recreate the container (`docker compose up -d`). At every
start, `init/65-commonbook.sh` then installs those two packages as root from Alpine's signed package index, the same
way the `dashboard` feature installs its packages. Measured on Linux amd64 (boot test commonbook-addon, 2026-12-13):
with the feature on, `jq` and `python3` were on the agent's PATH and `sudo -n true` did not work for the agent.

Why this design:

- **No sudo for the agent.** The other way would be the `sudo` feature, which lets anything the agent runs become
  root ([What is not safe](WHAT-IS-NOT-SAFE.md#passwordless-sudo)). The feature gives the agent two programs and no
  extra rights.
- **It comes back after a recreate.** Packages live in the container's own layer and are gone after a recreate; a
  start-up script installs them again, as for every other feature.
- **Nothing user-specific in the image.** The client itself (the skill, the hook and the MCP registration) is the
  agent's own install, made with Commonbook's installer below, so the URL and the token stay out of this repository.
- **The cost:** like all Alpine packages here, they are not pinned (README, *Pinned versions*).

### How the container reaches the server

Outgoing traffic from the container is not filtered
([What is not safe](WHAT-IS-NOT-SAFE.md#outgoing-traffic-is-not-filtered)), so it can reach a Commonbook server
anywhere it has a route to. If you closed outgoing traffic with an internal network and a proxy, allow the
Commonbook host there. Pick one of these (**not tested**, except the shape the boot test uses, see below):

- **Another machine.** Put a reverse proxy with TLS in front of the MCP server, as Commonbook's *Running it for a
  team* page says, and use its `https://` URL, for example `https://commonbook.example.org/mcp`.
- **The same Linux machine.** Commonbook publishes its port on the host's `127.0.0.1`. Whether this container can
  reach a port there was not measured (**not tested**; see also [What is not safe](WHAT-IS-NOT-SAFE.md)). Put the MCP server on this container's network instead, with a `compose.override.yaml` in the Commonbook
  folder (Compose reads that file next to `compose.yaml` by default, per
  [Docker's docs](https://docs.docker.com/compose/how-tos/multiple-compose-files/merge/)), then `docker compose up -d`
  there, after this container is up:

  ```yaml
  services:
    mcp:
      networks: [default, lifeos]
  networks:
    lifeos:
      name: lifeos-container_default     # this repository's project network
      external: true
  ```

  The URL is then `http://mcp:8080/mcp`. That is plain HTTP to a host that is not loopback, so the installer wants
  `--allow-insecure-http`, and the token crosses the Docker network unencrypted. Postgres and the sync loop stay on
  Commonbook's own network. This override itself is **not tested**. What was measured on Linux amd64 (boot test
  commonbook-addon, 2026-12-13) is the same reach by another route: the test put the whole throwaway stack on its
  test network, so that it creates no extra network, and the container reached `http://mcp:8080/mcp` there.
- **The same Mac.** The container reaches services on the Mac's loopback through `host.docker.internal`
  ([measured for other services](MAC.md#the-container-can-reach-services-on-your-mac), not for Commonbook), so the
  URL would be `http://host.docker.internal:8080/mcp`, again with `--allow-insecure-http`. If you added the firewall
  rule from that section of the Mac guide, it is likely to block this path too (**not tested**).

### The token in the container (measured on Linux amd64, boot test commonbook-addon, 2026-12-13)

Make a token for this container on the server (one token per agent, see above), then copy it in from your own
machine over ssh, on stdin, so it is on no command line:

```sh
ssh -p 2222 agent@127.0.0.1 'umask 077 && cat > ~/.claude/commonbook.token' < ~/.commonbook/agent.token
```

It sits in `~/.claude` because only `~/.claude`, `~/.claude.json` and `~/.config/LIFEOS` survive a recreate
([INSTALL.md](../INSTALL.md#what-stays-and-what-goes)). Mode 600: Commonbook's installer refuses a token file that
group or others can read. The agent can read it, and so can anyone with your backup: a prompt that tricks the agent
can send it out. What a token can see is in Commonbook's `SECURITY.md`.

Measured: the test sent a `COMMONBOOK_MCP_TOKEN` on stdin over ssh into `~/.claude/commonbook.token` with mode 600.
A per-agent token from `COMMONBOOK_MCP_TOKENS` is **not tested**.

### Install the client (measured on Linux amd64, boot test commonbook-addon, 2026-12-13)

Inside the container, with the `commonbook` feature on:

```sh
git clone https://github.com/getcommonbook/commonbook.git ~/commonbook
~/commonbook/integrations/claude-code/install.sh --url https://commonbook.example.org/mcp \
  --token-file ~/.claude/commonbook.token
claude mcp get commonbook
```

Add `--allow-insecure-http` only for one of the `http://` URLs above. Per its source, the installer copies the
`search-before-you-build` skill and the hint hook into `~/.claude`, adds three hook entries to
`~/.claude/settings.json` (after a backup), writes `~/.claude/commonbook/hint.json` (mode 600, the URL and the path
of the token file, not the token) and registers the MCP server at user scope with a `headersHelper` that reads the
token file at every connect. Run it from an ssh login, not from inside a Claude Code session: `claude mcp add-json`
refuses that (Commonbook's README). `~/commonbook` itself is not on the volume; clone it again to update or to run
`install.sh --uninstall`.

Measured: Commonbook at commit `defbe7d`, `install.sh --url http://mcp:8080/mcp --token-file
~/.claude/commonbook.token --allow-insecure-http` from an ssh login, then `claude mcp get commonbook` showed the server.
An `https://` URL and `--uninstall` are **not tested**.

### What leaves the container

Per Commonbook's *Claude Code* page: on every prompt of four words or more, the hook sends the first 1000 characters
(fenced code blocks removed) and your token to `POST /hint`. It does not look for secrets in that text. The server
keeps it as a search for `COMMONBOOK_SEARCH_RETENTION_DAYS` days (30 by default). The reuse signals carry no prompt
text. To send no prompt text, install without `--url` (no server is called) or delete `hint.json`; to switch the hook
off, set `COMMONBOOK_HINT=0`.

### Check it (measured on Linux amd64, boot test commonbook-addon, 2026-12-13)

A `find_existing` question straight over MCP, as on Commonbook's *MCP server and HTTP API* page, with the token
read from the file into a header file and not put on a command line (`jq` comes with the feature):

```sh
URL=https://commonbook.example.org/mcp
hdr=$(mktemp) && chmod 600 "$hdr"
printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < ~/.claude/commonbook.token)" > "$hdr"
H=(-H @"$hdr" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
SID=$(curl -si "$URL" "${H[@]}" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"curl","version":"0"}}}' \
  | tr -d '\r' | awk 'tolower($1) == "mcp-session-id:" {print $2}')
curl -s -o /dev/null "$URL" "${H[@]}" -H "Mcp-Session-Id: $SID" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
curl -s "$URL" "${H[@]}" -H "Mcp-Session-Id: $SID" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"find_existing","arguments":{"intent":"read mail over IMAP","k":5}}}' \
  | sed -n 's/^data: //p' | jq -r '.result.content[0].text'
rm -f "$hdr"
```

Measured: the same three requests (initialize, `notifications/initialized`, `find_existing`), with the same header
file, against `http://mcp:8080/mcp`; the answer named lifeos-imap. The block above was not run as typed: the test
built the last request body with `jq` and wrote its curl calls one by one.

## Together: Commonbook finds lifeos-imap

Commonbook can index lifeos-imap and this repository. A GitHub `user:` source lists that account's public
repositories, and `include` takes glob patterns on the repository name (Commonbook's *Configure* page). In the
server's `repos.yaml`:

```yaml
sources:
  - type: github
    user: basjes1977
    include: ["lifeos-imap", "lifeos-container"]
```

After the next sync cycle, an agent in the container that asks `find_existing` for "read mail over IMAP" gets
lifeos-imap back. Measured on Linux amd64 (boot test commonbook-addon, 2026-12-13): with exactly this source, indexed
without a GitHub token, the first sync cycle reported `"ok": true` and the answer named lifeos-imap. An agent asking
through Claude Code (rather than with curl) is **not tested**.

## Testing this guide

`scripts/boot-test.sh` has one check for each half. Both start a throwaway container as usual, add their own
throwaway server on the test's network, and remove everything at the end (the server's containers and volumes, and
for Commonbook its locally built image). They need network access. Run them one after the other. Both passed on
Linux amd64 on 2026-12-13, including the recreate leg, the exact refusal check and GreenMail running as your user,
and nothing was left behind (no container, no network). Both also passed on a Mac with Apple Silicon (arm64, Colima
0.10.3 with `vz` and `virtiofs`, Docker 29.5.2) on 2026-12-13, at commit 4248c69. On a Mac, the script uses the
active Docker context and starts no Colima itself, so point it at the profile you mean (`DOCKER_CONTEXT=colima-<profile>`),
and clone the repository inside your home folder, the only folder Colima shares by default (see the
[Mac guide](MAC.md)):

```sh
LIFEOS_ACCEPT_RESPONSIBILITY=yes bash scripts/boot-test.sh --assert imap-addon
bash scripts/boot-test.sh --features commonbook --assert commonbook-addon
```

- **`imap-addon`** starts GreenMail (`greenmail/standalone` 2.1.18, pinned by digest) with a certificate for the
  name `greenmail`, made with `keytool` from that image, and one user with a random password. It delivers a test
  message over GreenMail's SMTP port, then follows steps 1 to 4 above in the container: the pinned commit, `bun
  install --frozen-lockfile`, `bun test imap.test.ts`, the account file, `profile` refused while no password is set,
  the password through `Secrets.ts set` on stdin, then `profile` and `list`, which must show the test message, and
  the same `profile` and `list` once more after a recreate on the same volume. GreenMail runs as your own user so that
  its keystore can stay mode 600, and its start script puts its options on the java command line, so the test
  password and the keystore password are visible with `ps` on the host while it runs (both are throwaway values). It
  needs LifeOS Core: when `/LifeOS setup` was not run (it needs a Claude login), the check runs the mechanical half
  of it, the LifeOS skill's `Tools/InstallAll.ts --yes`, and says so in its result.
- **`commonbook-addon`** checks that `jq` and `python3` are there and that sudo is not, fetches Commonbook at commit
  `defbe7d`, and starts its `compose.yaml` under its own project name with an override: no published port, an image
  name of its own, and the test's network instead of a new one. Unlike the guide, which puts only `mcp` on this
  container's network, the test puts all of Commonbook there, so during the test the agent could also reach
  Postgres and the sync service. It indexes `lifeos-imap` and `lifeos-container` of
  GitHub user `basjes1977` without a token (set `LCT_GITHUB_TOKEN` to use one; measured: after a few runs in an hour
  from one address, the first sync fails with "HTTP Error 403: rate limit exceeded", and the run passes again once
  GitHub's limit resets), waits for the first sync cycle, runs
  the client installer in the container with `--url http://mcp:8080/mcp --token-file ~/.claude/commonbook.token
  --allow-insecure-http`, and asks `find_existing` over MCP with curl; the answer must name `lifeos-imap`. Building
  Commonbook needs Docker BuildKit (buildx), per its install page.

Each failure names the step that failed, and the logs stay in `.harness/evidence`, which only your user can open
(mode 700), because a log can hold a token when `LCT_GITHUB_TOKEN` is set.
