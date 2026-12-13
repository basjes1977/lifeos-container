#!/bin/bash
# 35-bun.sh - bun on PATH, from the official release, pinned and checked against its published checksum.
# To change the version: edit BUN_VERSION and both checksums (from SHASUMS256.txt of that release).
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
detect_arch

BUN_VERSION=1.4.5
case $ARCH in
  x86_64)
    BUN_ASSET=bun-linux-x64-musl.zip
    BUN_SHA256=9b6bdba1fa0914b6adfe48e4438212e2c106d9199b77ba642a9b8a3968a49a59
    ;;
  aarch64)
    # not verified: the musl arm64 build has not been run on Alpine here
    BUN_ASSET=bun-linux-aarch64-musl.zip
    BUN_SHA256=d655765d3a0c0fdf707e27c7aa1a4f2c84f1bbc1f759db7e6e3d3c5be414396c
    ;;
esac
install_cached_binary bun "$BUN_VERSION" \
  "https://github.com/oven-sh/bun/releases/download/bun-v$BUN_VERSION/$BUN_ASSET" "$BUN_SHA256" zip \
  || die "bun $BUN_VERSION was not installed"
log "bun $(as_check_user timeout 30 /usr/local/bin/bun --version) installed ($ARCH)"
