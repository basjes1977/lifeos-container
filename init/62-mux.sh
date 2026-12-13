#!/bin/bash
# 62-mux.sh - feature "mux": the herdr terminal multiplexer, one headless server as the agent user, so sessions
# survive an ssh disconnect. The binary is pinned and checked. No terminal output is written to any file.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
feature_on mux || exit 0
detect_arch

HERDR_VERSION=0.9.5
case $ARCH in
  x86_64)
    HERDR_ASSET=herdr-linux-x86_64
    HERDR_SHA256=14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d
    ;;
  aarch64)
    # not verified: the aarch64 build has not been run on Alpine (musl) here
    HERDR_ASSET=herdr-linux-aarch64
    HERDR_SHA256=17d7536f2da50859523680ef279dffcac8e4a235f4e46fe8da6c2ec44141897c
    ;;
esac
install_cached_binary herdr "$HERDR_VERSION" \
  "https://github.com/herdrdev/herdr/releases/download/v$HERDR_VERSION/$HERDR_ASSET" "$HERDR_SHA256" raw \
  || die "herdr $HERDR_VERSION was not installed"
# not verified: `herdr server` without a subcommand runs the headless server in the foreground (read from
# `herdr server --help`, not run in a container).
start_loop "$AGENT_USER" herdr "$AGENT_HOME" /usr/local/bin/herdr server
