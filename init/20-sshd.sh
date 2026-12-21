#!/bin/bash
# 20-sshd.sh - sshd on port 22 for the agent user: keys only, restarted by a loop when it dies.
# The image's own sshd (port 2222, unprivileged, not published) keeps running, limited to 127.0.0.1 (below); this one
# runs as root so it can log in the agent user. Host keys live on the volume, so clients keep trusting the container
# across a recreate.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh

CFG=/etc/ssh/lifeos-container-sshd_config
KEYDIR=$LC_DATA/ssh_host_keys
SSHD=/usr/sbin/sshd.pam
[ -x "$SSHD" ] || SSHD=/usr/sbin/sshd
[ -x "$SSHD" ] || die "no sshd binary found"

# Root only. One key per type (ed25519, ecdsa, rsa), each made once, when it is missing.
mkdir -p "$KEYDIR" || die "could not create $KEYDIR"
{ chown -hR root:root "$KEYDIR" && chmod 700 "$KEYDIR"; } || die "could not give $KEYDIR to root"
for t in ed25519 ecdsa rsa; do
  if [ ! -e "$KEYDIR/ssh_host_${t}_key" ]; then
    ssh-keygen -q -t "$t" -N '' -f "$KEYDIR/ssh_host_${t}_key" || die "could not create the $t host key"
  fi
done
stream_local=no
permit_open=127.0.0.1:31337
rex_env=
if feature_on rex; then
  stream_local=local
  permit_open=any
  rex_env='SetEnv REX_AUTOSTART=0'
fi
{
  printf '%s\n' '# written by lifeos-container (20-sshd.sh) at every start'
  printf '%s\n' 'Port 22'
  for t in ed25519 ecdsa rsa; do
    [ -f "$KEYDIR/ssh_host_${t}_key" ] && printf 'HostKey %s\n' "$KEYDIR/ssh_host_${t}_key"
  done
  printf '%s\n' 'PermitRootLogin no' \
    'PasswordAuthentication no' \
    'KbdInteractiveAuthentication no' \
    'PubkeyAuthentication yes' \
    'AuthenticationMethods publickey' \
    'MaxAuthTries 3' \
    'AuthorizedKeysFile .ssh/authorized_keys' \
    'UsePAM yes'
  # Forwarding: only the local tunnel to the dashboard (ssh -L ...:127.0.0.1:31337, docs/FEATURES.md). No remote
  # forwards, no agent or X11 forwarding, no tun device. Unix-socket forwards are off, except with the feature
  # "rex": a Rex client reaches the Rex server through a local forward to the server's Unix socket (measured: with
  # "no" the client's connection is reset). sshd refuses that forward while PermitOpen names a TCP destination (measured too),
  # so with "rex" PermitOpen is "any": a login can then forward to any Unix socket the agent user can open and to any
  # TCP address the container reaches, which a shell over the same login can do as well. Remote forwards stay off.
  # REX_AUTOSTART=0 for every ssh login: a client that arrives while the server is restarting waits for the loop's
  # server instead of starting a second one.
  # sftp stays on below: OpenSSH's scp
  # uses the sftp protocol by default.
  printf '%s\n' 'AllowTcpForwarding local' \
    "PermitOpen $permit_open" \
    "AllowStreamLocalForwarding $stream_local" \
    'AllowAgentForwarding no' \
    'X11Forwarding no' \
    'PermitTunnel no'
  [ -n "$rex_env" ] && printf '%s\n' "$rex_env"
  printf 'AllowUsers %s\n' "$AGENT_USER"
  [ -x /usr/lib/ssh/sftp-server ] && printf '%s\n' 'Subsystem sftp /usr/lib/ssh/sftp-server'
} >"$CFG"
chmod 644 "$CFG"
"$SSHD" -t -f "$CFG" || die "the sshd config $CFG is not valid"

# The image's own sshd (s6 service svc-openssh-server, port 2222, as the image's service user) listens on every
# address by default, so another container on the same Docker network can reach it. Its config is written by the
# image's init-openssh-server-config, which runs before these scripts at every start, and the service starts after
# them (linuxserver/docker-openssh-server, tag 10.3_p1-r2-ls246; s6 order from docker-baseimage-alpine 3.24). So it
# is limited here to 127.0.0.1: nothing outside the container reaches it, and the image's readiness check
# (nc -z localhost 2222) still succeeds, so the service and the container start as before.
# Fail closed, in this order: (1) the image's config with one ListenAddress 127.0.0.1:<port> in front; (2) if that does
# not pass sshd -t, a minimal config of our own that listens on 127.0.0.1 only; (3) if neither can be put in place,
# the config is removed, so the image's sshd cannot start at all (it refuses to run without its config file).
# Writing is free of link and race tricks: the folder must be root's and writable by root only, so nobody else can
# create, replace or rename anything in it; the temp file is made by mktemp in that folder (a new regular file), gets
# its owner and mode with chown -h and chmod, and replaces the config by rename (mv), which never follows a link.
# The folder's parent, /config, belongs to the image's service user, but no process of that user runs during these
# scripts (its only service, this sshd, starts after them).
# A failure here is reported after sshd on port 22 has been started, so it never costs the login.
IMG_DIR=/config/sshd
IMG_CFG=$IMG_DIR/sshd_config
# img_port: the port the image writes into its config and checks: LISTEN_PORT, else 2222
img_port=$(env_get LISTEN_PORT)
img_port=${img_port:-2222}
# img_dir_safe: true when $IMG_DIR is a real folder of root that only root can write
img_dir_safe() {
  local owner mode
  { [ -d "$IMG_DIR" ] && [ ! -L "$IMG_DIR" ]; } || return 1
  read -r owner mode < <(stat -c '%u %a' "$IMG_DIR") || return 1
  [ "$owner" = 0 ] && [ $((8#$mode & 8#022)) -eq 0 ]
}
# img_put CONTENT_FILE: check CONTENT_FILE with sshd -t and put it in place as root:<group of the old config> 640
img_put() {
  local src=$1 tmp gid k keys=()
  for k in /config/ssh_host_keys/ssh_host_*_key; do
    [ -f "$k" ] && keys+=(-h "$k")
  done
  "$SSHD" -t -f "$src" "${keys[@]}" || return 1
  # the group the image gives the config (its service user's), so its sshd can still read it; root when there is none
  gid=0
  [ -f "$IMG_CFG" ] && [ ! -L "$IMG_CFG" ] && gid=$(stat -c %g "$IMG_CFG")
  tmp=$(mktemp "$IMG_CFG.XXXXXX") || return 1
  if ! cat "$src" >"$tmp" || ! chown -h "0:$gid" "$tmp" || ! chmod 640 "$tmp" || ! mv -f "$tmp" "$IMG_CFG"; then
    rm -f "$tmp"
    return 1
  fi
}
# limit_image_sshd: steps (1) and (2) above; prints what happened, returns 1 when neither worked
limit_image_sshd() {
  local work rc=1
  case $img_port in '' | *[!0-9]*) echo "LISTEN_PORT \"$img_port\" is not a port number"; return 1 ;; esac
  img_dir_safe || { echo "$IMG_DIR is not a folder that only root can write"; return 1; }
  work=$(mktemp -d) || { echo "no temp folder"; return 1; }
  # (1) ListenAddress first, before any Match block of the file, with its port, and the only one
  if [ -f "$IMG_CFG" ] && [ ! -L "$IMG_CFG" ]; then
    {
      printf '%s\n' '# added by lifeos-container (20-sshd.sh) at every start: loopback only' "ListenAddress 127.0.0.1:$img_port"
      grep -viE '^[[:space:]]*ListenAddress[[:space:]]|^# added by lifeos-container \(20-sshd\.sh\)' "$IMG_CFG"
    } >"$work/edited"
    img_put "$work/edited" && rc=0
  fi
  # (2) the image's config is missing, a link or not valid with the change: a minimal one of our own
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' '# written by lifeos-container (20-sshd.sh): the image config could not be limited to loopback' \
      "Port $img_port" "ListenAddress 127.0.0.1:$img_port" 'PidFile /config/sshd.pid' 'PermitRootLogin no' \
      'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'AuthorizedKeysFile .ssh/authorized_keys' >"$work/minimal"
    if img_put "$work/minimal"; then
      echo "the image's own config could not be limited, so it was replaced by a minimal config that listens on 127.0.0.1:$img_port"
      rc=2
    fi
  fi
  rm -rf "$work"
  return "$rc"
}
img_out=$(limit_image_sshd 2>&1)
img_rc=$?
img_problem=
case $img_rc in
  0) log "the image's own sshd (port $img_port) listens on 127.0.0.1 only" ;;
  2) warn "$img_out" ;;
  *)
    # (3) neither config could be put in place: without its config file the image's sshd does not start
    if [ -L "$IMG_CFG" ] || [ -e "$IMG_CFG" ]; then
      if img_dir_safe && rm -f "$IMG_CFG"; then
        img_problem="it could not be limited to 127.0.0.1 ($img_out), so its config was removed and it does not start"
      else
        img_problem="it could not be limited to 127.0.0.1 and its config could not be removed ($img_out), so other containers on the same network can reach port $img_port"
      fi
    else
      img_problem="it has no config file, so it does not start ($img_out)"
    fi
    ;;
esac

start_id=$(lc_start_id)
if [ -z "$start_id" ] || [ "$(cat "$LC_LOGIN_OK" 2>/dev/null)" != "$start_id" ]; then
  [ -z "$img_problem" ] || err "the image's own sshd (port $img_port): $img_problem"
  die "sshd on port 22 not started: 10-user.sh did not finish in this start (see its ERROR above), so the login keys may be stale or missing"
fi
start_loop root sshd / "$SSHD" -D -e -f "$CFG"
[ -z "$img_problem" ] || die "the image's own sshd (port $img_port): $img_problem"
