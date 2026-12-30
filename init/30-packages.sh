#!/bin/bash
# 30-packages.sh - the packages every later script needs. Features install their own extras.
# Nothing is fetched when everything is already there (a restart needs no network).
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

# libstdc++ and libgcc: the musl builds of bun and Claude Code link against them (not verified on arm64).
# zsh: LifeOS starts some commands through /bin/zsh, such as the tab the dashboard opens for new work. The image has
# only bash and sh.
ensure_pkgs bash zsh curl ca-certificates tar unzip libstdc++ libgcc util-linux procps-ng git \
  || die "base packages missing"
log "base packages present"
