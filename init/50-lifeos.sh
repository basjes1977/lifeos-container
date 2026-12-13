#!/bin/bash
# 50-lifeos.sh - place LifeOS 10.x on an empty volume, with the project's own bootstrap, pinned by this repository.
# This only places the LifeOS skill. The first run (three questions, then LifeOS Core) is interactive and needs the
# Claude login, so the reader does it over ssh afterwards (INSTALL.md). Nothing here touches an existing install
# and nothing is downloaded unless the reader has set LIFEOS_ACCEPT_RESPONSIBILITY=yes themselves.
#
# Both things that run come from pins in .lifeos/pins next to this script, not from the host that serves them:
#   - the bootstrap (install.sh) is fetched from GitHub at the pinned commit and must match the pinned sha256, so a
#     changed bootstrap never runs, also when the project changes the script at ourlifeos.ai for the same version;
#   - the bootstrap gets the pinned release archive (at the pinned commit) and the pinned sha256 of that archive
#     (LIFEOS_EXPECTED_SHA256), and refuses to extract it when they differ.
# LIFEOS_INSTALLER_FILE may name a local copy of the bootstrap instead of the download (offline, and the boot test);
# it is checked against the same pin.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

PINS=$(dirname "${BASH_SOURCE[0]}")/.lifeos/pins
SKILL=$AGENT_HOME/.claude/skills/LifeOS
if [ -f "$SKILL/SKILL.md" ]; then
  log "LifeOS is already placed in $AGENT_HOME/.claude, left alone"
  exit 0
fi
if [ "$(env_get LIFEOS_ACCEPT_RESPONSIBILITY)" != yes ]; then
  log "LifeOS not placed: LIFEOS_ACCEPT_RESPONSIBILITY is not yes. Set it in .env after reading the LifeOS install terms, or run the LifeOS bootstrap yourself over ssh (INSTALL.md)."
  exit 0
fi

# pin KEY: the value of KEY in the pins file (the first line that sets it)
pin() { sed -n "s/^$1=//p" "$PINS" | head -n 1; }
[ -r "$PINS" ] || die "the pin file $PINS is missing, so there is nothing to check the LifeOS download against; not installing"
PIN_REPO=$(pin LIFEOS_PIN_REPO)
PIN_VERSION=$(pin LIFEOS_PIN_VERSION)
PIN_COMMIT=$(pin LIFEOS_PIN_COMMIT)
PIN_INSTALLER_SHA256=$(pin LIFEOS_PIN_INSTALLER_SHA256)
PIN_ARCHIVE_SHA256=$(pin LIFEOS_PIN_ARCHIVE_SHA256)
[[ $PIN_REPO =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "LIFEOS_PIN_REPO in $PINS is not owner/name"
[[ $PIN_VERSION =~ ^[0-9]+(\.[0-9]+)+$ ]] || die "LIFEOS_PIN_VERSION in $PINS is not a version number"
[[ $PIN_COMMIT =~ ^[0-9a-f]{40}$ ]] || die "LIFEOS_PIN_COMMIT in $PINS is not a 40-character commit hash"
[[ $PIN_INSTALLER_SHA256 =~ ^[0-9a-f]{64}$ ]] || die "LIFEOS_PIN_INSTALLER_SHA256 in $PINS is not a sha256"
[[ $PIN_ARCHIVE_SHA256 =~ ^[0-9a-f]{64}$ ]] || die "LIFEOS_PIN_ARCHIVE_SHA256 in $PINS is not a sha256"

LIFEOS_VERSION=$(env_get LIFEOS_VERSION)
if [ -n "$LIFEOS_VERSION" ] && [ "$LIFEOS_VERSION" != "$PIN_VERSION" ]; then
  die "LIFEOS_VERSION is $LIFEOS_VERSION, but this repository pins LifeOS $PIN_VERSION ($PINS), and has no digest for another version; not installing. Set LIFEOS_VERSION=$PIN_VERSION (or leave it empty), or update the pin file as its comments describe."
fi

INSTALLER=$(mktemp /tmp/lifeos-bootstrap.XXXXXX) || die "no temp file"
LOCAL_INSTALLER=$(env_get LIFEOS_INSTALLER_FILE)
INSTALLER_URL=https://raw.githubusercontent.com/$PIN_REPO/$PIN_COMMIT/LifeOS/install/install.sh
if [ -n "$LOCAL_INSTALLER" ]; then
  INSTALLER_FROM=$LOCAL_INSTALLER
  cp "$LOCAL_INSTALLER" "$INSTALLER" || { rm -f "$INSTALLER"; die "could not read LIFEOS_INSTALLER_FILE $LOCAL_INSTALLER"; }
else
  INSTALLER_FROM=$INSTALLER_URL
  curl -fsSL --proto '=https' --retry 3 --connect-timeout 15 --max-time 120 -o "$INSTALLER" "$INSTALLER_URL" \
    || { rm -f "$INSTALLER"; die "could not download the LifeOS bootstrap from $INSTALLER_URL"; }
fi
# root owns the copy (mktemp: mode 600) and only root can write it, so the agent user runs exactly the bytes checked
# here. Others may read it only after the check.
if ! chown root:root "$INSTALLER"; then
  rm -f "$INSTALLER"
  die "could not give $INSTALLER to root"
fi
have_sha=$(sha256sum "$INSTALLER" | cut -d' ' -f1)
if [ "$have_sha" != "$PIN_INSTALLER_SHA256" ]; then
  rm -f "$INSTALLER"
  die "the LifeOS bootstrap from $INSTALLER_FROM has sha256 $have_sha, which does not match the pinned $PIN_INSTALLER_SHA256 ($PINS); not running it. If you moved to another LifeOS release, update the pin file as its comments describe."
fi
chmod 644 "$INSTALLER" || { rm -f "$INSTALLER"; die "could not let $AGENT_USER read $INSTALLER"; }
log "LifeOS bootstrap matches the pinned sha256; installing LifeOS $PIN_VERSION (commit $PIN_COMMIT) against the pinned release digest"

if ! s6-setuidgid "$AGENT_USER" env -i HOME="$AGENT_HOME" USER="$AGENT_USER" \
  PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin \
  LIFEOS_NO_LAUNCH=1 LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_SKIP_ALIAS=1 LIFEOS_AUTO_INSTALL_BUN=0 \
  LIFEOS_REPO="$PIN_REPO" LIFEOS_VERSION="$PIN_VERSION" \
  LIFEOS_TARBALL_URL="https://github.com/$PIN_REPO/archive/$PIN_COMMIT.tar.gz" \
  LIFEOS_EXPECTED_SHA256="$PIN_ARCHIVE_SHA256" \
  bash "$INSTALLER"; then
  rm -f "$INSTALLER"
  die "the LifeOS bootstrap failed (output above); a sha256 MISMATCH there means the release archive is not the one this repository pins"
fi
rm -f "$INSTALLER"
[ -f "$SKILL/SKILL.md" ] || die "the bootstrap finished but $SKILL is missing"
log "LifeOS $PIN_VERSION placed. Next: log in to Claude over ssh and run the first run, see INSTALL.md."
