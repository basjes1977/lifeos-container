# Running it on a Mac with Colima

A container needs a Linux machine. On a Mac, Colima gives you one: a small virtual machine with Docker inside. This
guide sets up Colima, then sends you to [INSTALL.md](../INSTALL.md) for the container itself.

**How to read this guide.** The steps were run on one Intel Mac. A command with no label was run there, or comes
straight from the files in this repository. A command marked **not tested** was not run by the maintainers: check
it before you rely on it.

## Prerequisites

- **macOS 13 or newer.** Colima's FAQ asks for macOS 13 or newer.
- **Tested on:** an Intel Mac with macOS 26 and 16 GiB of memory.
- **Not tested on Apple Silicon.** The scripts choose the arm64 builds there, but nobody has run them on an Apple
  Silicon Mac yet. If you do, please report how it went.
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

On Apple Silicon the Colima release file is `colima-Darwin-arm64` (**not tested**).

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
- `--cpus 4` and `--disk 30` are the values used on the test Mac.

On the test Mac the first start took about a minute. Colima makes itself the active Docker context, so `docker`
commands go to it from then on.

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
  `docker logs lifeos-agent` before you log in.
- **Your Claude login does not carry over.** On macOS, Claude Code keeps its login in the Keychain. The container
  cannot reach the Keychain, so you log in again inside it with `claude auth login` over ssh. That login is then
  stored on the volume.

## 5. Stopping and starting

```sh
colima stop
colima start
docker compose up -d
```

The named volume, with your login and LifeOS, survives `colima stop` and `colima start` (tested). A container
without a restart policy did not come back by itself after `colima start` on the test Mac. The compose file sets
`restart: unless-stopped`, and with it the container came back by itself after `colima start` on the test Mac.
`docker compose up -d` in the repository folder does no harm if you want to be sure.

A restart of the Mac itself is **not tested**.

## Back up and restore

**Warning: according to Colima's documentation, `colima delete --data` deletes all container data for good, and with
it the volume (`/data` in the container): your Claude login, LifeOS and everything LifeOS knows about you.** Make a
backup first. The same documentation says `colima delete` without `--data` keeps container data for the next start.
Neither was tested.

The backup is a file with your Claude login in it. Keep it as private as a password, under your home directory.
The `.gitignore` of this repository keeps `lifeos-config-backup.tgz` out of git; move it out of the folder anyway.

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

Restore (tested on the Mac with Colima and on Linux amd64: a file in the agent's home and the ssh host key came
back; earlier, on Colima, the Claude login and the LifeOS data). This deletes the current volume first:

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
lifeos container itself mounts it at `/data`. Under Docker Desktop these commands are **not tested**. The helper image is pinned by digest; it runs as root with the volume
mounted, so change that pin on purpose, like the main image.

## The dashboard

With the `dashboard` feature on, the LifeOS dashboard listens on `127.0.0.1:31337` inside the container. The compose
file does not publish that port on purpose. Reach it through an ssh tunnel over the login you already have
(**not tested**):

```sh
# not tested
ssh -p 2222 -L 31337:127.0.0.1:31337 agent@127.0.0.1
```

Then open `http://127.0.0.1:31337` on the Mac. The ssh server allows this one forward, to `127.0.0.1:31337` in the
container, and refuses every other forward (**not tested**). Keep local port 31337 free for this. If LifeOS also runs on the Mac
itself, its own dashboard may already use that port; pick another local port, such as `-L 31338:127.0.0.1:31337`,
and open that one instead.

## Other runtimes

- **Docker Desktop**: tested on the same Intel Mac (engine 29.9.3), boot test with a second start and the symlink test, both on the current `/data` layout; larger companies need a paid subscription, see Docker's licence terms.
- **OrbStack**: a Mac app that can stand in for Colima; not tested with this repository.
- **Apple `container`**: Apple's own container tool, for Apple Silicon and macOS 26 or newer only; not tested, and whether it runs a compose file is not known.
