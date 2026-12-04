#!/usr/bin/env bash
# :: Load/unload the launchd agents in this directory (macOS).
# ::   launchd/install.sh            install + start every *.plist here
# ::   launchd/install.sh --remove   stop + remove them
# ::   Pause one temporarily:  launchctl bootout gui/$(id -u)/com.thanmatt.mr-review
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "macOS only (use systemd/ on Linux)" >&2; exit 1; }

here="$(cd "$(dirname "$0")" && pwd -P)"
agents="$HOME/Library/LaunchAgents"
domain="gui/$(id -u)"
mkdir -p "$agents"

for plist in "$here"/*.plist; do
  label="$(basename "$plist" .plist)"
  launchctl bootout "$domain/$label" 2>/dev/null || true
  if [[ "${1:-}" == "--remove" ]]; then
    rm -f "$agents/$label.plist"; echo "removed $label"; continue
  fi
  # :: launchd refuses symlinked plists in some macOS versions, so copy.
  cp "$plist" "$agents/$label.plist"
  launchctl bootstrap "$domain" "$agents/$label.plist"
  echo "loaded $label"
done
