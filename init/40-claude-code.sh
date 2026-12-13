#!/bin/bash
# 40-claude-code.sh - Claude Code at the pinned version, installed from a lock file in a staging directory first.
# The packages come from init/.claude-code/package-lock.json (npm ci checks every tarball against the integrity hash in
# the lock), npm runs as the unprivileged user "nobody" with --ignore-scripts, and the finished tree is handed to root
# and stays read-only for everyone else. The working binary is replaced only when the new one starts, so a failed
# install (no network, a restart in the middle of npm) never leaves the container without a working `claude`.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
detect_arch

case $ARCH in
  x86_64) CC_PLATFORM=linux-x64-musl ;;
  aarch64) CC_PLATFORM=linux-arm64-musl ;; # not verified: not run on arm64 Alpine here
esac
# the dot keeps the image's init runner from trying to run the folder (it runs everything executable in the folder)
CC_SRC=/custom-cont-init.d/.claude-code
CC_ROOT=/usr/local/lib/claude-code
CC_OLD_LAYOUT=/usr/local/lib/node_modules/@anthropic-ai/claude-code # where earlier versions of this script installed it
CC_BIN_REL=node_modules/@anthropic-ai/claude-code-$CC_PLATFORM/claude
CC_BIN=$CC_ROOT/$CC_BIN_REL
CC_STAGE=/usr/local/lib/cc-stage
CC_NPM_USER=nobody
CC_WANT=$(env_get CLAUDE_CODE_VERSION)
CC_LOCK_VER=$(sed -n '/"node_modules\/@anthropic-ai\/claude-code": {/,/"version"/s/.*"version": "\([^"]*\)".*/\1/p' "$CC_SRC/package-lock.json" 2>/dev/null | head -n1)
CC_TARGET=${CC_WANT:-$CC_LOCK_VER}
# a restart between the two moves of the swap below leaves the working copy in .old: put it back first
[ ! -d "$CC_ROOT" ] && [ -d "$CC_ROOT.old" ] && mv "$CC_ROOT.old" "$CC_ROOT"
CC_HAVE=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "$CC_ROOT/node_modules/@anthropic-ai/claude-code/package.json" 2>/dev/null | head -n1)

# cc_ok BINARY: true when BINARY starts, checked as the unprivileged user, never as root
cc_ok() { [ -x "$1" ] && as_check_user timeout 30 "$1" --version >/dev/null 2>&1; }

# cc_npm ARGS...: run npm in the staging directory as the unprivileged user, with its cache and home inside that directory.
cc_npm() {
  (cd "$CC_STAGE" && timeout 600 s6-setuidgid "$CC_NPM_USER" env HOME="$CC_STAGE" npm_config_cache="$CC_STAGE/.npm-cache" \
    npm_config_update_notifier=false PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin npm "$@")
}

# cc_install MODE VERSION: MODE lock installs exactly what package-lock.json says; MODE free installs VERSION from the
# registry without the lock (only npm's own checks of the registry's hashes apply).
cc_install() {
  local mode=$1 ver=$2 owner
  rm -rf "$CC_STAGE"
  ensure_pkgs nodejs npm || return 1
  id "$CC_NPM_USER" >/dev/null || return 1
  mkdir -p "$CC_STAGE" || return 1
  if [ "$mode" = lock ]; then
    cp "$CC_SRC/package.json" "$CC_SRC/package-lock.json" "$CC_STAGE/" || return 1
  else
    printf '{"private":true}\n' >"$CC_STAGE/package.json" || return 1
  fi
  chown -hR "$CC_NPM_USER" "$CC_STAGE" || return 1
  if [ "$mode" = lock ]; then
    cc_npm ci --ignore-scripts --no-fund --no-audit || return 1
  else
    cc_npm install --ignore-scripts --save-exact --no-fund --no-audit "@anthropic-ai/claude-code@$ver" || return 1
  fi
  # the owner of what npm created is the user it ran as; root here would mean the privilege drop did not work
  owner=$(stat -c %u "$CC_STAGE/node_modules") || return 1
  if [ -z "$owner" ] || [ "$owner" = 0 ]; then
    warn "npm ran as uid ${owner:-unknown}, not as an unprivileged user; not installing"
    return 1
  fi
  rm -rf "$CC_STAGE/.npm-cache"
  # from here on only root can change the tree; the record is written after that, so root follows nothing npm's user placed
  chown -hR root:root "$CC_STAGE" || return 1
  chmod -R go-w "$CC_STAGE" || return 1
  rm -f "$CC_STAGE/.lifeos-install"
  printf 'npm_uid=%s mode=%s version=%s\n' "$owner" "$mode" "$ver" >"$CC_STAGE/.lifeos-install" || return 1
  # the new binary must start for an unprivileged user before it replaces anything
  cc_ok "$CC_STAGE/$CC_BIN_REL" || return 1
  rm -rf "$CC_ROOT.old"
  [ -d "$CC_ROOT" ] && mv "$CC_ROOT" "$CC_ROOT.old"
  if ! mv "$CC_STAGE" "$CC_ROOT"; then
    [ -d "$CC_ROOT.old" ] && mv "$CC_ROOT.old" "$CC_ROOT"
    return 1
  fi
  rm -rf "$CC_ROOT.old" "$CC_OLD_LAYOUT"
}

# Without the lock, only npm's own checks of the registry's hashes apply. That happens only when the reader opts in
# with CLAUDE_CODE_ALLOW_UNLOCKED=yes; otherwise the install is refused and the existing copy stays.
CC_MODE=lock
CC_REFUSED=
CC_ALLOW_UNLOCKED=$(env_get CLAUDE_CODE_ALLOW_UNLOCKED)
if [ -z "$CC_LOCK_VER" ]; then
  CC_MODE=free
  CC_UNLOCKED_WHY="there is no readable lock file at $CC_SRC/package-lock.json"
elif [ "$CC_TARGET" != "$CC_LOCK_VER" ]; then
  CC_MODE=free
  CC_UNLOCKED_WHY="CLAUDE_CODE_VERSION $CC_TARGET is not the version in the lock ($CC_LOCK_VER)"
fi
[ -n "$CC_TARGET" ] || die "CLAUDE_CODE_VERSION is not set and there is no lock file to take a version from"
if [ "$CC_MODE" = free ]; then
  if [ "$CC_ALLOW_UNLOCKED" = yes ]; then
    warn "$CC_UNLOCKED_WHY: claude-code $CC_TARGET is installed without integrity pins, because CLAUDE_CODE_ALLOW_UNLOCKED=yes (npm still runs unprivileged with --ignore-scripts)"
  else
    CC_REFUSED="$CC_UNLOCKED_WHY, so claude-code $CC_TARGET would be installed without integrity pins; refused, and the existing version (${CC_HAVE:-none}) stays. To keep the pins, use the locked version${CC_LOCK_VER:+ (CLAUDE_CODE_VERSION=$CC_LOCK_VER)} or regenerate init/.claude-code/package-lock.json for $CC_TARGET; to install it without them, set CLAUDE_CODE_ALLOW_UNLOCKED=yes in .env and recreate the container."
  fi
fi

if [ -n "$CC_REFUSED" ]; then
  err "$CC_REFUSED"
elif ! cc_ok "$CC_BIN" || [ "$CC_HAVE" != "$CC_TARGET" ]; then
  cc_ok "$CC_BIN" || log "claude-code ${CC_HAVE:-none} does not start (missing or cut off), installing"
  if cc_install "$CC_MODE" "$CC_TARGET"; then
    log "claude-code ${CC_HAVE:-none} -> $CC_TARGET ($CC_MODE install, npm as $CC_NPM_USER)"
  else
    rm -rf "$CC_STAGE"
    # the old directory is only moved away after the new one started, so a failed install leaves it in place
    warn "install of claude-code@$CC_TARGET failed or does not start; the existing version (${CC_HAVE:-none}) stays"
  fi
fi
# a copy from the earlier layout is still good when the first install of the new layout failed
cc_ok "$CC_BIN" || { cc_ok "$CC_OLD_LAYOUT/$CC_BIN_REL" && CC_BIN=$CC_OLD_LAYOUT/$CC_BIN_REL; }
cc_ok "$CC_BIN" || die "no working claude binary at $CC_BIN"
ln -sf "$CC_BIN" /usr/local/bin/claude
log "claude-code $(as_check_user timeout 30 "$CC_BIN" --version) ready ($CC_PLATFORM)"
# a refused version is an error of the start, also when the existing copy still works
[ -z "$CC_REFUSED" ] || exit 1
