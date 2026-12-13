#!/bin/bash
# 64-statusline.sh - feature "statusline": a statusline wrapper and a refresher loop that runs once a minute.
# LifeOS 10 expects systemd or launchd to run its statusline refresher, and its updater tries to install a systemd
# unit when settings.json points at the stock statusline script. The wrapper has a different name, so the updater
# skips that step; the loop does the refreshing.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
feature_on statusline || exit 0

id -u "$AGENT_USER" >/dev/null || die "user $AGENT_USER does not exist yet"
LIFEOS_DIR=$AGENT_HOME/.claude/LIFEOS
# CONSTITUTION.md exists in LifeOS 10 only, so it marks the version this feature is for.
if [ ! -f "$LIFEOS_DIR/STATUSLINE/Refresh.ts" ] || [ ! -f "$LIFEOS_DIR/CONSTITUTION.md" ]; then
  log "statusline: LifeOS 10 Core (STATUSLINE/Refresh.ts, CONSTITUTION.md) not found, skipped"
  exit 0
fi
# Both land in the agent's own tree, so the agent user places them itself (run_as_agent), never root.
run_as_agent install -d -m 755 "$LIFEOS_DIR/USER/WORK/statusline-noext" \
  || die "$AGENT_USER could not create $LIFEOS_DIR/USER/WORK/statusline-noext"
run_as_agent install -m 755 /custom-cont-init.d/.feature/statusline-wrapper.sh "$AGENT_HOME/.claude/statusline-wrapper.sh" \
  || die "$AGENT_USER could not install $AGENT_HOME/.claude/statusline-wrapper.sh"
log "statusline wrapper installed. Point settings.json at it: \"statusLine\": {\"type\": \"command\", \"command\": \"\$HOME/.claude/statusline-wrapper.sh\"}"
start_loop "$AGENT_USER" statusline-refresh "$LIFEOS_DIR" bash /custom-cont-init.d/.feature/statusline-refresh-loop.sh
