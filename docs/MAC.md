# Running it on a Mac with Colima

A container needs a Linux machine. On a Mac, Colima gives you one: a small virtual machine with Docker inside. This guide
sets up Colima, then sends you to [INSTALL.md](../INSTALL.md) for the container itself.

You need macOS 13 or newer, about 4 GiB of memory to give to Colima, and some free disk space.

A step marked "not tested" was not run by anyone we know of. The others were run on an Intel Mac, on an Apple Silicon
Mac, or on both; [TESTED.md](TESTED.md) says which.

## 1. Install Colima and the Docker client

You need Colima, Lima (which Colima uses) and a `docker` client with the Compose plugin. Choose one of these routes.

### From the release files

This route was used on the Intel Mac, with Colima 0.10.3 and Lima 2.3.1. It needs no sudo.

Not sure which Mac you have? `uname -m` prints `x86_64` on Intel and `arm64` on Apple Silicon (not tested
as typed).

1. Download `colima-Darwin-x86_64` from the [Colima releases](https://github.com/abiosoft/colima/releases). On Apple
   Silicon the file is `colima-Darwin-arm64` (not tested).
2. Download `lima-2.3.1-Darwin-x86_64.tar.gz` from the [Lima releases](https://github.com/lima-vm/lima/releases), or the
   file for your Mac.
3. Check both against the checksums published with the release. `shasum -a 256 <file>` prints the checksum of a file
   (not tested as typed).
4. Unpack them in a folder in your home directory, name the first file `colima` and make it executable with
   `chmod +x colima`.
5. Put that folder and Lima's `bin` folder on your `PATH`, in `~/.zshrc`.

This gives you no `docker` client. On the test Mac it was already there with Docker Desktop. If you have none, use the
Homebrew route.

### With Homebrew (not tested)

```sh
# not tested: from colima.run/docs/installation
brew install colima docker docker-compose
mkdir -p ~/.docker/cli-plugins
ln -sfn "$(brew --prefix)/opt/docker-compose/bin/docker-compose" ~/.docker/cli-plugins/docker-compose
```

On an Intel Mac with macOS 26, Homebrew wanted to build Colima's dependencies from source, which takes long. That is why
the test Mac used the release files.

### Check the result

```sh
docker compose version
```

## 2. Start Colima

If you already use Docker on this Mac, through Colima or Docker Desktop, read
[Several Colima profiles](#several-colima-profiles) first: this command makes Colima the active Docker.

```sh
colima start --vm-type vz --mount-type virtiofs --cpus 4 --memory 4 --disk 30
```

The first start took about a minute on the test Mac.

- `--vm-type vz` and `--mount-type virtiofs` use Apple's own virtualization and fast file sharing. You cannot change
  these two after the machine is created.
- `--memory 4` gives the machine 4 GiB, which Claude Code needs. Colima's default is lower. The container may use all of
  it, so give the machine more if you run other containers in it.
- `--cpus 4` and `--disk 30` are the values used on the test Mac.

## 3. Keep the repository under your home directory

Colima shares only your home directory with its virtual machine. The container does not get to see it: it sees `init/`,
`init.local/` and `authorized_keys` from the repository, all read-only. A folder from anywhere else arrives in the container
as an empty directory, without an error. So clone the repository somewhere under your home directory, and keep
`authorized_keys` and backup files there too.

## 4. Install the container

Follow [INSTALL.md](../INSTALL.md). You have Docker now; the rest of its step 1 still applies. The container will be able
to reach services on your Mac, so read [the section about that](#the-container-can-reach-services-on-your-mac) before you
start it. You do log in to Claude again
inside the container, because your Mac's own login is in the Keychain, which the container cannot reach.

## Stopping and starting

```sh
colima stop
colima start
```

Your login and LifeOS survive this, and the container comes back by itself. To be sure, run `docker compose up -d` in the
repository folder. A restart of the Mac itself is not tested.

## The container can reach services on your Mac

Inside the container, `host.docker.internal` leads to your Mac, including services that listen only on the Mac's own
`127.0.0.1`. The agent can call a database, a development server or a local model server there, often without any login.
This was measured on Apple Silicon with Colima. The Intel Mac and Docker Desktop were not measured.

What to do:

- Treat everything on your Mac's `127.0.0.1` as reachable from the container.
- Do not run services there that accept calls without a login while the container is up.
- Moving such a service to all interfaces does not help: it stays reachable.

### Close it with a firewall rule

This rule in the Colima machine closed it. `192.168.5.2` is your Mac as that machine sees it. Outgoing traffic and DNS
kept working.

```sh
colima ssh -- sudo iptables -I DOCKER-USER -d 192.168.5.2 -j REJECT
```

Add `-p <profile>` after `colima` if you use a separate profile. The rule is gone after the machine restarts, so add it
again after every `colima start`. Colima can run a script at each start, which could do that for you (not tested):

```yaml
# not tested: colima start --edit, then under provision:
provision:
  - mode: ready
    script: iptables -C DOCKER-USER -d 192.168.5.2 -j REJECT 2>/dev/null || iptables -I DOCKER-USER -d 192.168.5.2 -j REJECT
```

### Do not use Lima's own option

Lima has a setting for this, `networkOpts.hostLoopback: false`. It does not work under Colima 0.10.3: the machine does
not start. Colima adds a `user-v2` network to every machine, and Lima does not support the setting together with that
network ([Lima's documentation](https://lima-vm.io/docs/config/network/user/)).

## Several Colima profiles

You can skip this if Colima is the only Docker on this Mac and you run one machine. If you also use Docker Desktop,
`docker context ls` shows both, and `docker context use <name>` switches between them.

A profile is a separate machine with its own containers and volumes
([Colima profiles](https://colima.run/docs/profiles/)). Each has its own Docker context, `colima-<profile>`, or `colima`
for the default one. `colima start` also makes that context the active one, so every `docker` command you type afterwards
goes to the new profile.

To start a second profile without that, and to name the context yourself:

```sh
# not tested
colima start --profile lifeos-test --activate=false
docker --context colima-lifeos-test compose up -d
DOCKER_CONTEXT=colima-lifeos-test docker compose ps   # the same with an environment variable
```

`--context` goes before the subcommand and overrides `DOCKER_CONTEXT`, which overrides `docker context use`
([Docker contexts](https://docs.docker.com/engine/manage-resources/contexts/)). Use the container's own context for the
[backup and restore](MAINTENANCE.md#back-up-and-restore) commands too, or they work on another profile's volume.

After `colima stop --profile lifeos-test`, one tester found the `currentContext` entry gone from
`~/.docker/config.json`, so no context was chosen any more. We do not know why and
have not reproduced it. Run `docker context ls` after a stop, and `docker context use <name>` if you need to.

## Other runtimes

- **Docker Desktop**: tested on the Intel Mac, but only start, second start, the link test and the LAN test; larger companies need a paid subscription, see Docker's licence terms.
- **OrbStack**: a Mac app that can stand in for Colima; not tested.
- **Apple `container`**: Apple's own container tool, for Apple Silicon and macOS 26 or newer; not tested, and whether it runs a compose file is not known.

## Moved

These sections used to be on this page:

- <a id="back-up-and-restore"></a>Back up and restore: [MAINTENANCE.md](MAINTENANCE.md#back-up-and-restore)
- <a id="the-dashboard"></a>The dashboard: [FEATURES.md](FEATURES.md#the-dashboard)
