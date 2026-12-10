#!/usr/bin/env bash
# :: Called by the Claude reviewer when it has written .mr-review.md.
# :: Drafts every finding on the MR as private GitLab draft comments (AUTO_DRAFT=1,
# :: replacing unsubmitted drafts from earlier reviews), resolves the threads of
# :: earlier findings the re-review found fixed (AUTO_RESOLVE=1), cancels the MR's
# :: auto-merge while drafts are unsubmitted (HOLD_AUTO_MERGE=1), then sends a
# :: notification whose urgency depends on the verdict.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=/dev/null
[[ -f "$SCRIPT_DIR/config.local.sh" ]] && . "$SCRIPT_DIR/config.local.sh"
AUTO_DRAFT="${AUTO_DRAFT:-1}"
AUTO_RESOLVE="${AUTO_RESOLVE:-1}"
HOLD_AUTO_MERGE="${HOLD_AUTO_MERGE:-1}"
file="${1:?usage: mr-review-done.sh <path/to/.mr-review.md> [mr-url]}"
url="${2:-}"
[[ -f "$file" ]] || { echo "no review file at $file" >&2; exit 1; }

# :: Make sure the review links back to the MR even if Claude left the line out.
if [[ -n "$url" ]] && ! grep -q '^MR:' "$file"; then
  { printf 'MR: %s\n' "$url"; cat "$file"; } >"$file.tmp" && mv "$file.tmp" "$file"
fi

field() { sed -n "s/^$1:[[:space:]]*//p" "$file" | head -1; }
verdict="$(field VERDICT)"; confidence="$(field CONFIDENCE)"; summary="$(field SUMMARY)"
url="${url:-$(field MR)}"
mr="$(basename "$(dirname "$file")")"

# :: Drafts are private until you click "Submit review" on the MR; once submitted they
# :: are open threads, which block the merge where threads must be resolved first.
drafts=""
json="$(dirname "$file")/.mr-review.json"
args=()
[[ "$AUTO_DRAFT" == 1 ]] && args+=(all --replace) || args+=(none)
[[ "$AUTO_RESOLVE" == 1 ]] && args+=(--resolve)
if [[ -f "$json" && ( "$AUTO_DRAFT" == 1 || "$AUTO_RESOLVE" == 1 ) ]]; then
  if out="$("$SCRIPT_DIR/mr-review-post.sh" "$json" "${args[@]}" 2>&1)"; then
    drafts="$(printf '%s\n' "$out" | grep -E '^(Drafted|No findings) ' | tail -1 || true)"
  else
    drafts="⚠ auto-draft failed: $(printf '%s\n' "$out" | tail -1)"
  fi
  printf '%s\n\n' "$out"
fi

# :: Drafts don't block a merge until submitted, so hold any auto-merge meanwhile.
if [[ "$HOLD_AUTO_MERGE" == 1 && -n "$url" ]]; then
  hold="$("$SCRIPT_DIR/mr-review-hold.sh" "$url" 2>&1 || true)"
  [[ -n "$hold" ]] && { printf '%s\n\n' "$hold"; drafts+="${drafts:+$'\n'}$hold"; }
fi

case "$verdict" in
  NEEDS_HUMAN) urgency=critical title="👀 $mr needs your eyes" ;;
  CHANGES)     urgency=normal   title="✏️ $mr: changes suggested" ;;
  LGTM)        urgency=low      title="✅ $mr looks good" ;;
  *)           urgency=critical title="❓ $mr: review finished (no verdict)" ;;
esac

"$SCRIPT_DIR/notify.sh" -u "$urgency" "$title" "${summary:-see $file} (confidence: ${confidence:-?})${drafts:+$'\n'$drafts}${url:+$'\n'$url}"
echo "notified: $verdict"
