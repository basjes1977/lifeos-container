#!/bin/bash
# 66-rex.sh - feature "rex": the Rex server (https://www.superlogical.com/rex), one personal server as the agent
# user, so a Rex client (Mac, iPhone, iPad) opens this container's sessions over the ssh login that already exists:
# in the client, add the host ssh://<agent user>@<host>:<ssh port>. The server listens on Unix sockets only and this
# script opens no port. 20-sshd.sh widens forwarding for it (a Rex client forwards to the server's Unix socket).
# Rex is proprietary software in its own right (not MIT). The package also adds a locked system account "rex", an
# ssh client setting (/etc/ssh/ssh_config.d/50-rex.conf) and OpenRC scripts that nothing here uses; its install
# scripts run as root, so read them again (apk's .pre-install and .post-*) whenever the pin moves.
# The package is pinned by version and sha256 per architecture, and fetched by its full URL: the apk repository
# lists only its newest version, so a version pin there would break at the next release.
set -u
# shellcheck source=/dev/null
. /custom-cont-init.d/.lib.sh
feature_on rex || exit 0
[ "$AGENT_USER" != rex ] || die "feature rex: the agent user cannot be called rex, the package has an account of that name"
detect_arch

REX_VERSION=1.0.1-r0
case $ARCH in
  x86_64) REX_SHA256=b884786fc844c43e8d1fa3685db8b985cd71d137f83e20fd11a875f0d90ce18c ;;
  # not verified: the aarch64 package has not been run here
  aarch64) REX_SHA256=3dad81267b14bb35bbbb4458fa245417f8c322002d837adacefda48d4a3c3bdf ;;
esac
REX_URL=https://pkgs.superlogical.com/rex/apk/stable/$ARCH/rex-$REX_VERSION.apk
REX_APK=$LC_BIN_CACHE/rex-$REX_VERSION-$ARCH.apk

# rex_apk_ok: true when the cached package is a plain file with the pinned checksum
rex_apk_ok() {
  [ -f "$REX_APK" ] && [ ! -L "$REX_APK" ] \
    && printf '%s  %s\n' "$REX_SHA256" "$REX_APK" | sha256sum -c - >/dev/null 2>&1
}

if [ "$(apk info -e -v rex 2>/dev/null)" != "rex-$REX_VERSION" ]; then
  if ! { mkdir -p "$LC_BIN_CACHE" && chown root:root "$LC_BIN_CACHE" && chmod 700 "$LC_BIN_CACHE"; }; then
    die "could not prepare $LC_BIN_CACHE"
  fi
  if ! rex_apk_ok; then
    log "downloading rex $REX_VERSION"
    rm -f "$REX_APK" "$REX_APK.new"
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 300 -o "$REX_APK.new" "$REX_URL" \
      || { rm -f "$REX_APK.new"; die "download of rex from $REX_URL failed"; }
    mv "$REX_APK.new" "$REX_APK"
    if ! rex_apk_ok; then
      rm -f "$REX_APK"
      die "checksum of the rex download does not match the pinned value; not installing it"
    fi
  fi
  # Its one dependency comes from the Alpine repositories first, with apk's normal signature check.
  ensure_pkgs linux-pam || die "linux-pam, which rex needs, was not installed"
  # --allow-untrusted: the file was just checked against the pinned sha256 above, which names this exact package;
  # the vendor's signing key is not installed, so apk would otherwise refuse a package from outside its repositories.
  # --no-network: the flag covers the whole transaction, so apk may fetch nothing while it is set.
  apk add --no-network --allow-untrusted "$REX_APK" || die "apk could not install rex $REX_VERSION"
  # packages of earlier pins
  find "$LC_BIN_CACHE" -maxdepth 1 -type f -name 'rex-*.apk' ! -name "rex-$REX_VERSION-$ARCH.apk" -delete
fi
# the check runs as an unprivileged user and may not start a server of its own
rex_out=$(as_check_user env REX_AUTOSTART=0 timeout 30 /usr/bin/rex version 2>&1) \
  || die "the installed rex does not start on this machine ($(uname -m)): $rex_out"

# No Rex device policy is written: the pinned release has no such command (`rex server device-policy` is unknown
# in 1.0.1), so a policy file could not be checked. The server below starts with no network listener; the agent
# user can start Rex another way, as it can start any program.

# One personal server in the foreground, as the agent user, on Rex's own default Unix socket, so `rex` over ssh as
# the agent user finds this server and starts no second one. Its log goes to the loop's log (mode 600).
start_loop "$AGENT_USER" rex "$AGENT_HOME" /usr/bin/rex server run --log-max-size 50MiB
