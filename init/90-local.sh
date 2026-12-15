#!/bin/bash
# 90-local.sh - run your own start-up scripts, after everything this repository starts.
# The folder init.local/ next to docker-compose.yml is mounted read-only at /run/lifeos-container/init.local. Every
# file there named like 70-something.sh runs here, in name order, as root, the same way the image runs the scripts
# of this repository. They can use the helpers: `. /custom-cont-init.d/.lib.sh` (run_as_agent, start_loop, log).
# The folder is empty in this repository and its contents are in .gitignore: what runs here is yours, and this
# repository neither checks nor tests it. A script that exits non-zero is reported and the next one still runs.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

DIR=/run/lifeos-container/init.local
[ -d "$DIR" ] || exit 0
rc=0
for f in "$DIR"/[0-9]*.sh; do
  [ -f "$f" ] || continue
  log "local script $(basename "$f")"
  bash "$f"
  code=$?
  if [ "$code" -ne 0 ]; then
    err "local script $(basename "$f") exited $code"
    rc=1
  fi
done
exit "$rc"
