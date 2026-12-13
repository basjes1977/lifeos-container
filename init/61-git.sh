#!/bin/bash
# 61-git.sh - feature "git": git's safe.directory for exactly the paths in GIT_SAFE_DIRECTORIES (comma separated,
# absolute). Needed when you mount a git repository that the agent user does not own. Off: the system list is cleared.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

git config --system --unset-all safe.directory 2>/dev/null
feature_on git || exit 0
paths=$(env_get GIT_SAFE_DIRECTORIES)
IFS=',' read -r -a list <<<"${paths// /}"
for p in "${list[@]}"; do
  [ -z "$p" ] && continue
  case $p in
    /*[!A-Za-z0-9._/@+-]* | '*' | /)
      warn "ignoring GIT_SAFE_DIRECTORIES entry \"$p\" (absolute paths only, no wildcards, not /)"
      continue
      ;;
    /*) ;;
    *)
      warn "ignoring GIT_SAFE_DIRECTORIES entry \"$p\" (not an absolute path)"
      continue
      ;;
  esac
  git config --system --add safe.directory "$p" || die "git config failed for $p"
  log "git safe.directory: $p"
done
