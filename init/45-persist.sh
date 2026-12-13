#!/bin/bash
# 45-persist.sh - keep the login and LifeOS data on the volume (/data/claude-home); write the `lifeos` launcher.
# The agent's home is container-layer storage and is empty after a recreate; these three links are made again at
# every start and point into the volume:
#   ~/.claude         Claude Code settings and login, and the LifeOS program files
#   ~/.claude.json    Claude Code onboarding state
#   ~/.config/LIFEOS  the LifeOS USER tree (identity, goals, memory)
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

AGENT_GID=$(id -g "$AGENT_USER") || die "user $AGENT_USER does not exist yet (10-user.sh must run first)"
VOL=$LC_DATA/claude-home

# Root does two things here: create $VOL (its parent, the volume top, is root's) and give the tree to the agent
# (it may hold other owners after a restore or a changed AGENT_UID). chown -hR changes links
# themselves and never traverses one (coreutils: -P is the default with -R, -h acts on the link itself). The
# root-only directories next to it (ssh_host_keys, bin) are mode 700, so the agent cannot hardlink their files in.
[ -L "$VOL" ] && die "$VOL is a link; refusing to touch it as root"
mkdir -p "$VOL" || die "could not create $VOL"
[ -d "$VOL" ] || die "$VOL is not a directory"
# The walk runs only when the top has another owner (a new volume, a restore, a changed AGENT_UID): on a normal
# restart root does not walk the agent's tree at all. stat without -L reads $VOL itself, which is not a link (above).
vol_owner=$(stat -c %u:%g "$VOL") || die "could not read the owner of $VOL"
# shellcheck disable=SC2153 # AGENT_UID is set by the sourced .lib.sh, which shellcheck does not follow
if [ "$vol_owner" != "$AGENT_UID:$AGENT_GID" ]; then
  log "$VOL belongs to $vol_owner, not $AGENT_UID:$AGENT_GID: giving the whole tree to $AGENT_USER"
  chown -hR "$AGENT_UID:$AGENT_GID" "$VOL" || die "could not give $VOL to $AGENT_USER"
fi

# Everything else is the agent user's own files, so the agent user does it (run_as_agent). A real directory or file
# left in the home (from before the link existed) is merged into the volume, never dropped.
# shellcheck disable=SC2016 # single quotes on purpose: this text is a script for bash -c, and its variables expand there
run_as_agent bash -c '
vol=$1 home=$2 j=$1/.claude.json
mkdir -p "$vol/lifeos-user" "$home/.config" || exit 1
if [ -d "$home/.claude" ] && [ ! -L "$home/.claude" ]; then
  cp -Rn "$home/.claude/." "$vol/" && rm -rf "$home/.claude"
fi
[ -L "$home/.claude" ] || ln -s "$vol" "$home/.claude"
if [ -d "$home/.config/LIFEOS" ] && [ ! -L "$home/.config/LIFEOS" ]; then
  cp -Rn "$home/.config/LIFEOS/." "$vol/lifeos-user/" && rm -rf "$home/.config/LIFEOS"
fi
[ -L "$home/.config/LIFEOS" ] || ln -s "$vol/lifeos-user" "$home/.config/LIFEOS"
if [ -f "$home/.claude.json" ] && [ ! -L "$home/.claude.json" ]; then
  [ -s "$j" ] || cp -p "$home/.claude.json" "$j"
  rm -f "$home/.claude.json"
fi
[ -s "$j" ] || { printf "{}\n" >"$j" && chmod 600 "$j"; }
[ -L "$home/.claude.json" ] || ln -s "$j" "$home/.claude.json"
[ -L "$home/.claude" ] && [ -L "$home/.config/LIFEOS" ] && [ -L "$home/.claude.json" ]
' bash "$VOL" "$AGENT_HOME" || die "$AGENT_USER could not make the state links in $AGENT_HOME (output above)"

# `lifeos` as a file on PATH: it works in every shell, with or without LifeOS, and does not depend on the feature list.
cat >/usr/local/bin/lifeos <<'LAUNCHER'
#!/bin/sh
# lifeos launcher, written by lifeos-container (45-persist.sh) at every start
tool="$HOME/.claude/LIFEOS/TOOLS/lifeos.ts"
if [ ! -f "$tool" ]; then
  echo "lifeos: $tool does not exist yet, so the LifeOS first run has not been done (or LifeOS was not placed)." >&2
  echo "lifeos: if the start log says 'LifeOS ... placed', run claude and type /LifeOS setup (INSTALL.md, step 8)." >&2
  echo "lifeos: if it says 'LifeOS not placed', see INSTALL.md, step 4." >&2
  exit 1
fi
exec /usr/local/bin/bun "$tool" "$@"
LAUNCHER
chmod 755 /usr/local/bin/lifeos
log "state links and launcher ready"
