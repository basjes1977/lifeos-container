# Maintenance

How to back up, restore and update a container that works. Run the commands in the repository folder unless the text says
otherwise.

## What stays and what goes

Recreating the container replaces everything that is not on the volume. These are on the volume and stay:

- `~/.claude`: your Claude login and the LifeOS program files
- `~/.claude.json`
- `~/.config/LIFEOS`: your LifeOS data
- the ssh host keys, and a cache of downloaded programs

Everything else in the agent's home is gone after a recreate, for example `~/notes.txt` or a shell profile. Keep what
matters in `~/.claude`.

This also works the other way round: a hook, skill or setting the agent changed on the volume comes back after a
recreate. See [what is not safe](WHAT-IS-NOT-SAFE.md#state-on-the-volume-survives-a-recreate).

A recreate downloads Claude Code and the Alpine packages again, so it needs the network.

## Back up and restore

The backup file holds the whole volume, unencrypted: your Claude login, your LifeOS data and the ssh host keys. Keep it
as private as a password. Do not put it in a folder that a cloud service or a backup tool copies, unless you accept that
copy or encrypt the file first (encrypting is not tested).

**Warning for Colima: `colima delete --data` deletes the volume for good**, with your login, LifeOS and everything LifeOS
knows about you. Make a backup first. Without `--data`, `colima delete` keeps the data for the next start. Both are from
Colima's documentation and not tested.

### Back up

```sh
docker compose stop
rm -f lifeos-config-backup.tgz
(umask 077 && docker run --rm -v lifeos-container_config:/config:ro \
  alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf \
  tar czf - -C /config . > lifeos-config-backup.tgz)
docker compose start
```

The file is yours and only you can read it. Git ignores it, but move it out of the repository folder anyway.

### Restore

**This deletes the current volume first.**

```sh
docker compose down -v
docker compose create
docker run --rm -i -v lifeos-container_config:/config \
  alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf \
  tar xzf - -C /config < lifeos-config-backup.tgz
docker compose up -d
```

Wait for `[ls.io-init] done.` in the log before you log in, as at the first start. You get back what was on the volume,
see [what stays](#what-stays-and-what-goes).

### About these commands

- `lifeos-container_config` is the name Docker Compose gives the volume. If you set `COMPOSE_PROJECT_NAME`, for example for
  a second copy, it is `<that name>_config`. Check it with `docker volume ls`: with a wrong name, Docker makes an empty
  volume and you get an empty backup.
- `/config` is only where the helper container mounts the volume. In the LifeOS container it is `/data`.
- With several Colima profiles, use the same Docker context as the container. Otherwise you back up or delete another
  profile's volume. See the [Mac guide](MAC.md#several-colima-profiles).
- The helper image is pinned by digest because it runs as root with your volume mounted.
- Under Docker Desktop these commands are not tested.

## Updating LifeOS

LifeOS and Claude Code follow the versions this repository pins. To update:

```sh
git pull
docker compose up -d
```

If your `.env` has a version filled in at `CLAUDE_CODE_VERSION=` or `LIFEOS_VERSION=`, empty both first. Copies of
`.env.example` made before pull request 17 (December 2026) have one. With an old version filled in,
`docker compose up -d` leaves the container as it is, and after a recreate the new LifeOS is refused. This was measured with both filled in; an
old `CLAUDE_CODE_VERSION` alone is not tested.

The container updates LifeOS only when all of these are true:

- the LifeOS on the volume is older than the pin
- its first run is not half finished
- `LIFEOS_ACCEPT_RESPONSIBILITY` is `yes`

If the start log says "its first run has not finished", finish `/LifeOS setup` and restart the container. Whether
`/LifeOS setup` always reaches that point in this container is not tested. If you have not started the first run at all,
only the LifeOS skill is replaced, and the steps below do not apply.

### What happens during the update

1. The container backs up the whole of `~/.claude` to `/data/lifeos-update/backup/` and keeps the two newest backups.
   This needs as much free space on the volume as `~/.claude` takes, plus 2 GB. Without it, the update does not start.
2. LifeOS's own installer and update chain run as the agent user.
3. The container checks the new version. If a step fails, it puts the backup back and starts on the old version.

With an 8 GB `~/.claude` this took about nine minutes. Until it is done, `lifeos` answers that an update is running. The
result is in `/data/lifeos-update/status.json` (`updated`, `rolled_back` or `failed`), and the logs are in
`/data/lifeos-update/log/`.

The update was measured for one step, 10.0.215.1 to 10.0.311.1, on Linux amd64. On arm64 and on a Mac it is not tested.

### What the update changes

Your LifeOS data (the `USER` tree with your identity, preferences, memory and notes) and your Claude login stay as they
are, apart from files that LifeOS generates itself. LifeOS replaces its own program files, and rewrites the hooks and
permission rules it ships in `~/.claude/settings.json`.

The container changes one setting itself. If `statusLine` names LifeOS's own script, it is pointed at
`~/.claude/statusline-wrapper.sh`, which runs that same script. Without this the update stops, because LifeOS wants
systemd to refresh the statusline. Turn on the [`statusline` feature](FEATURES.md#statusline) if you want that refresher.

### Put the backup back by hand

Log in over ssh as the agent user, with no session open. **The first command empties `~/.claude`.**

```sh
find ~/.claude/ -mindepth 1 -delete
tar -C ~/.claude/ --strip-components=1 -xzpf /data/lifeos-update/backup/claude-home-<version>-<time>.tar.gz
```

### Move to a new release yourself

A weekly workflow in this repository fails when LifeOS has a newer release than the pin. It changes nothing. If you do
not want to wait for the maintainer, run this in your own checkout:

```sh
bash scripts/update-pin.sh
```

It checks the release against the LifeOS project's own digest record and writes the new pin. Read the new installer, set
the default of `LIFEOS_VERSION` in `docker-compose.yml` to the same version, and run `docker compose up -d`.

### Use another version of Claude Code

A `CLAUDE_CODE_VERSION` other than the one in `init/.claude-code/package-lock.json` is refused at the start. A changed
setting recreates the container, so there is no earlier copy to fall back on, and `claude` is missing until you empty
the setting again (read in the script, not tested). With `CLAUDE_CODE_ALLOW_UNLOCKED=yes` it is installed anyway,
without the checksums in the lock file. Leave that setting empty unless you mean it.

## The extra volume

`docker volume ls` shows a second volume with a long random name. The base image declares a volume for `/config`, which
this repository does not use, so Docker creates one. It holds only files of the image and none of yours, according to
the comment in `docker-compose.yml` (we did not look inside it on a Mac: not tested).

`docker compose down` leaves it, and a recreate can leave an old one behind that nothing uses any more. Do not clean up
with `docker compose down -v`: it **also removes `lifeos-container_config` with your login and LifeOS**, and in our test
it did not remove such an old one. You can leave an old one where it is. Anonymous volumes of other
projects look the same in `docker volume ls`, so run `docker volume rm <name>` only when you are sure the volume came from
this container.
