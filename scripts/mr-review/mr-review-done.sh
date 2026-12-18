#!/usr/bin/env bash
# :: Called by the Claude reviewer when it has written .mr-review.md.
# :: Drafts every finding on the MR as private GitLab draft comments (AUTO_DRAFT=1,
# :: replacing unsubmitted drafts from earlier reviews), resolves the threads of
# :: earlier findings the re-review found fixed (AUTO_RESOLVE=1), approves
# :: the MR as me on a clean, high-confidence LGTM (AUTO_APPROVE=1, off by default),
# :: then sends a notification whose urgency depends on the verdict.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=/dev/null
[[ -f "$SCRIPT_DIR/config.local.sh" ]] && . "$SCRIPT_DIR/config.local.sh"
AUTO_DRAFT="${AUTO_DRAFT:-1}"
AUTO_RESOLVE="${AUTO_RESOLVE:-1}"
AUTO_APPROVE="${AUTO_APPROVE:-0}"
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
drafts="" post_ok=1
json="$(dirname "$file")/.mr-review.json"
args=()
[[ "$AUTO_DRAFT" == 1 ]] && args+=(all --replace) || args+=(none)
[[ "$AUTO_RESOLVE" == 1 ]] && args+=(--resolve)
if [[ -f "$json" && ( "$AUTO_DRAFT" == 1 || "$AUTO_RESOLVE" == 1 ) ]]; then
  if out="$("$SCRIPT_DIR/mr-review-post.sh" "$json" "${args[@]}" 2>&1)"; then
    drafts="$(printf '%s\n' "$out" | grep -E '^(Drafted|No findings) ' | tail -1 || true)"
  else
    post_ok=0
    drafts="⚠ auto-draft failed: $(printf '%s\n' "$out" | tail -1)"
  fi
  printf '%s\n\n' "$out"
fi

# :: Approve the MR as me. Prints one line for the notification; returns 1 when it
# :: didn't approve. Only the exact commit that was reviewed: GitLab rejects the
# :: call if `sha` is no longer the MR's head.
approve() {
  local sha project iid api out
  [[ "$confidence" == high ]] || { echo "Not approved: confidence is ${confidence:-missing}, not high."; return 1; }
  (( post_ok )) || { echo "Not approved: the draft/resolve step failed."; return 1; }
  sha="$(git -C "$(dirname "$file")" rev-parse HEAD 2>/dev/null)" || sha=""
  jq -e --arg u "$url" --arg s "$sha" '.mr == $u and .head_sha == $s and .findings == []' "$json" >/dev/null 2>&1 \
    || { echo "Not approved: the findings JSON is missing, has findings, or is for another commit or MR."; return 1; }

  # :: https://gitlab.com/<group/project>/-/merge_requests/<iid>
  project="${url#https://*/}"; project="${project%%/-/*}"
  iid="${url##*/merge_requests/}"; iid="${iid%%[/?#]*}"
  api="projects/${project//\//%2F}/merge_requests/$iid"
  if [[ "$(glab api "$api/approvals" 2>/dev/null | jq -r .user_has_approved 2>/dev/null)" == true ]]; then
    echo "Already approved by you."; return 0
  fi
  if out="$(glab api --method POST "$api/approve" -f "sha=$sha" 2>&1)"; then
    echo "Approved ${sha:0:8} as you."
  else
    echo "⚠ Not approved, GitLab refused: $(printf '%s\n' "$out" | tail -1)"; return 1
  fi
}

approval="" approved=0
if [[ "$AUTO_APPROVE" == 1 && "$verdict" == LGTM ]]; then
  approval="$(approve)" && approved=1
  printf '%s\n\n' "$approval"
  drafts+="${drafts:+$'\n'}$approval"
fi

case "$verdict" in
  NEEDS_HUMAN) urgency=critical title="👀 $mr needs your eyes" ;;
  CHANGES)     urgency=normal   title="✏️ $mr: changes suggested" ;;
  LGTM)        urgency=low      title="✅ $mr looks good"
               if (( approved )); then title="✅ $mr approved"
               elif [[ -n "$approval" ]]; then urgency=normal title="✅ $mr looks good, not approved"; fi ;;
  *)           urgency=critical title="❓ $mr: review finished (no verdict)" ;;
esac

"$SCRIPT_DIR/notify.sh" -u "$urgency" "$title" "${summary:-see $file} (confidence: ${confidence:-?})${drafts:+$'\n'$drafts}${url:+$'\n'$url}"
echo "notified: $verdict"
