#!/usr/bin/env bash
# :: Cross-platform desktop notification that disappears after a timeout.
# ::   notify.sh [-u low|normal|critical] <title> [body]
# ::
# :: Linux: notify-send, expires after NOTIFY_TIMEOUT_MS (default 10000; 0 = never).
# :: macOS: terminal-notifier if installed, else osascript. macOS decides how long
# ::        a notification stays: set the sending app (terminal-notifier, or
# ::        Script Editor for osascript) to "Banners" (temporary) or "Alerts"
# ::        (persistent) in System Settings → Notifications.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -f "$SCRIPT_DIR/config.local.sh" ]] && . "$SCRIPT_DIR/config.local.sh"

urgency=normal
if [[ "${1:-}" == "-u" ]]; then urgency="${2:?}"; shift 2; fi
title="${1:?usage: notify.sh [-u urgency] <title> [body]}"
body="${2:-}"
app="${NOTIFY_APP:-MR review}"   # :: dd-alerts sets "Datadog alerts"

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
    notify-send --app-name="$app" --expire-time="${NOTIFY_TIMEOUT_MS:-10000}" -u "$urgency" "$title" "$body"
    ;;
esac
