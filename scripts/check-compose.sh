#!/bin/bash
# check-compose.sh CHECK - static checks on docker-compose.yml. Reads the file as text, so it needs no docker.
# CHECK is one of: config-volume image-pinned port-loopback cc-pin all
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FILE=${COMPOSE_FILE_UNDER_TEST:-$ROOT/docker-compose.yml}
[ -f "$FILE" ] || { echo "FAIL: $FILE not found"; exit 2; }

fail() { echo "FAIL: $*"; exit 1; }

check_config_volume() {
  local n
  n=$(grep -cE '^[[:space:]]+-[[:space:]]*"?[^"[:space:]]+:/data(:[a-z,]+)?"?[[:space:]]*$' "$FILE")
  [ "$n" -eq 1 ] || fail "expected exactly one mount at /data, found $n"
  grep -qE '^[[:space:]]+-[[:space:]]*config:/data[[:space:]]*$' "$FILE" \
    || fail "/data must be mounted from the named volume \"config\" (not a bind or an anonymous volume)"
  # the image changes the owner of everything under /config at every start, following symlinks: no state there
  grep -qE '^[[:space:]]+-[[:space:]]*"?[^"[:space:]#]+:/config(/[^:"[:space:]]*)?(:[a-z,]+)?"?[[:space:]]*$' "$FILE" \
    && fail "something is mounted at or under /config, which the image chowns at every start"
  { grep -qE '^volumes:' "$FILE" && sed -n '/^volumes:/,$p' "$FILE" | grep -qE '^  config:'; } \
    || fail "top-level volumes: does not declare \"config\""
  echo "PASS config-volume: one named volume at /data, nothing at /config"
}

check_image_pinned() {
  local ref tag
  ref=$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$FILE" | head -n1 | tr -d '"')
  [ -n "$ref" ] || fail "no image: line"
  ref=${ref%%@*}
  tag=${ref##*/}
  case $tag in
    *:*) tag=${tag#*:} ;;
    *) fail "image \"$ref\" has no tag" ;;
  esac
  [ "$tag" != latest ] || fail "image is pinned to :latest"
  echo "PASS image-pinned: tag $tag"
}

check_port_loopback() {
  local ports bad
  ports=$(sed -n '/^[[:space:]]*ports:/,/^[[:space:]]*[a-z_]*:/p' "$FILE" | grep -E '^[[:space:]]+-' | tr -d '"')
  [ -n "$ports" ] || fail "no ports published (ssh needs one)"
  bad=$(printf '%s\n' "$ports" | grep -vE '^[[:space:]]+-[[:space:]]*127\.0\.0\.1:' || true)
  [ -z "$bad" ] || fail "port not bound to 127.0.0.1: $bad"
  echo "PASS port-loopback"
}

check_cc_pin() {
  grep -qE 'CLAUDE_CODE_VERSION:[[:space:]]*\$\{CLAUDE_CODE_VERSION:-[0-9][0-9.]*\}' "$FILE" \
    || fail "CLAUDE_CODE_VERSION is not a parameter with a pinned default"
  grep -qE 'DISABLE_AUTOUPDATER:[[:space:]]*"1"' "$FILE" || fail "DISABLE_AUTOUPDATER is not \"1\""
  echo "PASS cc-pin"
}

case ${1:-} in
  config-volume) check_config_volume ;;
  image-pinned) check_image_pinned ;;
  port-loopback) check_port_loopback ;;
  cc-pin) check_cc_pin ;;
  all) for c in config-volume image-pinned port-loopback cc-pin; do "$0" "$c" || exit 1; done ;;
  *) echo "usage: $0 config-volume|image-pinned|port-loopback|cc-pin|all"; exit 2 ;;
esac
