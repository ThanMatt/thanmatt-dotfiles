#!/usr/bin/env bash
# :: Load/unload the launchd agents in this directory (macOS).
# ::   launchd/install.sh                       install + start every *.plist here
# ::   launchd/install.sh mr-review dd-alerts   only these (com.thanmatt.<name>)
# ::   launchd/install.sh --remove [name...]    stop + remove them
# ::   Pause one temporarily:  launchctl bootout gui/$(id -u)/com.thanmatt.mr-review
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "macOS only (use systemd/ on Linux)" >&2; exit 1; }

remove=0; [[ "${1:-}" == "--remove" ]] && { remove=1; shift; }
only=" $* "

here="$(cd "$(dirname "$0")" && pwd -P)"
agents="$HOME/Library/LaunchAgents"
domain="gui/$(id -u)"
mkdir -p "$agents"

for plist in "$here"/*.plist; do
  label="$(basename "$plist" .plist)"
  [[ "$only" == "  " || "$only" == *" ${label#com.thanmatt.} "* ]] || continue
  launchctl bootout "$domain/$label" 2>/dev/null || true
  if (( remove )); then
    rm -f "$agents/$label.plist"; echo "removed $label"; continue
  fi
  # :: launchd refuses symlinked plists in some macOS versions, so copy.
  cp "$plist" "$agents/$label.plist"
  launchctl bootstrap "$domain" "$agents/$label.plist"
  echo "loaded $label"
done
