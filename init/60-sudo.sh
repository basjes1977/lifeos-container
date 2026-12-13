#!/bin/bash
# 60-sudo.sh - feature "sudo": passwordless sudo for the agent user. Off by default; when it is off, a rule from an
# earlier start is removed.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

RULE=/etc/sudoers.d/lifeos-container
if ! feature_on sudo; then
  rm -f "$RULE"
  exit 0
fi
warn "feature sudo is ON: $AGENT_USER can become root inside the container without a password. Anything the agent runs can change the container's system files and everything on the volume (/data)."
# The start-up scripts inherit the container's no-new-privileges flag, so this reads what every login gets.
if grep -qx 'NoNewPrivs:[[:space:]]*1' /proc/self/status; then
  warn "feature sudo is ON, but no-new-privileges is on as well, so sudo will refuse to run. Set NO_NEW_PRIVILEGES=false in .env and recreate the container (docker compose up -d), or take sudo out of AGENT_FEATURES."
fi
ensure_pkgs sudo || die "sudo was not installed"
tmp=$(mktemp)
printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$AGENT_USER" >"$tmp"
visudo -cf "$tmp" || { rm -f "$tmp"; die "generated sudoers rule is invalid"; }
install -d -m 755 /etc/sudoers.d
install -m 440 -o root -g root "$tmp" "$RULE"
rm -f "$tmp"
