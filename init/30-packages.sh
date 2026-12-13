#!/bin/bash
# 30-packages.sh - the packages every later script needs. Features install their own extras.
# Nothing is fetched when everything is already there (a restart needs no network).
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

# libstdc++ and libgcc: the musl builds of bun and Claude Code link against them (not verified on arm64).
ensure_pkgs bash curl ca-certificates tar unzip libstdc++ libgcc util-linux procps-ng git \
  || die "base packages missing"
log "base packages present"
