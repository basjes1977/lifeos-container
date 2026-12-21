# Install

This guide takes you from nothing to LifeOS in a container. On a Mac, do the [Mac guide](docs/MAC.md) first: it
installs and starts Colima, and then sends you back here.

**How to read this guide.** The steps were run on an Intel Mac with Colima and with Docker Desktop, and a tester ran
the boot test, the hardening asserts, ssh, restart, `colima stop` and `colima start`, and back-up and restore on an
Apple Silicon Mac (macOS 27, Colima 0.10.3). A command with no label was run on one of those, or comes straight from the files in
this repository. A command marked **not tested** was not run by anyone we know of: check it before you rely on it.
On Linux amd64 the boot test was run (start, ssh, second start, optional features); the manual steps of this guide
were not walked through there.

## 1. What you need

- Docker with the Compose plugin: `docker compose version` must work. On Linux, that is Docker Engine with the
  Compose plugin (the boot test ran on Docker Engine 29.10.1 with Compose v5.8.1). Use **Docker Engine 28.3.3 or
  newer**: in 28.2.0 to 28.3.2, after a firewalld reload, ports published only on `127.0.0.1` became reachable from
  machines with a route to the Docker bridge network (CVE-2025-54388, fixed in 28.3.3; the
  [Moby advisory](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4) says Rootless Mode and
  Docker Desktop are not affected). Check yours with `docker version --format '{{.Server.Version}}'` (**not
  tested** as typed). On a Mac, see the [Mac guide](docs/MAC.md).
- An ssh client and an ssh key pair. Only the public key goes into the container.
- A Claude account to log in to Claude Code inside the container.
- About 4 GiB of memory for the container's machine. Claude Code asks for 4 GB or more.

## 2. Get the repository

```sh
git clone https://github.com/basjes1977/lifeos-container.git
cd lifeos-container
```

The repository is public, and the clone worked for the Apple Silicon tester.

On a Mac, keep the folder under your home directory. Colima shares only your home directory with its virtual
machine, and a bind mount from anywhere else arrives in the container as an empty directory.

## 3. Settings and your public key

```sh
cp .env.example .env
```

Open `.env` and read it. Nothing in it is a secret, and nothing secret belongs in it. The defaults work as they are,
except on a machine with one CPU (see below): user `agent`, ssh port `2222` on `127.0.0.1`, container `lifeos-agent`,
and no optional features.

Leave `CLAUDE_CODE_VERSION` and `LIFEOS_VERSION` empty. The container then uses the versions this repository pins, and an
update of the repository moves you along. A Claude Code version other than the one in the lock file
(`init/.claude-code/package-lock.json`) is refused at the start with a message and the installed copy stays, unless you
set `CLAUDE_CODE_ALLOW_UNLOCKED=yes`; then it is installed without the lock's integrity pins. Leave that empty unless
you mean it.

The container is limited to 2048 processes and threads (`PIDS_LIMIT`), 4 GiB of memory (`MEM_LIMIT`) and 2 CPUs
(`CPU_LIMIT`). Raise them in `.env` if you run many agent sessions at once, then run `docker compose up -d` to
recreate the container. Docker refuses to start the container when `CPU_LIMIT` is higher than the number of CPUs of
the machine (on a Mac: of the Colima VM); on a machine with one CPU, set `CPU_LIMIT=1`. Whether these defaults
leave room for heavy use is **not tested**.

Put your **public** key in a file called `authorized_keys` in the repository folder, one key per line. A copy of
your `.pub` file is enough:

```sh
cp ~/.ssh/id_ed25519.pub authorized_keys   # not tested as written: use the name of your own .pub file
```

The file must exist before the first `docker compose up -d`. If it does not, Docker creates a directory in its place
and no login key is installed; the start log says why. A file that holds a private key is refused too.

## 4. Decide how LifeOS gets placed

LifeOS has its own install terms: there is no warranty, and securing the machine is your responsibility. Read them
in the [LifeOS project](https://github.com/danielmiessler/LifeOS) first.

- **If you accept them**, set `LIFEOS_ACCEPT_RESPONSIBILITY=yes` in `.env`. At the first start, the container then
  runs the LifeOS installer as the agent user, for the one version this repository pins (`init/.lifeos/pins`;
  `LIFEOS_VERSION` must be empty or equal to it). The installer script comes from `raw.githubusercontent.com` at a
  pinned commit and the release archive from `github.com`; both must match a sha256 pinned in this repository, or
  the install stops with a message. This pinned install was tested on Linux amd64 with LifeOS 10.0.311.1; on a Mac it
  is **not tested** yet.
- **If you leave it empty**, the container places nothing. You can run the LifeOS installer yourself over ssh later,
  following the LifeOS instructions (**not tested** in this container).

A LifeOS install that is already on the volume keeps your configuration and data. With
`LIFEOS_ACCEPT_RESPONSIBILITY=yes`, an install older than the pinned version is updated to it at the next start,
see [Updating LifeOS](#updating-lifeos). Without it, the container never touches an install on the volume.

## 5. Start the container

```sh
docker compose up -d
docker logs lifeos-agent
```

ssh answers before the start-up scripts are done. Run `docker logs lifeos-agent` again until you see the line
`[ls.io-init] done.` The first start downloads Claude Code, bun and the base packages, so it takes longer than the
next ones. A line with `ERROR` or `WARNING` tells you what went wrong.

`docker logs` keeps the log of every start of this container. After a restart, an
old `[ls.io-init] done.` is still in it, so waiting for that line can end too early. Show only the new part with
`docker logs --since=2m lifeos-agent` (`--since` takes a timestamp or a duration such as `2m`; from the
[docker container logs](https://docs.docker.com/reference/cli/docker/container/logs/) reference). Take a duration that
reaches back to the moment you started, or a timestamp such as `--since 2026-12-13T10:00:00`.

## 6. Log in over ssh

```sh
ssh -p 2222 agent@127.0.0.1
```

The first time, ssh asks you to trust the container's host key. The host key lives on the volume, so it stays the
same when the container is recreated.

The ssh server allows three key attempts per connection. If your ssh agent offers several keys and the right one is
not among the first three, the login fails with an error about too many authentication failures. Then name the key,
for example `ssh -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 -p 2222 agent@127.0.0.1` with the name of your own key
(**not tested**).

## 7. Log in to Claude Code

Inside the container:

```sh
claude auth login
claude auth status
```

Follow what `claude auth login` prints. The login is stored on the volume. It survives
`docker compose up -d --force-recreate` (tested).

On a Mac, your Mac's own Claude login does not carry over: it lives in the macOS Keychain, which the container cannot
reach. You log in once inside the container.

## 8. The LifeOS first run

After the installer has placed LifeOS, it names the next step: start Claude Code and run `/LifeOS setup`, which
asks three questions (tested on the Intel Mac with Colima). Do this before you use the `lifeos` command.

```sh
claude          # then type /LifeOS setup
```

After that first run, the `lifeos` command on the PATH starts a LifeOS session (tested on the Intel Mac with Colima).

"LifeOS placed" in the start log only means the installer put the LifeOS skill in `~/.claude`. The `lifeos` command
starts `~/.claude/LIFEOS/TOOLS/lifeos.ts`. The Apple Silicon tester ran `lifeos` before `/LifeOS setup` and got
"LifeOS is not installed", although the start log said "LifeOS placed". Why, and whether it works after
`/LifeOS setup`, was not checked there (**not tested** on Apple Silicon). On the Intel Mac it did work after
`/LifeOS setup`. That the file only appears with `/LifeOS setup` was not checked in the LifeOS source (not verified).

## 9. Optional features

All features are off. `.env.example` lists them in `AGENT_FEATURES`: `mux`, `dashboard`, `statusline`, `git`,
`sudo`, `commonbook` and `rex`. `mux`, `dashboard`, `statusline` and `git` were started and checked on Linux amd64 and on
the Mac with Colima. `commonbook` installs `jq` and `python3`, which the Commonbook client needs, so the agent needs
no sudo for it; it was measured on Linux amd64 and on Apple Silicon with Colima (boot test `commonbook-addon`,
2026-12-13), see [docs/ADD-ONS.md](docs/ADD-ONS.md#the-client-packages-the-commonbook-feature). `sudo` turned on was tested on Linux amd64 and on Apple Silicon with Colima: it works with
`NO_NEW_PRIVILEGES=false` and is refused with `true`. Turning on `sudo` weakens the container; the
start log prints a warning when it is on. Read [docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md) first. `sudo`
also needs `NO_NEW_PRIVILEGES=false` in `.env`: with the default `true`, no program can gain privileges through
setuid, so sudo refuses to run and the start log says so. Both cases were measured on Linux amd64: with `false` the
`sudo-default` check passes with sudo working, with `true` sudo is refused and the log carries the warning.

**If you update and had sudo on:** no-new-privileges is now on by default, so after the update sudo is refused
until `NO_NEW_PRIVILEGES=false` is in your `.env`. Add it and run `docker compose up -d` to recreate the container.

The dashboard listens on `127.0.0.1:31337` inside the container and is not published. The [Mac guide](docs/MAC.md#the-dashboard)
shows the ssh tunnel to reach it, and an `~/.ssh/config` block that opens it with one command; it works the same on Linux.

`rex` installs the [Rex](https://www.superlogical.com/rex) server and runs one personal server as the agent user,
so a Rex client opens this container's sessions. Rex is proprietary software from Superlogical with its own terms,
not part of this repository's MIT licence; the package is pinned by version and sha256 in `init/66-rex.sh` and comes
from `pkgs.superlogical.com`. The package also adds a locked system account `rex` and an ssh client setting in
`/etc/ssh/ssh_config.d`. The server listens on Unix sockets only and the feature opens no port. A client comes in
over the ssh login from step 6 and forwards to the server's Unix socket, so **the feature widens sshd**: Unix-socket
forwards are allowed and `PermitOpen` becomes `any`, which means a login can also forward to any TCP address the
container reaches (without the feature only the dashboard port is allowed; see
[docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md)). In Rex for Mac choose **Add Remote Host…** and enter
`ssh://agent@127.0.0.1:2222` (2222 is the default `SSH_PORT`); from a shell the same is
`rex -S ssh://agent@127.0.0.1:2222 ls` (address form and menu name from the Rex docs, Remote Access; the command is
**not tested** in this form, the boot test uses an ssh config alias). Every ssh login carries `REX_AUTOSTART=0`,
so a `rex` command that arrives while the server restarts (a 5 second gap) fails instead of starting a second server. Rex for iPhone and iPad logs in with a key of its own (Settings >
Remote Hosts > SSH Key, per the Rex docs' iOS Settings reference; not verified in the app), so its public key has to be in `authorized_keys` too, and the phone has
to reach the ssh port, which this repository publishes on `127.0.0.1` only. Measured on Linux amd64 with the boot
test (`rex-arch`, `rex-one`, `rex-local`, `rex-ssh`): the pinned version installs, one server runs as the agent
user, nothing beyond sshd listens on TCP or UDP, and a Rex command-line client inside the
container lists a session over ssh to the container's own sshd. Rex for Mac opened a container with this
feature on a Linux amd64 host, over ssh with an address of this form (2026-12-19). Connecting with a real Rex client app on
iPhone or iPad is **not tested**, and neither is arm64. Sessions end when the container is recreated: the agent's home, where Rex
keeps its state, is not on the volume.

### Switching between herdr and Rex

`mux` (herdr) and `rex` can be on together. Each runs its own server with its own sessions, so a running session
does not move from one to the other. The Claude conversation does: it is stored on the volume. To carry on in the other one:

1. In the current session type `/exit`. Claude prints a line that ends in `--resume <id>`; copy the id.
2. Open a terminal in the other one: a new session in your Rex client, or log in over ssh and run `herdr`.
3. In the same folder as before, run `lifeos --resume <id>`. Use `lifeos`, not the `claude` command Claude prints:
   plain `claude` can start without the LifeOS system prompt.

Close the first session before you resume, so that two sessions do not write to one conversation. Without the id,
`lifeos --resume` shows a list to pick from (per its help text). Measured on Linux amd64 on 2026-12-21, in a container with both features
on: one conversation went from herdr to Rex and back and kept its context. To stop using one of them, take
`mux` or `rex` out of `AGENT_FEATURES` in `.env` and run `docker compose up -d`; that recreates the container
and ends every session in it.

After the first run, two add-ons fit this container: mail over IMAP with lifeos-imap, and Commonbook as a client.
[docs/ADD-ONS.md](docs/ADD-ONS.md) has the steps for both, measured by the boot test on Linux amd64 and on
Apple Silicon with Colima.

### Your own additions

Two places take what is yours, and both stay out of git (`.gitignore`), so `git pull` keeps working:

- **`init.local/`** for your own start-up scripts. A file there named like `70-something.sh` runs at every start,
  after the scripts of this repository, in name order and **as root** (`init/90-local.sh` runs them). They can use
  the helpers with `. /custom-cont-init.d/.lib.sh`, for example `run_as_agent` and `start_loop`. A script that
  exits non-zero is named in the start log and the next one still runs.
- **`docker-compose.override.yml`** for extra mounts, an extra port, or an existing volume. Docker Compose reads
  it by itself next to `docker-compose.yml`.

Measured on Linux amd64: a script in `init.local/` ran at start, and an override added a read-only volume, a second
published port and an existing volume as `config`. Mounting a single script into `init/` from an override does
**not** work: that folder is mounted read-only and Docker cannot create the mount point (measured). What you put in
these two places is not checked or tested by this repository; see
[What is not safe](docs/WHAT-IS-NOT-SAFE.md#your-own-scripts-and-override-are-yours).

## 10. Check your setup

The boot test starts a throwaway copy of the container on an empty volume, with its own project name, key, port and
volume, and removes it afterwards. Your own container and volume are left alone. These are the nine checks that
passed on the test Mac, under Colima and under Docker Desktop:

```sh
bash scripts/boot-test.sh --assert scripts-exit0 --assert sshd-listen --assert sshd-nopass \
  --assert bun --assert bun-arch --assert cc-arch --assert symlinks --assert no-extras --assert sudo-default
```

`bash scripts/boot-test.sh --twice` starts the copy a second time and checks that the state is the same (tested on
Linux amd64, Colima and Docker Desktop). `bash scripts/boot-test.sh --features all --stub-lifeos --assert
no-symlink-follow` checks that the agent user cannot change a root-owned file through a symlink it places. Evidence stays in `.harness/evidence`.

The checks for the hardening (capabilities, no-new-privileges, limits, the healthcheck, the sshd restrictions and
what must be closed from outside) passed on Linux amd64, on GitHub's arm64 runner and on Apple Silicon with Colima:

```sh
bash scripts/boot-test.sh --assert caps --assert no-new-privs --assert health --assert cc-lock
bash scripts/boot-test.sh --features all --stub-lifeos --assert limits
bash scripts/boot-test.sh --features dashboard --stub-lifeos --assert sshd-restrict --assert net-closed
```

`net-closed` needs the dashboard feature: without something listening on `127.0.0.1:31337` it cannot show that the
port is not published, and it fails on purpose.

The update of LifeOS ([Updating LifeOS](#updating-lifeos)) has its own check, which runs on its own:

```sh
LIFEOS_ACCEPT_RESPONSIBILITY=yes bash scripts/boot-test.sh --assert lifeos-update
```

It installs LifeOS 10.0.215.1 in the throwaway copy and checks four things: an install that must be left alone is not
touched, a failed update puts every file in `~/.claude` back, an update at a start reaches the pinned version and
keeps three files the test wrote as a reader, and the next start does not update again. It passed on Linux amd64 on
2026-12-17 in 15 minutes. It needs network and about 15 GB of free disk, and the `yes` means you accept the LifeOS
install terms for that copy. CI does not run it. On arm64 and on a Mac it is **not tested**.

The first run in that copy is LifeOS's `InstallAll` without the parts that want systemd, not a `/LifeOS setup` with
its questions. With all parts chosen, that first run did not finish in the container (measured with 10.0.215.1).

## What stays and what goes

`docker compose up -d --force-recreate` and `docker compose down` followed by `up` make a new container. What
survives is what sits on the named volume (mounted at `/data`): `~/.claude` (the Claude login and the LifeOS program
files), `~/.claude.json`, `~/.config/LIFEOS` (your LifeOS data) and the ssh host keys, plus the cached binaries.
The three paths in the agent's home are links that `init/45-persist.sh` makes again at every start. A file you
create anywhere else in the agent's home, such as `~/notes.txt` or a shell profile, lives in the container's own
layer and is gone after a recreate, and after a restore into a fresh volume. Put what you want to keep inside
`~/.claude`.

The same rule works the other way round: whatever the agent changes inside those paths on the volume, such as a hook
in `~/.claude/settings.json`, a skill, or a LifeOS data file, **comes back after a recreate**. A recreate does not
undo it. You get rid of such a change only with a restore from a backup you made before it, or with a new
volume (which also removes your login and your LifeOS data). See
[What is not safe](docs/WHAT-IS-NOT-SAFE.md#state-on-the-volume-survives-a-recreate).

## Updating LifeOS

LifeOS follows the version this repository pins (`init/.lifeos/pins`), the same way Claude Code follows its lock
file. To update:

```sh
git pull
docker compose up -d
```

**If your `.env` has a version filled in** at `CLAUDE_CODE_VERSION=` or `LIFEOS_VERSION=`, empty both first. Copies of
`.env.example` made before pull request 17 (December 2026) have one. With such a version, `docker compose up -d` sees no change and
leaves the container as it is, and after a recreate the new LifeOS is refused (both measured on Linux amd64).

At that start the container compares the LifeOS on the volume with the pin. It does nothing when they are equal,
when yours is newer (you updated it over ssh), when the first run has not finished, or when
`LIFEOS_ACCEPT_RESPONSIBILITY` is not `yes`. Otherwise it updates, with LifeOS's own installer and update chain:

1. A backup of the whole of `~/.claude` goes to `/data/lifeos-update/backup/` (the two newest are kept). This
   needs free space on the volume: the size of `~/.claude` plus 2 GB, or the update does not start.
2. The pinned installer and the LifeOS update chain run as the agent user.
3. The new version is checked. When a step after the backup fails, the backup is put back and the container starts
   on the old version; the start log says so.

Until it ends, `lifeos` over ssh answers that an update is running. The result is in
`/data/lifeos-update/status.json` (`updated`, `rolled_back` or `failed`), with the logs in
`/data/lifeos-update/log/`. Measured on Linux amd64, from LifeOS 10.0.215.1 to 10.0.311.1, with an 8 GB
`~/.claude`: about nine minutes, most of it the backup. The boot test's `lifeos-update` repeats this update on a
small fresh install ([Check your setup](#10-check-your-setup)). On a Mac it is **not tested**.

**Who moves the pin.** A weekly workflow (`.github/workflows/lifeos-pin.yml`) fails when LifeOS has a newer
release than the pin; it changes nothing. `bash scripts/update-pin.sh` then writes the new pin, after checking the
commit, the release archive and the installer against the project's own digest record. To follow LifeOS faster than
this repository does, run that script in your own checkout, read the new installer, and start the container again.

**What the update changes.** Your LifeOS data (the `USER` tree: identity, preferences, memory, notes) and the
Claude login stay as they are; in the measured update, the only files that differed there afterwards were ones LifeOS
generates itself. LifeOS replaces its own program files, and in `~/.claude/settings.json` it rewrites the hooks and
permission rules that it ships. The container changes one setting itself: when `statusLine` names LifeOS's own
statusline script, it is pointed at `~/.claude/statusline-wrapper.sh`, which runs the same script. Without that,
the update chain stops, because it wants systemd to schedule the statusline refresher (measured). Turn on the
`statusline` feature if you want that refresher.

**Putting the backup back by hand**, as the agent user over ssh, with no session open:

```sh
find ~/.claude/ -mindepth 1 -delete
tar -C ~/.claude/ --strip-components=1 -xzpf /data/lifeos-update/backup/claude-home-<version>-<time>.tar.gz
```

## The extra volume next to `lifeos-container_config`

`docker volume ls` shows one more volume with a long random name next to `lifeos-container_config`. The base image
`linuxserver/openssh-server` declares `VOLUME /config` in its Dockerfile (read at the `10.3_p1-r2-ls246` tag and at
`master`, via raw.githubusercontent.com), and Docker makes an anonymous volume for such a path when you do not mount
anything there. This repository mounts its named volume at `/data` instead, so that anonymous volume holds only the
image's own `/config` files, none of your state (per the comment in `docker-compose.yml`; we did not look inside
it on a Mac: **not tested**). `docker compose down` leaves it; `docker compose down -v` removes the named volume
**and** anonymous volumes attached to the containers, per the
[docker compose down](https://docs.docker.com/reference/cli/docker/compose/down/) reference. Because `-v` also deletes
`lifeos-container_config`, with your login and LifeOS, make a backup first.

## Back up and restore

The backup file holds your Claude login, your LifeOS data and the ssh host keys, unencrypted (mode 600): see
[what is in it](docs/MAC.md#back-up-and-restore) before you decide where to keep it. The commands are in the
[Mac guide](docs/MAC.md#back-up-and-restore). They were tested on the Intel Mac with Colima,
on Apple Silicon with Colima (by a tester) and on Linux amd64. Under Docker Desktop they are **not tested**.
