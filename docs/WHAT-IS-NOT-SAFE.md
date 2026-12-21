# What is not safe

This repository comes from a setup that has run LifeOS every day. This page lists what is still weak in it, the most
important points first. Each point gives the risk, what this repository does about it and what you can do.

A container limits what the agent can do to the machine it runs on. It does not limit what the agent can do with the
credentials you give it, and it does not make the agent's judgement better.

What was measured, and on which machine, is in [TESTED.md](TESTED.md#security).

## Outgoing traffic is not filtered

The container can reach anything the host can. Claude Code and the start-up scripts need that, but it is also the way out
for anything the agent can read, including your Claude login. Anthropic's own guide to dev containers gives the same
warning about exfiltrating data.

This repository does not close it. You decide what goes into the container: whatever you put there, the agent can use and
send. Prefer tokens that are scoped to one repository or expire soon.

### If you want to close it yourself

We have not run LifeOS in a closed network, so we give no compose file for it (not tested). The usual pattern is to put
the container on an internal network, where one proxy that you control lets through what you allow.

What we know from tests on Linux with separate containers:

- On a network with `internal: true`, DNS, HTTP and HTTPS to the outside are closed.
- With a proxy on both that network and an ordinary one, HTTPS to `api.anthropic.com` worked through the proxy
  (`HTTPS_PROXY=http://<proxy>:<port>`), and nothing got out without it.
- A port published on `127.0.0.1` does not work for a container that is only on an internal network. You reach this
  container over such a port, so you cannot simply move it. How to keep ssh working is not tested.
- `dns: 192.0.2.1` on an ordinary network makes DNS questions time out. We did not test connections to an IP address, so
  do not take it for a firewall.

Claude Code honours `HTTPS_PROXY`, `HTTP_PROXY` and `NO_PROXY`, but not SOCKS proxies. It needs at least
`api.anthropic.com`, `claude.ai`, `platform.claude.com` and `claude.com`. Read
[its network page](https://code.claude.com/docs/en/network-config) before you write an allow list, because the list
changes. The hosts the start-up scripts and LifeOS use are [in the README](../README.md#what-goes-over-the-network).
Whether those downloads honour a proxy setting is not tested.

### DNS can leak past a firewall

Docker passes the container's DNS questions to the host's resolver. If that resolver listens on a loopback address, such
as systemd-resolved on `127.0.0.53` or dnsmasq, Docker sends the questions from the host's side. A firewall on the
container's network then does not see them, and a name server can be used to carry data out.

The [Moby advisory](https://github.com/moby/moby/security/advisories/GHSA-mq39-4gv4-mvpx) advises giving such containers
their own DNS server with `--dns`. Since Docker Engine 26.0, a container that is only on an internal network no longer has
its questions passed on ([release notes](https://docs.docker.com/engine/release-notes/26.0/)). We did not measure the
loopback case ourselves. On a Mac nothing in this section was measured, because Docker runs in a virtual machine there.

## The Claude Code sandbox is off and the default mode is bypass

In the setup this came from, the Claude Code sandbox was off and the default permission mode was bypass, so the agent
could work without asking about every command. What remains as a filter are the deny and ask rules in the settings, and
the hooks. Such a list holds what someone thought of. An agent that has been talked into something new will find a command
that is not on it.

In this container the sandbox cannot be turned on. Without `bubblewrap` and `socat`, Claude Code reports that it is
disabled. With both installed, bubblewrap cannot create a user namespace. Making it work would mean loosening the
container itself, so here the container is the boundary.

This repository does not set a permission mode. That stays your choice, so know which one you picked.

## Keys to other machines

SSH keys to other machines work just as well from inside a container. The agent in the setup this came from held keys to
the machines it manages, and no container setting reduces that.

This repository mounts no host `~/.ssh` and never uses a private key of yours. If you put a key on the volume yourself, limit it
on the far end: what it may run, which port it may forward and from which address it may connect. Removing one line there
then ends the agent's access.

## On a Mac, the container reaches the Mac's loopback services

Under Colima, the agent can call services that listen only on your Mac's own `127.0.0.1`, such as a local database or
model server. Many of those ask for no login.

This repository does not close it. The [Mac guide](MAC.md#the-container-can-reach-services-on-your-mac) says what to do
and gives a firewall rule that worked. Docker Desktop was not measured. What a container reaches on a Linux host was not
tested either, so we cannot call Linux safer here.

## On a Mac, the virtual machine can write to your home directory

By default Colima shares your whole home directory with its virtual machine, writable. The container does not see it, but
anyone who breaks out of the container into that machine can read and change your files. So can anyone who can use its
Docker daemon.

This repository gives the container no Docker socket and mounts only three read-only paths from the repository folder. It
does not change what Colima shares.

You can share less: with `mounts` in Colima's configuration (`colima start --edit`) only the folders you name are shared.
The repository folder must be one of them. We did not run this container that way (not tested). The default comes from the
source of Colima 0.10.3.

## State on the volume survives a recreate

A recreate gives you a fresh container but keeps the volume. The agent can write to `~/.claude` (hooks, skills, settings,
LifeOS itself), `~/.claude.json` and `~/.config/LIFEOS`. A hook that a hidden instruction talked it into adding is still
there afterwards, and runs in the next session.

Recreating is therefore not a cleanup. Only restoring an earlier backup or starting on a new volume removes such a change.
The first takes back everything newer in your LifeOS data; the second also removes your login and your data.

Look at the hooks in `~/.claude/settings.json` now and then, and make a backup when the state is good. We did not test an
automatic check for changed hooks.

## A writable host mount is a path to the host

If you mount a folder of your own machine without `:ro`, the agent can write files there that programs on your machine
run later, with your rights. Examples are git hooks, `core.fsmonitor` in `.git/config`, an `.envrc`, scripts in
`package.json`, a `Makefile` and editor tasks.

This repository mounts nothing writable from your machine. If you add a mount, make it read-only, or give the agent a
clone of its own and review what it changes before it reaches your checkout. The examples come from how these tools work;
we did not run such an attack (not tested).

## The backup holds secrets

The [backup file](MAINTENANCE.md#back-up-and-restore) holds the whole volume: your Claude login, your LifeOS data and the
container's private ssh host keys. It is not encrypted. Only its file mode keeps other users of your machine out.

Keep it out of folders that iCloud Drive, Time Machine or a similar tool copies, unless you accept that copy or encrypt
the file first (encrypting is not tested).

A LifeOS update also makes backups, in `/data/lifeos-update/backup/` on the volume. Each is a copy of `~/.claude` with
your login in it. Only the agent user can read that folder, but whoever can read the volume on the host can read them
too.

## Passwordless sudo

With passwordless sudo, every process of the agent is one command away from root in the container, and root is one step
closer to the host. "It is in a container" is then a weaker boundary than it sounds.

This repository ships with sudo off, and the start log warns you when you turn it on. The feature also needs
`NO_NEW_PRIVILEGES=false`. That lets every setuid program in the container gain rights again, not only sudo. Leave it off
unless you accept that.

## The rex feature widens what an ssh login may forward

Without features, an ssh login can forward one thing: the local tunnel to the dashboard. A Rex client needs to reach the
Rex server's Unix socket, and sshd refuses that while `PermitOpen` names one address.

With `rex` on, sshd therefore runs with `AllowStreamLocalForwarding local` and `PermitOpen any`. Whoever holds a login key
can then forward from their own machine to any Unix socket the agent can open and any TCP address the container reaches. A
shell over the same login could already open those connections; now programs on the client can too. Remote forwards, agent
forwarding and X11 stay off.

Also know that:

- The wider rules follow the feature name. They apply even when the Rex package fails to install.
- The server started here has no network listener, but the agent can start Rex with one, over Tailscale or plain TCP. The
  device policy that could forbid that is not in the pinned release, 1.0.1.
- Rex is closed-source software that is installed as root, from a pinned package with a checksum. We read its install
  scripts for that version only.

If you do not use Rex, leave the feature off.

## A LifeOS update runs LifeOS's own code at start

With `LIFEOS_ACCEPT_RESPONSIBILITY=yes`, a start that finds an older LifeOS on the volume runs the LifeOS installer and
update chain without asking again. It rewrites the hooks and permission rules LifeOS ships in `~/.claude/settings.json`.

This repository checks the installer and the release against pinned checksums. We did not review what that code does. If
you do not want this, empty the setting after the first start and update LifeOS yourself over ssh (not tested in this
container).

## Downloads that are not checked

The Alpine packages are not pinned. Alpine's signature protects you against a changed package, but not against a new
version, so a recreate on another day can give you other versions. The `dashboard` feature also installs a compiler
toolchain (`python3`, `make`, `g++`) and `ripgrep`, which is more software for an agent to use.

The other downloads are checked:

- LifeOS: the installer comes from one fixed commit, and both the installer and the release must match a pinned checksum.
  You still trust GitHub, the LifeOS repository at that commit, and this repository's maintainer who chose the pins.
- Claude Code: installed from a lock file with a checksum for every package, as an unprivileged user and without install
  scripts. Setting `CLAUDE_CODE_ALLOW_UNLOCKED=yes` gives that up.
- bun, the multiplexer and Rex: checked against checksums pinned in this repository.

LifeOS's installer does not force https for the release, so the checksum is what protects it. GitHub does not promise that
its archives stay the same byte for byte. If one changes, the install stops until the pin is updated.

## A base image that can change under you

The setup this came from used its base image as `latest`, so every recreate could bring a different image that nobody had
chosen.

This repository pins the image by version tag and by digest. The publisher can move a tag, but not a digest. Keep the
digest, and change the pin on purpose, after a test in a copy of the container.

## Your own scripts and override are yours

Scripts in `init.local/` run as root at every start. A `docker-compose.override.yml` can undo any setting of
`docker-compose.yml`: publish ssh on every address, add capabilities or mount host folders.

No check judges them. The boot test ignores the override, but it does run your `init.local/` scripts in its throwaway
copy. Whoever can write there on the host decides what the container does.

## Loopback publishing depends on the Docker Engine

The ssh port is published on `127.0.0.1`, so other machines cannot reach it. Docker Engine 28.2.0 to 28.3.2 on Linux had
a bug, CVE-2025-54388. After a firewalld reload, a machine with a route to the Docker bridge network could reach such a
port.

Use Docker Engine 28.3.3 or newer. Rootless Mode and Docker Desktop are not affected, according to the
[Moby advisory](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4). We did not test whether this
container was exposed that way, and did not try to reach the port from another machine on Linux.

The base image also starts an ssh server of its own on port 2222 inside the container. `init/20-sshd.sh` limits it to the
container itself. The server you log in to listens on port 22.

## Two capabilities we removed, and what that taught us

Our own compose file once added two Linux capabilities whose reason was gone or never written down, and nothing broke
when we removed them. So start with none, write the reason next to each one you add, and test without it when you cannot find the
reason.
