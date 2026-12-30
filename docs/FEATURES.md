# Optional features

Every feature is off until you name it. Fill in the `AGENT_FEATURES=` line in `.env`, with commas between the names:

```sh
AGENT_FEATURES=mux,dashboard
```

Then run `docker compose up -d` in the repository folder. That recreates the container and ends every running session.

| Feature | What it adds |
|---|---|
| [`mux`](#mux) | herdr, a terminal multiplexer |
| [`rex`](#rex) | a Rex server, so you can open sessions from the Rex app |
| [`dashboard`](#the-dashboard) | the LifeOS dashboard, reached through an ssh tunnel |
| [`statusline`](#statusline) | a refresher for the LifeOS statusline |
| [`git`](#git) | git's `safe.directory` setting for the paths you name |
| [`sudo`](#sudo) | sudo without a password for the agent; weakens the container |
| [`commonbook`](#commonbook) | the packages the Commonbook client needs |

Where each feature was tested is in [TESTED.md](TESTED.md#optional-features).

## mux

`mux` installs herdr, a terminal multiplexer, and runs one server as the agent user. Log in over ssh and run `herdr` to
open it.

## Rex

The `rex` feature runs a [Rex](https://www.superlogical.com/rex) server in the container, so you can open its sessions
from the Rex app.

1. Add `rex` to `AGENT_FEATURES` and run `docker compose up -d`.
2. In Rex for Mac, choose Add Remote Host and enter `ssh://agent@127.0.0.1:2222`. Use your own port if you changed
   `SSH_PORT`.

From a shell, `rex -S ssh://agent@127.0.0.1:2222 ls` lists the sessions (not tested in this form).

Rex for Mac has opened a container with this feature. Connecting with a real Rex client app on an iPhone or iPad is not
tested. According to the Rex docs, that app has its own key under Settings > Remote Hosts > SSH Key. Add its public key
to `authorized_keys`, and give the device a route to the ssh port, which is published on `127.0.0.1` only.

The feature itself was run on Linux amd64 only. It is not tested on arm64, which includes Apple Silicon, or in a
container on a Mac.

Know before you turn it on:

- Rex is closed-source software from Superlogical with its own terms. This repository's MIT licence does not cover it.
- It opens no port, but it widens sshd: `PermitOpen` becomes `any`, so a login can forward to every address the container
  reaches. See [what is not safe](WHAT-IS-NOT-SAFE.md#the-rex-feature-widens-what-an-ssh-login-may-forward).
- Rex sessions end when the container is recreated. Your Claude conversations are kept.
- The package adds a locked system account `rex` and a file in `/etc/ssh/ssh_config.d`. Its version and checksum are
  pinned in `init/66-rex.sh`.
- When the server restarts, there is a gap of 5 seconds. A `rex` command in that gap fails, because ssh logins carry
  `REX_AUTOSTART=0` to prevent a second server.

## Switching between herdr and Rex

`mux` and `rex` can be on together. Each has its own sessions, so a running session cannot move from one to the other.
Your Claude conversation can, because it is stored on the volume.

1. In the current session, type `/exit`. Claude prints a line that ends in `--resume <id>`. Copy the id.
2. Open a terminal in the other one: a new session in Rex, or log in over ssh and run `herdr`.
3. Go to the same folder as before and run `lifeos --resume <id>`.

Close the first session before you resume, so that two sessions do not write to one conversation. Use `lifeos` and not
the `claude` command that Claude prints, because plain `claude` can start without the LifeOS system prompt. Without the
id, `lifeos --resume` shows a list to choose from, according to its help text.

To stop using one of them, take its name out of `AGENT_FEATURES` and run `docker compose up -d`.

## The dashboard

The dashboard is part of LifeOS, so finish the [first run](../INSTALL.md#8-the-lifeos-first-run) first. Without it, the start
log says `pulse.ts not found` and the feature is skipped. The start-up scripts look for it only when the container starts.
If you turned the feature on before the first run, run `docker compose restart` afterwards (not tested).

The dashboard listens on `127.0.0.1:31337` inside the container. Its port is not published. You reach it through an ssh
tunnel, from Linux and from a Mac. Use your own ssh port if you changed `SSH_PORT`:

```sh
# not tested as typed
ssh -p 2222 -L 31337:127.0.0.1:31337 agent@127.0.0.1
```

Then open `http://127.0.0.1:31337` in your browser (not tested with this container). If LifeOS also runs on your own machine, its dashboard may already
use that port. Choose another local port, such as `-L 31338:127.0.0.1:31337`, and open that one.

To open the tunnel with one short command, put this block in `~/.ssh/config` on the machine with the browser:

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

Now `ssh lifeos-pulse` opens the tunnel. It prints nothing while it runs; stop it with Ctrl-C. It ends with an error
when the local port is taken. `SessionType` needs OpenSSH 8.7 or newer on your machine.

Keep this block separate from the one you log in with. Otherwise every login tries to open the tunnel, and the second one
fails because the local port is taken.

If the container runs on another machine, you first need a route to its ssh port, which is published on that machine's
`127.0.0.1` only.

Starting work from the dashboard opens a new tab in Rex, so it needs the `rex` feature too. LifeOS runs that tab through
`/bin/zsh`, which the base packages install. Without zsh, Rex refuses the tab with `fork/exec /bin/zsh: no such file or
directory`. The start itself is not tested with this container.

## Statusline

LifeOS wants systemd to refresh its statusline, and the container has no systemd. This feature installs a wrapper and
runs the refresher once a minute. Like the dashboard, it is skipped until the LifeOS first run is done.

Point `statusLine` in `~/.claude/settings.json` at `$HOME/.claude/statusline-wrapper.sh`. The start log prints the exact
line.

## git

Git refuses to work in a folder that another user owns. This feature marks the folders you list in
`GIT_SAFE_DIRECTORIES` in `.env` as safe. Use absolute paths with commas between them. Wildcards and `/` are ignored.

## sudo

`sudo` gives the agent user root inside the container without a password. Read
[what that means](WHAT-IS-NOT-SAFE.md#passwordless-sudo) first. It needs two settings in `.env`:

```sh
AGENT_FEATURES=sudo
NO_NEW_PRIVILEGES=false
```

With `NO_NEW_PRIVILEGES=true`, the default, sudo is refused and the start log says so. If you had sudo on in an older
version of this repository, add this setting after the update.

## Commonbook

`commonbook` installs `jq` and `python3`, which the Commonbook client needs, so the agent needs no sudo for them. The
client itself is a separate step: see the [add-ons guide](ADD-ONS.md#commonbook).

## Your own additions

Two places take what is yours. Git ignores both, so `git pull` keeps working.

- `init.local/` is for your own start-up scripts. A file named like `70-something.sh` runs as root at every start, after
  the scripts of this repository and in name order. One that fails is named in the start log, and the next one still
  runs.
- `docker-compose.override.yml` is for extra mounts, an extra port or an existing volume. Docker Compose reads it by
  itself.

Your scripts can use the helpers of this repository with `. /custom-cont-init.d/.lib.sh`, for example `run_as_agent` and
`start_loop`. You cannot mount a single script into `init/` from an override: that folder is read-only, so Docker cannot
create the mount point.

This repository does not check what you put there. See
[what is not safe](WHAT-IS-NOT-SAFE.md#your-own-scripts-and-override-are-yours).
