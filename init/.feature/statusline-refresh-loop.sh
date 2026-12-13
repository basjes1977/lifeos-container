#!/bin/bash
# statusline-refresh-loop.sh - runs the LifeOS statusline refresher once a minute. Started by 64-statusline.sh
# through start_loop, as the agent user.
# not verified: the LIFEOS_NOTIFICATION_CHANNEL value; the original setup ran the refresher with it.
set -u
export LIFEOS_NOTIFICATION_CHANNEL=headless
LIFEOS_DIR="${LIFEOS_DIR:-$HOME/.claude/LIFEOS}"
REFRESH=$LIFEOS_DIR/STATUSLINE/Refresh.ts
INTERVAL=60
LOG=$LIFEOS_DIR/MEMORY/STATE/statusline-refresh-loop.log
mkdir -p "$(dirname "$LOG")" || exit 1

while true; do
  started=$(date +%s)
  if [ -f "$REFRESH" ]; then
    timeout 55 bun "$REFRESH" >>"$LOG" 2>&1 || echo "[$(date -Is)] refresher exited with $?" >>"$LOG"
  else
    echo "[$(date -Is)] $REFRESH is missing" >>"$LOG"
  fi
  # keep the log small: above 1 MB, keep the last 200 lines
  if [ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt 1048576 ]; then
    tail -n 200 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
  fi
  wait_s=$((INTERVAL - ($(date +%s) - started)))
  [ "$wait_s" -lt 1 ] && wait_s=1
  sleep "$wait_s"
done
