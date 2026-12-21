#!/usr/bin/env bash
# Static checks on README.md, INSTALL.md and docs/. Nothing is started or downloaded.
# Usage: bash scripts/check-docs.sh <check>
#   colima-start    the Colima start line names --vm-type, --mount-type and --memory of at least 4
#   mac-binds       every bind-mount source in docs/MAC.md and docs/MAINTENANCE.md lies under the home directory, and the guide says so
#   delete-warning  the `colima delete --data` warning sits in the same section as the backup command
#   backup-restore  docs/MAINTENANCE.md has a backup command and a restore command for the config volume
#   alternatives    Docker Desktop, OrbStack and Apple `container` get exactly one line each under "Other runtimes"
#   readme-head     banner (file present), bold one-liner, badge block and bold link row above the first heading
#   readme-problem  the first section is "The problem", in second person, with one bold promise
#   diagram         README has an ASCII diagram in a code block
#   compat-table    the Compatibility table names the LifeOS version and the five host rows, each with a status
#   install-docs    INSTALL.md and docs/ exist and README links to both
#   looks-like      "What it looks like" has a console block and says it is not a captured log
#   exfil-warning   README or SECURITY.md carries the exfiltration warning and the advice against host secrets
#   quick-start     the Quick start decides on the install terms and runs /LifeOS setup, not only the ssh login
#   readme-size     README is at most 250 lines and has no emoji
#   security-section README has a Security section that says what the container does and does not protect
#   support         README has a "Support the project" section
#   related         README has a "Related projects" section naming lifeos-imap and Commonbook, linking docs/ADD-ONS.md
#   dashboard-ssh-config  docs/FEATURES.md has an ~/.ssh/config block for the dashboard tunnel that ssh reads, with its tested status
#   rex-feature     docs/FEATURES.md names the rex feature, its address, the wider sshd forwarding and what is not tested
#   links           every link inside the repository points to a file and a heading that exist
#   evidence-place  dates and commit hashes of tests are in docs/TESTED.md only
#   security-lists  passed on to scripts/check-security-docs.sh
#   weak <topic>    passed on to scripts/check-security-docs.sh (sudo, image, sandbox, keys)
#   all             every check above except the two that are passed on
# Run from the repository root. Exit 0 when the check holds, 1 when it does not, 2 on bad usage.
set -euo pipefail
export LC_ALL=C.UTF-8

README="README.md"
INSTALL="INSTALL.md"
MAC="docs/MAC.md"
FEATURES="docs/FEATURES.md"
MAINT="docs/MAINTENANCE.md"
TESTED="docs/TESTED.md"
SECURITY="SECURITY.md"
LIFEOS_VERSION_TESTED="10.0.311.1"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}
need() {
  local f
  for f in "$@"; do
    [ -f "$f" ] || fail "$f is missing"
  done
}

# Print the lines of a "## <heading>" section of a file, up to the next "## " heading.
section() {
  awk -v h="$2" '
    /^## / { insec = ($0 == "## " h); next }
    insec { print }
  ' "$1"
}

# Print the lines of a file above its first "## " heading.
head_part() {
  awk '/^## / { exit } { print }' "$1"
}

check_colima_start() {
  need "$MAC"
  local line mem
  line=$(grep -E -m 1 '^colima start ' "$MAC") || fail "$MAC has no line starting with 'colima start '"
  case $line in *--vm-type\ *) ;; *) fail "the colima start line has no --vm-type" ;; esac
  case $line in *--mount-type\ *) ;; *) fail "the colima start line has no --mount-type" ;; esac
  mem=$(printf '%s\n' "$line" | sed -n 's/.*--memory \([0-9][0-9]*\).*/\1/p')
  [ -n "$mem" ] || fail "the colima start line has no --memory"
  [ "$mem" -ge 4 ] || fail "the colima start line gives --memory $mem, need at least 4"
  echo "ok: $line"
}

check_mac_binds() {
  need "$MAC" "$MAINT"
  local src n=0
  while IFS= read -r src; do
    n=$((n + 1))
    case $src in
      \"\$PWD\"* | \$PWD* | \"\$HOME\"* | \$HOME* | '~'*) ;;
      */*) fail "the docs bind-mount '$src', which is not under the home directory" ;;
      *) ;; # a named volume
    esac
  done < <(grep -hoE -- '-v [^ ]+:[^ ]+' "$MAC" "$MAINT" | sed -e 's/^-v //' -e 's/:.*//')
  grep -qi 'home directory' "$MAC" || fail "$MAC does not tell the reader to keep bind-mount sources under the home directory"
  echo "ok: $n -v sources in $MAC and $MAINT, none outside the home directory"
}

check_delete_warning() {
  need "$MAINT"
  local body
  body=$(section "$MAINT" "Back up and restore")
  [ -n "$body" ] || fail "$MAINT has no section '## Back up and restore'"
  grep -q 'colima delete --data' <<<"$body" || fail "the backup section does not warn about 'colima delete --data'"
  grep -qi 'warning' <<<"$body" || fail "the backup section mentions 'colima delete --data' without a warning"
  grep -q 'tar czf' <<<"$body" || fail "the backup section has no backup command"
  echo "ok: the 'colima delete --data' warning is in the same section as the backup command"
}

check_backup_restore() {
  need "$MAINT"
  local body
  body=$(section "$MAINT" "Back up and restore")
  grep -q 'tar czf' <<<"$body" || fail "no backup command"
  grep -q 'lifeos-container_config:/config' <<<"$body" || fail "the commands do not name the config volume"
  grep -q 'tar xzf' <<<"$body" || fail "no restore command"
  echo "ok: backup and restore commands for the config volume are present"
}

check_alternatives() {
  need "$MAC"
  local body name n bullets
  body=$(section "$MAC" "Other runtimes")
  [ -n "$body" ] || fail "$MAC has no section '## Other runtimes'"
  # shellcheck disable=SC2016 # the backticks are literal: the docs write Apple `container` in code font
  for name in 'Docker Desktop' 'OrbStack' 'Apple `container`'; do
    n=$(printf '%s\n' "$body" | grep -cF -- "$name" || true)
    [ "$n" -eq 1 ] || fail "'$name' is on $n lines under 'Other runtimes', want exactly 1"
  done
  bullets=$(printf '%s\n' "$body" | grep -c '^- ' || true)
  [ "$bullets" -eq 3 ] || fail "'Other runtimes' has $bullets lines, want 3"
  echo "ok: one line each for Docker Desktop, OrbStack and Apple container"
}

check_readme_head() {
  need "$README"
  local top banner
  top=$(head_part "$README")
  grep -q '<p align="center">' <<<"$top" || fail "no centred banner block above the first heading"
  banner=$(printf '%s\n' "$top" | sed -n 's/.*<img src="\([^"]*\)".*/\1/p' | head -n 1)
  [ -n "$banner" ] || fail "the centred block has no image"
  [ -f "$banner" ] || fail "the banner image $banner does not exist"
  grep -qE '^\*\*[^*].*\*\*$' <<<"$top" || fail "no bold one-liner above the first heading"
  grep -q '<div align="center">' <<<"$top" || fail "no centred badge block"
  grep -q 'img.shields.io' <<<"$top" || fail "the badge block has no badges"
  grep -qE '^\*\*\[.*\]\(.*\)\*\* · \*\*\[' <<<"$top" || fail "no bold link row with middle dots"
  echo "ok: banner ($banner), one-liner, badges and link row above the first heading"
}

check_readme_problem() {
  need "$README"
  local first body
  first=$(grep -m 1 '^## ' "$README")
  [ "$first" = "## The problem" ] || fail "the first section is '$first', not '## The problem'"
  body=$(section "$README" "The problem")
  grep -qwi 'you' <<<"$body" || fail "'The problem' is not written in second person"
  grep -qE '^\*\*[^*]' <<<"$body" || fail "'The problem' has no bold promise"
  echo "ok: README opens with 'The problem', in second person, with a bold promise"
}

check_diagram() {
  need "$README"
  awk '
    /^```text$/ { inblk = 1; boxes = 0; next }
    /^```/ && inblk { if (boxes >= 2) found = 1; inblk = 0; next }
    inblk && /\+-+/ { boxes++ }
    END { exit found ? 0 : 1 }
  ' "$README" || fail "README has no ASCII diagram in a text code block"
  echo "ok: README has an ASCII diagram"
}

check_compat_table() {
  need "$README"
  local body row
  body=$(section "$README" "Compatibility")
  [ -n "$body" ] || fail "README has no section '## Compatibility'"
  grep -qF "$LIFEOS_VERSION_TESTED" <<<"$body" || fail "the Compatibility section does not name LifeOS $LIFEOS_VERSION_TESTED"
  for row in '^\| Linux amd64 \|' '^\| macOS Intel.*\| Colima' '^\| macOS Intel.*\| Docker Desktop' '^\| macOS Apple Silicon'; do
    grep -qE '(not )?tested' < <(grep -E -- "$row" <<<"$body") || fail "no row with a tested status matching /$row/"
  done
  echo "ok: the Compatibility table names LifeOS $LIFEOS_VERSION_TESTED and every host row has a status"
}

check_install_docs() {
  need "$README" "$INSTALL"
  [ -d docs ] || fail "docs/ is missing"
  grep -q '](INSTALL.md' "$README" || fail "README does not link to INSTALL.md"
  grep -q '](docs/' "$README" || fail "README does not link into docs/"
  echo "ok: INSTALL.md and docs/ exist and README links to both"
}

check_looks_like() {
  need "$README"
  local body
  body=$(section "$README" "What it looks like")
  [ -n "$body" ] || fail "README has no section '## What it looks like'"
  grep -q '^```console' <<<"$body" || fail "'What it looks like' has no console block"
  grep -qiE 'not a captured log|made up' <<<"$body" || fail "'What it looks like' does not say where its lines come from"
  echo "ok: console block with a note on where its lines come from"
}

check_exfil_warning() {
  local f
  for f in "$README" "$SECURITY"; do
    [ -f "$f" ] || continue
    # shellcheck disable=SC2088 # the literal text "~/.ssh" is what the README must contain; it is a search pattern, not a path
    if grep -qi 'exfiltrat' "$f" && grep -q '~/.ssh' "$f"; then
      echo "ok: $f carries the exfiltration warning and the advice against host secrets"
      return 0
    fi
  done
  fail "neither $README nor $SECURITY carries the exfiltration warning with the ~/.ssh advice"
}

check_readme_size() {
  need "$README"
  local n
  n=$(wc -l <"$README")
  [ "$n" -le 250 ] || fail "README has $n lines, the limit is 250"
  # Byte patterns, so it works with any grep: every 4-byte UTF-8 character (U+10000 and up, where the emoji are),
  # the symbol blocks U+2600 to U+27BF and U+2B00 to U+2BFF, and the emoji variation selector U+FE0F.
  local rc=0
  LC_ALL=C grep -nE "$(printf '\360|\342[\230-\236]|\342[\254-\257]|\357\270\217')" "$README" >&2 || rc=$?
  case $rc in
    0) fail "README contains emoji (lines above)" ;;
    1) ;;
    *) fail "the emoji search itself failed (grep exit $rc)" ;;
  esac
  echo "ok: README has $n lines and no emoji"
}

check_security_section() {
  need "$README"
  local body
  body=$(section "$README" "Security")
  [ -n "$body" ] || fail "README has no section '## Security'"
  grep -q 'What it protects' <<<"$body" || fail "the Security section does not say what the container protects"
  grep -q 'What it does not protect' <<<"$body" || fail "the Security section does not say what it does not protect"
  grep -q '](SECURITY.md)' <<<"$body" || fail "the Security section does not link SECURITY.md"
  grep -q '](docs/WHAT-IS-NOT-SAFE.md)' <<<"$body" || fail "the Security section does not link docs/WHAT-IS-NOT-SAFE.md"
  echo "ok: README's Security section says what is and is not protected and links both policy pages"
}

check_support() {
  need "$README"
  grep -q '^## Support the project' "$README" || fail "README has no '## Support the project' section"
  grep -q 'img.shields.io/badge/Buy_me_a_coffee-.*](https://buymeacoffee.com/basjes)' "$README" \
    || fail "README has no Buy me a coffee badge in its badge row"
  grep -q '](https://buymeacoffee.com/basjes)' < <(sed -n '/^## Support the project/,/^## /p' "$README") \
    || fail "the support section has no direct Buy me a coffee link"
  echo "ok: README has a 'Support the project' section with the donation badge and link"
}

check_related() {
  need "$README" docs/ADD-ONS.md
  local body name
  body=$(section "$README" "Related projects")
  [ -n "$body" ] || fail "README has no section '## Related projects'"
  for name in lifeos-imap Commonbook; do
    grep -q "^- .*\[$name\](https://github.com/" <<<"$body" || fail "'Related projects' has no line for $name with its link"
    grep -q '](docs/ADD-ONS.md' < <(grep "^- .*\[$name\]" <<<"$body") || fail "the $name line does not link docs/ADD-ONS.md"
  done
  echo "ok: README names lifeos-imap and Commonbook under 'Related projects', each linking docs/ADD-ONS.md"
}

# dashboard-ssh-config: the block under "The dashboard" is its own Host with the one forward, ssh itself reads every
# line of it (ssh -G parses the file and connects to nothing), and the section says the block is not tested.
check_dashboard_ssh_config() {
  need "$FEATURES"
  local body block fence tmp out want
  body=$(section "$FEATURES" "The dashboard")
  [ -n "$body" ] || fail "$FEATURES has no section '## The dashboard'"
  block=$(printf '%s\n' "$body" | awk '/^Host lifeos-pulse$/ { on = 1 } /^```/ { on = 0 } on')
  [ -n "$block" ] || fail "'The dashboard' has no ssh config block that starts with 'Host lifeos-pulse'"
  # the whole fenced block the Host line sits in, with the label comment above it
  fence=$(printf '%s\n' "$body" | awk '/^```/ { if (on && keep) print buf; on = !on; buf = ""; keep = 0; next } on { buf = buf $0 "\n" } on && /^Host lifeos-pulse$/ { keep = 1 }')
  command -v ssh >/dev/null || fail "ssh is not installed, so the block cannot be parsed"
  tmp=$(mktemp)
  printf '%s\n' "$block" >"$tmp"
  out=$(ssh -G -F "$tmp" lifeos-pulse 2>&1) || { rm -f "$tmp"; fail "ssh -G rejects the block: $out"; }
  rm -f "$tmp"
  # hostname, port and user are the defaults of docker-compose.yml and .env.example; a block that names others is wrong
  for want in 'hostname 127.0.0.1' 'port 2222' 'user agent' 'localforward 31337 [127.0.0.1]:31337' 'sessiontype none' \
    'exitonforwardfailure yes'; do
    grep -qxF -- "$want" <<<"$out" || fail "ssh -G on the block does not say: $want"
  done
  [ "$(grep -c '^localforward ' <<<"$out")" -eq 1 ] || fail "the block has more than one forward"
  grep -qF 'not tested as typed against this container' <<<"$fence" || fail "the block does not carry its 'not tested' label"
  echo "ok: the dashboard ssh config block is present, parsed by ssh and labelled"
}

# rex-feature: docs/FEATURES.md names the rex feature, the address a Rex client adds, and says what was not tested.
check_rex_feature() {
  need "$FEATURES"
  local body
  body=$(section "$FEATURES" "Rex")
  [ -n "$body" ] || fail "$FEATURES has no section '## Rex'"
  # shellcheck disable=SC2016 # single quotes on purpose: the backticks are the text to find
  grep -qF -- '`rex`' <<<"$body" || fail "the Rex section does not name the rex feature"
  grep -qF 'ssh://agent@127.0.0.1:2222' <<<"$body" || fail "the Rex section does not give the address ssh://agent@127.0.0.1:2222"
  tr '\n' ' ' <<<"$body" | grep -q 'real Rex client app.*not tested' || fail "the Rex section does not say what was not tested"
  tr '\n' ' ' <<<"$body" | grep -q 'widens sshd.*PermitOpen' || fail "the Rex section does not say that the feature widens sshd forwarding"
  echo "ok: docs/FEATURES.md names the rex feature, its address, the wider sshd forwarding and what was not tested"
}

check_quick_start() {
  need "$README"
  local qs
  qs=$(section "$README" "Quick start")
  [ -n "$qs" ] || fail "README has no Quick start section"
  # Without the first LifeOS is never placed, without the second the lifeos command does not work.
  grep -q 'LIFEOS_ACCEPT_RESPONSIBILITY=yes' <<<"$qs" || fail "the Quick start does not say how to accept the install terms"
  grep -q '/LifeOS setup' <<<"$qs" || fail "the Quick start stops before /LifeOS setup"
  echo "ok: the Quick start covers the install terms and /LifeOS setup"
}

# The anchors of a file: its headings the way GitHub turns them into ids, and the <a id="..."> of moved sections.
anchors() {
  awk '/^```/ { code = !code; next } !code && /^#+ / { sub(/^#+ /, ""); print }' "$1" \
    | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9 _-]//g' -e 's/ /-/g'
  sed -n 's/.*<a id="\([^"]*\)">.*/\1/p' "$1"
}

# links: a moved heading breaks a link without anyone noticing, so every internal link is followed here.
check_links() {
  local f link file anchor n=0 bad=0
  for f in "$README" "$INSTALL" "$SECURITY" docs/*.md; do
    while IFS= read -r link; do
      case $link in http://* | https://* | mailto:*) continue ;; esac
      n=$((n + 1))
      file=${link%%#*}
      anchor=
      case $link in *'#'*) anchor=${link#*#} ;; esac
      if [ -n "$file" ]; then file=$(dirname "$f")/$file; else file=$f; fi
      if [ ! -e "$file" ]; then
        printf '%s: %s: no such file\n' "$f" "$link" >&2
        bad=1
      elif [ -n "$anchor" ] && ! grep -qxF -- "$anchor" < <(anchors "$file"); then
        printf '%s: %s: no such heading\n' "$f" "$link" >&2
        bad=1
      fi
    done < <(awk '/^```/ { code = !code; next } !code' "$f" | grep -oE '\]\([^) ]+\)' | sed -e 's/^](//' -e 's/)$//')
  done
  [ "$bad" -eq 0 ] || fail "broken links inside the repository (lines above)"
  [ "$n" -gt 0 ] || fail "no internal links found, so nothing was checked"
  echo "ok: $n internal links point to a file and a heading that exist"
}

# evidence-place: test dates and the commits they ran on belong on one page, or the guides fill up with them again.
check_evidence_place() {
  need "$TESTED"
  local f hits
  for f in "$README" "$INSTALL" "$SECURITY" docs/*.md; do
    [ "$f" != "$TESTED" ] || continue
    # The protocol version in the Commonbook example is a date too, and no evidence.
    hits=$(sed 's/"protocolVersion":"[0-9-]*"//' "$f" | grep -nE '20[0-9]{2}-[0-9]{2}-[0-9]{2}|on commit `?[0-9a-f]{7}' || true)
    [ -z "$hits" ] || fail "$f holds test evidence that belongs in $TESTED: $hits"
  done
  echo "ok: test dates and commits are in $TESTED only"
}

run_all() {
  local c rc=0
  for c in colima-start mac-binds delete-warning backup-restore alternatives readme-head readme-problem diagram \
    compat-table install-docs looks-like exfil-warning quick-start readme-size security-section support related \
    dashboard-ssh-config rex-feature links evidence-place; do
    bash "$0" "$c" || rc=1
  done
  return "$rc"
}

case "${1:-}" in
  colima-start) check_colima_start ;;
  mac-binds) check_mac_binds ;;
  delete-warning) check_delete_warning ;;
  backup-restore) check_backup_restore ;;
  alternatives) check_alternatives ;;
  readme-head) check_readme_head ;;
  readme-problem) check_readme_problem ;;
  diagram) check_diagram ;;
  compat-table) check_compat_table ;;
  install-docs) check_install_docs ;;
  looks-like) check_looks_like ;;
  exfil-warning) check_exfil_warning ;;
  quick-start) check_quick_start ;;
  readme-size) check_readme_size ;;
  security-section) check_security_section ;;
  support) check_support ;;
  related) check_related ;;
  dashboard-ssh-config) check_dashboard_ssh_config ;;
  rex-feature) check_rex_feature ;;
  links) check_links ;;
  evidence-place) check_evidence_place ;;
  security-lists | weak) exec bash "$(dirname "$0")/check-security-docs.sh" "$@" ;;
  all) run_all ;;
  *)
    sed -n '2,27p' "$0" >&2
    exit 2
    ;;
esac
