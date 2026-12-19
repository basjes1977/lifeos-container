# shellcheck shell=bash
# shellcheck disable=SC2015
# Shared helpers for the start-up scripts in this directory.
# Sourced by the scripts, never run on its own. The leading dot keeps the image's
# init runner (which executes every non-hidden file in this directory) from running it.

LC_TAG="[lifeos-container]"
LC_RUN_DIR="${LC_RUN_DIR:-/run}"
# The named volume. Its top, ssh_host_keys and bin belong to root (10-user.sh, 20-sshd.sh, below); claude-home to the agent.
LC_DATA=/data
LC_BIN_CACHE="${LC_BIN_CACHE:-$LC_DATA/bin}"
LC_KNOWN_FEATURES="mux dashboard statusline git sudo commonbook rex"

log()  { printf '%s %s\n' "$LC_TAG" "$*"; }
warn() { printf '%s WARNING: %s\n' "$LC_TAG" "$*" >&2; }
err()  { printf '%s ERROR: %s\n' "$LC_TAG" "$*" >&2; }
die()  { err "$@"; exit 1; }

# env_get NAME: the value from the environment, else from the s6 container environment.
env_get() {
  local value=${!1-}
  if [ -z "$value" ] && [ -r "/run/s6/container_environment/$1" ]; then
    value=$(cat "/run/s6/container_environment/$1")
  fi
  printf '%s' "$value"
}

AGENT_USER=$(env_get AGENT_USER)
AGENT_UID=$(env_get AGENT_UID)
AGENT_FEATURES=$(env_get AGENT_FEATURES)
[ -n "$AGENT_USER" ] || die "AGENT_USER is not set (the compose file sets it)"
[ -n "$AGENT_UID" ] || die "AGENT_UID is not set (the compose file sets it)"
case $AGENT_USER in
  root | *[!a-z0-9_-]* | [0-9-]*) die "AGENT_USER \"$AGENT_USER\" is not allowed: use lowercase letters, digits, - and _, starting with a letter or _, and not root" ;;
esac
case $AGENT_UID in
  '' | *[!0-9]* | 0) die "AGENT_UID \"$AGENT_UID\" must be a number above 0" ;;
esac
AGENT_HOME=/home/$AGENT_USER

# run_as_agent COMMAND [ARGS...]: run one command as the agent user, with the agent's HOME.
# Every file the agent owns (its home and /data/claude-home) is created, written, linked, copied and chmodded
# through this, never by root: root follows a link the agent placed there to any file in the container, the agent
# reaches only what it could already change itself.
run_as_agent() {
  s6-setuidgid "$AGENT_USER" env HOME="$AGENT_HOME" USER="$AGENT_USER" LOGNAME="$AGENT_USER" \
    PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin "$@"
}

# Written by 10-user.sh only when it finished (user, profile and login keys in place), and read by 20-sshd.sh, which
# starts sshd on port 22 only when it holds the id of the current container start. Any other way out of 10-user.sh,
# or a marker left from an earlier start, keeps the login on port 22 closed.
# shellcheck disable=SC2034 # read by 10-user.sh and 20-sshd.sh, which source this file; shellcheck does not follow
LC_LOGIN_OK=$LC_RUN_DIR/lifeos-container.login-ok
# lc_start_id: when pid 1 started (clock ticks since boot, field 22 of /proc/1/stat); new at every container start
lc_start_id() {
  sed 's/^.*) //' /proc/1/stat | cut -d' ' -f20
}

# The unprivileged user that runs a freshly downloaded or installed binary to check that it starts. Root never runs
# such a binary itself: a check as root would hand root to whatever the download contains.
LC_CHECK_USER=nobody
# as_check_user COMMAND [ARGS...]: run one command as $LC_CHECK_USER. A shell function cannot follow timeout, so put
# timeout after it: as_check_user timeout 30 BINARY --version
as_check_user() {
  s6-setuidgid "$LC_CHECK_USER" "$@"
}

# feature_on NAME: true when NAME is in the comma-separated AGENT_FEATURES list.
feature_on() {
  local f list
  IFS=',' read -r -a list <<<"${AGENT_FEATURES// /}"
  for f in "${list[@]}"; do
    [ "$f" = "$1" ] && return 0
  done
  return 1
}

# check_features: warn about names in AGENT_FEATURES that no script reads (a typo would otherwise do nothing, silently).
check_features() {
  local f list
  IFS=',' read -r -a list <<<"${AGENT_FEATURES// /}"
  for f in "${list[@]}"; do
    [ -z "$f" ] && continue
    case " $LC_KNOWN_FEATURES " in
      *" $f "*) ;;
      *) warn "unknown feature \"$f\" in AGENT_FEATURES (known: $LC_KNOWN_FEATURES)" ;;
    esac
  done
}

# detect_arch: sets ARCH to x86_64 or aarch64. On anything else it prints one message per container start and exits 1,
# before any download is tried.
detect_arch() {
  # shellcheck disable=SC2034 # ARCH is read by the scripts that source this file, which shellcheck does not follow
  case $(uname -m) in
    x86_64 | amd64) ARCH=x86_64 ;;
    aarch64 | arm64) ARCH=aarch64 ;;
    *)
      if [ ! -e "$LC_RUN_DIR/lifeos-container.arch-reported" ]; then
        : >"$LC_RUN_DIR/lifeos-container.arch-reported"
        printf '%s ERROR: unsupported CPU architecture "%s". This repo supports x86_64 (amd64) and aarch64 (arm64) only, so no binary was downloaded.\n' "$LC_TAG" "$(uname -m)" >&2
      fi
      exit 1
      ;;
  esac
}

# ensure_pkgs PKG...: install the packages that are missing, with apk's own output visible. Returns 1 on failure.
ensure_pkgs() {
  local missing=() p
  for p in "$@"; do
    apk info -e "$p" >/dev/null || missing+=("$p")
  done
  [ "${#missing[@]}" -eq 0 ] && return 0
  log "installing packages: ${missing[*]}"
  if ! apk add --no-cache "${missing[@]}"; then
    warn "apk add failed for: ${missing[*]} (is the network up?)"
    return 1
  fi
}

# install_cached_binary NAME VERSION URL SHA256 KIND
# Downloads one release binary (KIND raw, or zip holding a file called NAME), checks the download against SHA256,
# checks that it starts (as $LC_CHECK_USER, never as root), keeps it on the volume in $LC_BIN_CACHE (root only,
# mode 700) and copies it to /usr/local/bin.
# A cached copy is reused only when its version and its own checksum match. A failed download never replaces a
# working copy. Returns 1 on failure, with the reason printed.
install_cached_binary() {
  local name=$1 version=$2 url=$3 want_sha=$4 kind=$5
  local cached="$LC_BIN_CACHE/$name" meta="$LC_BIN_CACHE/$name.meta"
  local have_version='' have_sha='' tmp staged
  mkdir -p "$LC_BIN_CACHE" || return 1
  chown root:root "$LC_BIN_CACHE" "$cached" "$meta" 2>/dev/null
  chmod 700 "$LC_BIN_CACHE"
  if [ -f "$meta" ] && [ -x "$cached" ]; then
    read -r have_version have_sha <"$meta"
    if [ "$have_version" = "$version" ] && [ "$(sha256sum "$cached" | cut -d' ' -f1)" = "$have_sha" ]; then
      install -m 755 -o root -g root "$cached" "/usr/local/bin/$name" || return 1
      return 0
    fi
  fi
  tmp=$(mktemp -d /tmp/lifeos-container.XXXXXX) || return 1
  log "downloading $name $version"
  if ! curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 300 -o "$tmp/download" "$url"; then
    warn "download of $name from $url failed"
    rm -rf "$tmp"
    return 1
  fi
  if ! printf '%s  %s\n' "$want_sha" "$tmp/download" | sha256sum -c - >/dev/null; then
    warn "checksum of the $name download does not match the pinned value; not installing it"
    rm -rf "$tmp"
    return 1
  fi
  case $kind in
    zip)
      if ! unzip -o -q "$tmp/download" -d "$tmp/unpacked"; then
        warn "could not unpack the $name download"
        rm -rf "$tmp"
        return 1
      fi
      staged=$(find "$tmp/unpacked" -type f -name "$name" | head -n 1)
      ;;
    *) staged=$tmp/download ;;
  esac
  # the staging folder is root's and mode 700 (mktemp); the check user needs to reach the file, never to write it
  if [ -z "$staged" ] || ! chmod 755 "$staged" || ! chmod -R go+rX,go-w "$tmp" \
    || ! as_check_user timeout 30 "$staged" --version >/dev/null 2>&1; then
    warn "the downloaded $name does not start on this machine ($(uname -m))"
    rm -rf "$tmp"
    return 1
  fi
  install -m 755 -o root -g root "$staged" "$cached.new" && mv "$cached.new" "$cached" || { rm -rf "$tmp"; return 1; }
  printf '%s %s\n' "$version" "$(sha256sum "$cached" | cut -d' ' -f1)" >"$meta"
  install -m 755 -o root -g root "$cached" "/usr/local/bin/$name" || { rm -rf "$tmp"; return 1; }
  rm -rf "$tmp"
}

# The body of every background loop: run the command, and run it again 5 seconds after it exits.
# The loop opens its own log, so a loop of the agent user opens it as the agent user, never as root.
# shellcheck disable=SC2016 # single quotes on purpose: this text is a script for bash -c, and its variables expand there
LC_LOOP_SCRIPT='umask 077
exec >>"$LOOP_LOG" 2>&1 || exit 1
cd "$LOOP_DIR" || exit 1
while true; do
  "$@"
  printf "[%s] %s exited with %s, restarting in 5s\n" "$(date -Is)" "$LOOP_NAME" "$?"
  sleep 5
done'

# start_loop AS NAME WORKDIR COMMAND [ARGS...]
# Starts COMMAND in a restart loop, detached. AS is root or the agent user. A loop with the same NAME that is
# already running is left alone. The command line is passed as separate arguments, never built into a string.
# The loop's output goes to a log that only its owner can read.
start_loop() {
  local as=$1 name=$2 dir=$3 marker logdir logfile
  shift 3
  marker="lifeos-loop:$name"
  if pgrep -f -- "$marker" >/dev/null 2>&1; then
    log "loop $name already running, skipped"
    return 0
  fi
  if [ "$as" = root ]; then
    logdir=/var/log/lifeos-container
    install -d -m 700 "$logdir" || return 1
    logfile=$logdir/$name.log
    : >>"$logfile" && chmod 600 "$logfile"
    env LOOP_DIR="$dir" LOOP_NAME="$name" LOOP_LOG="$logfile" setsid bash -c "$LC_LOOP_SCRIPT" "$marker" "$@" </dev/null &
  else
    [ "$as" = "$AGENT_USER" ] || die "start_loop: unknown user $as"
    logdir=$AGENT_HOME/.local/state/lifeos-container
    logfile=$logdir/$name.log
    run_as_agent install -d -m 700 "$AGENT_HOME/.local" "$AGENT_HOME/.local/state" "$logdir" \
      || { warn "loop $name not started: $AGENT_USER cannot create $logdir"; return 1; }
    # shellcheck disable=SC2016 # single quotes on purpose: $1 expands in the agent's shell, not here
    run_as_agent sh -c 'umask 077 && : >>"$1" && chmod 600 "$1"' sh "$logfile" \
      || { warn "loop $name not started: $AGENT_USER cannot write its log $logfile"; return 1; }
    run_as_agent env LOOP_DIR="$dir" LOOP_NAME="$name" LOOP_LOG="$logfile" \
      setsid bash -c "$LC_LOOP_SCRIPT" "$marker" "$@" </dev/null &
  fi
  log "loop $name started (as $as)"
}
