#!/bin/bash
# shellcheck disable=SC2015
# boot-test.sh - start the container from this repo on an empty volume and check what the start-up scripts did.
# It needs docker with the compose plugin, and it uses a throwaway ssh key, project name, port and volume.
# Evidence (logs, state digests) goes to ./.harness/evidence and stays after the teardown.
#
#   bash scripts/boot-test.sh [--user NAME] [--features LIST|none|all] [--twice] [--recreate]
#                             [--break-cc-install] [--kill-sshd] [--stub-lifeos] [--assert NAME]...
#
# --features all    = mux,dashboard,statusline,git,commonbook (sudo and rex stay off unless you list them)
# --twice           = restart the same container once (a second start), then compare the state
# --recreate        = recreate the container on the same volume
# --stub-lifeos     = put stand-in files where Pulse and the statusline refresher would be, so the start, guard and
#                     user of the loops can be tested without a LifeOS install. The real Pulse is not tested by it.
# --assert NAMES    = scripts-exit0 sshd-nopass symlinks lifeos zsh bun bun-arch cc-arch mux-arch no-extras mux-one
#                     rex-arch rex-one rex-local rex-ssh (all four need --features rex, and network for the
#                     package; rex-ssh is a Rex client inside the container, over ssh to the container itself)
#                     sshd-listen no-screen-log dash-loopback refresher loops sudo-default safe-dir user-marker
#                     no-symlink-follow (breaks the container on purpose: give it last, or on its own)
#                     caps no-new-privs limits (also runs scripts-exit0) health (stops sshd for a while and
#                     starts it again) sshd-restrict net-closed (both need --features dashboard --stub-lifeos)
#                     lifeos-pin (needs LifeOS not placed, and network for its last leg) key-fail-closed (restarts
#                     the container four times) cc-unlocked-refused sibling-closed (starts a throwaway container on the
#                     same network) login-caps listeners second-start-same-state (with --twice; reported by it)
#                     lifeos-placed (needs LIFEOS_ACCEPT_RESPONSIBILITY=yes and network)
#                     lifeos-update (an older LifeOS on the volume: left alone, put back, updated. On its own; needs
#                     LIFEOS_ACCEPT_RESPONSIBILITY=yes, network, about 15 GB of free disk and some 15 minutes)
#                     imap-addon (docs/ADD-ONS.md: needs LIFEOS_ACCEPT_RESPONSIBILITY=yes and network; starts a
#                     throwaway GreenMail on the test network) commonbook-addon (needs --features commonbook and
#                     network; builds and starts a throwaway Commonbook on the test network, indexes public GitHub
#                     repositories without a token unless LCT_GITHUB_TOKEN is set)
# NO_NEW_PRIVILEGES from the environment (true when unset) is passed to the container; with --features sudo,
# sudo-default expects sudo to work only when it is false.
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
    -h | --help) sed -n '2,31p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
case $FEATURES in
  none) FEATURES= ;;
  all) FEATURES=mux,dashboard,statusline,git,commonbook ;;
esac
[ "${#ASSERTS[@]}" -gt 0 ] || ASSERTS=(scripts-exit0)

command -v docker >/dev/null || { echo "boot-test: docker is not installed" >&2; exit 2; }
docker compose version >/dev/null || { echo "boot-test: the docker compose plugin is missing" >&2; exit 2; }

# lifeos-update is checked before anything is created
case " ${ASSERTS[*]} " in
  *" lifeos-update "*)
    [ "${#ASSERTS[@]}" -eq 1 ] || { echo "boot-test: run --assert lifeos-update on its own" >&2; exit 2; }
    [ "${LIFEOS_ACCEPT_RESPONSIBILITY:-}" = yes ] \
      || { echo "boot-test: lifeos-update installs LifeOS; run it with LIFEOS_ACCEPT_RESPONSIBILITY=yes" >&2; exit 2; }
    # the first start must leave the volume without LifeOS; the assert starts the container again with the yes
    LIFEOS_ACCEPT_RESPONSIBILITY=
    ;;
esac

RUN_ID=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
PROJECT=lct-$RUN_ID
EVIDENCE=$ROOT/.harness/evidence/$RUN_ID
# Inside the repo, not in the system temp directory: Colima shares only the home directory with its VM, so a key
# file bind-mounted from /tmp or /var/folders arrives in the container as an empty directory (seen on a Mac).
mkdir -p "$ROOT/.harness/work"
WORK=$(mktemp -d "$ROOT/.harness/work/run.XXXXXX")
# Logs can hold a token (LCT_GITHUB_TOKEN reaches Commonbook's sync container), so only this user reads them.
mkdir -p "$EVIDENCE" && chmod 700 "$ROOT/.harness/evidence" "$EVIDENCE" || exit 2
ssh-keygen -q -t ed25519 -N '' -C boot-test -f "$WORK/key" || exit 2
cp "$WORK/key.pub" "$WORK/authorized_keys"

export CONTAINER_NAME=$PROJECT
export AGENT_USER=$USER_NAME
export AGENT_FEATURES=$FEATURES
export AUTHORIZED_KEYS_FILE=$WORK/authorized_keys
export GIT_SAFE_DIRECTORIES=/srv/test-a,/srv/test-b
export LIFEOS_ACCEPT_RESPONSIBILITY=${LIFEOS_ACCEPT_RESPONSIBILITY:-}
# empty: the pinned version, whatever a local .env says
export LIFEOS_VERSION=
# Set here, so a value in a local .env cannot change what the asserts expect without the test knowing.
export NO_NEW_PRIVILEGES=${NO_NEW_PRIVILEGES:-true}
# Empty, whatever a local .env says: the start must install Claude Code from the lock.
export CLAUDE_CODE_ALLOW_UNLOCKED=
case $NO_NEW_PRIVILEGES in
  0 | f | F | false | FALSE | False) NNP_ON=0 ;;
  *) NNP_ON=1 ;;
esac
PORT=0

# Only the compose file of this repository: without -f, Docker Compose also reads a docker-compose.override.yml, and
# one that names an existing volume makes the throwaway copy start on it and write into it (measured).
compose() { docker compose -f "$ROOT/docker-compose.yml" -p "$PROJECT" "$@"; }
# What the add-on asserts start next to the container, on its network; removed before the network goes.
EXTRA_CONTAINERS=()
CB_PROJECT=
CB_FILES=()
CB_IMAGE=
cb_compose() { docker compose -p "$CB_PROJECT" "${CB_FILES[@]}" "$@"; }
# shellcheck disable=SC2317,SC2329 # teardown runs through the EXIT trap, which shellcheck does not follow
# (SC2317 is the code shellcheck 0.9 uses for this, SC2329 the code from 0.11 on)
teardown() {
  local c
  for c in ${EXTRA_CONTAINERS[@]+"${EXTRA_CONTAINERS[@]}"}; do
    docker logs "$c" >"$EVIDENCE/$c.log" 2>&1
    docker rm -f -v "$c" >/dev/null 2>&1
  done
  if [ -n "$CB_PROJECT" ]; then
    cb_compose logs --no-color >"$EVIDENCE/commonbook.log" 2>&1
    cb_compose down -v --remove-orphans >/dev/null 2>&1
    docker image rm "$CB_IMAGE" >/dev/null 2>&1
  fi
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
# ct_inspect FORMAT: one value from the container's settings and state, through a Go template
ct_inspect() { docker inspect -f "$1" "$PROJECT"; }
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
  for s in 60-sudo.sh 61-git.sh 62-mux.sh 63-dashboard.sh 64-statusline.sh 65-commonbook.sh; do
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

# cc-lock: Claude Code came from the lock file (every package has an integrity hash), npm ran as an
# unprivileged uid (the install record is written by init/40-claude-code.sh from the owner of what npm created, and the
# script refuses uid 0), the installed copy is the locked one and belongs to root, and claude starts for the agent.
assert_cc_lock() {
  local name=cc-lock out ver
  # shellcheck disable=SC2016 # the script runs inside the container; its variables expand there
  out=$(in_ct sh -c '
    r=/usr/local/lib/claude-code; l=/custom-cont-init.d/.claude-code/package-lock.json
    info=$(cat $r/.lifeos-install 2>/dev/null) || { echo "no install record in $r"; exit 1; }
    uid=${info#npm_uid=}; uid=${uid%% *}
    case $uid in "" | *[!0-9]* | 0) echo "npm ran as uid \"$uid\" (record: $info)"; exit 1 ;; esac
    case $info in *" mode=lock "*) ;; *) echo "not a lock install (record: $info)"; exit 1 ;; esac
    n_pkg=$(grep -c "^ *.node_modules/" $l); n_int=$(grep -c .integrity.: $l)
    [ "$n_pkg" -ge 3 ] && [ "$n_pkg" = "$n_int" ] || { echo "lock has $n_pkg packages and $n_int integrity entries"; exit 1; }
    grep -q claude-code-linux-x64-musl $l && grep -q claude-code-linux-arm64-musl $l || { echo "the lock lacks a musl platform package"; exit 1; }
    cmp -s $l $r/package-lock.json || { echo "the installed lock differs from the one in the repo"; exit 1; }
    want=$(sed -n "/\"node_modules\/@anthropic-ai\/claude-code\": {/,/\"version\"/s/.*\"version\": \"\([^\"]*\)\".*/\1/p" $l | head -n1)
    have=$(sed -n "s/^ *\"version\": *\"\([^\"]*\)\".*/\1/p" $r/node_modules/@anthropic-ai/claude-code/package.json | head -n1)
    [ -n "$want" ] && [ "$want" = "$have" ] || { echo "installed version \"$have\" is not the locked \"$want\""; exit 1; }
    [ -z "$(find $r ! -user root | head -n1)" ] || { echo "files under $r not owned by root"; exit 1; }
    echo "$want"
  ') || { bad "$name" "$out"; return; }
  ver=$out
  out=$(as_agent 'claude --version' 2>&1)
  case $out in
    *"$ver"*) pass "$name ($ver)" ;;
    *) bad "$name" "claude --version reports \"$out\", not $ver" ;;
  esac
}

# caps: the capabilities docker-compose.yml gives back after `cap_drop: [ALL]`. A change to cap_add must change this
# list too, on purpose. CAP_NAMES is indexed by capability number (linux/capability.h, man 7 capabilities).
WANT_CAPS="CHOWN DAC_OVERRIDE FOWNER SETUID SETGID KILL NET_BIND_SERVICE SYS_CHROOT"
CAP_NAMES=(CHOWN DAC_OVERRIDE DAC_READ_SEARCH FOWNER FSETID KILL SETGID SETUID SETPCAP LINUX_IMMUTABLE
  NET_BIND_SERVICE NET_BROADCAST NET_ADMIN NET_RAW IPC_LOCK IPC_OWNER SYS_MODULE SYS_RAWIO SYS_CHROOT SYS_PTRACE
  SYS_PACCT SYS_ADMIN SYS_BOOT SYS_NICE SYS_RESOURCE SYS_TIME SYS_TTY_CONFIG MKNOD LEASE AUDIT_WRITE AUDIT_CONTROL
  SETFCAP MAC_OVERRIDE MAC_ADMIN SYSLOG WAKE_ALARM BLOCK_SUSPEND AUDIT_READ PERFMON BPF CHECKPOINT_RESTORE)
sorted_words() { tr ' ,' '\n' | sed -e '/^$/d' -e 's/^CAP_//' | sort | tr '\n' ' '; }
assert_caps() {
  local name=caps hex mask i have=() want inspect_add inspect_drop
  want=$(sorted_words <<<"$WANT_CAPS")
  inspect_drop=$(ct_inspect '{{json .HostConfig.CapDrop}}' | tr -d '[]"' | sorted_words)
  [ "$inspect_drop" = "ALL " ] || { bad "$name" "cap_drop is \"$inspect_drop\", not ALL"; return; }
  inspect_add=$(ct_inspect '{{json .HostConfig.CapAdd}}' | tr -d '[]"' | sorted_words)
  [ "$inspect_add" = "$want" ] || { bad "$name" "cap_add is \"$inspect_add\", expected \"$want\""; return; }
  hex=$(in_ct sh -c "sed -n 's/^CapBnd:[[:space:]]*//p' /proc/1/status")
  case $hex in '' | *[!0-9a-fA-F]*) bad "$name" "no CapBnd line in /proc/1/status"; return ;; esac
  mask=$((16#$hex))
  for i in $(seq 0 63); do
    if (((mask >> i) & 1)); then have+=("${CAP_NAMES[$i]:-bit$i}"); fi
  done
  [ "$(sorted_words <<<"${have[*]}")" = "$want" ] && pass "$name ($want)" \
    || bad "$name" "bounding set of pid 1 is \"${have[*]}\" (CapBnd $hex), expected \"$want\""
}

# no-new-privs: the flag the kernel reports for pid 1 and for an ssh login, against NO_NEW_PRIVILEGES.
assert_nnp() {
  local name=no-new-privs pid1 login
  pid1=$(in_ct cat /proc/1/status | awk '/^NoNewPrivs:/ {print $2}')
  login=$(as_agent 'cat /proc/self/status' | awk '/^NoNewPrivs:/ {print $2}')
  [ "$pid1" = "$NNP_ON" ] && [ "$login" = "$NNP_ON" ] && pass "$name ($NNP_ON)" \
    || bad "$name" "NoNewPrivs is ${pid1:-missing} for pid 1 and ${login:-missing} for a login, expected $NNP_ON (NO_NEW_PRIVILEGES=$NO_NEW_PRIVILEGES)"
}

# limits: the container's settings show a process, memory and CPU limit; then every start-up script must have exited 0 under them.
assert_limits() {
  local name=limits pids mem cpus v
  read -r pids mem cpus < <(ct_inspect '{{json .HostConfig.PidsLimit}} {{json .HostConfig.Memory}} {{json .HostConfig.NanoCpus}}')
  for v in "$pids" "$mem" "$cpus"; do
    case $v in '' | *[!0-9]* | 0) bad "$name" "a limit is missing: pids $pids, memory $mem, nano-cpus $cpus"; return ;; esac
  done
  pass "$name (pids $pids, memory $mem bytes, nano-cpus $cpus)"
  assert_one scripts-exit0
}

# health: healthy while sshd answers; unhealthy once sshd and its restart loop are gone; sshd is started again after.
health_status() { ct_inspect '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}'; }
wait_health() {
  local want=$1 st=''
  for _ in $(seq 1 60); do
    st=$(health_status)
    [ "$st" = "$want" ] && return 0
    sleep 3
  done
  echo "$st"
  return 1
}
assert_health() {
  local name=health st went_unhealthy=1
  st=$(wait_health healthy) || { bad "$name" "status \"$st\", not healthy within 180 s while sshd runs"; return; }
  # the loop first, or it starts sshd again within 5 s
  in_ct pkill -f 'lifeos-loop:sshd'
  in_ct pkill -f lifeos-container-sshd_config
  st=$(wait_health unhealthy) || went_unhealthy=0
  in_ct bash /custom-cont-init.d/20-sshd.sh >>"$EVIDENCE/health-restart.log" 2>&1
  [ "$went_unhealthy" -eq 1 ] || { bad "$name" "status \"$st\", not unhealthy within 180 s after sshd was stopped"; return; }
  st=$(wait_health healthy) || { bad "$name" "status \"$st\", not healthy again within 180 s after sshd was started again"; return; }
  pass "$name (healthy, unhealthy without sshd, healthy again)"
}

# fwd_to PORT: a direct-tcpip channel through the agent's login to 127.0.0.1:PORT in the container (ssh -W), with an
# HTTP request on it; prints what came back and ssh's own messages. LogLevel=INFO comes first because ssh keeps the
# first value it gets, and sshd's "administratively prohibited" refusal is shown only from INFO up.
fwd_to() {
  { printf 'GET / HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n'; sleep 3; } \
    | ssh -o LogLevel=INFO "${SSH_COMMON[@]}" -o ConnectTimeout=10 -p "$PORT" -W "127.0.0.1:$1" "$USER_NAME@127.0.0.1" 2>&1
}
# forwards_closed: port 22 inside the container always answers with "SSH-2.0", so a forward to it that worked
# would show that line; it must be refused by sshd instead. A remote forward must be refused before the command runs.
forwards_closed() {
  local out rc
  # with the feature rex, PermitOpen is "any" (init/20-sshd.sh), so a local TCP forward is not refused
  out=prohibited
  printf ',%s,' "$FEATURES" | grep -q ',rex,' || out=$(fwd_to 22)
  case $out in
    *SSH-2.0*) echo "a forward to 127.0.0.1:22 reached the ssh server inside the container"; return 1 ;;
    *prohibited*) ;;
    *) echo "a forward to 127.0.0.1:22 failed without sshd refusing it: $out"; return 1 ;;
  esac
  out=$(ssh "${SSH_COMMON[@]}" -o ExitOnForwardFailure=yes -p "$PORT" -R 127.0.0.1:31338:127.0.0.1:22 \
    "$USER_NAME@127.0.0.1" 'echo lct-remote-forward-open' 2>&1)
  rc=$?
  case $out in
    *lct-remote-forward-open*) echo "a remote forward was accepted"; return 1 ;;
    *"remote port forwarding failed"*) [ "$rc" -ne 0 ] || { echo "ssh exited 0 after a refused remote forward"; return 1; } ;;
    *) echo "the remote forward failed without sshd refusing it (exit $rc): $out"; return 1 ;;
  esac
  # a remote Unix-socket forward: refused with and without the feature rex (which allows only the local direction)
  out=$(ssh "${SSH_COMMON[@]}" -o ExitOnForwardFailure=yes -p "$PORT" -R "/tmp/lct-remote-$RUN_ID.sock:127.0.0.1:22" \
    "$USER_NAME@127.0.0.1" 'echo lct-remote-forward-open' 2>&1)
  case $out in
    *lct-remote-forward-open*) echo "a remote Unix-socket forward was accepted"; return 1 ;;
    *"remote port forwarding failed"*) ;;
    *) echo "the remote Unix-socket forward failed without sshd refusing it: $out"; return 1 ;;
  esac
}
# wait_dashboard: true once something listens on 127.0.0.1:31337 in the container (the stand-in from --stub-lifeos)
wait_dashboard() {
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ "$(in_ct sh -c "netstat -ltn | awk '\$4 == \"127.0.0.1:31337\"' | wc -l")" -ge 1 ] && return 0
    sleep 3
  done
  return 1
}

# sshd-restrict: the options sshd runs with, the one allowed forward, the refused ones, and scp (sftp) both ways.
assert_sshd_restrict() {
  local name=sshd-restrict cfg want out probe po='permitopen 127.0.0.1:31337' sl='allowstreamlocalforwarding no'
  if printf ',%s,' "$FEATURES" | grep -q ',rex,'; then po='permitopen any' sl='allowstreamlocalforwarding local'; fi
  cfg=$(in_ct /usr/sbin/sshd.pam -T -f /etc/ssh/lifeos-container-sshd_config) || { bad "$name" "sshd -T failed"; return; }
  for want in 'authenticationmethods publickey' 'maxauthtries 3' 'allowtcpforwarding local' \
    "$po" "$sl" 'allowagentforwarding no' 'x11forwarding no' \
    'permittunnel no'; do
    grep -qxF "$want" <<<"$cfg" || { bad "$name" "sshd -T does not say: $want"; return; }
  done
  wait_dashboard || { bad "$name" "nothing listens on 127.0.0.1:31337 (run with --features dashboard --stub-lifeos)"; return; }
  out=$(fwd_to 31337)
  case $out in *stand-in*) ;; *) bad "$name" "the forward to 127.0.0.1:31337 did not reach the dashboard: $out"; return ;; esac
  out=$(forwards_closed) || { bad "$name" "$out"; return; }
  probe="lct-scp-$RUN_ID-$RANDOM"
  printf '%s\n' "$probe" >"$WORK/scp-probe"
  scp -q "${SSH_COMMON[@]}" -P "$PORT" "$WORK/scp-probe" "$USER_NAME@127.0.0.1:lct-scp-probe" \
    || { bad "$name" "scp to the container failed"; return; }
  scp -q "${SSH_COMMON[@]}" -P "$PORT" "$USER_NAME@127.0.0.1:lct-scp-probe" "$WORK/scp-back" \
    || { bad "$name" "scp from the container failed"; return; }
  [ "$(as_agent 'cat lct-scp-probe')" = "$probe" ] && [ "$(cat "$WORK/scp-back")" = "$probe" ] \
    || { bad "$name" "the file copied with scp has other content"; return; }
  as_agent 'rm -f lct-scp-probe'
  pass "$name"
}

# net-closed: what must be closed from outside. Published: only 22/tcp, only on 127.0.0.1 (so the dashboard port is
# not published), no host network. The server offers no method but publickey. root is refused even with a valid key.
# The forwards from forwards_closed are refused.
assert_net_closed() {
  local name=net-closed out line methods
  [ "$(ct_inspect '{{.HostConfig.NetworkMode}}')" != host ] || { bad "$name" "the container uses the host network"; return; }
  wait_dashboard || { bad "$name" "nothing listens on 127.0.0.1:31337, so 'not published' proves nothing (run with --features dashboard --stub-lifeos)"; return; }
  out=$(docker port "$PROJECT")
  [ -n "$out" ] || { bad "$name" "no published port at all"; return; }
  while IFS= read -r line; do
    case $line in
      "22/tcp -> 127.0.0.1:"*) ;;
      *) bad "$name" "published: $line"; return ;;
    esac
  done <<<"$out"
  out=$(ssh -v -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o PubkeyAuthentication=no \
    -o PreferredAuthentications=password,keyboard-interactive -p "$PORT" "$USER_NAME@127.0.0.1" true 2>&1) \
    && { bad "$name" "a login without a key worked"; return; }
  methods=$(sed -n 's/.*Authentications that can continue: //p' <<<"$out" | head -n 1 | tr -d '\r')
  [ "$methods" = publickey ] || { bad "$name" "the server offers \"${methods:-nothing}\", not only publickey"; return; }
  # root gets the test key and an account that key logins accept, so only sshd's own rules can refuse it
  docker exec -i "$PROJECT" sh -c 'umask 077 && mkdir -p /root/.ssh && cat >/root/.ssh/authorized_keys' <"$WORK/key.pub" \
    && in_ct usermod -p '*' root || { bad "$name" "could not give root the test key"; return; }
  ssh "${SSH_COMMON[@]}" -p "$PORT" -l root 127.0.0.1 true 2>/dev/null && { bad "$name" "root logged in with a valid key"; return; }
  out=$(forwards_closed) || { bad "$name" "$out"; return; }
  pass "$name"
}

# The image's log since the latest start of the start-up scripts.
last_start_log() {
  compose logs --no-color 2>&1 | sed 's/^[^|]*| //' | awk '/\[custom-init\] Files found/ {buf=""} {buf=buf $0 "\n"} END {printf "%s", buf}'
}
# restart_wait_init LABEL: restart the container and wait until a new run of the start-up scripts has finished.
# It does not wait for ssh, so it also works when the start refuses logins.
restart_wait_init() {
  local starts
  starts=$(docker logs "$PROJECT" 2>&1 | grep -c '\[custom-init\] Files found')
  compose restart >>"$EVIDENCE/restart-$1.log" 2>&1
  for _ in $(seq 1 100); do
    [ "$(docker logs "$PROJECT" 2>&1 | grep -c '\[custom-init\] Files found')" -gt "$starts" ] && init_done && return 0
    sleep 3
  done
  return 1
}

# lifeos-pin (ISC-115): 50-lifeos.sh runs only the bootstrap this repo pins, and hands it the release digest this
# repo pins. Legs: (1) a changed bootstrap is refused and does not run (it would leave a marker); (2) a LIFEOS_VERSION
# other than the pinned one is refused before any download; (3) with a copy of the scripts whose pin matches a
# recording stand-in bootstrap, the stand-in receives exactly the pinned archive digest and commit URL; (4) the real
# pinned bootstrap from GitHub with a wrong archive digest stops with a sha256 mismatch and places nothing (network).
PIN_FILE=init/.lifeos/pins
pin_val() { sed -n "s/^$1=//p" "$PIN_FILE" | head -n 1; }
assert_lifeos_pin() {
  local name=lifeos-pin skill out rc rec want_sha want_url fake_sha
  skill=/home/$USER_NAME/.claude/skills/LifeOS
  in_ct test -e "$skill/SKILL.md" && { bad "$name" "LifeOS is already placed, so 50-lifeos.sh stops before any check (run without LIFEOS_ACCEPT_RESPONSIBILITY=yes)"; return; }
  want_sha=$(pin_val LIFEOS_PIN_ARCHIVE_SHA256)
  want_url="https://github.com/$(pin_val LIFEOS_PIN_REPO)/archive/$(pin_val LIFEOS_PIN_COMMIT).tar.gz"
  : >"$EVIDENCE/lifeos-pin.log"
  in_ct rm -rf /tmp/lct-init /tmp/lct-pin-ran /tmp/lct-installer-env
  docker exec -i "$PROJECT" sh -c 'cat >/tmp/lct-changed-installer.sh && chmod 644 /tmp/lct-changed-installer.sh' <<'EOF'
#!/bin/bash
touch /tmp/lct-pin-ran
EOF
  out=$(in_ct env LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_INSTALLER_FILE=/tmp/lct-changed-installer.sh \
    bash /custom-cont-init.d/50-lifeos.sh 2>&1)
  rc=$?
  printf '== changed bootstrap (exit %s)\n%s\n' "$rc" "$out" >>"$EVIDENCE/lifeos-pin.log"
  in_ct test -e /tmp/lct-pin-ran && { bad "$name" "a changed bootstrap ran"; return; }
  [ "$rc" -ne 0 ] && grep -q 'does not match the pinned' <<<"$out" || { bad "$name" "a changed bootstrap was not refused (exit $rc): $out"; return; }

  out=$(in_ct env LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_VERSION=9.9.9 bash /custom-cont-init.d/50-lifeos.sh 2>&1)
  rc=$?
  printf '== other version (exit %s)\n%s\n' "$rc" "$out" >>"$EVIDENCE/lifeos-pin.log"
  [ "$rc" -ne 0 ] && grep -q 'has no digest for another version' <<<"$out" || { bad "$name" "LIFEOS_VERSION=9.9.9 was not refused (exit $rc): $out"; return; }

  docker exec -i "$PROJECT" sh -c 'cat >/tmp/lct-recording-installer.sh && chmod 644 /tmp/lct-recording-installer.sh' <<'EOF'
#!/bin/bash
printf '%s\n' "EXPECTED=${LIFEOS_EXPECTED_SHA256:-}" "TARBALL=${LIFEOS_TARBALL_URL:-}" >/tmp/lct-installer-env
exit 1
EOF
  fake_sha=$(in_ct sha256sum /tmp/lct-recording-installer.sh | cut -d' ' -f1)
  in_ct sh -c "cp -a /custom-cont-init.d /tmp/lct-init && sed -i 's/^LIFEOS_PIN_INSTALLER_SHA256=.*/LIFEOS_PIN_INSTALLER_SHA256=$fake_sha/' /tmp/lct-init/.lifeos/pins" \
    || { bad "$name" "could not make the copy of the scripts for leg 3"; return; }
  out=$(in_ct env LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_INSTALLER_FILE=/tmp/lct-recording-installer.sh \
    bash /tmp/lct-init/50-lifeos.sh 2>&1)
  rc=$?
  rec=$(in_ct cat /tmp/lct-installer-env 2>/dev/null)
  printf '== recording bootstrap (exit %s)\n%s\n-- it received:\n%s\n' "$rc" "$out" "$rec" >>"$EVIDENCE/lifeos-pin.log"
  [ "$rec" = "$(printf 'EXPECTED=%s\nTARBALL=%s' "$want_sha" "$want_url")" ] \
    || { bad "$name" "the bootstrap did not receive the pinned digest $want_sha and $want_url, but: ${rec:-nothing (it did not run)}"; return; }

  in_ct sh -c "cp /custom-cont-init.d/.lifeos/pins /tmp/lct-init/.lifeos/pins && sed -i 's/^LIFEOS_PIN_ARCHIVE_SHA256=.*/LIFEOS_PIN_ARCHIVE_SHA256=$(printf '%064d' 0)/' /tmp/lct-init/.lifeos/pins" \
    || { bad "$name" "could not write the wrong digest for leg 4"; return; }
  out=$(in_ct env LIFEOS_ACCEPT_RESPONSIBILITY=yes bash /tmp/lct-init/50-lifeos.sh 2>&1)
  rc=$?
  printf '== real bootstrap, wrong archive digest (exit %s)\n%s\n' "$rc" "$out" >>"$EVIDENCE/lifeos-pin.log"
  in_ct rm -rf /tmp/lct-init /tmp/lct-changed-installer.sh /tmp/lct-recording-installer.sh /tmp/lct-installer-env
  grep -q 'does not match the pinned' <<<"$out" && { bad "$name" "the real bootstrap at the pinned commit no longer matches the pinned sha256 (update init/.lifeos/pins): $out"; return; }
  in_ct test -e "$skill/SKILL.md" && { bad "$name" "LifeOS was placed although the archive digest was wrong"; return; }
  [ "$rc" -ne 0 ] && grep -q 'sha256 MISMATCH' <<<"$out" || { bad "$name" "a wrong archive digest did not stop the install with a sha256 mismatch (exit $rc): $out"; return; }
  pass "$name (changed bootstrap refused, other version refused, pinned digest handed over, wrong digest refused)"
}

# key-fail-closed (ISC-116): with the mounted key file broken, a restart leaves no authorized_keys from the earlier
# start, and the old key no longer logs in. The key file is then put back and the container started again.
# Three legs:
#   missing    a copy of 10-user.sh that reads a key file that does not exist (a mounted file cannot be made to vanish
#              in a running container): it must fail, remove the keys and the login marker, and 20-sshd.sh must then
#              refuse to start sshd. The real 10-user.sh puts everything back.
#   invalid    the mounted key file is overwritten with junk and the container restarted: no keys, no login.
#   no-install ~/.ssh is made a link to a root-owned folder with a root-owned copy of the test key, which sshd accepts
#              (checked first) but the agent can neither replace nor remove; after a restart 10-user.sh fails, and sshd
#              on port 22 must not start, so the copy does not log in.
LOGIN_OK=/run/lifeos-container.login-ok
assert_key_fail_closed() {
  local name=key-fail-closed out='' log rc keys=/home/$USER_NAME/.ssh/authorized_keys
  as_agent true || { bad "$name" "no login with the test key before the legs"; return; }

  in_ct sh -c "sed 's#^KEYSRC=.*#KEYSRC=/run/lifeos-container/lct-missing-keys#' /custom-cont-init.d/10-user.sh >/tmp/lct-10-user.sh"
  log=$(in_ct bash /tmp/lct-10-user.sh 2>&1)
  rc=$?
  printf '== missing (exit %s)\n%s\n' "$rc" "$log" >"$EVIDENCE/key-fail.log"
  [ "$rc" -ne 0 ] && grep -q 'lct-missing-keys is missing' <<<"$log" || out="missing: 10-user.sh did not stop on a missing key file (exit $rc); "
  in_ct test -e "$keys" && out="${out}missing: the earlier authorized_keys is still there; "
  in_ct test -e "$LOGIN_OK" && out="${out}missing: the login marker is still there; "
  as_agent true 2>/dev/null && out="${out}missing: a login with the old key still works; "
  log=$(in_ct bash /custom-cont-init.d/20-sshd.sh 2>&1)
  rc=$?
  printf '== 20-sshd.sh after it (exit %s)\n%s\n' "$rc" "$log" >>"$EVIDENCE/key-fail.log"
  [ "$rc" -ne 0 ] && grep -q 'sshd on port 22 not started' <<<"$log" || out="${out}missing: 20-sshd.sh did not refuse to start sshd (exit $rc); "
  in_ct rm -f /tmp/lct-10-user.sh
  in_ct bash /custom-cont-init.d/10-user.sh >>"$EVIDENCE/key-fail.log" 2>&1
  as_agent true || { bad "$name" "${out}no login after the real 10-user.sh ran again"; return; }

  # written in place: a new file would be a new inode, which the bind mount in the container does not show
  printf 'this is not a public key\n' >"$WORK/authorized_keys"
  if restart_wait_init key-broken; then
    log=$(last_start_log)
    printf '== invalid\n%s\n' "$log" >>"$EVIDENCE/key-fail.log"
    in_ct test -e "$keys" && out="${out}invalid: the earlier authorized_keys is still there; "
    as_agent true 2>/dev/null && out="${out}invalid: a login with the old key still works; "
    grep -q 'not a list of valid public keys' <<<"$log" || out="${out}invalid: no ERROR about the key file in the start log; "
  else
    out="${out}invalid: the start-up scripts did not finish within 300 s after the restart; "
  fi
  cat "$WORK/key.pub" >"$WORK/authorized_keys"
  { restart_wait_init key-restored && wait_ready; } || { bad "$name" "${out}no login after the key file was put back"; return; }

  in_ct sh -c "rm -rf /etc/lct-keys && mkdir -m 755 /etc/lct-keys && cp $keys /etc/lct-keys/authorized_keys && chmod 644 /etc/lct-keys/authorized_keys"
  as_agent 'rm -rf ~/.ssh && ln -s /etc/lct-keys ~/.ssh'
  if ! as_agent true; then
    out="${out}no-install: the root-owned copy of the key does not log in, so this leg proves nothing; "
  elif restart_wait_init key-no-install; then
    log=$(last_start_log)
    printf '== no-install\n%s\n' "$log" >>"$EVIDENCE/key-fail.log"
    grep -q 'could not install its login keys' <<<"$log" || out="${out}no-install: 10-user.sh did not report the failed install; "
    as_agent true 2>/dev/null && out="${out}no-install: sshd on port 22 started and the old key still logs in; "
  else
    out="${out}no-install: the start-up scripts did not finish within 300 s after the restart; "
  fi
  in_ct rm -f "/home/$USER_NAME/.ssh"
  in_ct rm -rf /etc/lct-keys
  { restart_wait_init key-restored-2 && wait_ready; } || out="${out}no login after ~/.ssh was put back; "
  [ -z "$out" ] && pass "$name (missing, invalid, failed install)" || bad "$name" "$out"
}

# lifeos-placed: a real install at the first start, with the pins of this repo. Needs LIFEOS_ACCEPT_RESPONSIBILITY=yes
# in the environment of the boot test (it is passed to the container) and network. The skill must be there, 50-lifeos.sh
# must have exited 0 after checking the bootstrap against the pin, and the bootstrap must have verified the release
# against LIFEOS_EXPECTED_SHA256 (the digest this repo hands it), not against a record of its own host.
assert_lifeos_placed() {
  local name=lifeos-placed log
  [ "$LIFEOS_ACCEPT_RESPONSIBILITY" = yes ] || { bad "$name" "run with LIFEOS_ACCEPT_RESPONSIBILITY=yes"; return; }
  in_ct test -f "/home/$USER_NAME/.claude/skills/LifeOS/SKILL.md" || { bad "$name" "the LifeOS skill is not placed"; return; }
  log=$(compose logs --no-color 2>&1)
  grep -q 'LifeOS bootstrap matches the pinned sha256' <<<"$log" || { bad "$name" "no line that the bootstrap matched the pin"; return; }
  grep -q 'sha256 verified against LIFEOS_EXPECTED_SHA256' <<<"$log" || { bad "$name" "the bootstrap did not verify the release against the pinned digest"; return; }
  grep -q '\[custom-init\] 50-lifeos.sh: exited 0' <<<"$log" || { bad "$name" "50-lifeos.sh did not exit 0"; return; }
  pass "$name"
}

# lifeos-update (ISC-131 to 134): what 50-lifeos.sh does with a LifeOS that is already on the volume. Needs
# LIFEOS_ACCEPT_RESPONSIBILITY=yes in the environment of the boot test, network, about 15 GB of free disk and some
# 15 minutes, and runs on its own. The first start gets no yes, so the volume starts without LifeOS. Then:
#   first run   the release in UPD_OLD_* is placed with the repository's own script and a pin file that names it, and
#               LifeOS's InstallAll finishes the first run. The components and services that want systemd are left out:
#               with them the first run stays "installing" here, and such an install is never updated.
#   left alone  no yes; a LifeOS equal to the pin; a LifeOS newer than the pin; a first run that has not finished
#   put back    a forced failure after the update chain: every file of claude-home is as it was before
#   update      a real container start with the yes: the pinned release, the reader's own files unchanged
#   next start  no second update
# The old release is fixed here: its archive and installer digests are the ones this repository pinned for it.
UPD_OLD_VERSION=10.0.215.1
UPD_OLD_COMMIT=8eccb301b70ecc8b43a6f5c128a493f813717e89
UPD_OLD_INSTALLER_SHA256=29d18729bf4db50bbc979109e6426c017fa3937bf10a567cc09c55df20adc015
UPD_OLD_ARCHIVE_SHA256=837d3bfe25f526e1d37a53333eafec59815bd35a723895d3df494071806e4beb
# tree_digest FILE: every file, folder and link under claude-home, with content, owner, mode and link target. Fails when
# it could not read them, so that two failed digests never count as equal.
tree_digest() {
  docker exec -i "$PROJECT" sh >"$1" 2>&1 <<'EOF'
cd /data/claude-home || exit 1
find . -type f -print0 | sort -z | xargs -0 sha256sum
find . -exec stat -c '%n %u:%g %a %F' {} + | sort
find . -type l | sort | while IFS= read -r l; do printf '%s -> %s\n' "$l" "$(readlink "$l")"; done
echo digest-complete
EOF
  grep -qE '^[0-9a-f]{64} ' "$1" && [ "$(tail -n 1 "$1")" = digest-complete ]
}
# own_files: the files this test wrote as the reader, by content
own_files() {
  as_agent 'cd ~/.claude && sha256sum LIFEOS/USER/lct-own-note.md LIFEOS/USER/CONFIG/PREFERENCES.md .credentials.json'
}
core_version() { in_ct cat "/home/$USER_NAME/.claude/LIFEOS/VERSION" 2>/dev/null | tr -d ' \n'; }
upd_status() { in_ct cat /data/lifeos-update/status.json 2>/dev/null | sed -n 's/.*"result":"\([^"]*\)".*/\1/p'; }
upd_backups() { in_ct sh -c 'ls /data/lifeos-update/backup/*.tar.gz 2>/dev/null | wc -l' | tr -d ' '; }
# run_50 LABEL DIR [VAR=VALUE...]: 50-lifeos.sh from DIR, as root like a start does; output in $OUT, its exit status returned
run_50() {
  local label=$1 dir=$2 rc
  shift 2
  OUT=$(in_ct env "$@" bash "$dir/50-lifeos.sh" 2>&1)
  rc=$?
  printf '== %s (exit %s)\n%s\n' "$label" "$rc" "$OUT" >>"$EVIDENCE/lifeos-update.log"
  return "$rc"
}
# left_alone LABEL TEXT DIR [VAR=VALUE...]: that run exits 0, says TEXT, and changes nothing in claude-home
left_alone() {
  local label=$1 text=$2
  shift 2
  tree_digest "$EVIDENCE/tree-before.txt" || { echo "$label: could not read claude-home before the run"; return 1; }
  run_50 "left alone: $label" "$@" || { echo "$label: exited non-zero: $OUT"; return 1; }
  grep -qF -- "$text" <<<"$OUT" || { echo "$label: the output does not say \"$text\": $OUT"; return 1; }
  tree_digest "$EVIDENCE/tree-after.txt" || { echo "$label: could not read claude-home after the run"; return 1; }
  cmp -s "$EVIDENCE/tree-before.txt" "$EVIDENCE/tree-after.txt" \
    || { echo "$label: claude-home changed (compare tree-before.txt and tree-after.txt in $EVIDENCE)"; return 1; }
  in_ct test -e /data/lifeos-update && { echo "$label: an update started"; return 1; }
  return 0
}
# start_with_yes: recreate the container on the same volume with the yes, and wait until the start-up scripts are done.
# The wait is 60 minutes: longer than the time limits inside 50-lifeos.sh added up, so a slow machine does not fail here.
# BUSY_RC is what the lifeos command exited with when it was asked once during the update; empty when it was not asked.
start_with_yes() {
  export LIFEOS_ACCEPT_RESPONSIBILITY=yes
  BUSY_RC=
  start_up --force-recreate || return 1
  for _ in $(seq 1 1200); do
    init_done && break
    if [ -z "$BUSY_RC" ] && grep -q 'updating LifeOS' <<<"$(docker logs "$PROJECT" 2>&1)" && as_agent true 2>/dev/null; then
      as_agent 'timeout 20 lifeos </dev/null' >"$EVIDENCE/lifeos-while-updating.txt" 2>&1
      BUSY_RC=$?
    fi
    sleep 3
  done
  init_done && as_agent true
}
assert_lifeos_update() {
  local name=lifeos-update pin old=/tmp/lct-old newer=/tmp/lct-newer out rc launcher before own log n
  pin=$(pin_val LIFEOS_PIN_VERSION)
  [ "$pin" != "$UPD_OLD_VERSION" ] || { bad "$name" "the pin is $pin itself, so there is nothing to update from"; return; }
  in_ct test -e "/home/$USER_NAME/.claude/skills/LifeOS" && { bad "$name" "LifeOS is already on the volume"; return; }
  : >"$EVIDENCE/lifeos-update.log"

  # two copies of the scripts: one pins the old release, one a release older than that (so the old one is "newer")
  in_ct sh -c "cp -a /custom-cont-init.d $old && sed -i \
    -e 's/^LIFEOS_PIN_VERSION=.*/LIFEOS_PIN_VERSION=$UPD_OLD_VERSION/' \
    -e 's/^LIFEOS_PIN_COMMIT=.*/LIFEOS_PIN_COMMIT=$UPD_OLD_COMMIT/' \
    -e 's/^LIFEOS_PIN_INSTALLER_SHA256=.*/LIFEOS_PIN_INSTALLER_SHA256=$UPD_OLD_INSTALLER_SHA256/' \
    -e 's/^LIFEOS_PIN_ARCHIVE_SHA256=.*/LIFEOS_PIN_ARCHIVE_SHA256=$UPD_OLD_ARCHIVE_SHA256/' $old/.lifeos/pins \
    && cp -a $old $newer && sed -i 's/^LIFEOS_PIN_VERSION=.*/LIFEOS_PIN_VERSION=1.0.0/' $newer/.lifeos/pins" \
    || { bad "$name" "could not make the copies of the scripts"; return; }
  run_50 "place $UPD_OLD_VERSION" "$old" LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_VERSION="$UPD_OLD_VERSION" \
    || { bad "$name" "could not place LifeOS $UPD_OLD_VERSION: $OUT"; return; }
  out=$(as_agent 'timeout 900 bun ~/.claude/skills/LifeOS/Tools/InstallAll.ts --yes --json --config-root ~/.claude \
    --components tooltips,spinnerverbs,agents,commands,workflows --decline-services pulse,pulse-menubar,modelsync' 2>&1)
  rc=$?
  printf '== first run (exit %s)\n%s\n' "$rc" "$out" >>"$EVIDENCE/lifeos-update.log"
  [ "$rc" -eq 0 ] && as_agent 'grep -Eq "\"status\": *\"complete\"" ~/.claude/.lifeos-setup.json' \
    || { bad "$name" "the first run of LifeOS $UPD_OLD_VERSION did not finish (exit $rc, see $EVIDENCE/lifeos-update.log)"; return; }
  # what a reader has: own files, a stand-in for the login, and LifeOS's own statusline script in settings.json
  docker exec -i "$PROJECT" s6-setuidgid "$USER_NAME" env HOME="/home/$USER_NAME" PATH=/usr/local/bin:/usr/bin:/bin bash <<'EOF' \
    || { bad "$name" "could not write the reader's own files"; return; }
set -e
cd ~/.claude
echo 'my own note' >LIFEOS/USER/lct-own-note.md
echo '- my own preference' >>LIFEOS/USER/CONFIG/PREFERENCES.md
(umask 077 && echo '{"stand-in":true}' >.credentials.json)
cat >/tmp/lct-statusline.ts <<'TS'
import { readFileSync, writeFileSync } from "node:fs";
const f = `${process.env.HOME}/.claude/settings.json`;
const j = JSON.parse(readFileSync(f, "utf8"));
j.statusLine = { type: "command", command: "$HOME/.claude/LIFEOS/LIFEOS_StatusLine.sh" };
writeFileSync(f, JSON.stringify(j, null, 2) + "\n");
TS
bun /tmp/lct-statusline.ts
grep -qF '$HOME/.claude/LIFEOS/LIFEOS_StatusLine.sh' settings.json
EOF

  out=$(left_alone "no yes" 'LIFEOS_ACCEPT_RESPONSIBILITY is not yes' /custom-cont-init.d LIFEOS_ACCEPT_RESPONSIBILITY=) \
    || { bad "$name" "left alone, $out"; return; }
  out=$(left_alone "equal to the pin" '(the pinned release), left alone' "$old" LIFEOS_ACCEPT_RESPONSIBILITY=yes) \
    || { bad "$name" "left alone, $out"; return; }
  out=$(left_alone "newer than the pin" 'is newer than the pinned' "$newer" LIFEOS_ACCEPT_RESPONSIBILITY=yes) \
    || { bad "$name" "left alone, $out"; return; }
  as_agent 'cp -p ~/.claude/.lifeos-setup.json ~/lct-setup.json && sed -i "s/\"complete\"/\"installing\"/" ~/.claude/.lifeos-setup.json'
  out=$(left_alone "first run not finished" 'its first run has not finished' /custom-cont-init.d LIFEOS_ACCEPT_RESPONSIBILITY=yes) \
    || { bad "$name" "left alone, $out"; return; }
  as_agent 'cp -p ~/lct-setup.json ~/.claude/.lifeos-setup.json && rm ~/lct-setup.json'
  echo "boot-test: $name: left alone in 4 of 4 cases"

  launcher=$(in_ct sha256sum /usr/local/bin/lifeos) && tree_digest "$EVIDENCE/tree-before.txt" \
    || { bad "$name" "put back: could not read the lifeos command or claude-home before the run"; return; }
  run_50 "put back" /custom-cont-init.d LIFEOS_ACCEPT_RESPONSIBILITY=yes LIFEOS_UPDATE_TEST_FAIL=chain
  rc=$?
  tree_digest "$EVIDENCE/tree-after.txt" || { bad "$name" "put back: could not read claude-home after the run"; return; }
  [ "$rc" -ne 0 ] && [ "$(upd_status)" = rolled_back ] && grep -q 'test failure after the update chain' <<<"$OUT" \
    || { bad "$name" "put back: exit $rc, result \"$(upd_status)\", expected a failure after the chain and rolled_back: $OUT"; return; }
  [ "$(core_version)" = "$UPD_OLD_VERSION" ] || { bad "$name" "put back: LifeOS is $(core_version), not $UPD_OLD_VERSION"; return; }
  diff -u "$EVIDENCE/tree-before.txt" "$EVIDENCE/tree-after.txt" >"$EVIDENCE/tree.diff" \
    || { bad "$name" "put back: claude-home differs from before the update, see $EVIDENCE/tree.diff"; return; }
  [ "$(in_ct sha256sum /usr/local/bin/lifeos)" = "$launcher" ] || { bad "$name" "put back: the lifeos command did not come back"; return; }
  echo "boot-test: $name: put back, $(grep -cE '^[0-9a-f]{64} ' "$EVIDENCE/tree-after.txt") files equal"

  own=$(own_files) || { bad "$name" "the reader's own files are gone before the update"; return; }
  n=$(upd_backups)
  start_with_yes || { bad "$name" "update: no ssh login, or the start-up scripts did not finish within 60 minutes"; return; }
  log=$(docker logs "$PROJECT" 2>&1)
  printf '== update at a start\n%s\n' "$log" >>"$EVIDENCE/lifeos-update.log"
  [ "$(core_version)" = "$pin" ] && [ "$(upd_status)" = updated ] && grep -q '\[custom-init\] 50-lifeos.sh: exited 0' <<<"$log" \
    || { bad "$name" "update: LifeOS is $(core_version), result \"$(upd_status)\", expected $pin and updated (see $EVIDENCE/lifeos-update.log)"; return; }
  [ "$(upd_backups)" -eq $((n + 1)) ] || { bad "$name" "update: $(upd_backups) backups, expected $((n + 1))"; return; }
  [ "$(in_ct stat -c '%U %a' /data/lifeos-update/backup)" = "$USER_NAME 700" ] || { bad "$name" "update: others can read the backup folder"; return; }
  [ "$BUSY_RC" = 75 ] || { bad "$name" "update: while it ran, the lifeos command exited \"$BUSY_RC\", not 75"; return; }
  [ "$(in_ct sha256sum /usr/local/bin/lifeos)" = "$launcher" ] || { bad "$name" "update: the lifeos command did not come back"; return; }
  [ "$(own_files)" = "$own" ] || { bad "$name" "update: a file of the reader changed: $(own_files)"; return; }
  # shellcheck disable=SC2016 # settings.json holds the literal text $HOME
  as_agent 'grep -qF "\$HOME/.claude/statusline-wrapper.sh" ~/.claude/settings.json && test -x ~/.claude/statusline-wrapper.sh' \
    || { bad "$name" "update: statusLine does not point at the wrapper"; return; }
  echo "boot-test: $name: updated at a start, $(in_ct sed -n 's/.*"duration_s":\([0-9]*\).*/\1/p' /data/lifeos-update/status.json) s"

  before=$(in_ct sha256sum /data/lifeos-update/status.json)
  start_with_yes || { bad "$name" "next start: no ssh login, or the start-up scripts did not finish"; return; }
  grep -q "LifeOS $pin is already in" <<<"$(docker logs "$PROJECT" 2>&1)" \
    && [ "$(in_ct sha256sum /data/lifeos-update/status.json)" = "$before" ] && [ "$(upd_backups)" -eq $((n + 1)) ] \
    || { bad "$name" "next start: LifeOS was not left alone"; return; }
  pass "$name ($UPD_OLD_VERSION -> $pin: left alone, put back, updated, not updated again)"
}

# cc-unlocked-refused (ISC-117): a CLAUDE_CODE_VERSION that is not in the lock, without CLAUDE_CODE_ALLOW_UNLOCKED=yes,
# is refused: the script exits non-zero and says why, npm does not run, and the locked install stays. The version is a
# real published one (npm registry, 2026-12-13), so an install that was not refused would succeed and change the record.
CC_OTHER_VERSION=${LCT_CC_OTHER_VERSION:-2.1.345}
assert_cc_unlocked_refused() {
  local name=cc-unlocked-refused before after out rc locked
  before=$(in_ct cat /usr/local/lib/claude-code/.lifeos-install) || { bad "$name" "no install record"; return; }
  locked=${before##*version=}
  [ "$locked" != "$CC_OTHER_VERSION" ] || { bad "$name" "the locked version is $locked itself; set LCT_CC_OTHER_VERSION to another published version"; return; }
  out=$(in_ct env CLAUDE_CODE_VERSION="$CC_OTHER_VERSION" CLAUDE_CODE_ALLOW_UNLOCKED= bash /custom-cont-init.d/40-claude-code.sh 2>&1)
  rc=$?
  printf 'exit %s\n%s\n' "$rc" "$out" >"$EVIDENCE/cc-unlocked.log"
  after=$(in_ct cat /usr/local/lib/claude-code/.lifeos-install)
  [ "$rc" -ne 0 ] || { bad "$name" "40-claude-code.sh exited 0 for an unlocked version without the opt-in"; return; }
  grep -q 'CLAUDE_CODE_ALLOW_UNLOCKED' <<<"$out" || { bad "$name" "the refusal does not name CLAUDE_CODE_ALLOW_UNLOCKED: $out"; return; }
  grep -qE 'install of claude-code@| -> |installing' <<<"$out" && { bad "$name" "an install was tried: $out"; return; }
  [ "$after" = "$before" ] || { bad "$name" "the install record changed from \"$before\" to \"$after\""; return; }
  out=$(as_agent 'claude --version' 2>&1)
  case $out in
    *"$locked"*) pass "$name ($CC_OTHER_VERSION refused, $locked stays)" ;;
    *) bad "$name" "claude --version reports \"$out\", not the locked $locked" ;;
  esac
}

# sibling-closed (ISC-119): a throwaway container on the same Docker network reaches port 22 of this container (so
# the probe works) but not port 2222, where the image's own sshd still listens, on 127.0.0.1 only.
assert_sibling_closed() {
  local name=sibling-closed net ip img lo
  read -r net ip < <(ct_inspect '{{range .NetworkSettings.Networks}}{{.NetworkID}} {{.IPAddress}}{{"\n"}}{{end}}')
  img=$(ct_inspect '{{.Image}}')
  [ -n "$net" ] && [ -n "$ip" ] && [ -n "$img" ] || { bad "$name" "could not read the network, address or image of $PROJECT"; return; }
  sibling_nc() {
    docker run --rm --pull never --network "$net" --cap-drop ALL --security-opt no-new-privileges \
      --entrypoint nc "$img" -z -w 3 "$ip" "$1" >>"$EVIDENCE/sibling.log" 2>&1
  }
  sibling_nc 22 || { bad "$name" "a sibling cannot reach port 22 of $ip either, so the probe proves nothing"; return; }
  sibling_nc 2222 && { bad "$name" "a sibling on the same network reaches port 2222 of $ip (the image's own sshd)"; return; }
  lo=$(in_ct sh -c "netstat -ltn | awk '\$4 ~ /:2222\$/ {print \$4}'" | sort -u | tr '\n' ' ')
  [ "$lo" = "127.0.0.1:2222 " ] || { bad "$name" "the image's sshd listens on \"${lo:-nothing}\", expected 127.0.0.1:2222 only"; return; }
  pass "$name (22 open to a sibling, 2222 closed and on 127.0.0.1 only)"
}

# login-caps (ISC-121): an ssh login of the agent has no effective and no ambient capabilities.
assert_login_caps() {
  local name=login-caps out eff amb
  out=$(as_agent 'grep -E "^Cap(Prm|Eff|Amb):" /proc/self/status') || { bad "$name" "could not read the capabilities of a login"; return; }
  eff=$(awk '/^CapEff:/ {print $2}' <<<"$out")
  amb=$(awk '/^CapAmb:/ {print $2}' <<<"$out")
  [ "$eff" = 0000000000000000 ] && [ "$amb" = 0000000000000000 ] && pass "$name" \
    || bad "$name" "a login has CapEff ${eff:-missing} and CapAmb ${amb:-missing}, expected 0: $(tr '\n' ' ' <<<"$out")"
}

# listeners (ISC-121): nothing in the container listens on a non-loopback address, except port 22. It first waits
# for the image's own sshd (port 2222), so the sample is taken after the last listener of a normal start is up.
assert_listeners() {
  local name=listeners out='' lines proto addr
  for _ in $(seq 1 10); do
    lines=$(in_ct netstat -ltnu 2>/dev/null)
    awk '$4 ~ /:2222$/ {f = 1} END {exit !f}' <<<"$lines" && break
    sleep 3
  done
  printf '%s\n' "$lines" >"$EVIDENCE/listeners.txt"
  awk '$4 ~ /:2222$/ {f = 1} END {exit !f}' <<<"$lines" \
    || { bad "$name" "the image's sshd (port 2222) is not listening, so the sample is not of a complete start"; return; }
  while read -r proto addr; do
    case $addr in
      127.* | ::1:* | ::ffff:127.* | *:22) ;;
      *) out="$out$proto $addr; " ;;
    esac
  done < <(awk '$1 ~ /^(tcp|udp)/ {print $1, $4}' <<<"$lines")
  [ -z "$out" ] && pass "$name" || bad "$name" "listening outside loopback: $out"
}

# rand_hex N: N random bytes as lower-case hex
rand_hex() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }
# ct_network: the name of the Docker network the container is on (the project's default network)
# shellcheck disable=SC2016 # a Go template for docker inspect, not a shell expansion
ct_network() { ct_inspect '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{"\n"}}{{end}}' | head -n 1; }
# remote_script ARGS...: the bash script on stdin runs as the agent user in the container, with ARGS as $1, $2, ...
# The arguments are quoted for the remote shell; they carry no secrets (those go on stdin, in separate calls).
remote_script() { as_agent "bash -s -- $(printf '%q ' "$@")"; }
# last_failed TEXT: the reason from the last "FAILED step: reason" line a remote script printed
last_failed() { grep '^FAILED ' <<<"$1" | tail -n 1; }

# imap-addon (ISC-126): the lifeos-imap steps of docs/ADD-ONS.md, in the container, against a throwaway GreenMail on
# the test network. GreenMail gets a certificate for the name "greenmail" made by keytool from its own image, and
# imap.ts trusts it through SSL_CERT_FILE (Bun's extra CA file), so TLS stays on and verified as imap.ts demands.
# Legs, each with its own FAILED reason: LifeOS Core present (InstallAll stands in for /LifeOS setup when it is not),
# GreenMail up, a test message delivered over its plain SMTP port (no login), clone at the pinned commit,
# bun install --frozen-lockfile, bun test imap.test.ts, the account file (mode 600 in a 700 folder), profile refused
# while no password is set, the password through Secrets.ts on stdin, then profile and list, which must show the
# test message; then a recreate on the same volume, after which profile and list must work again unchanged.
# Inside the agent's container the password travels on stdin only. GreenMail is different: its run_greenmail.sh
# (2.1.18) does `exec java $JAVA_OPTS $GREENMAIL_OPTS ... -jar`, so the test password and the keystore password from
# the env file end up on the java command line, readable with ps on the host. Its docs name no other way to set
# users or the keystore password, so both are throwaway values made for this run and gone with it.
IMAP_REPO=${LCT_IMAP_REPO:-https://github.com/basjes1977/lifeos-imap.git}
IMAP_COMMIT=${LCT_IMAP_COMMIT:-6f961f7a97c44802614e4cfb98469ea4ba2d7062}
# 2.1.18, the stable release named on GreenMail's project page; digest of the multi-arch index on Docker Hub (2026-12-13)
GM_IMAGE=${LCT_GREENMAIL_IMAGE:-greenmail/standalone:2.1.18@sha256:11ba29c211422f2fcceeec22b963fa7cec888a6737a754bfefaf45ea5098a73a}
GM_ALIAS=greenmail
GM_USER=test@example.org
core_ready() { as_agent 'cd ~/.claude/LIFEOS/TOOLS && test -f gmail.ts && test -f lib/SendGate.ts && test -f Secrets.ts' 2>/dev/null; }
# start_greenmail NETWORK PASSWORD: prints the reason and returns 1 when it does not come up. It runs in a
# subshell ($(...)), so the caller registers the container name in EXTRA_CONTAINERS for the teardown first.
GM_NAME=
start_greenmail() {
  local net=$1 pw=$2 dir=$WORK/greenmail ks name=$GM_NAME
  # The keystore holds the private key: 600 in a 700 folder, and GreenMail runs as this user (as keytool does) to read it.
  mkdir -p "$dir" && chmod 700 "$dir" || { echo "could not create $dir"; return 1; }
  docker pull -q "$GM_IMAGE" >>"$EVIDENCE/greenmail-setup.log" 2>&1 || { echo "could not pull $GM_IMAGE"; return 1; }
  ks=$(rand_hex 16)
  # the keystore password reaches keytool through its environment (-storepass:env), not through its arguments
  KS_PW=$ks docker run --rm --user "$(id -u):$(id -g)" -e KS_PW -v "$dir:/out" --entrypoint keytool "$GM_IMAGE" \
    -genkeypair -alias greenmail -keyalg RSA -keysize 2048 -validity 7 -dname "CN=$GM_ALIAS" -ext "SAN=dns:$GM_ALIAS" \
    -storetype PKCS12 -keystore /out/greenmail.p12 -storepass:env KS_PW -keypass:env KS_PW \
    >>"$EVIDENCE/greenmail-setup.log" 2>&1 || { echo "keytool in $GM_IMAGE could not make the test certificate"; return 1; }
  KS_PW=$ks docker run --rm --user "$(id -u):$(id -g)" -e KS_PW -v "$dir:/out" --entrypoint keytool "$GM_IMAGE" \
    -exportcert -rfc -alias greenmail -keystore /out/greenmail.p12 -storepass:env KS_PW -file /out/greenmail.pem \
    >>"$EVIDENCE/greenmail-setup.log" 2>&1 || { echo "keytool could not export the test certificate"; return 1; }
  chmod 600 "$dir/greenmail.p12" && chmod 644 "$dir/greenmail.pem" || { echo "could not set the modes of the test keystore"; return 1; }
  # Without -Dgreenmail.auth.disabled (the image's default), so only the configured password logs in.
  # The env file stays outside the folder GreenMail mounts, and only this user can read it.
  (umask 077 && printf 'GREENMAIL_OPTS=%s\n' "-Dgreenmail.setup.test.all -Dgreenmail.hostname=0.0.0.0 -Dgreenmail.tls.keystore.file=/keys/greenmail.p12 -Dgreenmail.tls.keystore.password=$ks -Dgreenmail.users=test:$pw@example.org -Dgreenmail.users.login=email" >"$WORK/greenmail.env") \
    || { echo "could not write the GreenMail env file"; return 1; }
  docker run -d --name "$name" --user "$(id -u):$(id -g)" --network "$net" --network-alias "$GM_ALIAS" --env-file "$WORK/greenmail.env" \
    -v "$dir:/keys:ro" "$GM_IMAGE" >>"$EVIDENCE/greenmail-setup.log" 2>&1 || { echo "GreenMail did not start"; return 1; }
  for _ in $(seq 1 60); do
    in_ct nc -z -w 3 "$GM_ALIAS" 3993 2>/dev/null && in_ct nc -z -w 3 "$GM_ALIAS" 3025 2>/dev/null && return 0
    sleep 3
  done
  echo "GreenMail's IMAPS (3993) and SMTP (3025) ports did not answer from the container within 180 s"
  return 1
}
assert_imap_addon() {
  local name=imap-addon net pw subject out rc note=''
  [ "$LIFEOS_ACCEPT_RESPONSIBILITY" = yes ] || { bad "$name" "run with LIFEOS_ACCEPT_RESPONSIBILITY=yes: imap.ts lives inside LifeOS"; return; }
  in_ct test -f "/home/$USER_NAME/.claude/skills/LifeOS/SKILL.md" || { bad "$name" "the LifeOS skill is not placed"; return; }
  if ! core_ready; then
    # The guide's prerequisite is /LifeOS setup, which needs a Claude login. Its mechanical half is InstallAll
    # (the LifeOS skill's Tools/InstallAll.ts), so the test runs that. In a container without systemd its last step,
    # the core services, may fail; what counts here is that Core's TOOLS are placed.
    as_agent 'timeout 1200 bun ~/.claude/skills/LifeOS/Tools/InstallAll.ts --yes --json --config-root ~/.claude' \
      >"$EVIDENCE/imap-installall.log" 2>&1
    rc=$?
    core_ready || { bad "$name" "LifeOS Core (LIFEOS/TOOLS/gmail.ts, lib/SendGate.ts, Secrets.ts) is missing, also after InstallAll (exit $rc, see $EVIDENCE/imap-installall.log)"; return; }
    note=", Core placed by InstallAll with exit $rc"
  fi
  net=$(ct_network)
  [ -n "$net" ] || { bad "$name" "could not read the network of $PROJECT"; return; }
  pw=$(rand_hex 12)
  GM_NAME=$PROJECT-greenmail
  EXTRA_CONTAINERS+=("$GM_NAME")
  out=$(start_greenmail "$net" "$pw") || { bad "$name" "greenmail: $out"; return; }
  as_agent 'umask 077 && mkdir -p ~/lct-imap && cat >~/lct-imap/greenmail-ca.pem' <"$WORK/greenmail/greenmail.pem" \
    || { bad "$name" "could not copy the test CA into the container"; return; }
  subject="lct-imap-$RUN_ID"
  printf 'From: lct-sender@example.org\r\nTo: %s\r\nSubject: %s\r\n\r\nboot test message\r\n' "$GM_USER" "$subject" \
    | as_agent "curl -sS --max-time 30 --url smtp://$GM_ALIAS:3025 --mail-from lct-sender@example.org --mail-rcpt $GM_USER -T -" \
    >"$EVIDENCE/imap-smtp.log" 2>&1 || { bad "$name" "deliver: the test message was not accepted by GreenMail's SMTP port (see $EVIDENCE/imap-smtp.log)"; return; }

  # The guide's steps up to the account file; profile must refuse while no password source has a value.
  cat >"$WORK/imap-install.sh" <<'EOF'
set -u
fail() { echo "FAILED $1: $2"; exit 1; }
cd ~/.claude/LIFEOS/TOOLS || fail clone "no ~/.claude/LIFEOS/TOOLS"
rm -rf Imap
timeout 300 git clone --quiet "$1" Imap || fail clone "git clone $1 failed"
git -C Imap -c advice.detachedHead=false checkout --quiet --detach "$2" || fail clone "commit $2 not found"
cd Imap || fail clone "no Imap folder"
timeout 600 bun install --frozen-lockfile || fail install "bun install --frozen-lockfile failed"
timeout 600 bun test imap.test.ts || fail test "bun test imap.test.ts failed"
dir=$(bun -e 'import { credentialDir } from "./imap.ts"; console.log(credentialDir())') && [ -n "$dir" ] \
  || fail account "imap.ts did not name its credential folder"
echo "credential folder: $dir"
mkdir -p -m 700 "$dir" && chmod 700 "$dir" || fail account "could not create $dir"
(umask 077 && cat >"$dir/main.json" <<JSON
{
  "user": "$4",
  "imap": { "host": "$3", "port": 3993, "secure": true },
  "smtp": { "host": "$3", "port": 3465, "secure": true },
  "from": "$4",
  "copyTo": "$4",
  "password": { "env": "IMAP_PASSWORD" }
}
JSON
) && chmod 600 "$dir/main.json" || fail account "could not write $dir/main.json"
# Not any failure: the refusal must be the one imap.ts gives when the password source is empty.
if np=$(SSL_CERT_FILE=$HOME/lct-imap/greenmail-ca.pem timeout 60 bun imap.ts profile 2>&1); then
  fail no-password "imap.ts profile worked before any password was set"
fi
printf '%s\n' "$np"
grep -qF 'password env IMAP_PASSWORD is not set' <<<"$np" \
  || fail no-password "imap.ts profile failed without a password, but not with \"password env IMAP_PASSWORD is not set\""
echo "OK until the password"
EOF
  out=$(remote_script "$IMAP_REPO" "$IMAP_COMMIT" "$GM_ALIAS" "$GM_USER" <"$WORK/imap-install.sh" 2>&1)
  rc=$?
  printf '%s\n' "$out" >"$EVIDENCE/imap-install.log"
  [ "$rc" -eq 0 ] || { bad "$name" "$(last_failed "$out") (see $EVIDENCE/imap-install.log)"; return; }

  # The password, on stdin to Secrets.ts, as the guide says; then Secrets.ts must report it present.
  printf '%s\n' "$pw" | as_agent 'cd ~/.claude && timeout 60 bun LIFEOS/TOOLS/Secrets.ts set IMAP_PASSWORD' \
    >"$EVIDENCE/imap-secret.log" 2>&1 || { bad "$name" "password: Secrets.ts set IMAP_PASSWORD failed (see $EVIDENCE/imap-secret.log)"; return; }
  out=$(as_agent 'cd ~/.claude && timeout 60 bun LIFEOS/TOOLS/Secrets.ts has IMAP_PASSWORD' 2>&1)
  printf '%s\n' "$out" >>"$EVIDENCE/imap-secret.log"
  grep -q 'IMAP_PASSWORD yes' <<<"$out" || { bad "$name" "password: Secrets.ts has IMAP_PASSWORD says: $out"; return; }

  cat >"$WORK/imap-read.sh" <<'EOF'
set -u
fail() { echo "FAILED $1: $2"; exit 1; }
cd ~/.claude/LIFEOS/TOOLS/Imap || fail profile "no Imap folder"
export SSL_CERT_FILE=$HOME/lct-imap/greenmail-ca.pem
timeout 60 bun imap.ts profile || fail profile "imap.ts profile failed"
list=$(timeout 60 bun imap.ts list "" 5) || fail list "imap.ts list failed"
printf '%s\n' "$list"
grep -qF "$1" <<<"$list" || fail list "the list does not show the test message \"$1\""
EOF
  out=$(remote_script "$subject" <"$WORK/imap-read.sh" 2>&1)
  rc=$?
  printf '%s\n' "$out" >"$EVIDENCE/imap-read.log"
  [ "$rc" -eq 0 ] || { bad "$name" "$(last_failed "$out") (see $EVIDENCE/imap-read.log)"; return; }

  # The guide says the tool, its account file and the password survive a recreate: recreate on the same volume and
  # read again with nothing set up anew. Only the test CA is copied again, because ~/lct-imap is test scaffolding
  # outside the volume. GreenMail keeps its mail in memory and stays up on the same network.
  start_up --force-recreate || { bad "$name" "recreate: docker compose up --force-recreate failed (see $EVIDENCE/up-*.log)"; return; }
  wait_ready || { bad "$name" "recreate: no ssh login after the recreate"; return; }
  as_agent 'umask 077 && mkdir -p ~/lct-imap && cat >~/lct-imap/greenmail-ca.pem' <"$WORK/greenmail/greenmail.pem" \
    || { bad "$name" "recreate: could not copy the test CA into the container again"; return; }
  out=$(remote_script "$subject" <"$WORK/imap-read.sh" 2>&1)
  rc=$?
  printf '%s\n' "$out" >"$EVIDENCE/imap-read-recreate.log"
  [ "$rc" -eq 0 ] || { bad "$name" "recreate: $(last_failed "$out") (see $EVIDENCE/imap-read-recreate.log)"; return; }
  pass "$name (lifeos-imap ${IMAP_COMMIT:0:7}: tests passed, profile and list read the test mailbox, also after a recreate$note)"
}

# commonbook-addon (ISC-127): a throwaway Commonbook built from its own compose.yaml at a pinned commit, with an
# override that keeps it on the test network (no network of its own), publishes no port and gives the image a
# name of its own. It indexes public repositories of one GitHub user (without a token unless LCT_GITHUB_TOKEN is
# set; GitHub allows 60 unauthenticated API requests an hour per address). In the container, with the commonbook
# feature and without sudo: the client installer with --url and --token-file, then find_existing over MCP with curl,
# which must name the expected repository. The token reaches the container on stdin and Commonbook through the
# environment of docker compose; no command line carries it.
CB_REPO=${LCT_COMMONBOOK_REPO:-https://github.com/getcommonbook/commonbook.git}
CB_REF=${LCT_COMMONBOOK_REF:-defbe7d3d25bd05f2797ba48b2dbf51760b0bd45}
CB_GH_USER=${LCT_CB_GITHUB_USER:-basjes1977}
CB_INCLUDE=${LCT_CB_INCLUDE:-lifeos-imap,lifeos-container}
CB_QUERY=${LCT_CB_QUERY:-read mail over IMAP}
CB_EXPECT=${LCT_CB_EXPECT:-lifeos-imap}
CB_URL=http://mcp:8080/mcp
assert_commonbook_addon() {
  local name=commonbook-addon net dir inc='' g token cycle out rc
  printf ',%s,' "$FEATURES" | grep -q ',commonbook,' || { bad "$name" "run with --features commonbook"; return; }
  out=$(as_agent 'command -v jq && command -v python3' 2>&1) || { bad "$name" "packages: jq or python3 is missing for the agent: $out"; return; }
  as_agent 'sudo -n true' >/dev/null 2>&1 && { bad "$name" "sudo works for the agent, so 'without sudo' is not shown (run without the sudo feature)"; return; }
  command -v git >/dev/null || { bad "$name" "git is needed on this machine to fetch Commonbook"; return; }
  net=$(ct_network)
  [ -n "$net" ] || { bad "$name" "could not read the network of $PROJECT"; return; }

  if [ -n "${LCT_COMMONBOOK_DIR:-}" ]; then
    dir=$LCT_COMMONBOOK_DIR
  else
    dir=$WORK/commonbook
    { git clone --quiet "$CB_REPO" "$dir" && git -C "$dir" -c advice.detachedHead=false checkout --quiet --detach "$CB_REF"; } \
      >"$EVIDENCE/commonbook-clone.log" 2>&1 || { bad "$name" "could not fetch Commonbook $CB_REF (see $EVIDENCE/commonbook-clone.log)"; return; }
  fi
  [ -f "$dir/compose.yaml" ] || { bad "$name" "no compose.yaml in $dir"; return; }
  [ -n "$CB_INCLUDE" ] || { bad "$name" "LCT_CB_INCLUDE is empty"; return; }
  IFS=',' read -r -a g <<<"$CB_INCLUDE"
  for out in "${g[@]}"; do inc="$inc${inc:+, }\"$out\""; done
  printf 'sources:\n  - type: github\n    user: %s\n    include: [%s]\n' "$CB_GH_USER" "$inc" >"$WORK/commonbook-repos.yaml"
  CB_IMAGE=lct-commonbook:$RUN_ID
  # This differs from the guide: here all of Commonbook (postgres, sync and mcp) joins the agent's network, so
  # during the test the agent could reach Postgres and sync too. The guide puts only mcp on that network. A network
  # of Commonbook's own beside it was left out because not every Docker host has an address pool free for one.
  cat >"$WORK/commonbook-override.yaml" <<EOF
services:
  sync:
    image: $CB_IMAGE
    volumes:
      - $WORK/commonbook-repos.yaml:/app/repos.yaml:ro
  mcp:
    image: $CB_IMAGE
    ports: !reset []
networks:
  default:
    name: $net
    external: true
EOF
  token=$(rand_hex 32)
  # Read by compose.yaml from the environment; set here so a .env in that folder cannot change them.
  export POSTGRES_PASSWORD COMMONBOOK_MCP_TOKEN GITHUB_TOKEN GITEA_TOKEN COMMONBOOK_SYNC_INTERVAL COMMONBOOK_MCP_TOKENS
  POSTGRES_PASSWORD=$(rand_hex 24)
  COMMONBOOK_MCP_TOKEN=$token
  GITHUB_TOKEN=${LCT_GITHUB_TOKEN:-}
  GITEA_TOKEN=
  COMMONBOOK_SYNC_INTERVAL=3600
  COMMONBOOK_MCP_TOKENS=
  CB_FILES=(-f "$dir/compose.yaml" -f "$WORK/commonbook-override.yaml")
  CB_PROJECT=$PROJECT-cb
  cb_compose up -d --build >"$EVIDENCE/commonbook-up.log" 2>&1 \
    || { bad "$name" "docker compose up --build of Commonbook failed (see $EVIDENCE/commonbook-up.log)"; return; }

  cycle=
  for _ in $(seq 1 300); do
    cycle=$(cb_compose logs --no-color --no-log-prefix sync 2>/dev/null | grep '"event": "cycle"' | head -n 1)
    [ -n "$cycle" ] && break
    sleep 3
  done
  printf '%s\n' "$cycle" >"$EVIDENCE/commonbook-cycle.txt"
  [ -n "$cycle" ] || { bad "$name" "no finished sync cycle within 900 s (see $EVIDENCE/commonbook.log after the teardown)"; return; }
  grep -q '"ok": true' <<<"$cycle" || { bad "$name" "the first sync cycle failed: $cycle"; return; }
  for _ in $(seq 1 60); do
    [ "$(as_agent "curl -fsS --max-time 5 ${CB_URL%/mcp}/healthz" 2>/dev/null)" = ok ] && break
    sleep 3
  done
  [ "$(as_agent "curl -fsS --max-time 5 ${CB_URL%/mcp}/healthz" 2>/dev/null)" = ok ] \
    || { bad "$name" "${CB_URL%/mcp}/healthz did not answer ok from the container"; return; }

  printf '%s\n' "$token" | as_agent 'umask 077 && cat >~/.claude/commonbook.token && chmod 600 ~/.claude/commonbook.token' \
    || { bad "$name" "could not place the token file in the container"; return; }
  cat >"$WORK/commonbook-client.sh" <<'EOF'
set -u
fail() { echo "FAILED $1: $2"; exit 1; }
tf=$HOME/.claude/commonbook.token
rm -rf ~/commonbook
timeout 300 git clone --quiet "$1" ~/commonbook || fail clone "git clone $1 failed"
git -C ~/commonbook -c advice.detachedHead=false checkout --quiet --detach "$2" || fail clone "commit $2 not found"
timeout 120 ~/commonbook/integrations/claude-code/install.sh --url "$3" --token-file "$tf" --allow-insecure-http \
  || fail install "install.sh failed"
timeout 60 claude mcp get commonbook || fail install "claude mcp get commonbook does not show the server"
timeout 60 claude mcp list || echo "claude mcp list exited non-zero (recorded only)"
# The MCP conversation from the Commonbook reference page; the header file holds the token, the command lines do not.
hdr=$(mktemp) && chmod 600 "$hdr" || fail mcp "no header file"
printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' <"$tf")" >"$hdr"
acc='Accept: application/json, text/event-stream'
sid=$(curl -si --max-time 60 "$3" -H @"$hdr" -H 'Content-Type: application/json' -H "$acc" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"curl","version":"0"}}}' \
  | tr -d '\r' | awk 'tolower($1) == "mcp-session-id:" {print $2}')
[ -n "$sid" ] || { rm -f "$hdr"; fail mcp "initialize gave no Mcp-Session-Id"; }
curl -s -o /dev/null --max-time 60 "$3" -H @"$hdr" -H 'Content-Type: application/json' -H "$acc" \
  -H "Mcp-Session-Id: $sid" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
body=$(jq -n -c --arg q "$4" '{jsonrpc: "2.0", id: 2, method: "tools/call", params: {name: "find_existing", arguments: {intent: $q, k: 5}}}')
answer=$(curl -s --max-time 180 "$3" -H @"$hdr" -H 'Content-Type: application/json' -H "$acc" -H "Mcp-Session-Id: $sid" \
  -d "$body" | sed -n 's/^data: //p' | jq -r '.result.content[0].text')
rm -f "$hdr"
printf '%s\n' "$answer"
[ -n "$answer" ] && [ "$answer" != null ] || fail find_existing "no answer text"
grep -qF "$5" <<<"$answer" || fail find_existing "the answer to \"$4\" does not name $5"
EOF
  out=$(remote_script "$CB_REPO" "$CB_REF" "$CB_URL" "$CB_QUERY" "$CB_EXPECT" <"$WORK/commonbook-client.sh" 2>&1)
  rc=$?
  printf '%s\n' "$out" >"$EVIDENCE/commonbook-client.log"
  [ "$rc" -eq 0 ] || { bad "$name" "$(last_failed "$out") (see $EVIDENCE/commonbook-client.log)"; return; }
  pass "$name (find_existing \"$CB_QUERY\" named $CB_EXPECT; Commonbook ${CB_REF:0:7}, client without sudo)"
}

assert_one() {
  local name=$1 want_arch out want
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
      # anything else the init runner ran (a folder, a stray file) must exit 0 too
      printf '%s' "$log" | grep -E '\[custom-init\] .*: exited [1-9]' >/dev/null && { bad "$name" "$(printf '%s' "$log" | grep -E -m1 '\[custom-init\] .*: exited [1-9]')"; return; }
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
    zsh) as_agent '/bin/zsh -c true' && pass "$name" || bad "$name" "/bin/zsh does not run" ;;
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
      out=$(in_ct sh -c "ps -eo args | grep -E '[h]erdr|[r]ex server|[p]ulse.ts|[R]efresh.ts|[s]tatusline-refresh|[l]ifeos-loop:' | grep -v 'lifeos-loop:sshd'")
      [ -z "$out" ] && pass "$name" || bad "$name" "optional processes running: $out"
      ;;
    mux-one)
      out=$(in_ct sh -c "ps -eo user,args | grep '[h]erdr server' | grep -v 'lifeos-loop:'")
      [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { bad "$name" "expected one herdr server, got: $out"; return; }
      printf '%s' "$out" | grep -q '^root' && { bad "$name" "the herdr server runs as root"; return; }
      pass "$name"
      ;;
    rex-arch)
      # the pinned version, read from the script itself, without the package release suffix
      want=$(sed -n 's/^REX_VERSION=\([0-9.]*\).*/\1/p' "$ROOT/init/66-rex.sh")
      out=$(as_agent 'REX_AUTOSTART=0 rex version' | sed -n 's/^rex //p')
      [ -n "$want" ] && [ "$out" = "$want" ] && pass "$name ($want_arch, rex $out)" || bad "$name" "rex version is \"$out\", the pin is \"$want\""
      ;;
    rex-one)
      # the server needs a moment after its loop starts
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        as_agent 'REX_AUTOSTART=0 rex ls' >/dev/null 2>&1 && break
        sleep 1
      done
      as_agent 'REX_AUTOSTART=0 rex ls' >/dev/null || { bad "$name" "rex ls over ssh as the agent user fails"; return; }
      out=$(in_ct sh -c "ps -eo user,args | grep '[r]ex server run' | grep -v 'lifeos-loop:'")
      [ "$(printf '%s\n' "$out" | grep -c .)" -eq 1 ] || { bad "$name" "expected one rex server, got: $out"; return; }
      printf '%s' "$out" | grep -q '^root' && { bad "$name" "the rex server runs as root"; return; }
      pass "$name"
      ;;
    rex-ssh)
      # A Rex client reaching the server the way a Mac or a phone does: over ssh, here from inside the container to
      # its own sshd on port 22, with a throwaway key. It runs Rex's own ssh transport against this repository's
      # sshd settings with the feature on (init/20-sshd.sh). The Mac and iOS apps themselves are not tested by it.
      # shellcheck disable=SC2016 # single quotes on purpose: the remote shell expands these
      out=$(as_agent 'set -e; d=$(mktemp -d); ssh-keygen -q -t ed25519 -N "" -f "$d/k"
        printf "Host lct.example.org\n  HostName 127.0.0.1\n  Port 22\n  User %s\n  IdentityFile %s/k\n  IdentitiesOnly yes\n  StrictHostKeyChecking no\n  UserKnownHostsFile /dev/null\n  LogLevel ERROR\n" "$USER" "$d" >"$HOME/.ssh/config"
        chmod 600 "$HOME/.ssh/config"
        cp "$HOME/.ssh/authorized_keys" "$d/keys.before"; trap "cat \"$d/keys.before\" >\"$HOME/.ssh/authorized_keys\"; rm -f \"$HOME/.ssh/config\"; rex kill lct-probe >/dev/null 2>&1; rm -rf \"$d\"" EXIT
        cat "$d/k.pub" >>"$HOME/.ssh/authorized_keys"
        rex new lct-probe -- sleep 60 >/dev/null
        rex --timeout 30s -S ssh://lct.example.org whoami
        rex --timeout 30s -S ssh://lct.example.org ls' 2>&1)
      # whoami names the way in, so a client that quietly used the local socket instead of ssh fails here
      printf '%s\n' "$out" | grep -q '^endpoint: ssh://' || { bad "$name" "the Rex client did not go over ssh: $out"; return; }
      printf '%s\n' "$out" | grep -q '^lct-probe' && pass "$name" || bad "$name" "a Rex client over ssh did not list the session: $out"
      ;;
    rex-local)
      [ "$FEATURES" = rex ] || { bad "$name" "run with --features rex and nothing else (other features add listeners)"; return; }
      out=$(as_agent 'REX_AUTOSTART=0 rex server status' | grep '^listener:')
      [ -n "$out" ] || { bad "$name" "rex server status names no listener"; return; }
      printf '%s\n' "$out" | grep -qv '(unix' && { bad "$name" "a listener that is not a Unix socket: $out"; return; }
      # netstat in the container names no program (it lacks the rights), so every TCP and UDP listener is compared
      # with what a container without features has: sshd on 22, the image's sshd on 127.0.0.1:2222, Docker's resolver.
      out=$(in_ct netstat -ltnu) || { bad "$name" "netstat failed"; return; }
      printf '%s\n' "$out" | grep -q ':22 ' || { bad "$name" "netstat does not show sshd on port 22, so it proves nothing: $out"; return; }
      out=$(printf '%s\n' "$out" | awk '$1 ~ /^(tcp|udp)/ {print $4}' | grep -vE '(^|:)22$|^127\.0\.0\.1:2222$|^127\.0\.0\.11:' || true)
      [ -z "$out" ] || { bad "$name" "a listener beyond sshd and the resolver, with only rex on: $out"; return; }
      as_agent 'env | grep -qx REX_AUTOSTART=0' || { bad "$name" "an ssh login does not carry REX_AUTOSTART=0"; return; }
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
        compose logs --no-color 2>&1 | grep -q 'feature sudo is ON' || { bad "$name" "no warning in the start log"; return; }
        if [ "$NNP_ON" -eq 0 ]; then
          as_agent 'sudo -n true' || { bad "$name" "sudo is on but does not work"; return; }
        else
          # the sudoers rule is in place, so only no-new-privileges can make sudo fail here
          as_agent 'sudo -n true' 2>/dev/null && { bad "$name" "sudo works while no-new-privileges is on"; return; }
          compose logs --no-color 2>&1 | grep -q 'no-new-privileges is on as well' || { bad "$name" "no warning that no-new-privileges blocks sudo"; return; }
        fi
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
    cc-lock) assert_cc_lock ;;
    caps) assert_caps ;;
    no-new-privs) assert_nnp ;;
    limits) assert_limits ;;
    health) assert_health ;;
    sshd-restrict) assert_sshd_restrict ;;
    net-closed) assert_net_closed ;;
    lifeos-pin) assert_lifeos_pin ;;
    key-fail-closed) assert_key_fail_closed ;;
    cc-unlocked-refused) assert_cc_unlocked_refused ;;
    sibling-closed) assert_sibling_closed ;;
    login-caps) assert_login_caps ;;
    listeners) assert_listeners ;;
    lifeos-placed) assert_lifeos_placed ;;
    lifeos-update) assert_lifeos_update ;;
    imap-addon) assert_imap_addon ;;
    commonbook-addon) assert_commonbook_addon ;;
    # measured and reported by the --twice step above; here only a reminder when --twice is missing
    second-start-same-state) [ "$TWICE" -eq 1 ] || bad "$name" "needs --twice" ;;
    *) bad "$name" "unknown assertion" ;;
  esac
}

start_up || exit 1
wait_ready || exit 1
[ "$STUB" -eq 1 ] && { stub_lifeos; rerun_features; }
as_agent 'echo marker >~/.config/LIFEOS/boot-test-marker'
state_digest >"$EVIDENCE/state-before.txt"

if [ "$TWICE" -eq 1 ]; then
  # ISC-120: a file in the agent's volume tree with another owner. A recursive chown on the restart would give it to
  # the agent; 45-persist.sh may walk the tree only when the top of the volume has the wrong owner.
  OWNER_PROBE=/data/claude-home/.lct-owner-probe
  in_ct sh -c "rm -f $OWNER_PROBE && touch $OWNER_PROBE && chown 4242:4242 $OWNER_PROBE"
  compose restart >"$EVIDENCE/restart.log" 2>&1
  wait_ready || exit 1
  [ "$STUB" -eq 1 ] && rerun_features
  state_digest >"$EVIDENCE/state-after.txt"
  twice_problem=
  diff -u "$EVIDENCE/state-before.txt" "$EVIDENCE/state-after.txt" >"$EVIDENCE/state.diff" || twice_problem="state changed, see $EVIDENCE/state.diff; "
  probe_owner=$(in_ct stat -c %u:%g "$OWNER_PROBE")
  [ "$probe_owner" = 4242:4242 ] || twice_problem="${twice_problem}the restart walked the agent's tree as root (probe owner $probe_owner, not 4242:4242); "
  # and the walk still happens when it is needed: the top with a wrong owner gets the whole tree back to the agent
  agent_owner=$(in_ct sh -c "printf '%s:%s' \"\$(id -u $USER_NAME)\" \"\$(id -g $USER_NAME)\"")
  in_ct chown 4242:4242 /data/claude-home
  in_ct bash /custom-cont-init.d/45-persist.sh >"$EVIDENCE/persist-wrong-owner.log" 2>&1
  [ "$(in_ct stat -c %u:%g /data/claude-home "$OWNER_PROBE" | sort -u)" = "$agent_owner" ] \
    || twice_problem="${twice_problem}with the top of the volume owned by 4242, 45-persist.sh did not give the tree back to $agent_owner; "
  in_ct rm -f "$OWNER_PROBE"
  [ -z "$twice_problem" ] && pass "second-start-same-state (no walk over the agent's tree on a restart)" || bad "second-start-same-state" "$twice_problem"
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
  # with the opt-in, so the install is tried (and fails) instead of being refused
  in_ct env CLAUDE_CODE_VERSION=0.0.0-does-not-exist CLAUDE_CODE_ALLOW_UNLOCKED=yes bash /custom-cont-init.d/40-claude-code.sh >"$EVIDENCE/break-cc.log" 2>&1
  as_agent 'claude --version' >/dev/null && grep -q 'WARNING' "$EVIDENCE/break-cc.log" && pass "break-cc-install" || bad "break-cc-install" "no working claude after a failed install, or no warning"
fi

for a in "${ASSERTS[@]}"; do assert_one "$a"; done
exit "$FAILED"
