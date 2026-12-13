#!/bin/bash
# check-compose.sh CHECK - static checks on docker-compose.yml. Reads the file as text, so it needs no docker.
# CHECK is one of: config-volume image-pinned port-loopback cc-pin cap-drop no-new-privs limits log-rotate healthcheck all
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

# block KEY: the first "KEY:" line and the lines nested under it (indented deeper, or list items at the same depth),
# comments and empty lines left out
block() {
  awk -v k="$1" '
    !found && match($0, "^[[:space:]]*" k ":") { found = 1; ind = RLENGTH - length(k) - 1; print; next }
    found {
      if ($0 ~ /^[[:space:]]*(#|$)/) next
      match($0, /^[[:space:]]*/)
      if (RLENGTH < ind || (RLENGTH == ind && $0 !~ /^[[:space:]]*- /)) exit
      print
    }
  ' "$FILE"
}

check_cap_drop() {
  local b
  b=$(block cap_drop)
  grep -qE '^[[:space:]]*cap_drop:[[:space:]]*\[[[:space:]]*"?ALL"?[[:space:]]*\]' <<<"$b" \
    || grep -qE '^[[:space:]]*-[[:space:]]*"?ALL"?[[:space:]]*$' <<<"$b" \
    || fail "cap_drop does not drop ALL capabilities"
  b=$(block cap_add)
  grep -qE '(^[[:space:]]*-|[[,])[[:space:]]*"?(CAP_)?(ALL|SYS_ADMIN)"?[[:space:]]*($|[],])' <<<"$b" \
    && fail "cap_add gives back ALL or SYS_ADMIN"
  grep -qE '^[[:space:]]*privileged:[[:space:]]*"?true' "$FILE" && fail "the container is privileged"
  echo "PASS cap-drop"
}

check_no_new_privs() {
  grep -qE '^[[:space:]]*-[[:space:]]*"?no-new-privileges([:=](true|\$\{NO_NEW_PRIVILEGES:-true\}))?"?[[:space:]]*$' \
    <<<"$(block security_opt)" || fail "security_opt has no no-new-privileges that is on by default"
  echo "PASS no-new-privs"
}

# A limit is a positive number, or a parameter whose default is one (memory may carry a unit).
check_limits() {
  local key var
  for key in pids_limit:PIDS_LIMIT mem_limit:MEM_LIMIT cpus:CPU_LIMIT; do
    var=${key#*:}
    key=${key%%:*}
    grep -qE "^[[:space:]]+$key:[[:space:]]*\"?(\\\$\\{$var:-)?[0-9.]*[1-9][0-9.]*[bkmgBKMG]?\\}?\"?[[:space:]]*(#.*)?$" "$FILE" \
      || fail "$key is not set to a positive value (or \${$var:-<positive default>})"
  done
  echo "PASS limits"
}

check_log_rotate() {
  local b
  b=$(block logging)
  grep -qE '^[[:space:]]+max-size:[[:space:]]*"?[1-9][0-9]*[kmgKMG]"?[[:space:]]*$' <<<"$b" || fail "logging has no max-size"
  grep -qE '^[[:space:]]+max-file:[[:space:]]*"?[1-9][0-9]*"?[[:space:]]*$' <<<"$b" || fail "logging has no max-file"
  echo "PASS log-rotate"
}

check_healthcheck() {
  local b
  b=$(block healthcheck)
  [ -n "$b" ] || fail "no healthcheck"
  grep -qE '^[[:space:]]+test:.*127\.0\.0\.1/22([^0-9]|$)' <<<"$b" || fail "the healthcheck does not test port 22"
  grep -qE '^[[:space:]]+disable:[[:space:]]*true' <<<"$b" && fail "the healthcheck is disabled"
  echo "PASS healthcheck"
}

case ${1:-} in
  config-volume) check_config_volume ;;
  image-pinned) check_image_pinned ;;
  port-loopback) check_port_loopback ;;
  cc-pin) check_cc_pin ;;
  cap-drop) check_cap_drop ;;
  no-new-privs) check_no_new_privs ;;
  limits) check_limits ;;
  log-rotate) check_log_rotate ;;
  healthcheck) check_healthcheck ;;
  all)
    for c in config-volume image-pinned port-loopback cc-pin cap-drop no-new-privs limits log-rotate healthcheck; do
      "$0" "$c" || exit 1
    done
    ;;
  *) echo "usage: $0 config-volume|image-pinned|port-loopback|cc-pin|cap-drop|no-new-privs|limits|log-rotate|healthcheck|all"; exit 2 ;;
esac
