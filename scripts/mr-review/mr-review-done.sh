#!/usr/bin/env bash
# :: Called by the Claude reviewer when it has written .mr-review.md.
# :: Sends a notification whose urgency depends on the verdict.
set -euo pipefail
file="${1:?usage: mr-review-done.sh <path/to/.mr-review.md>}"
[[ -f "$file" ]] || { echo "no review file at $file" >&2; exit 1; }

field() { sed -n "s/^$1:[[:space:]]*//p" "$file" | head -1; }
verdict="$(field VERDICT)"; confidence="$(field CONFIDENCE)"; summary="$(field SUMMARY)"
mr="$(basename "$(dirname "$file")")"

case "$verdict" in
  NEEDS_HUMAN) urgency=critical title="👀 $mr needs your eyes" ;;
  CHANGES)     urgency=normal   title="✏️ $mr: changes suggested" ;;
  LGTM)        urgency=low      title="✅ $mr looks good" ;;
  *)           urgency=critical title="❓ $mr: review finished (no verdict)" ;;
esac

"$(cd "$(dirname "$0")" && pwd -P)/notify.sh" -u "$urgency" "$title" "${summary:-see $file} (confidence: ${confidence:-?})"
echo "notified: $verdict"
