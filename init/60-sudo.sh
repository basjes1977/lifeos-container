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
ensure_pkgs sudo || die "sudo was not installed"
tmp=$(mktemp)
printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$AGENT_USER" >"$tmp"
visudo -cf "$tmp" || { rm -f "$tmp"; die "generated sudoers rule is invalid"; }
install -d -m 755 /etc/sudoers.d
install -m 440 -o root -g root "$tmp" "$RULE"
rm -f "$tmp"
