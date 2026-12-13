#!/bin/bash
# shellcheck disable=SC2046,SC2086,SC2044
# check-scripts.sh CHECK - static checks on the start-up scripts in init/. Needs no docker.
# CHECK is one of: no-name-fallback user-first pubkeys-only no-swallow no-su-interp bun-verify unknown-arch
#                  broker-example broker-no-export no-root-agent-write all
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
INIT=${INIT_DIR_UNDER_TEST:-$ROOT/init}
[ -d "$INIT" ] || { echo "FAIL: $INIT not found"; exit 2; }

fail() { echo "FAIL: $*"; exit 1; }
# every file the init runner would execute, plus the helper files it skips
runnable() { find "$INIT" -maxdepth 1 -type f -name '[0-9]*.sh' | sort; }
shell_files() { find "$INIT" -type f -name '*.sh'; }

check_no_name_fallback() {
  local hits
  hits=$(grep -nE 'AGENT_NAME|HOSTNAME|hostname' $(shell_files) || true)
  [ -z "$hits" ] || fail "a script reads a host or agent name: $hits"
  echo "PASS no-name-fallback"
}

check_user_first() {
  local first f
  first=$(runnable | head -n1)
  grep -q 'useradd' "$first" || fail "the first script ($first) does not create the user"
  for f in $(runnable); do
    [ "$f" = "$first" ] && continue
    grep -qE 'useradd' "$f" && fail "$f also creates a user"
  done
  # nothing before the creating script may touch the user: it is the first, so only check it does not run as it
  if grep -nE 's6-setuidgid|start_loop' "$first" | grep -v '^[0-9]*:[[:space:]]*#' | grep -q .; then
    fail "$first starts a process as the user before the user exists"
  fi
  echo "PASS user-first: $(basename "$first") runs first"
}

check_pubkeys_only() {
  local hits
  hits=$(grep -nE 'id_(rsa|ed25519|ecdsa|dsa)([^.a-z_]|$)' $(shell_files) || true)
  [ -z "$hits" ] || fail "a script names a private key file: $hits"
  grep -q 'PRIVATE KEY' "$INIT/10-user.sh" || fail "10-user.sh does not reject private keys"
  grep -q '/run/lifeos-container/authorized_keys' "$INIT/10-user.sh" || fail "10-user.sh does not read the mounted public key file"
  echo "PASS pubkeys-only"
}

check_no_swallow() {
  local hits
  hits=$(grep -nE '(apk add|apk upgrade|npm install|npm i |bun install|curl |wget |unzip |pip install)' $(shell_files) \
    | grep -E '>/dev/null 2>&1|2>/dev/null|&>/dev/null|>/dev/null 2>/dev/null' || true)
  [ -z "$hits" ] || fail "an install line hides its errors: $hits"
  echo "PASS no-swallow"
}

check_no_su_interp() {
  local hits
  hits=$(grep -nE '(^|[[:space:]])su[[:space:]].*-c|(bash|sh)[[:space:]]+(-[a-z]+[[:space:]]+)*-c[[:space:]]+"[^"]+\$' $(shell_files) | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)
  [ -z "$hits" ] || fail "a command string is built from variables: $hits"
  echo "PASS no-su-interp"
}

check_bun_verify() {
  local f=$INIT/35-bun.sh
  grep -qE '^BUN_VERSION=[0-9]+\.[0-9]+\.[0-9]+$' "$f" || fail "BUN_VERSION is not a pinned number"
  [ "$(grep -cE 'BUN_SHA256=[0-9a-f]{64}$' "$f")" -ge 2 ] || fail "a pinned sha256 is missing for an architecture"
  grep -q 'install_cached_binary' "$f" || fail "35-bun.sh does not go through the verifying installer"
  grep -qE 'sha256sum -c' "$INIT/.lib.sh" || fail "the installer does not verify the checksum"
  grep -qiE 'latest|bun\.sh/install' "$f" && fail "35-bun.sh fetches a moving version"
  echo "PASS bun-verify"
}

check_unknown_arch() {
  local tmp out n rc
  tmp=$(mktemp -d)
  printf '#!/bin/sh\necho riscv64\n' >"$tmp/uname"
  chmod 755 "$tmp/uname"
  # the helper must refuse an unknown architecture, print once per start, and never reach a download
  out=$(PATH="$tmp:$PATH" LC_RUN_DIR="$tmp" AGENT_USER=x AGENT_UID=1000 bash -c '. "$1"; detect_arch; echo REACHED' _ "$INIT/.lib.sh" 2>&1)
  rc=$?
  out2=$(PATH="$tmp:$PATH" LC_RUN_DIR="$tmp" AGENT_USER=x AGENT_UID=1000 bash -c '. "$1"; detect_arch; echo REACHED' _ "$INIT/.lib.sh" 2>&1)
  rm -rf "$tmp"
  [ "$rc" -ne 0 ] || fail "detect_arch did not stop on an unknown architecture"
  case $out in *REACHED*) fail "detect_arch continued on an unknown architecture" ;; esac
  n=$(printf '%s\n' "$out" | grep -c 'unsupported CPU architecture')
  [ "$n" -eq 1 ] || fail "expected one message on the first call, got $n"
  case $out2 in *unsupported*) fail "the message is repeated within one container start" ;; esac
  for f in 35-bun.sh 40-claude-code.sh 62-mux.sh; do
    grep -q '^detect_arch' "$INIT/$f" || fail "$f picks a binary without detect_arch"
  done
  echo "PASS unknown-arch: one message, no download attempt"
}

check_broker_example() {
  local f
  f=$(find "$INIT/.examples" -type f | head -n1)
  [ -n "$f" ] || fail "no broker example under init/.examples"
  [ ! -x "$f" ] || fail "the broker example is executable"
  [ -z "$(find "$INIT" -maxdepth 1 -type f -iname '*broker*')" ] || fail "a broker script sits where the runner would execute it"
  grep -nE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' "$f" | grep -vE '127\.0\.0\.1' | grep -q . && fail "the example holds an address other than 127.0.0.1"
  grep -q 'example\.org' "$f" || fail "the example host is not an example.org placeholder"
  echo "PASS broker-example"
}

check_broker_no_export() {
  local f hits
  f=$(find "$INIT/.examples" -type f | head -n1)
  [ -n "$f" ] || fail "no broker example under init/.examples"
  hits=$(grep -nE 'export[[:space:]]+[A-Z_]*(TOKEN|SECRET|PASSWORD)[A-Z_]*=' "$f" | grep -vE '_FILE=' || true)
  hits="$hits$(grep -nE '\$\(cat|<[[:space:]]*"?\$[A-Z_]*TOKEN' "$f" || true)"
  [ -z "$hits" ] || fail "the example puts a token value in the environment: $hits"
  grep -nE "printf 'export [A-Z_]*(TOKEN|SECRET)[A-Z_]*=" "$f" | grep -vE '_FILE=' | grep -q . && fail "the example exports a token value"
  echo "PASS broker-no-export"
}

# Root follows a symlink the agent placed in its own tree, so root may not write, link, copy, chown or chmod there:
# that goes through run_as_agent. Allowed as root: the home directory itself (its parent /home is root's), and
# creating /data/claude-home and giving it to the agent with chown -hR, which does not follow links.
check_no_root_agent_write() {
  local hits
  # shellcheck disable=SC2016 # regular expressions: the dollar signs are literal characters to match
  hits=$(grep -nE '(chown|chmod|install|cp|ln|mkdir|mv|touch|tee|rm|>)[^|;&]*"?\$\{?(AGENT_HOME|VOL|LIFEOS_DIR|PULSE_DIR|SKILL)' $(runnable) "$INIT/.lib.sh" \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|die |\|\| *(die|warn) )' \
    | grep -vE 'run_as_agent ' \
    | grep -vE ':(chown -h "\$AGENT_UID:\$AGENT_GID"|chmod 750) "\$AGENT_HOME"$' \
    | grep -vE ':(mkdir -p|chown -hR "\$AGENT_UID:\$AGENT_GID") "\$VOL" \|\| die ' || true)
  [ -z "$hits" ] || fail "root writes into the agent's own files (use run_as_agent): $hits"
  echo "PASS no-root-agent-write"
}

case ${1:-} in
  no-name-fallback) check_no_name_fallback ;;
  user-first) check_user_first ;;
  pubkeys-only) check_pubkeys_only ;;
  no-swallow) check_no_swallow ;;
  no-su-interp) check_no_su_interp ;;
  bun-verify) check_bun_verify ;;
  unknown-arch) check_unknown_arch ;;
  broker-example) check_broker_example ;;
  broker-no-export) check_broker_no_export ;;
  no-root-agent-write) check_no_root_agent_write ;;
  all) for c in no-name-fallback user-first pubkeys-only no-swallow no-su-interp bun-verify unknown-arch broker-example broker-no-export no-root-agent-write; do "$0" "$c" || exit 1; done ;;
  *) echo "usage: $0 no-name-fallback|user-first|pubkeys-only|no-swallow|no-su-interp|bun-verify|unknown-arch|broker-example|broker-no-export|no-root-agent-write|all"; exit 2 ;;
esac
