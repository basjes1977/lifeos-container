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

**[Install](INSTALL.md)** · **[Mac guide](docs/MAC.md)** · **[Features](docs/FEATURES.md)** · **[Maintenance](docs/MAINTENANCE.md)** · **[What is not safe](docs/WHAT-IS-NOT-SAFE.md)**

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

## What you get

- One container and one volume. Your Claude login, LifeOS and its data stay on the volume when the container is
  recreated.
- Key-only ssh, published on `127.0.0.1` only. Password and root login are off.
- Few rights. The container keeps eight Linux capabilities, each with its reason in `docker-compose.yml`. Processes,
  memory and CPU are limited.
- Pinned versions of the base image, Claude Code, bun and LifeOS. The Alpine packages are the exception: each
  install takes the current version.
- The right binaries for your CPU, amd64 or arm64.
- Nothing extra until you ask for it. A multiplexer, a Rex server, the dashboard, sudo and other
  [optional features](docs/FEATURES.md) are off.

## Quick start

On a Mac, start with the [Mac guide](docs/MAC.md): it sets up Colima.

First read the install terms in the [LifeOS project](https://github.com/danielmiessler/LifeOS). If you accept them, you set
`LIFEOS_ACCEPT_RESPONSIBILITY=yes` in the settings file below. If you leave it empty, the container does not install LifeOS.

```sh
git clone https://github.com/basjes1977/lifeos-container.git && cd lifeos-container
cp .env.example .env                       # now edit it: accept the terms or not
cp ~/.ssh/id_ed25519.pub authorized_keys   # your PUBLIC key; use its own name (not tested as written)
docker compose up -d
docker logs lifeos-agent                   # repeat until you see: [ls.io-init] done.
ssh -p 2222 agent@127.0.0.1

# from here on you are inside the container
claude auth login
claude                                     # then type /LifeOS setup
```

From then on, `lifeos` starts a session. [INSTALL.md](INSTALL.md) explains every step.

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
settings; `…` marks lines left out. The last log line, `[ls.io-init] done.`, is the one to wait for.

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
```

The container sees only three things from your computer, all read-only: `init/`, `init.local/` and `authorized_keys`. Its
own data is on the volume. A mount you add yourself comes on top of that.

On a Mac the container runs inside a virtual machine that Colima makes. Colima shares your home directory with that
machine, not with the container. [What that means](docs/WHAT-IS-NOT-SAFE.md#on-a-mac-the-virtual-machine-can-write-to-your-home-directory).

## Security

A container limits what the agent can do to the machine it runs on. It does not limit what the agent does with what
it can read inside the container.

- What it protects. The agent works on the container's files, not on your own. If it breaks its system, a recreate
  brings back the packages and Claude Code. Nothing but ssh is published, and only on `127.0.0.1`.
- What it does not protect. Anthropic's dev-container guide warns that a container does not stop a malicious project
  from exfiltrating what is inside it, including the Claude Code credentials, when permission prompts are skipped.
  Outgoing traffic is not filtered. On a Mac, the agent also reaches services that listen only on the Mac's own
  `127.0.0.1`.

Do not mount host secrets such as `~/.ssh` or cloud credential files. Prefer tokens that are scoped to one repository
or expire soon. A recreate does not undo what the agent changed on the volume, and a backup file holds your Claude
login unencrypted.

[docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md) lists every weak point and what you can do about it.
[SECURITY.md](SECURITY.md) says what counts as a vulnerability and how to report one privately.

## Compatibility

Tested with LifeOS 10.0.311.1 (Linux amd64; the macOS rows with 10.0.215.1), Claude Code 2.1.346 and bun 1.4.5, on the
base image `linuxserver/openssh-server` `10.3_p1-r2-ls246`.

| Host | Runtime | Status |
|---|---|---|
| Linux amd64 | Docker Engine 29.10.1 | boot test, features, updates and backup tested; Claude login and first run not tested |
| Linux arm64 | Docker Engine on a GitHub runner | tested in CI: start, ssh server and hardening |
| macOS Intel | Colima 0.10.3 | start, login, first run, four features and backup tested; pinned install, updates and `rex` not tested |
| macOS Intel | Docker Desktop 29.9.3 | tested: start and second start; backup and first run not tested |
| macOS Apple Silicon | Colima 0.10.3 | boot test, hardening, features and backup tested; first run, updates and `rex` not tested |

[docs/TESTED.md](docs/TESTED.md) says exactly what was tested, where and when, and what was not.

## What goes over the network

This repository runs no telemetry of its own. Only the ssh port is published, on `127.0.0.1`. What leaves the
container:

- At start-up, only what is missing is fetched. The base image comes from `ghcr.io`, packages from the Alpine mirrors,
  Claude Code from the npm registry, and bun and the `mux` multiplexer from their GitHub releases. The `rex` package
  comes from `pkgs.superlogical.com`.
- With `LIFEOS_ACCEPT_RESPONSIBILITY=yes`, the LifeOS installer comes from `raw.githubusercontent.com` and the release
  from `github.com`, which redirects to `codeload.github.com`.
- LifeOS itself contacts the hosts below, according to the consent text of its installer (10.0.215.1). We read that
  text and did not watch the traffic (not tested). Services you add, such as voice, mail or calendar, name their
  own hosts.
- Once you use it, Claude Code talks to Anthropic, and LifeOS and the agent reach whatever they are asked to.

| Host | What LifeOS uses it for |
|---|---|
| `github.com`, `api.github.com`, `registry.npmjs.org`, `ourlifeos.ai` | purpose not recorded here |
| `bun.sh` | only if bun is missing |
| `platform.claude.com` | model sync |
| `api.anthropic.com`, `chatgpt.com` | plan usage; the second for a Codex login |
| `ipinfo.io`, `open-meteo.com` | your IP address for the weather, and the weather |
| `api.tidesandcurrents.noaa.gov` | tides |
| `cloudflare-dns.com` | deploy checks you turn on |

## Tests

`scripts/boot-test.sh` starts a throwaway copy of the container, checks it and removes it. It does not touch a container
you already run. The `scripts/check-*.sh` scripts check the compose file, the scripts, CI and the docs without starting
anything. CI runs the static checks, and part of the boot test on amd64 and arm64. A change to documents only skips the
boot test.

## Related projects

- [lifeos-imap](https://github.com/basjes1977/lifeos-imap): mail over IMAP and SMTP, installed in the container's LifeOS ([guide](docs/ADD-ONS.md#lifeos-imap)).
- [Commonbook](https://github.com/getcommonbook/commonbook): shows an agent what your repositories already hold; the container is its client ([guide](docs/ADD-ONS.md#commonbook)).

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
