#!/bin/bash
# 50-lifeos.sh - place LifeOS 10.x on an empty volume, with the project's own bootstrap.
# This only places the LifeOS skill. The first run (three questions, then LifeOS Core) is interactive and needs the
# Claude login, so the reader does it over ssh afterwards (INSTALL.md). Nothing here touches an existing install
# and nothing is downloaded unless the reader has set LIFEOS_ACCEPT_RESPONSIBILITY=yes themselves.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

SKILL=$AGENT_HOME/.claude/skills/LifeOS
if [ -f "$SKILL/SKILL.md" ]; then
  log "LifeOS is already placed in $AGENT_HOME/.claude, left alone"
  exit 0
fi
if [ "$(env_get LIFEOS_ACCEPT_RESPONSIBILITY)" != yes ]; then
  log "LifeOS not placed: LIFEOS_ACCEPT_RESPONSIBILITY is not yes. Set it in .env after reading the LifeOS install terms, or run the LifeOS bootstrap yourself over ssh (INSTALL.md)."
  exit 0
fi

LIFEOS_VERSION=$(env_get LIFEOS_VERSION)
INSTALLER=$(mktemp /tmp/lifeos-bootstrap.XXXXXX) || die "no temp file"
chmod 644 "$INSTALLER"
# The bootstrap script itself is fetched without a checksum (a named weak point); it checks the release it fetches against
# a digest record published by the project and refuses to continue when they differ.
curl -fsSL --retry 3 --connect-timeout 15 --max-time 120 -o "$INSTALLER" https://ourlifeos.ai/install.sh \
  || { rm -f "$INSTALLER"; die "could not download the LifeOS bootstrap"; }
if ! s6-setuidgid "$AGENT_USER" env -i HOME="$AGENT_HOME" USER="$AGENT_USER" \
  PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin \
  LIFEOS_NO_LAUNCH=1 LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_SKIP_ALIAS=1 LIFEOS_AUTO_INSTALL_BUN=0 \
  LIFEOS_VERSION="$LIFEOS_VERSION" \
  bash "$INSTALLER"; then
  rm -f "$INSTALLER"
  die "the LifeOS bootstrap failed (output above)"
fi
rm -f "$INSTALLER"
[ -f "$SKILL/SKILL.md" ] || die "the bootstrap finished but $SKILL is missing"
log "LifeOS ${LIFEOS_VERSION:-latest} placed. Next: log in to Claude over ssh and run the first run, see INSTALL.md."
