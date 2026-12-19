#!/usr/bin/env bash
# update-pin.sh - move init/.lifeos/pins to another LifeOS release, with the checks the pin file describes.
# Usage, from the repository root:
#   bash scripts/update-pin.sh --check      exit 0 when the pin is the project's latest release, 1 when it is not
#   bash scripts/update-pin.sh              write the pins for the project's latest release
#   bash scripts/update-pin.sh 10.1.2.3     write the pins for that release
# It needs curl, tar and sha256sum, and network access to api.github.com, github.com, raw.githubusercontent.com and
# ourlifeos.ai. It writes init/.lifeos/pins and nothing else: no commit, no push. Read the diff, read the new
# installer (the script prints where it is), and run the boot test before you merge the change. The other places
# that name the tested release (README.md, INSTALL.md, .env.example) say what was tested, so they change by hand,
# after the test.
set -euo pipefail

PINS=init/.lifeos/pins
die() {
  printf 'update-pin: %s\n' "$*" >&2
  exit 2
}
fetch() { curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 300 "$@"; }

[ -r "$PINS" ] || die "$PINS not found; run this from the repository root"
REPO=$(sed -n 's/^LIFEOS_PIN_REPO=//p' "$PINS" | head -n 1)
HAVE=$(sed -n 's/^LIFEOS_PIN_VERSION=//p' "$PINS" | head -n 1)
[[ $REPO =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "LIFEOS_PIN_REPO in $PINS is not owner/name"

CHECK=0
WANT=
for arg in "$@"; do
  case $arg in
    --check) CHECK=1 ;;
    -*) die "unknown option $arg" ;;
    *) WANT=$arg ;;
  esac
done

if [ -z "$WANT" ]; then
  WANT=$(fetch "https://api.github.com/repos/$REPO/releases/latest" | sed -n 's/^ *"tag_name": *"v\{0,1\}\([^"]*\)".*/\1/p' | head -n 1)
  [ -n "$WANT" ] || die "could not read the latest release of $REPO"
fi
[[ $WANT =~ ^[0-9]+(\.[0-9]+)+$ ]] || die "'$WANT' is not a version number"

if [ "$CHECK" -eq 1 ]; then
  if [ "$WANT" = "$HAVE" ]; then
    echo "update-pin: the pin is LifeOS $HAVE, the latest release of $REPO"
    exit 0
  fi
  echo "update-pin: the pin is LifeOS $HAVE, and $REPO has released $WANT. Run: bash scripts/update-pin.sh $WANT" >&2
  exit 1
fi
if [ "$WANT" = "$HAVE" ]; then
  echo "update-pin: the pin is already LifeOS $HAVE"
  exit 0
fi

WORK=$(mktemp -d)
trap 'rm -r "$WORK"' EXIT

# 1. the commit: what GitHub reports for the tag, and what the project's digest record names
COMMIT=$(fetch -H 'Accept: application/vnd.github.sha' "https://api.github.com/repos/$REPO/commits/v$WANT")
[[ $COMMIT =~ ^[0-9a-f]{40}$ ]] || die "GitHub did not give a commit for the tag v$WANT"
RECORD=$(fetch "https://ourlifeos.ai/releases/v$WANT.sha256" | head -n 1)
read -r RECORD_SHA RECORD_COMMIT _ <<<"$RECORD"
[[ ${RECORD_SHA:-} =~ ^[0-9a-f]{64}$ ]] || die "the digest record for v$WANT has no sha256"
[ "${RECORD_COMMIT:-}" = "$COMMIT" ] || die "the tag v$WANT points at $COMMIT, but the project's digest record names ${RECORD_COMMIT:-nothing}"

# 2. the archive: two downloads, and the digest record
fetch -o "$WORK/a.tar.gz" "https://github.com/$REPO/archive/$COMMIT.tar.gz"
fetch -o "$WORK/b.tar.gz" "https://codeload.github.com/$REPO/tar.gz/$COMMIT"
ARCHIVE_SHA=$(sha256sum "$WORK/a.tar.gz" | cut -d' ' -f1)
[ "$ARCHIVE_SHA" = "$(sha256sum "$WORK/b.tar.gz" | cut -d' ' -f1)" ] || die "two downloads of the archive differ"
[ "$ARCHIVE_SHA" = "$RECORD_SHA" ] || die "the archive has sha256 $ARCHIVE_SHA, but the project's digest record says $RECORD_SHA"

# 3. the installer: the file at the commit, and the same file inside the archive
fetch -o "$WORK/install.sh" "https://raw.githubusercontent.com/$REPO/$COMMIT/LifeOS/install/install.sh"
INSTALLER_SHA=$(sha256sum "$WORK/install.sh" | cut -d' ' -f1)
mkdir "$WORK/x"
tar -xzf "$WORK/a.tar.gz" -C "$WORK/x" --strip-components=1 --wildcards '*/LifeOS/install/install.sh'
[ "$INSTALLER_SHA" = "$(sha256sum "$WORK/x/LifeOS/install/install.sh" | cut -d' ' -f1)" ] \
  || die "install.sh at the commit differs from install.sh inside the archive"

# write the pins: the five values, and the lines that say what was checked
TODAY=$(date -u +%Y-%m-%d)
awk -v ver="$WANT" -v commit="$COMMIT" -v inst="$INSTALLER_SHA" -v arch="$ARCHIVE_SHA" -v today="$TODAY" '
  /^# Recorded / {
    print "# Recorded " today " for " ver " by scripts/update-pin.sh:"
    print "#   - the commit is what api.github.com reports for the tag v" ver ", and what the project'"'"'s digest record"
    print "#     https://ourlifeos.ai/releases/v" ver ".sha256 names;"
    print "#   - the archive sha256 was computed over two downloads of the archive (github.com/.../archive/<commit>.tar.gz and"
    print "#     codeload.github.com) and equals the sha256 in the project'"'"'s digest record;"
    print "#   - the installer sha256 is the same for LifeOS/install/install.sh inside that archive and for the file at the"
    print "#     commit on raw.githubusercontent.com."
    skip = 1
    next
  }
  skip && /^# GitHub does not promise/ { skip = 0 }
  skip { next }
  /^LIFEOS_PIN_VERSION=/ { print "LIFEOS_PIN_VERSION=" ver; next }
  /^LIFEOS_PIN_COMMIT=/ { print "LIFEOS_PIN_COMMIT=" commit; next }
  /^LIFEOS_PIN_INSTALLER_SHA256=/ { print "LIFEOS_PIN_INSTALLER_SHA256=" inst; next }
  /^LIFEOS_PIN_ARCHIVE_SHA256=/ { print "LIFEOS_PIN_ARCHIVE_SHA256=" arch; next }
  { print }
' "$PINS" >"$WORK/pins"
grep -q "^LIFEOS_PIN_VERSION=$WANT$" "$WORK/pins" || die "the new pin file does not name $WANT; $PINS is unchanged"
cp "$WORK/pins" "$PINS"

KEEP=$(mktemp /tmp/lifeos-install-"$WANT".XXXXXX)
cp "$WORK/install.sh" "$KEEP"
echo "update-pin: $PINS now pins LifeOS $WANT (was $HAVE), commit $COMMIT"
echo "update-pin: read the new installer before you merge: $KEEP (compare it with the one of $HAVE)"
