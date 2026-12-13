#!/usr/bin/env bash
# Static checks on the CI workflows. Usage: bash scripts/check-ci.sh <boot-test|arm64-job|sha-pins|permissions>
# Run from the repository root. Exit 0 when the check holds, 1 when it does not, 2 on bad usage.
set -euo pipefail

WF_DIR=".github/workflows"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

workflows() {
  [ -d "$WF_DIR" ] || fail "$WF_DIR does not exist"
  local found=0 f
  for f in "$WF_DIR"/*.yml "$WF_DIR"/*.yaml; do
    [ -e "$f" ] || continue
    found=1
    printf '%s\n' "$f"
  done
  [ "$found" -eq 1 ] || fail "no workflow file in $WF_DIR"
}

check_boot_test() {
  local f ok=0 a
  while IFS= read -r f; do
    if grep -q 'scripts/boot-test.sh' "$f"; then
      ok=1
      for a in 'assert scripts-exit0' 'assert lifeos' 'assert sshd-listen'; do
        grep -q -- "boot-test.sh.* --$a" "$f" || fail "$f: boot test lacks --$a"
      done
    fi
  done < <(workflows)
  [ "$ok" -eq 1 ] || fail "no workflow calls scripts/boot-test.sh"
  echo "ok: boot test asserts start-up scripts, lifeos on PATH and sshd"
}

check_arm64_job() {
  local f
  while IFS= read -r f; do
    if grep -Eq '^[[:space:]]*runner:[[:space:]]*ubuntu-[0-9.]+-arm[[:space:]]*$|^[[:space:]]*runs-on:[[:space:]]*ubuntu-[0-9.]+-arm[[:space:]]*$' "$f" \
      && grep -q 'scripts/boot-test.sh' "$f"; then
      echo "ok: $f runs the boot test on an arm64 runner"
      return 0
    fi
  done < <(workflows)
  fail "no job runs the boot test on an arm64 runner"
}

check_sha_pins() {
  local f line bad=0
  while IFS= read -r f; do
    while IFS= read -r line; do
      if ! grep -Eq 'uses:[[:space:]]*[^[:space:]@]+@[0-9a-f]{40}([[:space:]]|$)' <<<"$line"; then
        printf 'not pinned to a commit SHA in %s: %s\n' "$f" "$line" >&2
        bad=1
      fi
    done < <(grep -E '^[[:space:]-]*uses:' "$f" || true)
  done < <(workflows)
  [ "$bad" -eq 0 ] || fail "an action is pinned by tag or branch"
  echo "ok: every action is pinned to a commit SHA"
}

check_permissions() {
  local f
  while IFS= read -r f; do
    awk '
      /^permissions:[[:space:]]*$/ { inblock = 1; next }
      inblock && /^[[:space:]]+[a-z-]+:/ { n++; if ($0 !~ /^[[:space:]]+contents:[[:space:]]*read[[:space:]]*$/) wide = 1; next }
      inblock && /^[^[:space:]#]/ { inblock = 0 }
      END { exit !(n == 1 && !wide) }
    ' "$f" || fail "$f: top-level permissions are not exactly 'contents: read'"
    if grep -Eq '^[[:space:]]+permissions:' "$f"; then
      fail "$f: a job sets its own permissions block"
    fi
  done < <(workflows)
  echo "ok: every workflow runs with permissions: contents: read"
}

# static-checks: CI runs every static check of this repository (check-clean.sh stays out: it is not exported).
check_static_checks() {
  local c
  for c in check-docs check-scripts check-compose check-ci check-security-docs; do
    grep -Eq "^ *(run: )?bash scripts/$c\.sh all$" .github/workflows/ci.yml || fail "CI does not run scripts/$c.sh all"
  done
  echo "ok: CI runs every static check"
}
# dependabot: Dependabot watches the pinned image (docker) and the pinned actions (github-actions).
check_dependabot() {
  local f=.github/dependabot.yml eco
  [ -f "$f" ] || fail "$f is missing"
  for eco in docker github-actions; do
    grep -Eq "package-ecosystem: \"?$eco\"?$" "$f" || fail "$f has no entry for $eco"
  done
  echo "ok: Dependabot watches docker and github-actions"
}

case "${1:-}" in
  boot-test) check_boot_test ;;
  arm64-job) check_arm64_job ;;
  sha-pins) check_sha_pins ;;
  permissions) check_permissions ;;
  static-checks) check_static_checks ;;
  dependabot) check_dependabot ;;
  all)
    rc=0
    for c in boot-test arm64-job sha-pins permissions static-checks dependabot; do bash "$0" "$c" || rc=1; done
    exit "$rc"
    ;;
  *)
    echo "usage: bash scripts/check-ci.sh <boot-test|arm64-job|sha-pins|permissions|static-checks|dependabot|all>" >&2
    exit 2
    ;;
esac
