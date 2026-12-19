# What is not safe

This repository is the cleaned-up form of a setup that has run LifeOS every day. Listing what is still weak in that
setup makes the rest easier to believe, so here it is. Each point says what this repository does about it and what
it leaves to you. The short version for reporting is in [SECURITY.md](../SECURITY.md).

A container limits what the agent can do to the machine it runs on. It does not limit what the agent can do with the
credentials you give it, and it does not make the agent's judgment better.

## Passwordless sudo

The setup this came from gave the agent user passwordless sudo inside the container. A root process in the container
is one step closer to the host, so "it is in a container" is a weaker boundary than it sounds.

This repository ships with sudo off. Turning it on is a feature you name, and the start-up log prints a warning
when you do. If you turn it on, you accept the weaker boundary. It also needs `NO_NEW_PRIVILEGES=false` in `.env`,
which lets every setuid program in the container gain privileges again, not only sudo. On Linux amd64 (Docker Engine
29.10.1) we measured both sides: with `NO_NEW_PRIVILEGES=false` sudo works, and with `true` sudo is refused and the
start log says so. The same was measured on Apple Silicon with Colima; not tested under Docker Desktop. If you update from a version that had no-new-privileges off, sudo is refused
until you set `NO_NEW_PRIVILEGES=false` in `.env`.

## A base image that can change under you

The setup this came from pulled its base image as `latest`. Every recreate could bring a different image, and
nobody had chosen it.

This repository pins the image to a version. A version tag is better than `latest`, but the publisher can still move a
tag. A digest cannot be moved. This repository pins the image by digest; keep it that way, and change the pin on purpose, after a test in a copy of the
container.

## Downloads that are not checked

Alpine packages are not pinned. Every install runs `apk add --no-cache` and takes the current version from the
signed Alpine package index, so a recreate on another day can give other package versions; the signature protects
against a changed package, not against a new one. The `dashboard` feature installs a compiler toolchain (`python3`,
`make`, `g++`, `ripgrep`) into the container, which is more software for an agent to use.

The LifeOS install is pinned by this repository (`init/.lifeos/pins`, read by `init/50-lifeos.sh`): the bootstrap
script is fetched from `raw.githubusercontent.com` at one fixed commit and must match a pinned sha256 before it
runs as the agent user, and the release archive (from `github.com`, which redirects to `codeload.github.com`) is
handed to it with a pinned sha256 that it must match before it unpacks anything. A different script, a different
archive, or a `LIFEOS_VERSION` other than the pinned one stops the install with a message. The pins were compared
by the maintainer on 2026-12-13 with the digest record the LifeOS project publishes at `ourlifeos.ai`. What you
still trust: GitHub and the LifeOS repository at that commit, and the maintainer of this repository who chose the
pins. The pinned install was tested on Linux amd64 with LifeOS 10.0.311.1 (the boot test's `lifeos-placed`: both
sha256 checks logged, the LifeOS skill placed). The download itself is not forced to https
by the upstream script, so the sha256 is what holds the content, not the transport. GitHub does not promise that its
generated archives stay byte-for-byte the same; if they change, the install fails closed until the pin is updated.
bun and the multiplexer are checked against a sha256 pinned in this repository.
Claude Code is installed with `npm ci` from `init/.claude-code/package-lock.json`, which pins the package and its
platform packages by integrity hash. npm runs as the unprivileged user `nobody` with `--ignore-scripts` (the package's
only install script just copies the platform binary over a placeholder, and the container runs the platform binary
directly), and the finished tree belongs to root. The `cc-lock` check passed with `mode=lock` on Linux amd64, on
GitHub's arm64 runner and on Apple Silicon with Colima, so the install from the lock works end to end. What stays
open: a `CLAUDE_CODE_VERSION` other than the locked version is refused, and the existing copy stays, unless you set
`CLAUDE_CODE_ALLOW_UNLOCKED=yes` in `.env`; with it, the version is installed without the lock (still unprivileged,
still without scripts, but only npm's own registry checks apply). Checks of a downloaded or installed binary run as
an unprivileged user, not as root.

## The Claude Code sandbox is off and the default mode is bypass

In the setup this came from, the Claude Code sandbox was off and the default permission mode was bypass, so the agent
could work without a prompt for every command. The container is what makes that acceptable, and it is also why the
remaining filters matter: the deny and ask rules in the settings, and the hooks. They are the only filter left on a
shell command. A rule list is a list of things someone thought of, and an agent that has been talked into something
new will find a command that is not on it.

In this container the sandbox cannot be turned on at all. Measured on the test machine: without `bubblewrap` and
`socat` Claude Code reports "Sandbox disabled", and with both installed bubblewrap cannot create a user namespace, so
Claude Code reports that sandboxed commands cannot run. Commands then run without the sandbox. Making it work would
mean loosening the container itself, which this repository does not do. The container is the boundary.

This repository does not set a permission mode. That stays your choice. Know which one you picked.

## Keys to other machines

The agent in the setup this came from held SSH keys to the machines it manages. That was its job, and no container
setting reduces it. An SSH key to another host works just as well from inside a container.

This repository mounts no host `~/.ssh` and never builds anything from a private key. What you put on the volume
yourself is yours. Scope every such key on the far end: restrict what it may run, which port it may forward, and
from which address it may connect, so that removing one line there ends the agent's access.

## Two capabilities we removed, and what that taught us

Our compose file used to add two Linux capabilities to the container. They widen what a root process in the
container can do to the host, and with passwordless sudo every process is one command away from root.

When we looked for the reason, the first turned out to belong to a DHCP client for a network design we had already
removed. For the second we found no recorded reason at all, only a later comment that guessed at one.

We tested before removing them: two throwaway containers from the same image with the same start-up scripts, one
with the capabilities and one without. Every script exited 0 in both, and login, sudo, a terminal, the multiplexer
and Claude Code behaved the same. Then we removed both and recreated the containers.

The lesson is not about those two capabilities. A setting that was needed once stays in the file after the reason is
gone, and nobody can say why it is there. Start with no added capabilities, write the reason next to anything you
add, and when you cannot find the reason, test without it. This repository now drops every capability and adds
back eight that sshd and the start-up scripts use, each with its reason next to it in `docker-compose.yml`. The
`caps` check confirms that list and `no-new-privs` confirms the setting; both passed on Linux amd64, on GitHub's
arm64 runner and on Apple Silicon with Colima.

## On a Mac, the container reaches the Mac's loopback services

Measured by a tester on Apple Silicon with Colima 0.10.3 (`vz`) and Docker 29.5.2: `host.docker.internal` and
`host.lima.internal` resolve in the container to `192.168.5.2`, and the container reached a local REST API and a
local model server that listened only on the Mac's `127.0.0.1` (HTTP 200), and services on all interfaces too. This
repository does not close it. Lima's option for it (`networkOpts.hostLoopback: false`) does not work under Colima
0.10.3: measured, the VM then does not start, because Colima adds a `user-v2` network. What did close it, measured:
one `iptables` rule in Docker's `DOCKER-USER` chain inside the VM; it is not persistent over a VM restart. Docker
Desktop is **not measured**. The rule and how to keep it:
[the Mac guide](MAC.md#the-container-can-reach-services-on-your-mac).

## State on the volume survives a recreate

A recreate gives you a fresh container layer, but the volume is kept. The agent can write to `~/.claude` (hooks,
skills, settings, LifeOS itself), `~/.claude.json` and `~/.config/LIFEOS`, and those three paths are links into the
volume. So a hook the agent adds, or one a prompt injection talked it into adding, **is still there after
`docker compose up -d --force-recreate`** and runs in the next session. "Recreate it" is not a cleanup for this.
You are rid of such a change only by restoring a backup made before it (which also takes back everything newer in
your LifeOS data) or by starting on a new volume (which removes your login and your LifeOS data too). Look at the
hooks in `~/.claude/settings.json` now and then, and back up when the state is good. We did not test an
automatic check for changed hooks.

## A writable host mount is a path to the host

The compose file in this repository mounts nothing writable from your machine: `./init` and the key file are
mounted read-only. If you add a mount of your own folder or repository **without** `:ro`, the agent can write to it,
and what it writes there is used later by programs on your machine, outside the container: git hooks in `.git/hooks`,
a `core.fsmonitor` setting in `.git/config`, an `.envrc` that direnv loads, scripts in `package.json`, a `Makefile`,
editor and IDE tasks. All of these run with your rights when you next use the repository. Mount read-only
(`:ro`), or give the agent a separate working copy (a clone in a folder of its own) and review what it changes
before it goes anywhere near your own checkout. The list above is from how these tools work; we did not run an
attack through a mount here (**not tested**).

## The backup holds secrets

The backup file (see [the Mac guide](MAC.md#back-up-and-restore)) holds the whole volume: the Claude login, your
LifeOS data and the container's private ssh host keys. It is **not encrypted**; mode 600 only keeps other users of
your machine out. Do not put it in a folder that is synced to a cloud service (for example iCloud Drive) or copied
by a backup tool such as Time Machine unless you accept that copy, or encrypt it first. Encrypting it is **not
tested**.

The same holds for the backups a LifeOS update makes itself, in `/data/lifeos-update/backup/` on the volume: each
is a copy of the whole of `~/.claude`, the Claude login included. Only the agent user can read that folder, and the
two newest are kept. Whoever can read the volume on the host can read them.

## A LifeOS update runs LifeOS's own code at start

With `LIFEOS_ACCEPT_RESPONSIBILITY=yes`, a start that finds an older LifeOS on the volume runs the pinned LifeOS
installer and the LifeOS update chain as the agent user, without asking again
([INSTALL.md](../INSTALL.md#updating-lifeos)). The installer and the release archive are checked against the sha256
values this repository pins; what that code does is LifeOS's, and we did not review it. It rewrites the hooks and
permission rules LifeOS ships in `~/.claude/settings.json`. Measured on Linux amd64 for one update (10.0.215.1 to
10.0.311.1); other versions, arm64 and macOS are **not tested**. If you do not want this, leave
`LIFEOS_ACCEPT_RESPONSIBILITY` empty after the first start, and update LifeOS yourself over ssh.

## Your own scripts and override are yours

Scripts in `init.local/` run as root at every start, with the same reach as the scripts of this repository, and a
`docker-compose.override.yml` can undo any setting of `docker-compose.yml`: publish ssh on every address, add
capabilities, mount host folders. The checks of this repository (`scripts/check-*.sh`, the boot test) do not read
either of them. Whoever can write those two places on the host decides what the container does.

## Loopback publishing depends on the Docker Engine

The ssh port is published as `127.0.0.1:2222`. Measured: it could not be reached from the LAN on an Intel Mac, under
Colima and under Docker Desktop; not measured from another machine on Linux. On Linux, Docker Engine 28.2.0 to
28.3.2 had a bug (CVE-2025-54388, [GHSA-x4rx-4gw3-53p4](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4),
fixed in 28.3.3): after a firewalld reload (`firewall-cmd --reload`, `systemctl reload firewalld`), a machine with
a route to the Docker bridge network could reach ports that were published only on a loopback address. Use Docker
Engine 28.3.3 or newer. The advisory says Rootless Mode and Docker Desktop are not affected. Whether this
repository's container was exposed in that way was not tested. The image's own sshd (port 2222, not published) is
limited to `127.0.0.1` by `init/20-sshd.sh`, so another container on the same network cannot connect to it. Measured on Linux amd64 with the boot
test's `sibling-closed`: a throwaway container on the same network reached port 22 but not 2222. The ssh server you use is the one on
port 22.

## The rex feature widens what an ssh login may forward

Without features, sshd allows one forward: the local tunnel to the dashboard port. A Rex client reaches the Rex
server through a local forward to the server's Unix socket, and sshd refuses that forward while `PermitOpen` names
a TCP destination (both refusals measured by hand in a test container, from ssh's debug log; the boot test
`rex-ssh` covers only the working case). So with `rex` in `AGENT_FEATURES`, sshd runs with
`AllowStreamLocalForwarding local` and `PermitOpen any`: whoever holds a login key can forward from their own
machine to any Unix socket the agent user can open and to any TCP address the container reaches. A shell over the
same login could already open those connections; the forward makes them reachable from programs on the client.
Remote forwards, agent forwarding and X11 stay off. The wider rules follow the feature name, not the install: if
the Rex package fails to install, sshd still runs with them. The server this repository starts has no network listener, but Rex can also serve over Tailscale or
plain TCP, and the agent user can start it that way; Rex's device policy, which could forbid that, is not in the
pinned release (`rex server device-policy` is an unknown command in 1.0.1). Rex is closed-source software
that this repository installs as root from a pinned, checksummed package: its install scripts were read for the
pinned version only.

## Outgoing traffic is not filtered

Compose puts the container on a network of its own, `<project>_default`, a bridge network created for the project
([Docker, Networking in Compose](https://docs.docker.com/compose/how-tos/networking/)), not on Docker's default
`bridge` network. That network is not internal, so the container can reach anything the host can. That is how Claude Code
reaches Anthropic and how the start-up scripts download what they need (the list is in the README, under "What goes
over the network"). It is also the way out for anything the agent can read, including the Claude login on the
volume. Closing it is possible, but this repository does not do it, and the one pitfall below catches people who
try.

**What we measured.** On Linux amd64 with Docker Engine 29.10.1, with the host's DNS resolver on the LAN and not on
a loopback address:

- A container attached only to a network created with `internal: true`: DNS lookups are refused (SERVFAIL), plain
  HTTP to the outside is closed, and HTTPS is closed, both by name and straight to an IP address.
- A port published on `127.0.0.1` does not work for a container that is only on an `internal` network. This
  container is reached by ssh through a published port, so it cannot simply be moved onto such a network (how to
  keep ssh working then is **not tested**).
- A container on an ordinary bridge with `dns: 192.0.2.1` set: DNS lookups hang until they time out. We measured
  names only; we did not test connections to an IP address on that network, so do not take this for a firewall.
- A proxy pattern: a proxy container on both the `internal` network and an ordinary network, and the application
  container only on `internal` with `HTTPS_PROXY=http://<proxy>:<port>` set. HTTPS to `api.anthropic.com` answered
  through the proxy, and nothing got out without it.

**The pitfall: DNS.** Docker's built-in resolver forwards a container's outside DNS questions to the host's
resolver. By default it does that from the container's own network namespace, so a firewall on the container's
network sees them. When the host's resolver listens on a loopback address (systemd-resolved on `127.0.0.53`, or
dnsmasq), Docker forwards from the host's namespace instead, and a firewall on the bridge does not see those
questions: a name server you control can then be used to carry data out. That is the content of the Moby advisory
[GHSA-mq39-4gv4-mvpx](https://github.com/moby/moby/security/advisories/GHSA-mq39-4gv4-mvpx), whose own advice is
to give such containers a custom upstream with `--dns`. Since Docker Engine 26.0 a container that is only on an
`internal` network no longer gets its DNS questions forwarded outside (CVE-2024-29018, in the
[26.0 release notes](https://docs.docker.com/engine/release-notes/26.0/)); that is the case we measured. The
loopback-resolver case itself, with a firewall on a normal bridge, we did not measure.

**The pattern.** Put the container on an `internal` network, and let one proxy, which you control and which has
the way out, carry the traffic you allow. Claude Code honours `HTTPS_PROXY`, `HTTP_PROXY` and `NO_PROXY` (and does
not support SOCKS proxies), per [its network configuration page](https://code.claude.com/docs/en/network-config).
That page names these hosts as required: `api.anthropic.com`, `claude.ai`, `platform.claude.com` and `claude.com`
(more, such as `registry.npmjs.org` for npm installs of Claude Code, are listed there by feature; read the page
yourself before you write an allow list, it changes).

**What this repository needs on top of that is not measured.** At start-up the scripts fetch Claude Code from
`registry.npmjs.org`, Alpine packages from the Alpine mirrors, bun and (with `mux`) the multiplexer from GitHub
releases, with `rex` the Rex package from `pkgs.superlogical.com`, and with `LIFEOS_ACCEPT_RESPONSIBILITY=yes` the LifeOS installer from `raw.githubusercontent.com` and its release from
`github.com` (redirected to `codeload.github.com`); `ourlifeos.ai` is not needed by our scripts, but LifeOS may use it
later (see the README).
Whether each of those downloads honours a proxy variable, which hosts they use in the end, and what LifeOS itself
reaches afterwards, is **not tested**. Anything you let through is yours to decide, and it is also what the agent
can use to send data out. We give no compose file for this setup: it has not been run with LifeOS in the container
(**not tested**).

**On a Mac, none of this is measured.** Docker runs in a virtual machine there (Colima or Docker Desktop), so the
network and the resolver the container sees are the VM's. The results above hold for Linux only.
