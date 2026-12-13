#!/usr/bin/env bash
# Static checks on SECURITY.md and docs/WHAT-IS-NOT-SAFE.md.
# Usage: bash scripts/check-security-docs.sh security-lists
#        bash scripts/check-security-docs.sh weak <sudo|image|sandbox|keys>
# Run from the repository root. Exit 0 when the check holds, 1 when it does not, 2 on bad usage.
set -euo pipefail

SECURITY="SECURITY.md"
WEAK="docs/WHAT-IS-NOT-SAFE.md"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

# Print the lines of a "## <heading>" section of a file, up to the next "## " heading.
section() {
  awk -v h="$2" '
    /^## / { insec = ($0 == "## " h); next }
    insec { print }
  ' "$1"
}

count_bullets() {
  grep -c '^- ' || true
}

check_security_lists() {
  [ -f "$SECURITY" ] || fail "$SECURITY is missing"
  local n
  n=$(section "$SECURITY" "What counts" | count_bullets)
  [ "$n" -ge 3 ] || fail "$SECURITY: 'What counts' has $n items, need at least 3"
  n=$(section "$SECURITY" "What the setup does not protect against" | count_bullets)
  [ "$n" -ge 3 ] || fail "$SECURITY: 'What the setup does not protect against' has $n items, need at least 3"
  echo "ok: SECURITY.md lists what counts and what the setup does not protect against"
}

# Each weakness is named by a heading and a set of words that must all appear in that section.
check_weak() {
  [ -f "$WEAK" ] || fail "$WEAK is missing"
  local heading
  local -a words
  case "${1:-}" in
    sudo)
      heading="Passwordless sudo"
      words=('passwordless sudo' 'weaker boundary')
      ;;
    image)
      heading="A base image that can change under you"
      words=('latest' 'pin')
      ;;
    sandbox)
      heading="The Claude Code sandbox is off and the default mode is bypass"
      words=('sandbox' 'bypass' 'deny' 'hooks')
      ;;
    keys)
      heading="Keys to other machines"
      words=('SSH keys' 'far end')
      ;;
    *)
      echo "usage: bash scripts/check-security-docs.sh weak <sudo|image|sandbox|keys>" >&2
      exit 2
      ;;
  esac
  local body w
  body=$(section "$WEAK" "$heading")
  [ -n "$body" ] || fail "$WEAK has no section '## $heading'"
  for w in "${words[@]}"; do
    grep -qi -- "$w" <<<"$body" || fail "$WEAK: section '$heading' does not mention '$w'"
  done
  echo "ok: '$heading' is named in $WEAK"
}

case "${1:-}" in
  security-lists) check_security_lists ;;
  weak) shift; check_weak "${1:-}" ;;
  all)
    rc=0
    bash "$0" security-lists || rc=1
    for w in sudo image sandbox keys; do bash "$0" weak "$w" || rc=1; done
    exit "$rc"
    ;;
  *)
    echo "usage: bash scripts/check-security-docs.sh <security-lists|weak <sudo|image|sandbox|keys>|all>" >&2
    exit 2
    ;;
esac
