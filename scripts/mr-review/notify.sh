#!/usr/bin/env bash
# :: Cross-platform desktop notification that stays until dismissed.
# ::   notify.sh [-u low|normal|critical] <title> [body]
# ::
# :: Linux: notify-send with --expire-time=0 (never expires).
# :: macOS: terminal-notifier if installed, else osascript. macOS decides how long
# ::        a notification stays: set the sending app (terminal-notifier, or
# ::        Script Editor for osascript) to "Persistent"/"Alerts" in
# ::        System Settings → Notifications.
set -euo pipefail

urgency=normal
if [[ "${1:-}" == "-u" ]]; then urgency="${2:?}"; shift 2; fi
title="${1:?usage: notify.sh [-u urgency] <title> [body]}"
body="${2:-}"
app="MR review"

case "$(uname -s)" in
  Darwin)
    if command -v terminal-notifier >/dev/null 2>&1; then
      sound=(); [[ "$urgency" == critical ]] && sound=(-sound default)
      terminal-notifier -group "mr-review-$$-$RANDOM" -title "$app" -subtitle "$title" \
        -message "${body:- }" ${sound[@]+"${sound[@]}"}
    else
      # :: AppleScript strings: escape backslashes and double quotes.
      esc() { local s="${1//\\/\\\\}"; printf '%s' "${s//\"/\\\"}"; }
      osascript -e "display notification \"$(esc "$body")\" with title \"$app\" subtitle \"$(esc "$title")\""
    fi
    ;;
  *)
    notify-send --app-name="$app" --expire-time=0 -u "$urgency" "$title" "$body"
    ;;
esac
