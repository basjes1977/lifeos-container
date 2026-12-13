#!/bin/sh
# statusline-wrapper.sh - hands the statusline input and arguments to the LifeOS statusline script unchanged.
# Installed by lifeos-container (64-statusline.sh) as ~/.claude/statusline-wrapper.sh.
dir=$(dirname "$0")
real="$dir/LIFEOS/LIFEOS_StatusLine.sh"
# The usage rows need account data that LifeOS writes on macOS only. An empty extension directory makes the
# statusline fall back to its plain usage line. not verified: measured on LifeOS 10.0.215.1 only.
noext="$dir/LIFEOS/USER/WORK/statusline-noext"
[ -d "$noext" ] && export LIFEOS_PRIVATE_EXTENSION_DIR="$noext"
if [ -x "$real" ]; then
  exec "$real" "$@"
fi
cat >/dev/null
echo "LifeOS"
