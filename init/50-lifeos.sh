#!/bin/bash
# 50-lifeos.sh - LifeOS 10.x at the release this repository pins: placed on an empty volume, and updated when the
# volume holds an older one. It uses the project's own bootstrap and update chain, pinned by this repository.
#
# Three cases, decided by what is on the volume:
#   - nothing: the bootstrap places the LifeOS skill. The first run (three questions, then LifeOS Core) is
#     interactive and needs the Claude login, so the reader does it over ssh afterwards (INSTALL.md).
#   - the skill, older than the pin, and no Core yet: the bootstrap places the pinned skill (it keeps a backup of
#     the old one itself). The first run is still the reader's.
#   - LifeOS Core, older than the pin: the update. A backup of the whole of claude-home first, then the bootstrap,
#     then the LifeOS update chain (Tools/InstallAll.ts --yes), then a check. When a step after the backup fails,
#     the backup is put back and the container starts on the old release. The chain refreshes LifeOS's own program
#     files and leaves the reader's data alone (the USER tree, memory, the Claude login); the backup covers the rest.
# An install that is the pinned release, or newer than it (the reader updated it over ssh), is left alone.
# Nothing is downloaded unless the reader has set LIFEOS_ACCEPT_RESPONSIBILITY=yes themselves.
#
# Both things that run come from pins in .lifeos/pins next to this script, not from the host that serves them:
#   - the bootstrap (install.sh) is fetched from GitHub at the pinned commit and must match the pinned sha256, so a
#     changed bootstrap never runs, also when the project changes the script at ourlifeos.ai for the same version;
#   - the bootstrap gets the pinned release archive (at the pinned commit) and the pinned sha256 of that archive
#     (LIFEOS_EXPECTED_SHA256), and refuses to extract it when they differ.
# LIFEOS_INSTALLER_FILE may name a local copy of the bootstrap instead of the download (offline, and the boot test);
# it is checked against the same pin.
#
# The update writes its result to /data/lifeos-update/status.json (result: updated, rolled_back or failed) and its
# log next to it. Root owns that folder; the backups in its backup/ folder are made, read and removed by the agent
# user, like every file in claude-home.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

PINS=$(dirname "${BASH_SOURCE[0]}")/.lifeos/pins
SKILL=$AGENT_HOME/.claude/skills/LifeOS
CORE_VERSION_FILE=$AGENT_HOME/.claude/LIFEOS/VERSION
UPD=$LC_DATA/lifeos-update
VOL=$LC_DATA/claude-home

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

# agent_version FILE: the version in FILE, read as the agent user (the file is the agent's own); digits and dots only
agent_version() { run_as_agent cat "$1" 2>/dev/null | tr -cd '0-9.' | head -c 40; }
# version_lt A B: true when version A is older than B (numbers, field by field)
version_lt() {
  local -a a b
  local i x y
  IFS=. read -r -a a <<<"$1"
  IFS=. read -r -a b <<<"$2"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    x=${a[i]:-0} y=${b[i]:-0}
    ((10#$x < 10#$y)) && return 0
    ((10#$x > 10#$y)) && return 1
  done
  return 1
}

# What is on the volume. MODE: place (nothing there), skill (the skill only, older) or update (Core, older).
MODE=place
HAVE=
if run_as_agent test -f "$SKILL/SKILL.md"; then
  if run_as_agent test -f "$CORE_VERSION_FILE"; then
    MODE=update
    HAVE=$(agent_version "$CORE_VERSION_FILE")
  else
    MODE=skill
    HAVE=$(agent_version "$SKILL/install/LIFEOS/VERSION")
  fi
  if ! [[ $HAVE =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
    log "LifeOS is placed in $AGENT_HOME/.claude, but its version could not be read; left alone"
    exit 0
  fi
  if [ "$HAVE" = "$PIN_VERSION" ]; then
    log "LifeOS $HAVE is already in $AGENT_HOME/.claude (the pinned release), left alone"
    exit 0
  fi
  if ! version_lt "$HAVE" "$PIN_VERSION"; then
    log "LifeOS $HAVE in $AGENT_HOME/.claude is newer than the pinned $PIN_VERSION, left alone"
    exit 0
  fi
  # LifeOS marks a first run that has not finished in .lifeos-setup.json (status "installing"). Its update chain
  # would carry on with that first run on its own, so such an install is the reader's to finish first.
  if [ "$MODE" = update ] && run_as_agent grep -Eqs '"status"[[:space:]]*:[[:space:]]*"installing"' "$AGENT_HOME/.claude/.lifeos-setup.json"; then
    log "LifeOS $HAVE is older than the pinned $PIN_VERSION, but its first run has not finished; left alone. Finish /LifeOS setup over ssh, then restart the container (docs/MAINTENANCE.md)."
    exit 0
  fi
fi
if [ "$(env_get LIFEOS_ACCEPT_RESPONSIBILITY)" != yes ]; then
  if [ "$MODE" = place ]; then
    log "LifeOS not placed: LIFEOS_ACCEPT_RESPONSIBILITY is not yes. Set it in .env after reading the LifeOS install terms, or run the LifeOS bootstrap yourself over ssh (INSTALL.md)."
  else
    log "LifeOS $HAVE not updated to the pinned $PIN_VERSION: LIFEOS_ACCEPT_RESPONSIBILITY is not yes (docs/MAINTENANCE.md)."
  fi
  exit 0
fi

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
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 120 -o "$INSTALLER" "$INSTALLER_URL" \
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

# run_bootstrap: the checked bootstrap as the agent user, with the pinned release and its digest. It places
# skills/LifeOS and keeps a backup of a skill that was there (.lifeos-skill-backups in claude-home).
run_bootstrap() {
  s6-setuidgid "$AGENT_USER" env -i HOME="$AGENT_HOME" USER="$AGENT_USER" \
    PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin \
    LIFEOS_NO_LAUNCH=1 LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_SKIP_ALIAS=1 LIFEOS_AUTO_INSTALL_BUN=0 \
    LIFEOS_REPO="$PIN_REPO" LIFEOS_VERSION="$PIN_VERSION" \
    LIFEOS_TARBALL_URL="https://github.com/$PIN_REPO/archive/$PIN_COMMIT.tar.gz" \
    LIFEOS_EXPECTED_SHA256="$PIN_ARCHIVE_SHA256" \
    bash "$INSTALLER"
}

if [ "$MODE" != update ]; then
  if ! run_bootstrap; then
    rm -f "$INSTALLER"
    die "the LifeOS bootstrap failed (output above); a sha256 MISMATCH there means the release archive is not the one this repository pins"
  fi
  rm -f "$INSTALLER"
  [ -f "$SKILL/SKILL.md" ] || die "the bootstrap finished but $SKILL is missing"
  if [ "$MODE" = skill ]; then
    log "LifeOS skill $HAVE -> $PIN_VERSION placed (LifeOS Core is not installed yet). Next: the first run, see INSTALL.md."
  else
    log "LifeOS $PIN_VERSION placed. Next: log in to Claude over ssh and run the first run, see INSTALL.md."
  fi
  exit 0
fi

# ---- the update: LifeOS Core $HAVE is on the volume and the pin is newer -----------------------------------------
STAMP=$(date +%Y%m%d-%H%M%S)
T0=$(date +%s)
BACKUP=
AGENT_GID=$(id -g "$AGENT_USER") || { rm -f "$INSTALLER"; die "user $AGENT_USER does not exist"; }
install -d -m 755 -o root -g root "$UPD" "$UPD/log" || { rm -f "$INSTALLER"; die "could not create $UPD"; }
ULOG=$UPD/log/update-$STAMP.log
: >"$ULOG" || { rm -f "$INSTALLER"; die "could not write $ULOG"; }
ulog() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >>"$ULOG"; }
say() { log "$*"; ulog "$*"; }

# write_status RESULT REASON: result is updated, rolled_back or failed. Root's own file, written through a rename.
write_status() {
  local after
  after=$(agent_version "$CORE_VERSION_FILE")
  printf '{"ts":"%s","pinned":"%s","before":"%s","after":"%s","result":"%s","reason":"%s","duration_s":%s,"log":"%s","backup":"%s"}\n' \
    "$(date -Is)" "$PIN_VERSION" "$HAVE" "$after" "$1" "$2" "$(($(date +%s) - T0))" "$ULOG" "$BACKUP" \
    >"$UPD/status.json.tmp" && mv "$UPD/status.json.tmp" "$UPD/status.json"
}

# sshd is already up while this runs. Until the update ends, `lifeos` says so instead of starting a session on a
# half-updated tree; the launcher of 45-persist.sh comes back on every way out.
LAUNCHER=/usr/local/bin/lifeos
LAUNCHER_KEEP=$LC_RUN_DIR/lifeos-container.launcher
cp -p "$LAUNCHER" "$LAUNCHER_KEEP" || { rm -f "$INSTALLER"; die "could not keep a copy of $LAUNCHER"; }
printf '%s\n' '#!/bin/sh' \
  "echo 'lifeos: LifeOS is being updated ($HAVE -> $PIN_VERSION), which takes some minutes. The start log (docker compose logs) says when it is done.' >&2" \
  'exit 75' >"$LAUNCHER"
finish() {
  rm -f "$INSTALLER"
  [ -f "$LAUNCHER_KEEP" ] && cp -p "$LAUNCHER_KEEP" "$LAUNCHER" && rm -f "$LAUNCHER_KEEP"
}
trap finish EXIT

# stop_unchanged REASON: a failure before anything was changed.
stop_unchanged() {
  err "LifeOS not updated: $1. Nothing was changed, LifeOS stays $HAVE."
  ulog "FAILED before any change: $1"
  write_status failed "$1"
  exit 1
}
drop_partial() {
  run_as_agent rm -f "$BACKUP.partial"
  BACKUP=
}

say "updating LifeOS $HAVE -> $PIN_VERSION (log: $ULOG)"

# 1. the backup, made by the agent user (its own files), into a folder only the agent can read
install -d -m 700 -o "$AGENT_USER" -g "$AGENT_GID" "$UPD/backup" || stop_unchanged "could not create $UPD/backup"
need_mb=$(($(du -sm "$VOL" | cut -f1) + 2048))
free_mb=$(df -Pm "$UPD" | awk 'NR==2{print $4}')
ulog "space: $free_mb MB free, $need_mb MB wanted (the size of claude-home plus 2 GB)"
[ "$free_mb" -ge "$need_mb" ] || stop_unchanged "not enough free space on the volume for a backup ($free_mb MB free, $need_mb MB wanted)"
BACKUP=$UPD/backup/claude-home-$HAVE-$STAMP.tar.gz
run_as_agent tar -C "$LC_DATA" -czpf "$BACKUP.partial" claude-home 2>>"$ULOG"
rc=$?
# tar exits 1 when a file changed while it was read (a session over ssh); that is not fatal
if [ "$rc" -gt 1 ]; then
  drop_partial
  stop_unchanged "the backup failed (tar exit $rc)"
fi
if ! run_as_agent gzip -t "$BACKUP.partial" 2>>"$ULOG"; then
  drop_partial
  stop_unchanged "the backup is not readable (gzip -t)"
fi
if ! run_as_agent tar -tzf "$BACKUP.partial" claude-home/LIFEOS/VERSION >/dev/null 2>>"$ULOG"; then
  drop_partial
  stop_unchanged "the backup does not hold claude-home/LIFEOS/VERSION"
fi
if ! run_as_agent mv "$BACKUP.partial" "$BACKUP"; then
  drop_partial
  stop_unchanged "could not name the backup"
fi
ulog "backup: $BACKUP ($(($(date +%s) - T0))s)"
# keep the two newest backups
# shellcheck disable=SC2016 # single quotes on purpose: the script expands in the agent's shell
run_as_agent sh -c 'ls -1t "$1"/claude-home-*.tar.gz 2>/dev/null | tail -n +3 | while IFS= read -r f; do rm -f "$f"; done' sh "$UPD/backup"

# put_back REASON: a failure after the backup. The agent user empties its own claude-home and extracts its own
# backup into it; root writes nothing there. The tree that failed is not kept: the logs in $UPD/log say what failed.
put_back() {
  local why=$1
  err "LifeOS update failed: $why. Putting the backup back."
  ulog "FAILED: $why; putting the backup back"
  if run_as_agent find "$VOL" -mindepth 1 -delete 2>>"$ULOG" \
    && run_as_agent tar -C "$VOL" --strip-components=1 -xzpf "$BACKUP" 2>>"$ULOG" \
    && [ "$(agent_version "$CORE_VERSION_FILE")" = "$HAVE" ]; then
    err "LifeOS is back at $HAVE. The log is $ULOG."
    ulog "put back to $HAVE"
    write_status rolled_back "$why"
  else
    err "PUTTING THE BACKUP BACK FAILED. The backup is $BACKUP; see docs/MAINTENANCE.md, 'Put the backup back by hand'."
    ulog "putting the backup back failed"
    write_status failed "$why; putting the backup back failed"
  fi
  exit 1
}

# 2. the statusline setting. When settings.json names LifeOS's own statusline script, the update chain schedules its
#    refresher with systemd and stops when it cannot (measured: "systemctl: executable not found", after which the
#    identity and migration steps do not run). The container has no systemd, so the setting is pointed at the
#    wrapper of the statusline feature, which hands everything to the same script; the chain then skips that step.
#    This is the one setting of the reader's that the update changes, and the backup above holds the old value.
WRAPPER=$AGENT_HOME/.claude/statusline-wrapper.sh
# shellcheck disable=SC2016 # single quotes on purpose: this is a script for bun, not for this shell
STATUSLINE_FIX='const fs = require("fs");
const [file, wrapper] = process.argv.slice(-2);
const j = JSON.parse(fs.readFileSync(file, "utf8"));
const cmd = j.statusLine && typeof j.statusLine.command === "string" ? j.statusLine.command : "";
if (!/(^|\/)LIFEOS\/LIFEOS_StatusLine\.sh(\s|$)/.test(cmd)) process.exit(3);
j.statusLine.command = wrapper;
fs.writeFileSync(file + ".lifeos-container.tmp", JSON.stringify(j, null, 2) + "\n", { mode: 0o600 });
fs.renameSync(file + ".lifeos-container.tmp", file);'
# shellcheck disable=SC2016 # single quotes on purpose: settings.json holds the literal text $HOME
run_as_agent /usr/local/bin/bun -e "$STATUSLINE_FIX" "$AGENT_HOME/.claude/settings.json" '$HOME/.claude/statusline-wrapper.sh' 2>>"$ULOG"
case $? in
  0)
    run_as_agent install -m 755 /custom-cont-init.d/.feature/statusline-wrapper.sh "$WRAPPER" \
      || put_back "could not install the statusline wrapper $WRAPPER"
    say "settings.json pointed at LifeOS's own statusline script, which needs systemd for its refresher; statusLine now points at \$HOME/.claude/statusline-wrapper.sh (the statusline feature in AGENT_FEATURES runs the refresher)"
    ;;
  3) ulog "statusLine does not name LifeOS's own statusline script; left as it is" ;;
  *) put_back "could not read or write the statusLine setting in settings.json" ;;
esac

# 3. the bootstrap: the pinned skill
run_bootstrap >>"$ULOG" 2>&1 \
  || put_back "the LifeOS bootstrap failed (a sha256 MISMATCH in the log means the release archive is not the pinned one)"
[ "$(agent_version "$SKILL/install/LIFEOS/VERSION")" = "$PIN_VERSION" ] || put_back "after the bootstrap the LifeOS skill is not $PIN_VERSION"

# 3. the update chain. Pulse and model sync are declined: the chain would install them as systemd services, and
#    the container has no systemd (the dashboard feature runs Pulse in its own loop).
CHAIN_JSON=$UPD/log/installall-$STAMP.json
(cd "$AGENT_HOME" && s6-setuidgid "$AGENT_USER" env -i HOME="$AGENT_HOME" USER="$AGENT_USER" LOGNAME="$AGENT_USER" \
  PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin \
  timeout 1800 /usr/local/bin/bun "$SKILL/Tools/InstallAll.ts" --yes --json --mode upgrade \
  --config-root "$AGENT_HOME/.claude" --decline-services pulse,modelsync) >"$CHAIN_JSON" 2>>"$ULOG"
rc=$?
ulog "InstallAll exit $rc ($CHAIN_JSON)"
[ "$rc" -eq 0 ] || put_back "the LifeOS update chain failed (InstallAll exit $rc, see $CHAIN_JSON)"
grep -Eq '"ok"[[:space:]]*:[[:space:]]*true' "$CHAIN_JSON" || put_back "the LifeOS update chain did not report ok (see $CHAIN_JSON)"
[ "$(agent_version "$CORE_VERSION_FILE")" = "$PIN_VERSION" ] || put_back "after the update chain LifeOS is not $PIN_VERSION"
# for the boot test only: fail here, so the test sees the backup come back
[ "$(env_get LIFEOS_UPDATE_TEST_FAIL)" = chain ] && put_back "test failure after the update chain (LIFEOS_UPDATE_TEST_FAIL)"

# 4. the start files resolve
(cd "$AGENT_HOME" && run_as_agent timeout 120 /usr/local/bin/bun "$AGENT_HOME/.claude/LIFEOS/TOOLS/StartupContext.ts" write) >>"$ULOG" 2>&1 \
  || put_back "LifeOS's start files do not resolve after the update (StartupContext write)"
# Doctor is recorded, not judged: it also reports what the reader never set up
(cd "$AGENT_HOME" && run_as_agent timeout 300 /usr/local/bin/bun "$AGENT_HOME/.claude/LIFEOS/TOOLS/Doctor.ts") >"$UPD/log/doctor-$STAMP.txt" 2>&1
ulog "Doctor exit $? ($UPD/log/doctor-$STAMP.txt)"

write_status updated ok
say "LifeOS $HAVE -> $PIN_VERSION updated in $(($(date +%s) - T0))s. Backup: $BACKUP"
