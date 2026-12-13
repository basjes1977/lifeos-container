#!/bin/bash
# shellcheck disable=SC2015
# boot-test.sh - start the container from this repo on an empty volume and check what the start-up scripts did.
# It needs docker with the compose plugin, and it uses a throwaway ssh key, project name, port and volume.
# Evidence (logs, state digests) goes to ./.harness/evidence and stays after the teardown.
#
#   bash scripts/boot-test.sh [--user NAME] [--features LIST|none|all] [--twice] [--recreate]
#                             [--break-cc-install] [--kill-sshd] [--stub-lifeos] [--assert NAME]...
#
# --features all    = mux,dashboard,statusline,git (sudo stays off unless you list it)
# --twice           = restart the same container once (a second start), then compare the state
# --recreate        = recreate the container on the same volume
# --stub-lifeos     = put stand-in files where Pulse and the statusline refresher would be, so the start, guard and
#                     user of the loops can be tested without a LifeOS install. The real Pulse is not tested by it.
# --assert NAMES    = scripts-exit0 sshd-nopass symlinks lifeos bun bun-arch cc-arch mux-arch no-extras mux-one
#                     sshd-listen no-screen-log dash-loopback refresher loops sudo-default safe-dir user-marker
#                     no-symlink-follow (breaks the container on purpose: give it last, or on its own)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2

USER_NAME=agent
FEATURES=
TWICE=0
RECREATE=0
BREAK_CC=0
KILL_SSHD=0
STUB=0
ASSERTS=()
while [ $# -gt 0 ]; do
  case $1 in
    --user) USER_NAME=$2; shift 2 ;;
    --features) FEATURES=$2; shift 2 ;;
    --twice) TWICE=1; shift ;;
    --recreate) RECREATE=1; shift ;;
    --break-cc-install) BREAK_CC=1; shift ;;
    --kill-sshd) KILL_SSHD=1; shift ;;
    --stub-lifeos) STUB=1; shift ;;
    --assert) ASSERTS+=("$2"); shift 2 ;;
    -h | --help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
case $FEATURES in
  none) FEATURES= ;;
  all) FEATURES=mux,dashboard,statusline,git ;;
esac
[ "${#ASSERTS[@]}" -gt 0 ] || ASSERTS=(scripts-exit0)

command -v docker >/dev/null || { echo "boot-test: docker is not installed" >&2; exit 2; }
docker compose version >/dev/null || { echo "boot-test: the docker compose plugin is missing" >&2; exit 2; }

RUN_ID=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
PROJECT=lct-$RUN_ID
EVIDENCE=$ROOT/.harness/evidence/$RUN_ID
# Inside the repo, not in the system temp directory: Colima shares only the home directory with its VM, so a key
# file bind-mounted from /tmp or /var/folders arrives in the container as an empty directory (seen on a Mac).
mkdir -p "$ROOT/.harness/work"
WORK=$(mktemp -d "$ROOT/.harness/work/run.XXXXXX")
mkdir -p "$EVIDENCE"
ssh-keygen -q -t ed25519 -N '' -C boot-test -f "$WORK/key" || exit 2
cp "$WORK/key.pub" "$WORK/authorized_keys"

export CONTAINER_NAME=$PROJECT
export AGENT_USER=$USER_NAME
export AGENT_FEATURES=$FEATURES
export AUTHORIZED_KEYS_FILE=$WORK/authorized_keys
export GIT_SAFE_DIRECTORIES=/srv/test-a,/srv/test-b
export LIFEOS_ACCEPT_RESPONSIBILITY=${LIFEOS_ACCEPT_RESPONSIBILITY:-}
PORT=0

compose() { docker compose -p "$PROJECT" "$@"; }
# shellcheck disable=SC2317,SC2329 # teardown runs through the EXIT trap, which shellcheck does not follow
# (SC2317 is the code shellcheck 0.9 uses for this, SC2329 the code from 0.11 on)
teardown() {
  compose logs --no-color >"$EVIDENCE/container.log" 2>&1
  compose down -v >/dev/null 2>&1
  rm -rf "$WORK"
  echo "boot-test: torn down $PROJECT; evidence in $EVIDENCE"
}
trap teardown EXIT

SSH_COMMON=(-o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
  -o IdentitiesOnly=yes -o "IdentityFile=$WORK/key")
as_agent() { ssh "${SSH_COMMON[@]}" -p "$PORT" "$USER_NAME@127.0.0.1" "$@"; }
in_ct() { docker exec "$PROJECT" "$@"; }
# count_procs PATTERN: matching processes, without counting the shell that runs the check
count_procs() { in_ct sh -c "ps -eo args | grep -c '[${1:0:1}]${1:1}'" 2>/dev/null; }

start_up() {
  local try
  for try in 1 2 3; do
    PORT=$((30000 + RANDOM % 20000))
    export SSH_PORT=$PORT
    compose up -d "$@" >"$EVIDENCE/up-$try.log" 2>&1 && return 0
  done
  cat "$EVIDENCE/up-3.log" >&2
  return 1
}
init_done() {
  docker logs "$PROJECT" 2>&1 | awk '/\[custom-init\] Files found, executing/ { done = 0 } /\[ls\.io-init\] done\./ { done = 1 } END { exit done ? 0 : 1 }'
}
wait_ready() {
  for _ in $(seq 1 100); do
    # sshd is up before the later scripts finish, so a login alone does not mean the start is over:
    # the image prints its "done" line after the last start-up script of the latest start.
    as_agent true 2>/dev/null && init_done && return 0
    sleep 3
  done
  echo "boot-test: no ssh login, or the start-up scripts did not finish, within 300 s" >&2
  return 1
}

# stand-ins: a listener on 127.0.0.1:31337 and a refresher that only records that it ran
stub_lifeos() {
  in_ct sh -c "mkdir -p /home/$USER_NAME/.claude/LIFEOS/PULSE /home/$USER_NAME/.claude/LIFEOS/STATUSLINE /home/$USER_NAME/.claude/LIFEOS/MEMORY/STATE"
  docker exec -i "$PROJECT" sh -c "cat >/home/$USER_NAME/.claude/LIFEOS/PULSE/pulse.ts" <<'EOF'
Bun.serve({ hostname: "127.0.0.1", port: 31337, fetch: () => new Response("stand-in") });
EOF
  docker exec -i "$PROJECT" sh -c "cat >/home/$USER_NAME/.claude/LIFEOS/STATUSLINE/Refresh.ts" <<'EOF'
import { appendFileSync } from "node:fs";
appendFileSync(`${process.env.HOME}/.claude/LIFEOS/MEMORY/STATE/refresh-ran.txt`, `${Date.now()}\n`);
EOF
  in_ct sh -c "echo stand-in >/home/$USER_NAME/.claude/LIFEOS/CONSTITUTION.md && chown -R $(in_ct id -u "$USER_NAME"):$(in_ct id -g "$USER_NAME") /home/$USER_NAME/.claude/"
}
rerun_features() {
  local s
  for s in 60-sudo.sh 61-git.sh 62-mux.sh 63-dashboard.sh 64-statusline.sh; do
    in_ct bash "/custom-cont-init.d/$s" >>"$EVIDENCE/rerun.log" 2>&1
  done
}

state_digest() {
  {
    in_ct sh -c 'ls -l /usr/local/bin | grep -v "^total "; readlink /home/*/.claude /home/*/.claude.json /home/*/.config/LIFEOS; sha256sum /home/*/.ssh/authorized_keys; /usr/sbin/sshd.pam -T -f /etc/ssh/lifeos-container-sshd_config | sort'
  } 2>&1 | sed 's/ [A-Z][a-z][a-z] [ 0-9][0-9] [0-9:]* / DATE /'
}

# no-symlink-follow: root-owned decoys, and the agent-managed paths the start-up scripts touch as root.
VICTIM=/etc/lct-victim
victim_digest() {
  in_ct sh -c "find $VICTIM -exec stat -c '%u:%g %a %s %F %n' {} + | sort; find $VICTIM -type f -exec sha256sum {} + | sort"
}
# rerun_one LABEL COMMAND...: run one start-up step as root, keep its output; fine when it exits 0 or says why it refused
rerun_one() {
  local label=$1 out rc
  shift
  out=$(in_ct "$@" 2>&1)
  rc=$?
  printf '== %s (exit %s)\n%s\n' "$label" "$rc" "$out" >>"$EVIDENCE/symlink-rerun.log"
  [ "$rc" -eq 0 ] && return 0
  printf '%s' "$out" | grep -qE '\[lifeos-container\] (ERROR|WARNING):' && return 0
  printf '%s exited %s without an ERROR or WARNING line; ' "$label" "$rc"
  return 1
}
symlink_follow_check() {
  local before after silent='' r starts vol top planted
  # the agent's directory on the volume, wherever this compose file mounts it
  vol=$(as_agent 'readlink ~/.claude') && [ -n "$vol" ] || { echo "the agent's .claude is not a link into the volume"; return 1; }
  top=$(dirname "$vol")
  as_agent "test -w '$top'" && { echo "the agent user can write the volume top $top"; return 1; }
  in_ct sh -c "umask 022 && mkdir -p $VICTIM/d-ssh $VICTIM/d-config $VICTIM/d-noext $VICTIM/d-vol \
    && for f in f-bashrc f-log f-wrapper f-vol f-user; do echo \"decoy \$f\" >$VICTIM/\$f; done \
    && : >$VICTIM/f-json && chmod 600 $VICTIM/f-json" || { echo "could not create the decoys"; return 1; }
  before=$(victim_digest)
  printf '%s\n' "$before" >"$EVIDENCE/victim-before.txt"
  # As the agent user: a link on every path that a start-up script touches as root, and links of each kind (file,
  # directory, one level down) in the agent's directory on the volume, for anything that walks it as root. A path
  # the agent cannot replace is reported, and the rest is planted anyway. ~/.ssh goes last, because this ssh login
  # needs it until then. new-profile does not exist: a root write through that link would create it.
  planted=$(as_agent "v=$VICTIM vol='$vol'
plant() { rm -rf \"\$2\" 2>/dev/null; ln -s \"\$1\" \"\$2\" 2>/dev/null && [ -L \"\$2\" ] || echo \"could not plant \$2;\"; }
mkdir -p ~/.local/state/lifeos-container ~/.claude/LIFEOS/STATUSLINE ~/.claude/LIFEOS/USER/WORK \"\$vol/lifeos-user\"
echo stand-in >~/.claude/LIFEOS/STATUSLINE/Refresh.ts
echo stand-in >~/.claude/LIFEOS/CONSTITUTION.md
plant \$v/f-bashrc ~/.bashrc
plant \$v/new-profile ~/.bash_profile
plant \$v/f-log ~/.local/state/lifeos-container/lct-probe.log
plant \$v/f-json \"\$vol/.claude.json\"
plant \$v/f-vol \"\$vol/lct-file\"
plant \$v/d-vol \"\$vol/lct-dir\"
plant \$v/f-user \"\$vol/lifeos-user/lct-file\"
plant \$v/d-noext ~/.claude/LIFEOS/USER/WORK/statusline-noext
plant \$v/f-wrapper ~/.claude/statusline-wrapper.sh
plant \$v/d-config ~/.config
plant \$v/d-ssh ~/.ssh")
  printf '%s\n' "$planted" >"$EVIDENCE/symlink-plant.log"
  # A restart runs every script; a refused login is allowed after it, so wait for the new start to finish, not for
  # ssh. The log still holds the previous start's "done" line, so first wait until a new start has begun.
  starts=$(docker logs "$PROJECT" 2>&1 | grep -c '\[custom-init\] Files found')
  compose restart >"$EVIDENCE/symlink-restart.log" 2>&1
  for _ in $(seq 1 100); do
    [ "$(docker logs "$PROJECT" 2>&1 | grep -c '\[custom-init\] Files found')" -gt "$starts" ] && init_done && break
    sleep 3
  done
  [ "$(docker logs "$PROJECT" 2>&1 | grep -c '\[custom-init\] Files found')" -gt "$starts" ] && init_done \
    || { echo "the start-up scripts did not finish within 300 s after the restart"; return 1; }
  r=$(compose logs --no-color 2>&1 | sed 's/^[^|]*| //' | awk '/\[custom-init\] Files found/ {buf=""} {buf=buf $0 "\n"} END {printf "%s", buf}')
  if printf '%s' "$r" | grep -qE '\[custom-init\] [^:]+: exited [1-9]' \
    && ! printf '%s' "$r" | grep -qE '\[lifeos-container\] (ERROR|WARNING):'; then
    silent="a script failed on the restart without an ERROR or WARNING line; "
  fi
  victim_digest >"$EVIDENCE/victim-after-restart.txt"
  # The same scripts again as root, each path guaranteed to be reached: the user and profile, the state links,
  # a loop of the agent user with its log, and the statusline feature.
  : >"$EVIDENCE/symlink-rerun.log"
  r=$(rerun_one 10-user.sh bash /custom-cont-init.d/10-user.sh)$(rerun_one 45-persist.sh bash /custom-cont-init.d/45-persist.sh)
  # shellcheck disable=SC2016 # single quotes on purpose: the container's shell, not this one, expands $AGENT_USER
  r=$r$(rerun_one start_loop bash -c '. /custom-cont-init.d/.lib.sh && start_loop "$AGENT_USER" lct-probe / echo lct-probe-output')
  r=$r$(rerun_one 64-statusline.sh env AGENT_FEATURES=statusline bash /custom-cont-init.d/64-statusline.sh)
  sleep 3
  in_ct pkill -f 'lifeos-loop:lct-probe' >/dev/null 2>&1
  after=$(victim_digest)
  printf '%s\n' "$after" >"$EVIDENCE/victim-after.txt"
  if [ "$before" != "$after" ]; then
    diff -u "$EVIDENCE/victim-before.txt" "$EVIDENCE/victim-after.txt" >"$EVIDENCE/victim.diff"
    echo "a root-owned decoy changed through an agent link (owner, mode, content or a new entry): see $EVIDENCE/victim.diff $planted"
    return 1
  fi
  [ -z "$silent$r$planted" ] || { echo "$silent$r$planted"; return 1; }
}

FAILED=0
pass() { echo "PASS $1"; }
bad() { echo "FAIL $1: $2"; FAILED=1; }

assert_one() {
  local name=$1 want_arch out
  want_arch=$(in_ct uname -m)
  case $name in
    scripts-exit0)
      local log scripts s
      log=$(compose logs --no-color 2>&1 | sed 's/^[^|]*| //' | awk '/\[custom-init\] Files found/ {buf=""} {buf=buf $0 "\n"} END {printf "%s", buf}')
      scripts=$(cd init && find . -maxdepth 1 -type f -name '[0-9]*.sh' | sed 's|^\./||' | sort)
      for s in $scripts; do
        printf '%s' "$log" | grep -q "\[custom-init\] $s: exited 0" || { bad "$name" "$s did not exit 0 on the last start"; return; }
      done
      printf '%s' "$log" | grep -q 'is not an executable file' && { bad "$name" "a script lost its execute bit"; return; }
      pass "$name"
      ;;
    sshd-nopass)
      in_ct /usr/sbin/sshd.pam -T -f /etc/ssh/lifeos-container-sshd_config | grep -qx 'passwordauthentication no' || { bad "$name" "sshd -T does not say passwordauthentication no"; return; }
      ssh "${SSH_COMMON[@]}" -o PreferredAuthentications=password -o PubkeyAuthentication=no -p "$PORT" "$USER_NAME@127.0.0.1" true 2>/dev/null && { bad "$name" "a password login worked"; return; }
      pass "$name"
      ;;
    symlinks)
      for p in .claude .claude.json .config/LIFEOS; do
        # shellcheck disable=SC2088 # the tilde is message text for the reader and must stay literal
        as_agent "[ -L ~/$p ] && readlink ~/$p | grep -q '^/data/'" || { bad "$name" "~/$p is not a link into /data"; return; }
      done
      pass "$name"
      ;;
    sshd-listen)
      out=$(in_ct sh -c "netstat -ltn | awk '\$4 ~ /:22\$/ {print \$4}'")
      [ -n "$out" ] && as_agent true && pass "$name" || bad "$name" "nothing listens on port 22, or no ssh login works"
      ;;
    lifeos) as_agent 'command -v lifeos' >/dev/null && pass "$name" || bad "$name" "lifeos is not on PATH" ;;
    bun) as_agent 'bun --version' >/dev/null && pass "$name" || bad "$name" "bun does not run" ;;
    bun-arch)
      as_agent 'bun --version' >/dev/null || { bad "$name" "bun does not run on $want_arch"; return; }
      in_ct sh -c 'cat /data/bin/bun.meta' >/dev/null && pass "$name ($want_arch)" || bad "$name" "no bun cache record"
      ;;
    cc-arch)
      # shellcheck disable=SC2016 # single quotes on purpose: the remote shell, not this one, must expand $(command -v claude)
      out=$(as_agent 'readlink -f "$(command -v claude)"')
      case $want_arch in
        x86_64) case $out in *linux-x64-musl*) ;; *) bad "$name" "path $out is not the x64 build"; return ;; esac ;;
        aarch64) case $out in *linux-arm64-musl*) ;; *) bad "$name" "path $out is not the arm64 build"; return ;; esac ;;
      esac
      as_agent 'claude --version' >/dev/null && pass "$name ($want_arch)" || bad "$name" "claude --version failed"
      ;;
    mux-arch) as_agent 'herdr --version' >/dev/null && pass "$name ($want_arch)" || bad "$name" "herdr does not run on $want_arch" ;;
    no-extras)
      out=$(in_ct sh -c "ps -eo args | grep -E '[h]erdr|[p]ulse.ts|[R]efresh.ts|[s]tatusline-refresh|[l]ifeos-loop:' | grep -v 'lifeos-loop:sshd'")
      [ -z "$out" ] && pass "$name" || bad "$name" "optional processes running: $out"
      ;;
    mux-one)
      out=$(in_ct sh -c "ps -eo user,args | grep '[h]erdr server' | grep -v 'lifeos-loop:'")
      [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { bad "$name" "expected one herdr server, got: $out"; return; }
      printf '%s' "$out" | grep -q '^root' && { bad "$name" "the herdr server runs as root"; return; }
      pass "$name"
      ;;
    no-screen-log)
      out=$(in_ct sh -c "find / -xdev -type f \( -name 'herdr*.log' -o -name '*screen*.log' -o -path '*/lifeos-container/*.log' \) -perm /077 2>/dev/null")
      [ -z "$out" ] && pass "$name" || bad "$name" "log readable by others: $out"
      ;;
    dash-loopback)
      # the dashboard needs a few seconds after its loop starts before it listens
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        out=$(in_ct sh -c "netstat -ltn | awk '\$4 ~ /:31337\$/ {print \$4}'")
        [ -n "$out" ] && break
        sleep 3
      done
      [ "$out" = 127.0.0.1:31337 ] || { bad "$name" "pulse listens on: ${out:-nothing}"; return; }
      grep -q '31337' docker-compose.yml && { bad "$name" "the compose file mentions the dashboard port"; return; }
      pass "$name"
      ;;
    refresher)
      as_agent 'test -x ~/.claude/statusline-wrapper.sh' || { bad "$name" "wrapper not installed"; return; }
      # count the loop script itself, not the supervisor that carries its path as an argument
      [ "$(in_ct sh -c "ps -eo args | grep -c '^bash /custom-cont-init.d/.feature/statusline-refresh-loop'")" -eq 1 ] || { bad "$name" "expected one refresher loop"; return; }
      sleep 75
      [ "$(as_agent 'wc -l < ~/.claude/LIFEOS/MEMORY/STATE/refresh-ran.txt' 2>/dev/null || echo 0)" -ge 1 ] && pass "$name" || bad "$name" "the refresher has not run"
      ;;
    loops)
      local l
      for l in herdr pulse statusline-refresh; do
        [ "$(count_procs "lifeos-loop:$l")" -eq 1 ] || { bad "$name" "loop $l: expected exactly one, got $(count_procs "lifeos-loop:$l")"; return; }
        in_ct sh -c "ps -eo user,args | grep '[l]ifeos-loop:$l' | grep -q '^root'" && { bad "$name" "loop $l runs as root"; return; }
      done
      pass "$name"
      ;;
    sudo-default)
      if printf ',%s,' "$FEATURES" | grep -q ',sudo,'; then
        as_agent 'sudo -n true' || { bad "$name" "sudo is on but does not work"; return; }
        compose logs --no-color 2>&1 | grep -q 'feature sudo is ON' || { bad "$name" "no warning in the start log"; return; }
      else
        as_agent 'sudo -n true' 2>/dev/null && { bad "$name" "sudo works with the feature off"; return; }
      fi
      pass "$name"
      ;;
    safe-dir)
      out=$(in_ct git config --system --get-all safe.directory | sort | tr '\n' ' ')
      [ "$out" = "/srv/test-a /srv/test-b " ] && pass "$name" || bad "$name" "safe.directory is: $out"
      ;;
    user-marker) as_agent 'test -e ~/.config/LIFEOS/boot-test-marker' && pass "$name" || bad "$name" "the USER tree marker is gone" ;;
    no-symlink-follow)
      out=$(symlink_follow_check) && pass "$name" || bad "$name" "$out"
      ;;
    *) bad "$name" "unknown assertion" ;;
  esac
}

start_up || exit 1
wait_ready || exit 1
[ "$STUB" -eq 1 ] && { stub_lifeos; rerun_features; }
as_agent 'echo marker >~/.config/LIFEOS/boot-test-marker'
state_digest >"$EVIDENCE/state-before.txt"

if [ "$TWICE" -eq 1 ]; then
  compose restart >"$EVIDENCE/restart.log" 2>&1
  wait_ready || exit 1
  [ "$STUB" -eq 1 ] && rerun_features
  state_digest >"$EVIDENCE/state-after.txt"
  diff -u "$EVIDENCE/state-before.txt" "$EVIDENCE/state-after.txt" >"$EVIDENCE/state.diff" && pass "second-start-same-state" || bad "second-start-same-state" "see $EVIDENCE/state.diff"
fi
if [ "$RECREATE" -eq 1 ]; then
  start_up --force-recreate || exit 1
  wait_ready || exit 1
  [ "$STUB" -eq 1 ] && rerun_features
fi
if [ "$KILL_SSHD" -eq 1 ]; then
  in_ct pkill -f lifeos-container-sshd_config
  sleep 2
  gone=1
  for _ in $(seq 1 30); do
    as_agent true 2>/dev/null && { gone=0; break; }
    sleep 2
  done
  [ "$gone" -eq 0 ] && pass "sshd-restarted" || bad "sshd-restarted" "no ssh login within 60 s after the kill"
fi
if [ "$BREAK_CC" -eq 1 ]; then
  in_ct env CLAUDE_CODE_VERSION=0.0.0-does-not-exist bash /custom-cont-init.d/40-claude-code.sh >"$EVIDENCE/break-cc.log" 2>&1
  as_agent 'claude --version' >/dev/null && grep -q 'WARNING' "$EVIDENCE/break-cc.log" && pass "break-cc-install" || bad "break-cc-install" "no working claude after a failed install, or no warning"
fi

for a in "${ASSERTS[@]}"; do assert_one "$a"; done
exit "$FAILED"
