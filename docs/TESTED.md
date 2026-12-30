# What was tested

This page holds the evidence behind the other guides: what was tested, on which machine, with which version and when.
"Not tested" means that nobody we know of ran it. A check name such as `caps` is a name in `scripts/boot-test.sh`.

## The machines

| Machine | Setup |
|---|---|
| Linux amd64 | Docker Engine 29.10.1, Compose v5.8.1 |
| Linux arm64 | Docker Engine on GitHub's `ubuntu-24.04-arm` runner, in CI |
| Mac Intel | macOS 26, 16 GiB; Colima 0.10.3 (`vz`, `virtiofs`) with Lima 2.3.1; also Docker Desktop with engine 29.9.3 |
| Mac Apple Silicon | macOS 27; Colima 0.10.3 (`vz`, `virtiofs`) with Lima 2.3.0, Docker 29.5.2, native arm64; run by a tester |

The base image is `linuxserver/openssh-server` `10.3_p1-r2-ls246`, with Claude Code 2.1.346 and bun 1.4.5. The Mac runs
used LifeOS 10.0.215.1. The pinned install on Linux amd64 was run with 10.0.311.1.

The manual steps of INSTALL.md were followed on the Intel Mac. On Linux amd64, steps 1 to 6, the backup and the restore were
followed from the text on 2026-12-21, with other names and another port, and without LifeOS. That run included
`docker version` and the `ssh -o IdentitiesOnly=yes -i` form. `docker compose down -v` left the anonymous `/config` volume
of an earlier container behind; `docker volume rm` removed it.

## Installing and running

The Intel Mac, the Apple Silicon Mac and the hardening checks were run on 2026-12-13.

| What | Linux amd64 | Linux arm64 | Intel, Colima | Intel, Docker Desktop | Apple Silicon |
|---|---|---|---|---|---|
| Start with the default settings | yes | yes (CI) | yes | yes | yes |
| `/bin/zsh` runs (`zsh`) | yes (CI) | yes (CI) | not tested | not tested | not tested |
| Second start | yes | not tested | yes | yes | yes |
| Agent cannot change root's files through a link | yes | yes (CI) | yes | yes | yes |
| Recreate | yes | not tested | yes | not tested | yes |
| Log in to Claude over ssh | not tested | not tested | yes | not tested | not recorded |
| Pinned LifeOS install | yes | not tested | not tested | not tested | yes, 10.0.215.1, through `imap-addon` |
| `/LifeOS setup`, then `lifeos` | not tested | not tested | yes | not tested | not tested |
| `colima stop` and `colima start` | n/a | n/a | yes | n/a | yes |
| Backup and restore | yes | not tested | yes | not tested | yes |
| Ssh port closed from the LAN | not tested | not tested | yes | yes | not tested |

Notes:

- Before the version pins, the LifeOS install on the Intel Mac went through LifeOS's official installer.
- The Apple Silicon tester ran on commit 9164926: the nine checks of INSTALL.md step 9, `--twice`, `no-symlink-follow`, ssh,
  a restart, `colima stop` and `colima start`, and the backup.
- That tester ran `lifeos` before `/LifeOS setup` and got "LifeOS is not installed" while the start log said "LifeOS
  placed". That was the message of the launcher at that commit; it has changed since.
- After a recreate, and after a restore on a new volume, that tester found a loose file in the agent's home gone, as
  `init/45-persist.sh` leads you to expect. The backup was about 72 MB, including cached programs.
- On the Intel Mac a restore brought back the login and the LifeOS data. That was before the volume moved to `/data`. The
  current commands were run again later and brought back the agent's files and the ssh host key.
- On the Intel Mac, a container without a restart policy did not come back after `colima start`. With
  `restart: unless-stopped`, which the compose file sets, it did.
- An empty folder in the container instead of a file was seen on the Intel Mac, with a key file outside the home directory.
- `claude auth login` survived `docker compose up -d --force-recreate` on the Intel Mac.

Not tested anywhere: a restart of the Mac itself, `colima delete`, a lower `MEM_LIMIT`, starting Colima with
`--activate=false`, a backup without the cached programs, and Docker Desktop on Apple Silicon.

## Security

| What | Check | Linux amd64 | Linux arm64 | Apple Silicon |
|---|---|---|---|---|
| Only eight capabilities | `caps` | yes | yes (CI) | yes |
| No-new-privileges is on | `no-new-privs` | yes | yes (CI) | yes |
| Process, memory and CPU limits | `limits` | yes | yes (CI) | yes |
| Healthcheck follows sshd | `health` | yes | yes (CI) | yes |
| Claude Code comes from the lock file | `cc-lock` | yes | yes (CI) | yes |
| Only the dashboard can be forwarded | `sshd-restrict` | yes | yes (CI) | yes |
| Nothing else is open from outside | `net-closed` | yes | yes (CI) | yes |
| The image's own sshd is closed to other containers | `sibling-closed` | yes | not recorded | not recorded |

The Apple Silicon run was on commit 82b0c85: 24 passed, 0 failed. These checks were not recorded for the Intel Mac.

LifeOS install: the boot test's `lifeos-placed` logged both sha256 checks and placed the skill. The maintainer compared
the pins with the digest record at `ourlifeos.ai`: on 2026-12-13 for 10.0.215.1 and on 2026-12-14 for 10.0.311.1.

Claude Code sandbox: without `bubblewrap` and `socat`, Claude Code reported "Sandbox disabled". With both installed,
bubblewrap could not create a user namespace, and Claude Code reported that sandboxed commands cannot run.

Outgoing traffic, on Linux amd64, with the host's DNS resolver on the LAN:

- On a network with `internal: true`, DNS questions were refused (SERVFAIL), and HTTP and HTTPS were closed, by name and by
  IP address.
- A port published on `127.0.0.1` did not work for a container that was only on that network.
- With `dns: 192.0.2.1` on an ordinary network, DNS questions timed out. Connections to an IP address were not tested.
- Through a proxy on both networks, `api.anthropic.com` answered. Without the proxy nothing got out.

Mac services on `127.0.0.1`, on Apple Silicon:

- `host.docker.internal` and `host.lima.internal` led to `192.168.5.2`. A local REST API and a local model server, both
  listening only on the Mac's `127.0.0.1`, answered HTTP 200. Services on all interfaces were reachable too.
- With Lima's `networkOpts.hostLoopback: false` the machine did not start: "networkOpts.hostLoopback: false is not
  supported with a user-v2 network".
- With the `iptables` rule from the Mac guide, all four tested connections failed (curl exit 7), while outgoing traffic and
  DNS kept working.

## Optional features

| Feature | Linux amd64 | Mac Intel, Colima | Mac Apple Silicon |
|---|---|---|---|
| `mux`, `dashboard`, `statusline`, `git` | yes | yes | yes |
| `sudo` on, and refused by default | yes | not recorded | yes, commit 7c31296 |
| `commonbook` | yes, 2026-12-13 | not tested | yes, 2026-12-13 |
| `rex` | yes, 2026-12-19 | not tested | not tested |

The four features in the first row ran with a real LifeOS on the Intel Mac; the boot test, on Linux and on
Apple Silicon, uses stand-ins for the dashboard and the statusline. `sudo` was not tested under Docker Desktop. No feature is recorded one by one for Linux
arm64, and `rex` was not run there.

Rex, on Linux amd64:

- `rex-arch`, `rex-one`, `rex-local` and `rex-ssh`: the pinned version installs, one server runs as the agent user, nothing
  but sshd listens on TCP or UDP, and a Rex command-line client inside the container lists a session over ssh.
- Without the wider sshd rules, sshd refused the forward that Rex needs. That was measured by hand.
- Rex for Mac opened a container with this feature over ssh on 2026-12-19. That was one of the maintainer's own containers.
- `rex server device-policy` is an unknown command in 1.0.1.

Switching between herdr and Rex: one conversation went from herdr to Rex and back and kept its context, on Linux amd64 on
2026-12-21. That was one of the maintainer's own containers.

Dashboard: `sshd-restrict` shows that the forward to the dashboard port works and others are refused. Opening the page in a
browser through this container's tunnel is not tested. OpenSSH 10.3 reads every line of the `~/.ssh/config` block, and a
block of the same shape opened the dashboard of another container in a browser on a Mac on 2026-12-15.

Your own additions, on Linux amd64: a script in `init.local/` ran at start, and an override added a read-only volume, a
second published port and an existing volume. Mounting a single script into `init/` failed.

## Updates

On Linux amd64 only. Not tested on arm64 or a Mac.

| What | Result |
|---|---|
| LifeOS 10.0.215.1 to 10.0.311.1, with an 8 GB `~/.claude` | about nine minutes, most of it the backup |
| The same update on a small install, `lifeos-update` | passed on 2026-12-17, in 15 minutes for the whole check |
| `docker compose up -d` after a new pin, versions empty in `.env` | container recreated, new release placed (2026-12-21) |
| The same with both old versions set in `.env` | container left alone; after a recreate the new release was refused |

`lifeos-update` checks that an install that must be left alone is not touched, that a failed update puts every file in
`~/.claude` back, that a good update keeps three files the test wrote, and that the next start does not update again. In
the 8 GB update, the only files in the `USER` tree that differed were ones LifeOS generates itself.

The two rows about `.env` used a made-up next release, before the LifeOS first run.

## Add-ons

Both checks passed on 2026-12-13 with LifeOS 10.0.215.1, on Linux amd64 and on Apple Silicon (commit 4248c69), and left
nothing behind. They were not run with 10.0.311.1. They need the network. Run them one after the other:

```sh
LIFEOS_ACCEPT_RESPONSIBILITY=yes bash scripts/boot-test.sh --assert imap-addon
bash scripts/boot-test.sh --features commonbook --assert commonbook-addon
```

On a Mac, the script uses the active Docker context and does not start Colima. Set `DOCKER_CONTEXT=colima-<profile>` for
another profile, and keep the repository under your home directory.

`imap-addon` follows the lifeos-imap guide, at commit `6f961f7a97c44802614e4cfb98469ea4ba2d7062`, against a throwaway
GreenMail 2.1.18 server over TLS (IMAPS 3993, SMTPS 3465):

- lifeos-imap's own tests pass.
- Without a password, `profile` fails with `password env IMAP_PASSWORD is not set`.
- With the password stored through `Secrets.ts`, on standard input, `profile` and `list` show a message that was just sent.
- Both work again after a recreate, without setting anything up again.

It needs LifeOS Core, which `/LifeOS setup` places. The test has no Claude login, so it runs `InstallAll.ts --yes --json`
of the LifeOS skill instead. That exited 1 on LifeOS 10.0.215.1, because the statusline refresher could not be scheduled
without systemd or launchd. Every other step passed. This is a shortcut for the test, not a replacement for
`/LifeOS setup`. While the test runs, its throwaway mail and keystore passwords are visible with `ps` on the host.

`commonbook-addon` follows the Commonbook guide at commit `defbe7d`:

- `jq` and `python3` are there and sudo is not.
- The client installs from an ssh login with `--url http://mcp:8080/mcp --allow-insecure-http`, and `claude mcp get
  commonbook` shows the server.
- With the `repos.yaml` from the guide and no GitHub token, the first sync succeeds and `find_existing` names lifeos-imap.

The test puts the whole Commonbook server on its own network, so there the agent could also reach Postgres and the sync
service. The guide puts only `mcp` on the container's network. After a few runs in an hour, GitHub refuses with "HTTP Error
403: rate limit exceeded"; wait, or set `LCT_GITHUB_TOKEN`. Building Commonbook needs Docker BuildKit.

Not tested: Docker Desktop, a Commonbook server of your own, an `https://` URL and `--uninstall`.

## Run the checks yourself

Each run starts a throwaway copy of the container and removes it. The logs stay in `.harness/evidence`, which only your
user can open, because a log can hold a token when `LCT_GITHUB_TOKEN` is set.

```sh
# start twice and compare
bash scripts/boot-test.sh --twice
# the agent cannot change root's files through a link
bash scripts/boot-test.sh --features all --stub-lifeos --assert no-symlink-follow
# hardening
bash scripts/boot-test.sh --assert caps --assert no-new-privs --assert health --assert cc-lock
bash scripts/boot-test.sh --features all --stub-lifeos --assert limits
bash scripts/boot-test.sh --features dashboard --stub-lifeos --assert sshd-restrict --assert net-closed
```

`net-closed` needs the dashboard feature: without something on `127.0.0.1:31337` it cannot show that the port is not
published, so it fails on purpose.

The update check runs on its own:

```sh
LIFEOS_ACCEPT_RESPONSIBILITY=yes bash scripts/boot-test.sh --assert lifeos-update
```

It needs the network and about 15 GB of free disk. The `yes` means you accept the LifeOS install terms for that copy, which
is why CI does not run it. Its first run is LifeOS's `InstallAll` without the parts that want systemd. With all parts
chosen, that first run did not finish in the container (10.0.215.1).
