# Security

This repository starts a container that gives an AI agent a shell. Treat a flaw here as serious.

It is a community add-on, not part of LifeOS. A flaw in LifeOS itself belongs with the LifeOS project, under its
own security policy.

## Reporting a vulnerability

Please report it privately through GitHub: **Security → Report a vulnerability** on this repository
(https://github.com/basjes1977/lifeos-container/security/advisories/new). Do not open a public issue for it.

Include what you did, what happened, your host (Linux or Mac, and the Docker setup you used), and the commit of this
repository you ran. You will get an answer within a week.

## What counts

- A compose file that publishes the SSH port on anything but `127.0.0.1`, keeps a Linux capability that is not in
  its `cap_add` list or adds one without a stated reason, turns no-new-privileges off by default, uses host
  networking, or mounts a host `~/.ssh` directory or a private key into the container.
- An SSH server that accepts a password login, a root login, or a port forward other than the local tunnel to the
  dashboard (`127.0.0.1:31337`) with the shipped configuration.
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

- **A container does not stop an agent from sending out what it can read.** Anthropic's guide to development
  containers says that dev containers do not prevent a malicious project from exfiltrating anything accessible
  inside the container, including the Claude Code credentials, when permission prompts are skipped. It advises
  against mounting host secrets such as `~/.ssh` or cloud credential files, and prefers repository-scoped or
  short-lived tokens. This setup follows that advice and gives you no reason to ignore it: whatever you put inside
  the container, the agent can use and send.
- **Content the agent reads is untrusted input.** A web page, a mail or a file can contain instructions. The
  container does not make the agent obey them less.
- **The network.** The container has outbound access. Nothing here filters it. What we measured about closing it
  (an `internal` network with a proxy, and the DNS pitfall), on Linux only, is in
  [docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md#outgoing-traffic-is-not-filtered).
- **The machine under the container.** A container shares a kernel with its host, and on a Mac the Docker setup runs
  in a virtual machine. A flaw in either is outside this repository. Whoever can use the Docker daemon on the host
  controls the container.
- **Whoever holds the SSH key.** Access is key-only, and anyone with an authorized key has the agent's shell.
- **Sudo, when you turn it on.** The setup ships with it off. With it on, a root process in the container is one
  step closer to the host, and the no-new-privileges setting it needs turned off stops guarding every other setuid
  program in the container too.
- **Binding to loopback on a Mac.** On Linux the SSH port is published on `127.0.0.1` only. On the test Mac the
  published port could not be reached from the LAN, under Colima and under Docker Desktop. On Apple Silicon that
  check was not part of the tester's run (**not tested**).

More, with the reasoning, in [docs/WHAT-IS-NOT-SAFE.md](docs/WHAT-IS-NOT-SAFE.md).

## Supported versions

The latest commit on `main`. The LifeOS release it is tested against is listed in the README.
