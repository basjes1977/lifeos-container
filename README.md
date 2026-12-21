<p align="center">
  <img src="assets/banner.svg" alt="lifeos-container" width="720">
</p>

**Run LifeOS in a container you reach over ssh, on Linux or on a Mac, and know what the container does and does not protect.**

<div align="center">

[![CI](https://github.com/basjes1977/lifeos-container/actions/workflows/ci.yml/badge.svg)](https://github.com/basjes1977/lifeos-container/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-60A5FA?style=flat)](LICENSE)
[![For LifeOS](https://img.shields.io/badge/For-LifeOS-111827?style=flat)](https://github.com/danielmiessler/LifeOS)
[![Tested with LifeOS 10.0.311.1](https://img.shields.io/badge/Tested%20with%20LifeOS-10.0.311.1-16A34A?style=flat)](#compatibility)
[![Docker Compose](https://img.shields.io/badge/Docker-Compose-2496ED?style=flat)](docker-compose.yml)
[![Buy me a coffee](https://img.shields.io/badge/Buy_me_a_coffee-FFDD00?style=flat&logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/basjes)

</div>

**[Install](INSTALL.md)** · **[Mac guide](docs/MAC.md)** · **[What is not safe](docs/WHAT-IS-NOT-SAFE.md)** · **[Security](SECURITY.md)**

## The problem

LifeOS gives an AI agent a shell on your machine. You want that agent to work without asking you about every
command. You do not want it to work on your own laptop's files while it does.

A container is the usual answer. But LifeOS has no container guide. Its background services expect systemd or
launchd, and a container has neither. Anthropic's dev-container guide covers a container your editor opens, not a
box you ssh into and leave running. So you are left to work out the volume, the login, the user, the ports and
the versions yourself.

**This repository gives you one compose file and a few start-up scripts. You follow one guide and get LifeOS in a
container, with the login and your data on one volume, and an honest list of what that container does not stop.**

> [!NOTE]
> This is a community add-on, not part of LifeOS. It is not an official LifeOS install path. For LifeOS itself, go
> to the [LifeOS project](https://github.com/danielmiessler/LifeOS).

## What it looks like

```console
$ docker compose up -d
$ docker logs lifeos-agent
…
[lifeos-container] user agent (uid 1000) ready, login keys installed
…
[lifeos-container] base packages present
…
[lifeos-container] state links and launcher ready
…
[lifeos-container] LifeOS 10.0.311.1 placed. Next: log in to Claude over ssh and run the first run, see INSTALL.md.
…
[ls.io-init] done.
$ ssh -p 2222 agent@127.0.0.1
```

This block is not a captured log. It is put together from messages the start-up scripts print, with the default
settings; `…` marks lines left out. The last image line, `[ls.io-init] done.`, is the one to wait for.

## What you get

- **One container, one volume.** Everything that must survive lives on the named volume at `/data`: the Claude
  login, LifeOS and its data, the ssh host keys and a checked cache of bun and the optional multiplexer. Claude Code
  and the Alpine packages live in the container itself: a recreate downloads them again, so it needs the network,
  and ends in the same state. What the agent changed on the volume (hooks, skills and settings under `~/.claude`,
  `~/.claude.json`, `~/.config/LIFEOS`) comes back after a recreate too, see
  [What is not safe](docs/WHAT-IS-NOT-SAFE.md#state-on-the-volume-survives-a-recreate).
- **Key-only ssh on loopback.** The ssh port is published on `127.0.0.1` only. Password login and root login are
  off, and by default sshd forwards only the local tunnel to the dashboard. The `rex` feature
  [allows more](docs/WHAT-IS-NOT-SAFE.md#the-rex-feature-widens-what-an-ssh-login-may-forward). The `sshd-restrict`
  check passed on Linux amd64, on GitHub's arm64 runner and on Apple Silicon with Colima.
- **Fewer rights.** Every Linux capability is dropped except the eight that sshd and the start-up scripts need, each
  named with its reason in `docker-compose.yml`, and no-new-privileges is on. Processes, memory and CPU are limited
  (change the limits in `.env`), Docker rotates the container's log, and a healthcheck watches sshd. The checks
  `caps`, `no-new-privs`, `limits` and `health` passed on the same three hosts. `CPU_LIMIT=2` is refused on a machine
  with one CPU, see [INSTALL.md](INSTALL.md#3-settings-and-your-public-key).
- **Pinned versions, with one exception.** The base image is pinned by tag and digest. Claude Code, bun and LifeOS
  have pinned versions, and Claude Code's own auto-updater is off. An older LifeOS on the volume is updated to the
  pinned version at start, with a backup first and your data kept ([INSTALL.md](INSTALL.md#updating-lifeos)). bun is checked against its published checksum.
  Claude Code is installed from a lock file (`init/.claude-code/package-lock.json`, every package pinned by
  integrity hash) by `npm ci` as an unprivileged user without install scripts; the `cc-lock` check passed with
  `mode=lock` on the same three hosts. **The Alpine packages are not pinned:** each install fetches the current
  version from Alpine's signed package index, and the `dashboard` feature installs a compiler toolchain
  (`python3`, `make`, `g++`).
- **The right binaries for your CPU.** The scripts pick the amd64 or arm64 build of each binary.
- **Nothing extra unless you ask.** No host networking, no sudo. A multiplexer, a Rex server, the LifeOS dashboard, a
  statusline refresher, git settings, the packages of the Commonbook client and sudo stay off until you name them. Sudo
  also needs `NO_NEW_PRIVILEGES=false` in `.env` (see [INSTALL.md](INSTALL.md#9-optional-features)).
- **A boot test.** `scripts/boot-test.sh` starts a throwaway copy of the container and checks what the scripts did.

## Quick start

On a Mac, start with the [Mac guide](docs/MAC.md): it sets up Colima first. Then, in the repository folder:

```sh
cp .env.example .env                       # then edit it, see below
cp ~/.ssh/id_ed25519.pub authorized_keys   # not tested as written: any PUBLIC key file
docker compose up -d
docker logs lifeos-agent                   # wait for: [ls.io-init] done.
ssh -p 2222 agent@127.0.0.1
claude auth login
claude                                     # then type /LifeOS setup
```

Before `docker compose up -d`, read the LifeOS install terms. If you accept them, set `LIFEOS_ACCEPT_RESPONSIBILITY=yes`
in `.env`; left empty, the container does not install LifeOS. After `/LifeOS setup`, `lifeos` starts a session.
[INSTALL.md](INSTALL.md) has every step, and says for each one whether it was tested.

## How it fits together

```text
  your computer (Linux, or a Mac with Colima)
  +-----------------------------------------------------------+
  |  ssh -p 2222 agent@127.0.0.1                              |
  |        |                                                  |
  |        v   port published on 127.0.0.1 only               |
  |  +-----------------------------------------------------+  |
  |  | container lifeos-agent (Alpine, sshd, s6-overlay)   |  |
  |  |                                                     |  |
  |  |  start-up scripts (./init, mounted read-only)       |  |
  |  |    user -> sshd -> packages -> bun -> Claude Code   |  |
  |  |    -> links into /data -> LifeOS -> features        |  |
  |  |                                                     |  |
  |  |  ~/.claude, ~/.claude.json, ~/.config/LIFEOS        |  |
  |  |        |  symlinks, made again at every start       |  |
  |  |        v                                            |  |
  |  |  /data    <- named volume: login, LifeOS, keys      |  |
  |  +-----------------------------------------------------+  |
  +-----------------------------------------------------------+
  On a Mac the container runs inside the Colima VM, and only
  your home directory is shared with that VM.
```

## Compatibility

Tested with LifeOS **10.0.311.1** (pinned install on Linux amd64; the macOS rows were measured with 10.0.215.1), Claude Code **2.1.346** and bun **1.4.5**, on the base image
`linuxserver/openssh-server` `10.3_p1-r2-ls246`.

| Host | Runtime | Status |
|---|---|---|
| Linux amd64 | Docker Engine 29.10.1 with Compose v5.8.1 | tested: boot test with a second start and a recreate, optional features, symlink test, back-up and restore, the hardening asserts, `sudo` on and off |
| Linux arm64 | Docker Engine on the GitHub `ubuntu-24.04-arm` runner | tested in CI: start-up scripts exit 0, `lifeos` on the PATH, sshd listens, symlink test, the hardening asserts |
| macOS Intel (macOS 26, 16 GiB) | Colima v0.10.3 (`vz`, `virtiofs`) with Lima v2.3.1 | tested: boot test with a second start, symlink test, back-up and restore |
| macOS Intel (macOS 26, 16 GiB) | Docker Desktop (engine 29.9.3) | tested: boot test with a second start, symlink test |
| macOS Apple Silicon (macOS 27) | Colima v0.10.3 (`vz`, `virtiofs`), native arm64 | tested by a tester: boot test (nine asserts), second start, symlink test, ssh, restart, `colima stop` and `colima start`, back-up and restore; on commit 82b0c85 also the hardening asserts and `mux`, `dashboard`, `statusline` and `git`; later `sudo` on and off, and `commonbook` |

What "tested" covers on the Intel Mac:

- The boot test with the default settings: every start-up script exits 0, sshd listens, password login is off,
  bun and Claude Code are the builds for the CPU, the three state links exist, no optional feature runs and sudo
  is off.
- A port published on `127.0.0.1` cannot be reached from the LAN, under Colima and under Docker Desktop.
- On Colima: the named volume survives `colima stop` and `colima start`, and the container comes back by itself
  (`restart: unless-stopped`); `claude auth login` over ssh works and the login survives
  `docker compose up -d --force-recreate`; with `LIFEOS_ACCEPT_RESPONSIBILITY=yes` the first start places LifeOS
  10.0.215.1 through the official installer; after `/LifeOS setup` the `lifeos` command starts a session that
  answers; back-up and restore bring back the login and the LifeOS data (measured before the volume moved to
  `/data`; the current commands were run again and brought back the agent's files and the ssh host key).
- On Linux amd64: the same boot test, plus `lifeos` on the PATH, a second start, a recreate, and back-up and restore.
- On all of these: the symlink test, which plants links as the agent user and checks that no root-owned file changes.

The optional features `mux`, `dashboard`, `statusline` and `git` were started and checked on Linux amd64 and on
the Mac with Colima, `commonbook` on Linux amd64 and on Apple Silicon with Colima, and `rex` on Linux amd64 only.
CI runs the same boot test on GitHub's amd64 and arm64 runners on every change that touches more than documents.

The hardening asserts (`caps`, `no-new-privs`, `limits`, `health`, `cc-lock`, `sshd-restrict`, `net-closed`) passed
on Linux amd64, on GitHub's arm64 runner and on Apple Silicon with Colima 0.10.3 (commit 82b0c85). `sudo` turned on
was tested on Linux amd64 (Docker Engine 29.10.1) and on Apple Silicon with Colima: with
`NO_NEW_PRIVILEGES=false` sudo works, with `true` it is refused and the start log warns.

On Apple Silicon the tester saw `lifeos` answer "LifeOS is not installed" while the start log said "LifeOS placed".
That `lifeos` works there after `/LifeOS setup` was not tested (**not tested**); on the Intel Mac it did.

Not tested yet: `sudo` turned on under Docker Desktop, `colima delete`, a restart of the Mac, the first run
(`/LifeOS setup`) on Linux amd64 and under Docker Desktop, back-up and restore under Docker Desktop, and Docker
Desktop on Apple Silicon.

## What goes over the network

This repository runs no telemetry of its own. What leaves the container:

- **At start-up**, only what is missing is fetched (after a recreate: Claude Code and the Alpine packages; bun and the multiplexer
  come from the cache on the volume when their version and checksum match): the base image from `ghcr.io`, Alpine packages
  from the Alpine mirrors, Claude Code from the npm registry, bun from its GitHub releases, and with the `mux`
  feature the multiplexer from its GitHub releases; with the `rex` feature the Rex package from `pkgs.superlogical.com`.
- **With `LIFEOS_ACCEPT_RESPONSIBILITY=yes`**, the LifeOS installer from `raw.githubusercontent.com` and the LifeOS release from
  `github.com` (redirected to `codeload.github.com`), both pinned by sha256 in this repository.
- **What LifeOS itself contacts**, per the LifeOS installer's consent text (10.0.215.1; we read the text and did
  not watch the traffic, so what a running install opens is **not tested**): `github.com`, `api.github.com`,
  `registry.npmjs.org`, `ourlifeos.ai`, `bun.sh` (only if bun is missing), `platform.claude.com` (model sync),
  `api.anthropic.com` and `chatgpt.com` (plan usage; the latter for a Codex login), `api.tidesandcurrents.noaa.gov`
  (tides), `ipinfo.io` (your IP address, for the weather), `open-meteo.com` (the weather) and `cloudflare-dns.com`
  (deploy checks you turn on). Services you add (voice, mail, calendar) name their own hosts.
- **Once you use it**, Claude Code talks to Anthropic, and LifeOS and the agent reach whatever they are asked to.
  The container's outbound access is not filtered. [docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md#outgoing-traffic-is-not-filtered)
  says what we measured about closing it, and what we did not.

Inbound, only the ssh port is published, on `127.0.0.1`.

## Security

A container limits what the agent can do to the machine it runs on. It does not limit what the agent does with
what it can read inside the container.

- **What it protects.** The agent works on the container's files, not on your own. If it breaks its system, a
  recreate brings back the container's own files (packages, Claude Code), but not what the agent changed on the
  volume (hooks, skills, settings, LifeOS data): that stays until you restore a backup or start a new volume. The
  ssh port is published on `127.0.0.1` only: not reachable from the LAN on an Intel Mac under Colima and Docker
  Desktop (measured); not measured on Linux, where Docker Engine 28.2.0 to 28.3.2 had a bug that opened it (see
  [SECURITY.md](SECURITY.md)). The container keeps only the Linux capabilities its start-up needs, no-new-privileges is on, and sudo is off (the `caps` and `no-new-privs` checks
  passed on Linux amd64, on arm64 in CI and on Apple Silicon with Colima).
- **What it does not protect.** Anthropic's dev-container guide warns that a container does not stop a malicious
  project from exfiltrating what is inside it, including the Claude Code credentials, when permission prompts are
  skipped. Do not mount host secrets such as `~/.ssh` or cloud credential files. Prefer tokens that are scoped to
  one repository or expire soon. Content the agent reads can carry instructions, and outbound traffic is not
  filtered (closing it is possible; see the [outgoing traffic section](docs/WHAT-IS-NOT-SAFE.md#outgoing-traffic-is-not-filtered)).
  On a Mac the agent can also reach services that listen only on the Mac's `127.0.0.1`
  ([measured](docs/MAC.md#the-container-can-reach-services-on-your-mac)). A backup file holds the Claude login and the
  ssh host keys, unencrypted. A [writable host mount](docs/WHAT-IS-NOT-SAFE.md#a-writable-host-mount-is-a-path-to-the-host) is a path to your machine.

[SECURITY.md](SECURITY.md) lists what counts as a vulnerability and how to report it privately.
[docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md) names the weak points of the setup this repository came from.

## Tests

`scripts/boot-test.sh` starts the container from this repository on an empty volume, under a throwaway project
name, key, port and volume, and checks the result. It removes the copy afterwards and keeps its evidence in
`.harness/evidence`. It does not touch a container you already run. The `scripts/check-*.sh` scripts check the
compose file, the start-up scripts, CI and the docs without starting anything.

## Related projects

- [lifeos-imap](https://github.com/basjes1977/lifeos-imap): mail over IMAP and SMTP, installed in the container's LifeOS ([guide](docs/ADD-ONS.md#lifeos-imap), measured on Linux amd64 and Apple Silicon).
- [Commonbook](https://github.com/getcommonbook/commonbook): shows an agent what your repositories already hold; the container is its client ([guide](docs/ADD-ONS.md#commonbook), measured on Linux amd64 and Apple Silicon).

## Credits

Built for [LifeOS](https://github.com/danielmiessler/LifeOS), which is Daniel Miessler's project. If you are new
here, start with LifeOS itself. The container is based on the
[linuxserver.io openssh-server image](https://docs.linuxserver.io/images/docker-openssh-server/), and the Mac route
uses [Colima](https://github.com/abiosoft/colima).

## Support the project

If this saved you time, you can support it with a donation:
**[Buy me a coffee](https://buymeacoffee.com/basjes)**.

A donation does not buy support, features or priority; it says thanks.

## License

[MIT](LICENSE)
