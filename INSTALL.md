# Install

This guide takes you from nothing to LifeOS in a container. On a Mac, do the [Mac guide](docs/MAC.md) first: it installs
and starts Colima, and then sends you back here.

A step marked "not tested" was not run by anyone we know of, so check it before you rely on it. Every other step was run
at least once, or comes straight from the files in this repository. [docs/TESTED.md](docs/TESTED.md) says what was run
on which machine.

## 1. What you need

- Docker with the Compose plugin: `docker compose version` must work. On Linux, use Docker Engine 28.3.3 or newer. Older
  versions can [expose the ssh port](docs/WHAT-IS-NOT-SAFE.md#loopback-publishing-depends-on-the-docker-engine).
- About 4 GiB of memory for the machine that runs the container.
- An ssh client and an ssh key pair. Only the public key goes into the container.
- A Claude account, to log in to Claude Code inside the container.

To see your Docker Engine version:

```sh
docker version --format '{{.Server.Version}}'
```

## 2. Get the repository

```sh
git clone https://github.com/basjes1977/lifeos-container.git
cd lifeos-container
```

On a Mac, keep this folder under your home directory. Colima shares nothing else with its virtual machine. The container
itself does not see your home directory.

## 3. Settings and your public key

```sh
cp .env.example .env
cp ~/.ssh/id_ed25519.pub authorized_keys   # not tested as written: use the name of your own .pub file
```

`authorized_keys` holds your public key, one key per line. It must exist before the first start. If it does not, Docker
creates a directory in its place and you cannot log in; the start log says why. A file that holds a private key is
refused.

Then open `.env` and read it. Do not put secrets in it. The defaults give you the user `agent`, ssh port `2222` on
`127.0.0.1`, a container called `lifeos-agent` and no optional features. Two things to look at:

- Leave `CLAUDE_CODE_VERSION` and `LIFEOS_VERSION` empty. The container then uses the versions this repository pins, and
  an update of the repository moves you along.
- On a machine with one CPU, set `CPU_LIMIT=1`. Docker refuses to start the container when the limit is higher than the
  number of CPUs. On a Mac, that is the number of CPUs of the Colima machine.

The container may use 2048 processes and threads (`PIDS_LIMIT`), 4 GiB of memory (`MEM_LIMIT`) and 2 CPUs. Raise the
limits in `.env` if you run many sessions at once, and run `docker compose up -d` after a later change. Whether the defaults are enough for heavy use is not tested.

## 4. Decide how LifeOS gets placed

LifeOS has its own install terms: there is no warranty, and securing the machine is your responsibility. Read them in
the [LifeOS project](https://github.com/danielmiessler/LifeOS) first.

- If you accept them, set `LIFEOS_ACCEPT_RESPONSIBILITY=yes` in `.env`. The first start then runs the LifeOS installer
  as the agent user, for the version this repository pins. The installer and the release must match a pinned checksum,
  or the install stops. On a Mac this was run on Apple Silicon only, with LifeOS 10.0.215.1; the current release is not
  tested there.
- If you leave it empty, the container does not install LifeOS. Step 8, the `lifeos` command, the
  dashboard, the statusline feature and lifeos-imap then do not work. You can still set it to `yes` later and run `docker compose up -d`, or run the LifeOS
  installer yourself over ssh (not tested in this container).

The setting also decides about updates. With `yes`, an older LifeOS on the volume is
[updated at a start](docs/MAINTENANCE.md#updating-lifeos). Without it, the container never touches an install on the
volume.

## 5. Start the container

```sh
docker compose up -d
docker logs lifeos-agent
```

Repeat the second command until you see `[ls.io-init] done.` The ssh port answers before that, so wait for this line
before you log in. The first start takes longer than the next ones, because it downloads Claude Code, bun and the base
packages. A line with `ERROR` or `WARNING` tells you what went wrong.

Some lines look wrong but are normal:

- `claude-code none does not start (missing or cut off), installing`, at the first start and after every recreate
- `sshd is listening on port 2222`, from the image's own ssh server; yours listens on port 22 inside the container
- `generating new host keys`, also from the image; the host key that ssh asked you to trust stays the same
- a box that says `/custom-cont-init.d` is not owned by root; you see it when your own user owns the repository folder

The log keeps every earlier start of this container. After a restart you therefore see an old `done.` line. To see only
the new part, use `docker logs --since=2m lifeos-agent` with a duration that reaches back to the moment you started.
Docker keeps at most three log files of 10 MB. `docker ps` shows `healthy` once the ssh server answers.

## 6. Log in over ssh

```sh
ssh -p 2222 agent@127.0.0.1
```

The first time, ssh asks you to trust the container's host key. The key is kept on the volume, so it stays the same when
the container is recreated.

If ssh answers `Permission denied (publickey)`, it usually did not offer the key you put in `authorized_keys`. Check the user
name too. If it reports too many authentication failures, your ssh agent offered more than three keys and the right one came too late. In both cases,
name your private key file yourself:

```sh
ssh -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 -p 2222 agent@127.0.0.1
```

## 7. Log in to Claude Code

Inside the container:

```sh
claude auth login
claude auth status
```

Follow what the first command prints. The login is kept on the volume. On a Mac, your Mac's own Claude login does not
carry over: it is in the macOS Keychain, which the container cannot reach.

## 8. The LifeOS first run

```sh
claude          # then type /LifeOS setup
```

LifeOS asks three questions. After this first run, the `lifeos` command starts a LifeOS session.

Do this before you use `lifeos`. The start log says "LifeOS placed" when only the installer's part is done, and `lifeos`
then answers that the first run has not been done. The first run was done on an Intel Mac. On Linux and on Apple Silicon it is not
tested.

## 9. Check your setup

This step is optional. The boot test starts a throwaway copy of the container on an empty volume, checks it and removes
it. The copy has its own name, key, port and volume, so your own container is left alone.

```sh
bash scripts/boot-test.sh --assert scripts-exit0 --assert sshd-listen --assert sshd-nopass \
  --assert bun --assert bun-arch --assert cc-arch --assert symlinks --assert no-extras --assert sudo-default
```

Add `--twice` to start the copy a second time and check that its state is the same. The logs stay in
`.harness/evidence`. More checks, such as those for the hardening and for updates, are in
[docs/TESTED.md](docs/TESTED.md#run-the-checks-yourself).

## Next

- [Make a backup](docs/MAINTENANCE.md#back-up-and-restore) now that everything works.
- Read [what survives a recreate](docs/MAINTENANCE.md#what-stays-and-what-goes) before you put files in the container.
- Turn on [optional features](docs/FEATURES.md), such as a multiplexer or the dashboard.
- Add mail or Commonbook with the [add-ons guide](docs/ADD-ONS.md).
- Read [what is not safe](docs/WHAT-IS-NOT-SAFE.md).

## Moved

These sections used to be on this page:

- <a id="9-optional-features"></a>Optional features: [docs/FEATURES.md](docs/FEATURES.md)
- <a id="10-check-your-setup"></a>Check your setup: [step 9](#9-check-your-setup)
- <a id="what-stays-and-what-goes"></a>What stays and what goes: [docs/MAINTENANCE.md](docs/MAINTENANCE.md#what-stays-and-what-goes)
- <a id="updating-lifeos"></a>Updating LifeOS: [docs/MAINTENANCE.md](docs/MAINTENANCE.md#updating-lifeos)
- <a id="the-extra-volume-next-to-lifeos-container_config"></a>The extra volume: [docs/MAINTENANCE.md](docs/MAINTENANCE.md#the-extra-volume)
- <a id="back-up-and-restore"></a>Back up and restore: [docs/MAINTENANCE.md](docs/MAINTENANCE.md#back-up-and-restore)
