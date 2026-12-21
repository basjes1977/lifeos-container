# Security

This repository starts a container that gives an AI agent a shell. Treat a flaw here as serious.

It is a community add-on, not part of LifeOS. A flaw in LifeOS itself belongs with the LifeOS project, under its own
security policy.

## Reporting a vulnerability

Please report it privately through GitHub: Security → Report a vulnerability on this repository
(https://github.com/basjes1977/lifeos-container/security/advisories/new). Do not open a public issue for it.

Include what you did, what happened, your host (Linux or Mac, and the Docker setup you used), and the commit of this
repository you ran. You will get an answer within a week.

## What counts

With the settings this repository ships:

- A compose file that publishes the ssh port on anything but `127.0.0.1`, keeps a Linux capability that is not in its
  `cap_add` list or adds one without a stated reason, turns no-new-privileges off, uses host networking, or mounts a
  host `~/.ssh` directory or a private key into the container.
- An ssh server that accepts a password login, a root login, or a forward other than the local tunnel to the dashboard
  (`127.0.0.1:31337`). The `rex` feature [allows more local forwards](docs/FEATURES.md#rex) on purpose; a remote forward
  still counts.
- A start-up script that reads a private key to build `authorized_keys`.
- A secret value (a token, a password, a key) that ends up in a script, the compose file, a shell profile, a log, an
  error message or a process argument. Paths to credential files are fine; values are not.
- A start-up script that builds a shell command from variables and hands it to `su -c`, or that hides the error of a
  failed install.
- A downloaded binary that is installed without the version pin or checksum check the scripts claim to do.
- A feature that starts, or sudo that is on, with an empty feature list, or a dashboard that is published outside the
  container.
- A file in this repository that carries private names, addresses or secrets from someone's network.

## What the setup does not protect against

These are known limits and not vulnerabilities. Each link says what you can do about it.

- An agent that sends out what it can read, including your Claude login. Outgoing traffic is
  [not filtered](docs/WHAT-IS-NOT-SAFE.md#outgoing-traffic-is-not-filtered).
- Instructions hidden in a web page, a mail or a file. The container does not make the agent obey them less.
- An agent that uses the [keys and tokens](docs/WHAT-IS-NOT-SAFE.md#keys-to-other-machines) you give it. Do not mount host
  secrets such as `~/.ssh` or cloud credential files.
- An agent that calls services on
  [your Mac's own `127.0.0.1`](docs/WHAT-IS-NOT-SAFE.md#on-a-mac-the-container-reaches-the-macs-loopback-services).
- Changes the agent made [on the volume](docs/WHAT-IS-NOT-SAFE.md#state-on-the-volume-survives-a-recreate). A recreate
  does not undo them.
- Folders of your machine that you [mount writable](docs/WHAT-IS-NOT-SAFE.md#a-writable-host-mount-is-a-path-to-the-host).
- Whoever gets [the backup file](docs/WHAT-IS-NOT-SAFE.md#the-backup-holds-secrets). It is not encrypted.
- What [sudo](docs/WHAT-IS-NOT-SAFE.md#passwordless-sudo) makes possible when you turn it on.
- An old Docker Engine that [exposes the ssh port](docs/WHAT-IS-NOT-SAFE.md#loopback-publishing-depends-on-the-docker-engine).
- Whoever holds an authorized ssh key. They have the agent's shell.
- Flaws in the kernel or the virtual machine under the container. Whoever can use the Docker daemon on the host controls
  the container.

## Supported versions

The latest commit on `main`. The LifeOS release it is tested against is listed in the
[README](README.md#compatibility).
