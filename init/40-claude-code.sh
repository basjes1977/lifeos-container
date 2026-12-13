#!/bin/bash
# 40-claude-code.sh - Claude Code at the pinned version, installed in a staging directory first.
# The working binary is replaced only when the new one starts, so a failed install (no network, a restart in the
# middle of npm) never leaves the container without a working `claude`.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
detect_arch

case $ARCH in
  x86_64) CC_PLATFORM=linux-x64-musl ;;
  aarch64) CC_PLATFORM=linux-arm64-musl ;; # not verified: not run on arm64 Alpine here
esac
CC_DIR=/usr/local/lib/node_modules/@anthropic-ai/claude-code
CC_BIN_REL=node_modules/@anthropic-ai/claude-code-$CC_PLATFORM/claude
CC_BIN=$CC_DIR/$CC_BIN_REL
CC_STAGE=/usr/local/lib/cc-stage
CC_WANT=$(env_get CLAUDE_CODE_VERSION)
CC_HAVE=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "$CC_DIR/package.json" 2>/dev/null | head -n1)

cc_ok() { [ -x "$1" ] && timeout 30 "$1" --version >/dev/null 2>&1; }

cc_install() {
  local new
  rm -rf "$CC_STAGE"
  ensure_pkgs nodejs npm || return 1
  npm install -g --prefix "$CC_STAGE" --no-fund --no-audit "@anthropic-ai/claude-code@${CC_WANT:-latest}" || return 1
  new=$CC_STAGE/lib/node_modules/@anthropic-ai/claude-code
  cc_ok "$new/$CC_BIN_REL" || return 1
  rm -rf "$CC_DIR.old"
  [ -d "$CC_DIR" ] && mv "$CC_DIR" "$CC_DIR.old"
  mkdir -p "$(dirname "$CC_DIR")" && mv "$new" "$CC_DIR" && rm -rf "$CC_DIR.old" "$CC_STAGE"
}

if ! cc_ok "$CC_BIN" || { [ -n "$CC_WANT" ] && [ "$CC_HAVE" != "$CC_WANT" ]; }; then
  cc_ok "$CC_BIN" || log "claude-code ${CC_HAVE:-none} does not start (missing or cut off), installing"
  if cc_install; then
    log "claude-code ${CC_HAVE:-none} -> ${CC_WANT:-latest}"
  else
    rm -rf "$CC_STAGE"
    # the old directory is only moved away after the new one started, so a failed install leaves it in place
    warn "install of claude-code@${CC_WANT:-latest} failed or does not start; the existing version (${CC_HAVE:-none}) stays"
  fi
fi
cc_ok "$CC_BIN" || die "no working claude binary at $CC_BIN"
ln -sf "$CC_BIN" /usr/local/bin/claude
log "claude-code $("$CC_BIN" --version) ready ($CC_PLATFORM)"
