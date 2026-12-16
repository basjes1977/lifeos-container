# Running it on a Mac with Colima

A container needs a Linux machine. On a Mac, Colima gives you one: a small virtual machine with Docker inside. This
guide sets up Colima, then sends you to [INSTALL.md](../INSTALL.md) for the container itself.

**How to read this guide.** The steps were run on one Intel Mac, and a tester ran part of them on an Apple Silicon
Mac. A command with no label was run on one of those, or comes straight from the files in this repository. A
command marked **not tested** was not run by anyone we know of: check it before you rely on it.

## Prerequisites

- **macOS 13 or newer.** Colima's FAQ asks for macOS 13 or newer.
- **Tested on:** an Intel Mac with macOS 26 and 16 GiB of memory (Colima and Docker Desktop), and, by a tester, an
  Apple Silicon Mac with macOS 27 and Colima 0.10.3 (`vz`, `virtiofs`), native arm64, on commit 9164926. On Apple
  Silicon the tester ran the boot test (the nine asserts of INSTALL.md step 10, `--twice` and `no-symlink-follow`),
  ssh, a restart, `colima stop` and `colima start`, and back-up and restore, and all passed. What the tester did
  not run is **not tested**: Docker Desktop on Apple Silicon. A second run on commit 82b0c85 (Colima 0.10.3, Docker
  Engine 29.5.2, `aarch64` in the machine) passed the hardening asserts and the boot test with every optional
  feature except `sudo`: 24 PASS, 0 FAIL. A third run on commit 7c31296 tested `sudo`
  turned on: it works with `NO_NEW_PRIVILEGES=false` and is refused with `true`.
  Please report how it goes on your Mac.
- About 4 GiB of memory to give to Colima, and some free disk space for its virtual machine.

## 1. Install Colima and the Docker client

Colima needs Lima, and you need a `docker` client with the Compose plugin to talk to it.

**What was tested (Intel Mac).** Colima v0.10.3 and Lima v2.3.1 from their official GitHub releases, unpacked into a
folder in the home directory, with no sudo:

- from the [Colima releases](https://github.com/abiosoft/colima/releases): `colima-Darwin-x86_64`;
- from the [Lima releases](https://github.com/lima-vm/lima/releases): `lima-2.3.1-Darwin-x86_64.tar.gz`.

Check each download against the checksum published with the release, make `colima` executable, and put the folder
with `colima` and Lima's `bin` folder on your `PATH`. Homebrew was not used: on this Intel Mac with macOS 26 it would
have built Colima's dependencies from source.

On Apple Silicon the Colima release file is `colima-Darwin-arm64` (**not tested**; the tester ran Colima 0.10.3,
and how it was installed is not recorded here).

**The Homebrew route (not tested).** Colima's installation page gives these commands for Colima, the Docker client
and the Compose plugin, and the link that makes `docker compose` (with a space) work:

```sh
# not tested: from colima.run/docs/installation
brew install colima docker docker-compose
mkdir -p ~/.docker/cli-plugins
ln -sfn "$(brew --prefix)/opt/docker-compose/bin/docker-compose" ~/.docker/cli-plugins/docker-compose
```

On the test Mac the `docker` client (29.9.3) and the Compose plugin (v5.1.4) were already installed with Docker
Desktop, so this step was not needed there. Whichever route you take, check the result:

```sh
docker compose version
```

## 2. Start Colima

```sh
colima start --vm-type vz --mount-type virtiofs --cpus 4 --memory 4 --disk 30
```

Why each setting:

- `--vm-type vz` and `--mount-type virtiofs` use Apple's own virtualization and the fastest file sharing. They are
  the defaults of Colima v0.10.3 (read from `colima start --help`), but older guides name other defaults, so the line
  says it outright. You cannot change these two after the machine is created.
- `--memory 4` gives the machine 4 GiB. Claude Code asks for 4 GB or more; Colima's own default is lower.
  The container's own limit (`MEM_LIMIT`, 4g by default) is as large as this machine, so on a Mac the machine's
  size is the real limit and the container may use all of it. Run other containers in the same machine? Give the
  machine more memory, or set `MEM_LIMIT` lower in `.env` (a lower value is **not tested**).
- `--cpus 4` and `--disk 30` are the values used on the test Mac.

On the test Mac the first start took about a minute. Colima makes itself the active Docker context, so `docker`
commands go to it from then on. If you already run another Colima profile or another Docker, read the next
section before you start this one.

### Several Colima profiles

A profile is a separate Colima virtual machine with its own containers and volumes
([Colima profiles](https://colima.run/docs/profiles/)); `colima start --profile lifeos-test` starts one called
`lifeos-test`. Each profile gets its own Docker context, `colima-<profile>` (for the default profile: `colima`),
per the same page. In Colima v0.10.3 `colima start` also makes the profile's context the active one: the flag is
`--activate`, default true, "set as active Docker/Kubernetes/Incus context on startup" (read in `cmd/start.go` of
that release; running it with `--activate=false` is **not tested**). So starting a second profile moves every
`docker` command you type afterwards to that profile, where the first profile's containers are not listed.

To keep the context where it was, start the new profile without activating it, and say which context you mean:

```sh
# not tested
colima start --profile lifeos-test --activate=false
docker --context colima-lifeos-test compose up -d
DOCKER_CONTEXT=colima-lifeos-test docker compose ps   # the same with an environment variable
```

`--context` is a global option of `docker`, so it goes before the subcommand: `docker --context x ps`, not
`docker ps --context x`. `DOCKER_CONTEXT` overrides the context set with `docker context use`, and `--context`
overrides both ([Docker contexts](https://docs.docker.com/engine/manage-resources/contexts/)). Every command in this
guide that touches the volume (the backup and restore below) must run against the same context as the container, or
it works on another profile's volumes.

One observation, not an established fact: on the Apple Silicon test Mac, after `colima stop --profile lifeos-test`
the `currentContext` entry was gone from `~/.docker/config.json`. The tester did not find the cause, and we have not
reproduced it. If you run several profiles, run `docker context ls` after a stop and set the context you want
(`docker context use <name>`) before the next `docker` command.

## 3. Keep the repository under your home directory

Colima shares only your home directory with its virtual machine. A bind mount from a path outside it arrives in the
container as an **empty directory**, without an error. This was seen on the test Mac with a key file in the system
temp directory.

The compose file bind-mounts `./init` and `./authorized_keys` from the repository folder. So clone the repository
somewhere under your home directory, and keep `authorized_keys` and any backup file there too.

## 4. Install the container

Now follow [INSTALL.md](../INSTALL.md) from step 2. Everything there works the same on the Mac.

Two things are different on a Mac:

- **ssh answers early.** The ssh port answers before the start-up scripts are done. Wait for `[ls.io-init] done.` in
  `docker logs lifeos-agent` before you log in. After a restart that log also holds the older starts, so use
  `docker logs --since=2m lifeos-agent` to see only the new one (`--since` takes a timestamp or a duration; see
  [docker container logs](https://docs.docker.com/reference/cli/docker/container/logs/)).
- **Your Claude login does not carry over.** On macOS, Claude Code keeps its login in the Keychain. The container
  cannot reach the Keychain, so you log in again inside it with `claude auth login` over ssh. That login is then
  stored on the volume.

## 5. Stopping and starting

```sh
colima stop
colima start
docker compose up -d
```

The named volume, with your login and LifeOS, survives `colima stop` and `colima start` (tested on the Intel Mac and
on Apple Silicon). A container
without a restart policy did not come back by itself after `colima start` on the test Mac. The compose file sets
`restart: unless-stopped`, and with it the container came back by itself after `colima start` on the test Mac.
`docker compose up -d` in the repository folder does no harm if you want to be sure.

A restart of the Mac itself is **not tested**.

## The container can reach services on your Mac

**Measured by a tester** on an Apple Silicon Mac with Colima 0.10.3 (`vz`) and Docker 29.5.2: inside the container,
`host.docker.internal` and `host.lima.internal` both resolve to `192.168.5.2`, and the container reached services
that listened **only on the Mac's `127.0.0.1`**: a local REST API and a local model server both answered HTTP 200.
Services that listen on all interfaces of the Mac were reachable too. Colima's default config maps
`host.docker.internal` to `host.lima.internal` (read in `embedded/defaults/colima.yaml` of v0.10.3). The same
address is reported in [Colima issue 1262](https://github.com/abiosoft/colima/issues/1262).

What it means: the agent in the container can call whatever your Mac serves on loopback (a database, a dev server,
a local API, a local model server) with the rights that service gives to anyone on that machine, which is
often no login at all. The published ssh port is the opposite direction and does not change this. Not measured: the Intel Mac,
and Docker Desktop (we make no claim for it).

**What Lima documents.** The [Lima page on the default user-mode network](https://lima-vm.io/docs/config/network/user/)
says the host's loopback addresses are `192.168.5.2`, reachable from the guest as `host.lima.internal`, "This
includes services that listen only on the host's 127.0.0.1", and that `networkOpts.hostLoopback: false` (available
since Lima v2.3) blocks it: DNS, outbound connections and `limactl shell` keep working, connections to
`host.lima.internal` are refused, a host service on all interfaces is still reachable through the host's LAN
address, and a proxy on the host's loopback becomes unreachable from the guest. It is only supported with
`vmType: vz`, and not with a `user-v2` network. Lima v2.3.0 (6 November 2026) is the release that added it, per its
release notes.

**What we found for Colima, and what stays open.**

- Colima 0.10.3 does not bundle Lima: the Homebrew formula lists `lima` as a dependency, and Colima runs the
  `limactl` it finds. So the Lima version is the one you installed; the Intel test in this guide used Lima 2.3.1.
  The Apple Silicon tester had Lima 2.3.0.
- The default config of Colima 0.10.3 (`colima start --edit`, and `embedded/defaults/colima.yaml`) has no setting
  for it. Colima's [FAQ](https://colima.run/docs/faq/#are-lima-overrides-supported) says Lima overrides are
  supported "by advanced users": `$HOME/.colima/_lima/_config/override.yaml`, applied before the instance config.
- Colima 0.10.3 adds the Lima network `user-v2` to every machine it creates (`environment/vm/lima/yaml.go` in the
  v0.10.3 source). Lima says `hostLoopback: false` is not supported with `user-v2`. **Measured** by a tester on
  Apple Silicon with Colima 0.10.3 and Lima 2.3.0: with that override the VM does not start, and Lima reports
  "networkOpts.hostLoopback: false is not supported with a user-v2 network". So the Lima option is **no remedy
  under Colima 0.10.3**: do not use it.

**What to do.** Treat everything on your Mac's loopback as reachable from the container. Do not run services there
that accept unauthenticated calls while the container is up, or stop them first. Moving a service from `127.0.0.1`
to all interfaces does not help, it stays reachable.

**What did close it, in the VM's firewall.** The same tester added one rule to Docker's `DOCKER-USER` chain inside
the Colima VM (`colima ssh` opens a shell in the VM; Colima's help: "'colima ssh -- htop' will run htop"):

```sh
colima ssh -- sudo iptables -I DOCKER-USER -d 192.168.5.2 -j REJECT
```

**Measured**: after it, all four tested connections from the container to the Mac's loopback failed (curl exit 7),
while outbound traffic and DNS kept working. Add `-p <profile>` after `colima` if you use a separate profile. The
rule is **not persistent**: it is gone after the VM restarts, so add it again after every `colima start`.
Colima's config has `provision` scripts, and the `ready` mode runs "after VM and container runtimes are ready"
(Colima 0.10.3's default `colima.yaml`), which is where this rule would belong to survive a restart; that we did
not run (**not tested**):

```yaml
# not tested: colima start --edit, then under provision:
provision:
  - mode: ready
    script: iptables -C DOCKER-USER -d 192.168.5.2 -j REJECT 2>/dev/null || iptables -I DOCKER-USER -d 192.168.5.2 -j REJECT
```

What a container can reach of a Linux host (for example services on its bridge address) was not tested for this
repository either, so we cannot call Linux safer in this respect.

## Back up and restore

**Warning: according to Colima's documentation, `colima delete --data` deletes all container data for good, and with
it the volume (`/data` in the container): your Claude login, LifeOS and everything LifeOS knows about you.** Make a
backup first. The same documentation says `colima delete` without `--data` keeps container data for the next start.
Neither was tested.

The backup is a file with your Claude login in it. It holds everything on the volume, not only that: your LifeOS
data, the ssh host keys (private keys of the container's sshd), and the cached binaries in `/data/bin` (bun, and the
multiplexer when `mux` is on; checksummed downloads, nothing secret). A tester measured a backup of about 72 MB on
Apple Silicon; we did not measure how much of that is the binaries, and leaving them out of the archive is **not
tested** (the scripts download them again when the cache is missing, which we read in `init/.lib.sh` but did not
run without the cache). The file is **not encrypted**; mode 600 only keeps other users of your Mac out. Whoever
gets the file gets the Claude login and the container's ssh host keys. Keep it as private as a password: not in a
folder that is synced to a cloud service (for example iCloud Drive) or copied by a backup tool (for example Time
Machine) unless you accept that copy, or encrypt it first. Encrypting it, and whether your own tools sync or
copy the folder you chose, are **not tested** here. The `.gitignore` of this repository keeps
`lifeos-config-backup.tgz` out of git; move it out of the repository folder anyway.

Back up (tested on the Mac with Colima and on Linux amd64), in the repository folder. The archive is written by your
own shell, so the file is yours and readable only by you (mode 600):

```sh
docker compose stop
rm -f lifeos-config-backup.tgz
(umask 077 && docker run --rm -v lifeos-container_config:/config:ro \
  alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf \
  tar czf - -C /config . > lifeos-config-backup.tgz)
docker compose start
```

Restore (tested on the Intel Mac with Colima, on Apple Silicon with Colima and on Linux amd64). What comes back is
what is on the volume: `~/.claude` (the Claude login and the LifeOS program files), `~/.claude.json`,
`~/.config/LIFEOS` and the ssh host keys. A loose file you made elsewhere in the agent's home does not come back,
because the home is not on the volume: after `docker compose up -d --force-recreate`, or `down -v` plus a restore,
the Apple Silicon tester found such a file gone, as `init/45-persist.sh` leads one to expect. Keep what matters
inside `~/.claude`. This deletes the current volume first:

```sh
docker compose down -v
docker compose create
docker run --rm -i -v lifeos-container_config:/config \
  alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf \
  tar xzf - -C /config < lifeos-config-backup.tgz
docker compose up -d
```

`lifeos-container_config` is the volume name Docker Compose gives the `config` volume of the project
`lifeos-container`. `/config` in the commands is where the throwaway `alpine` container mounts the volume; the
lifeos container itself mounts it at `/data`. `docker compose down -v` also removes the anonymous volume the
base image creates for its own `/config` ([the extra volume](../INSTALL.md#the-extra-volume-next-to-lifeos-container_config)).
Under Docker Desktop these commands are **not tested**. The helper image is pinned by digest; it runs as root with the volume
mounted, so change that pin on purpose, like the main image.

## The dashboard

With the `dashboard` feature on, the LifeOS dashboard listens on `127.0.0.1:31337` inside the container. The compose
file does not publish that port on purpose. Reach it through an ssh tunnel over the login you already have
(the command as typed here, and opening the page in a browser on the Mac, are **not tested**):

```sh
# not tested as typed
ssh -p 2222 -L 31337:127.0.0.1:31337 agent@127.0.0.1
```

Then open `http://127.0.0.1:31337` on the Mac. The ssh server allows this one forward, to `127.0.0.1:31337` in the
container, and refuses every other forward. The `sshd-restrict` check tests exactly that (a forward to the dashboard
port works, others are refused) and passed on Linux amd64, on GitHub's arm64 runner and on Apple Silicon with Colima. Keep local port 31337 free for this. If LifeOS also runs on the Mac
itself, its own dashboard may already use that port; pick another local port, such as `-L 31338:127.0.0.1:31337`,
and open that one instead.

To open the tunnel with one short command, put a block for it in `~/.ssh/config` on the machine with the browser:

```
# not tested as typed against this container
Host lifeos-pulse
  HostName 127.0.0.1
  Port 2222
  User agent
  LocalForward 31337 127.0.0.1:31337
  SessionType none
  ExitOnForwardFailure yes
  ServerAliveInterval 30
```

Then run `ssh lifeos-pulse` and open `http://127.0.0.1:31337`. Per the `ssh_config` manual: `SessionType none` asks
for no shell, so the command prints nothing while the tunnel is open (stop it as any foreground command, with Ctrl-C;
it needs OpenSSH 8.7 or newer on the client), and `ExitOnForwardFailure yes` makes ssh stop with an error when the
local port is taken, instead of connecting without the tunnel. Keep this as its own `Host` block: ssh tries a
`LocalForward` line on every connection that uses its block, and only one process can hold the local port.
What was measured: OpenSSH 10.3 reads all seven options (`ssh -G`), and a block of this shape, with another
host name, port and user, opened the dashboard in a browser on a Mac on 2026-12-15, against a different container
whose ssh server has the same single forward rule. With this repository's container the block is **not tested**.
If the container runs on another machine, set `HostName` and `Port` to where its ssh port is reachable; the compose
file publishes that port on `127.0.0.1` of the Docker host only, so from elsewhere you first need a route to it.

## Other runtimes

- **Docker Desktop**: tested on the same Intel Mac (engine 29.9.3), boot test with a second start and the symlink test, both on the current `/data` layout; larger companies need a paid subscription, see Docker's licence terms.
- **OrbStack**: a Mac app that can stand in for Colima; not tested with this repository.
- **Apple `container`**: Apple's own container tool, for Apple Silicon and macOS 26 or newer only; not tested, and whether it runs a compose file is not known.
