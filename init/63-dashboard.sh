#!/bin/bash
# 63-dashboard.sh - feature "dashboard": the LifeOS Pulse dashboard as a restart loop, because there is no systemd
# here. Pulse listens on 127.0.0.1:31337 inside the container. The compose file does not publish that port; reach it
# through an ssh tunnel (docs).
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
feature_on dashboard || exit 0

PULSE_DIR=$AGENT_HOME/.claude/LIFEOS/PULSE
if [ ! -f "$PULSE_DIR/pulse.ts" ]; then
  log "dashboard: $PULSE_DIR/pulse.ts not found (LifeOS Core is not installed yet), skipped"
  exit 0
fi
# not verified: which packages Pulse really needs; this is the smallest set the original setup is known to have had
ensure_pkgs python3 make g++ ripgrep || warn "dashboard packages missing, Pulse may not start"
start_loop "$AGENT_USER" pulse "$PULSE_DIR" /usr/local/bin/bun pulse.ts
