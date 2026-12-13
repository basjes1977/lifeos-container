# Install

This guide takes you from nothing to LifeOS in a container. On a Mac, do the [Mac guide](docs/MAC.md) first: it
installs and starts Colima, and then sends you back here.

**How to read this guide.** The steps were run on an Intel Mac with Colima and with Docker Desktop. A command with
no label was run there, or comes straight from the files in this repository. A command marked **not tested** was
not run by the maintainers: check it before you rely on it. On Linux amd64 the boot test was run (start, ssh,
second start, optional features); the manual steps of this guide were not walked through there.

## 1. What you need

- Docker with the Compose plugin: `docker compose version` must work. On Linux, that is Docker Engine with the
  Compose plugin (the boot test ran on Docker Engine 29.10.1 with Compose v5.8.1). On a Mac, see the [Mac guide](docs/MAC.md).
- An ssh client and an ssh key pair. Only the public key goes into the container.
- A Claude account to log in to Claude Code inside the container.
- About 4 GiB of memory for the container's machine. Claude Code asks for 4 GB or more.

## 2. Get the repository

```sh
git clone https://github.com/basjes1977/lifeos-container.git   # not tested: the repository is not public yet
cd lifeos-container
```

On a Mac, keep the folder under your home directory. Colima shares only your home directory with its virtual
machine, and a bind mount from anywhere else arrives in the container as an empty directory.

## 3. Settings and your public key

```sh
cp .env.example .env
```

Open `.env` and read it. Nothing in it is a secret, and nothing secret belongs in it. The defaults work as they are:
user `agent`, ssh port `2222` on `127.0.0.1`, container `lifeos-agent`, and no optional features.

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
  runs the official LifeOS installer as the agent user, for the version in `LIFEOS_VERSION`. The installer checks
  the release it downloads against the project's published sha256 digest. This was tested with LifeOS 10.0.215.1.
- **If you leave it empty**, the container places nothing. You can run the LifeOS installer yourself over ssh later,
  following the LifeOS instructions (**not tested** in this container).

Either way, the container never touches a LifeOS install that is already on the volume.

## 5. Start the container

```sh
docker compose up -d
docker logs lifeos-agent
```

ssh answers before the start-up scripts are done. Run `docker logs lifeos-agent` again until you see the line
`[ls.io-init] done.` The first start downloads Claude Code, bun and the base packages, so it takes longer than the
next ones. A line with `ERROR` or `WARNING` tells you what went wrong.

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
asks three questions (tested on the Mac with Colima).

```sh
claude          # then type /LifeOS setup
```

After that first run, the `lifeos` command on the PATH starts a LifeOS session (tested on the Mac with Colima). Until LifeOS
is installed, `lifeos` says so and points back to this guide.

## 9. Optional features

All features are off. `.env.example` lists them in `AGENT_FEATURES`: `mux`, `dashboard`, `statusline`, `git` and
`sudo`. `mux`, `dashboard`, `statusline` and `git` were started and checked on Linux amd64 and on the Mac with
Colima; `sudo` turned on is **not tested**. Turning on `sudo` weakens the container; the start log prints a warning
when it is on. Read [docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md) first. `sudo` also needs
`NO_NEW_PRIVILEGES=false` in `.env`: with the default `true`, no program can gain privileges through setuid, so sudo
refuses to run and the start log says so (**not tested**).

The dashboard listens on `127.0.0.1:31337` inside the container and is not published. The [Mac guide](docs/MAC.md#the-dashboard)
shows the ssh tunnel to reach it; it works the same on Linux.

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
what must be closed from outside) are **not tested** yet:

```sh
# not tested
bash scripts/boot-test.sh --assert caps --assert no-new-privs --assert health
bash scripts/boot-test.sh --features all --stub-lifeos --assert limits --assert sshd-restrict --assert net-closed
```

## Back up and restore

The commands are in the [Mac guide](docs/MAC.md#back-up-and-restore). They were tested on the Mac with Colima and
on Linux amd64. Under Docker Desktop they are **not tested**.
