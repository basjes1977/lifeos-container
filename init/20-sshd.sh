#!/bin/bash
# 20-sshd.sh - sshd on port 22 for the agent user: keys only, restarted by a loop when it dies.
# The image's own sshd (port 2222, unprivileged, not published) stays as it is; this one runs as root so it can
# log in the agent user. Host keys live on the volume, so clients keep trusting the container across a recreate.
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
  # Forwarding: only the local tunnel to the dashboard (ssh -L ...:127.0.0.1:31337, docs/MAC.md). No remote
  # forwards, no Unix-socket forwards, no agent or X11 forwarding, no tun device. sftp stays on below: OpenSSH's scp
  # uses the sftp protocol by default.
  printf '%s\n' 'AllowTcpForwarding local' \
    'PermitOpen 127.0.0.1:31337' \
    'AllowStreamLocalForwarding no' \
    'AllowAgentForwarding no' \
    'X11Forwarding no' \
    'PermitTunnel no'
  printf 'AllowUsers %s\n' "$AGENT_USER"
  [ -x /usr/lib/ssh/sftp-server ] && printf '%s\n' 'Subsystem sftp /usr/lib/ssh/sftp-server'
} >"$CFG"
chmod 644 "$CFG"
"$SSHD" -t -f "$CFG" || die "the sshd config $CFG is not valid"
start_loop root sshd / "$SSHD" -D -e -f "$CFG"
