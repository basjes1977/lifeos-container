#!/bin/bash
# 10-user.sh - create the agent user, its shell profile and its SSH login keys.
# Runs first: every later script chowns to, or starts a process as, this user.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

check_features

# The named volume's top belongs to root, so the agent can create nothing there; the agent gets claude-home below it
# (45-persist.sh). A volume that used to be mounted at /config has its top owned by the image's service user.
{ [ -d "$LC_DATA" ] && [ ! -L "$LC_DATA" ]; } || die "$LC_DATA is missing: mount the named volume there (docker-compose.yml)"
{ chown -h root:root "$LC_DATA" && chmod 755 "$LC_DATA"; } || die "could not give $LC_DATA to root"

if getent passwd "$AGENT_USER" >/dev/null; then
  existing_uid=$(id -u "$AGENT_USER")
  # shellcheck disable=SC2153 # AGENT_UID is set by the sourced .lib.sh, which shellcheck does not follow
  [ "$existing_uid" = "$AGENT_UID" ] || die "user $AGENT_USER exists with uid $existing_uid, but AGENT_UID is $AGENT_UID"
else
  getent passwd "$AGENT_UID" >/dev/null && die "uid $AGENT_UID already belongs to another account"
  useradd -u "$AGENT_UID" -m -s /bin/bash "$AGENT_USER" || die "useradd $AGENT_USER failed"
fi
# A locked account ("!") refuses key logins. "*" means: no password, keys still work.
usermod -p '*' "$AGENT_USER" || die "could not unlock $AGENT_USER for key login"
AGENT_GID=$(id -g "$AGENT_USER")
# The home itself sits in root's /home, so the agent cannot swap it for a link; refuse one all the same.
{ [ -d "$AGENT_HOME" ] && [ ! -L "$AGENT_HOME" ]; } || die "$AGENT_HOME is not a directory (or is a link)"
chown -h "$AGENT_UID:$AGENT_GID" "$AGENT_HOME"
chmod 750 "$AGENT_HOME"

# Shell profile. Login shells read ~/.bash_profile, non-interactive ssh commands read ~/.bashrc, and neither
# gets the container's environment, so both go through one file that is rewritten at every start.
{
  printf '%s\n' '# written by lifeos-container (10-user.sh) at every start'
  # shellcheck disable=SC2016 # literal on purpose: $PATH must expand when the profile is read, not now
  printf '%s\n' 'export PATH=/usr/local/bin:$PATH'
  printf 'export DISABLE_AUTOUPDATER=%q\n' "$(env_get DISABLE_AUTOUPDATER)"
} >/etc/profile.d/lifeos-container.sh
chmod 644 /etc/profile.d/lifeos-container.sh
# The two files in the home are written by the agent user itself (run_as_agent), never by root.
# shellcheck disable=SC2016
rc_line='[ -r /etc/profile.d/lifeos-container.sh ] && . /etc/profile.d/lifeos-container.sh'
# shellcheck disable=SC2016 # single quotes on purpose: $1 and $2 expand in the agent's shell, not here
run_as_agent sh -c 'grep -qxF "$2" "$1" 2>/dev/null || printf "%s\n" "$2" >>"$1"' sh "$AGENT_HOME/.bashrc" "$rc_line" \
  || warn "could not add the profile line to $AGENT_HOME/.bashrc as $AGENT_USER; ssh commands will lack the container's PATH"
# shellcheck disable=SC2016 # single quotes on purpose: $1 expands in the agent's shell, and ~ when the profile is read
run_as_agent sh -c '[ -e "$1" ] || [ -L "$1" ] || printf "%s\n" "[ -r ~/.bashrc ] && . ~/.bashrc" >"$1"' sh "$AGENT_HOME/.bash_profile" \
  || warn "could not write $AGENT_HOME/.bash_profile as $AGENT_USER"

# SSH login keys: built from the public key file the compose file mounts, nothing else.
KEYSRC=/run/lifeos-container/authorized_keys
if [ -d "$KEYSRC" ]; then
  die "$KEYSRC is a directory: the key file did not exist on the host when the container was created. Create it, then recreate the container."
fi
[ -r "$KEYSRC" ] || die "$KEYSRC is missing: mount a file with your public key(s), see .env.example (AUTHORIZED_KEYS_FILE)"
if grep -q 'PRIVATE KEY' "$KEYSRC"; then
  die "$KEYSRC contains a private key. Mount a public key file (.pub) only, and remove the private key from it."
fi
tmp=$(mktemp)
grep -v '^[[:space:]]*\(#\|$\)' "$KEYSRC" >"$tmp"
[ -s "$tmp" ] || { rm -f "$tmp"; die "$KEYSRC holds no public keys"; }
if ! ssh-keygen -l -f "$tmp"; then
  rm -f "$tmp"
  die "$KEYSRC is not a list of valid public keys (one per line)"
fi
# Public keys only (checked above), so the agent user may read the staged copy; it installs them itself.
chmod 644 "$tmp"
if ! run_as_agent install -d -m 700 "$AGENT_HOME/.ssh" \
  || ! run_as_agent install -m 600 "$tmp" "$AGENT_HOME/.ssh/authorized_keys"; then
  rm -f "$tmp"
  die "$AGENT_USER could not install its login keys in $AGENT_HOME/.ssh (is it a link to a file the agent does not own?)"
fi
rm -f "$tmp"
log "user $AGENT_USER (uid $AGENT_UID) ready, login keys installed"
