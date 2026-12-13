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
when you do. If you turn it on, you accept the weaker boundary.

## A base image that can change under you

The setup this came from pulled its base image as `latest`. Every recreate could bring a different image, and
nobody had chosen it.

This repository pins the image to a version. A version tag is better than `latest`, but the publisher can still move a
tag. A digest cannot be moved. This repository pins the image by digest; keep it that way, and change the pin on purpose, after a test in a copy of the
container.

## Downloads that are not checked

Two downloads at start-up have no checksum of ours. Claude Code is installed from the npm registry as root, at a
fixed version, and npm runs the package's install scripts. The LifeOS bootstrap script is fetched over https and run
as the agent user; that script then checks the release it downloads against the project's published digest
(measured with LifeOS 10.0.215.1). bun and the multiplexer are checked against a sha256 pinned in this repository.
Whoever controls the npm package or the bootstrap host controls what runs in your container. Whether
`LIFEOS_VERSION` makes the bootstrap install exactly that version when a newer one exists is not tested.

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
add, and when you cannot find the reason, test without it. This repository starts with none.
