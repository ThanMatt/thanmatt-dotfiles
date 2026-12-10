#!/usr/bin/env bash
# :: Cancel an MR's auto-merge ("merge when pipeline succeeds") while I still have
# :: unsubmitted draft comments on it. Drafts are private, so GitLab doesn't count
# :: them as open threads and would merge without them. Once I submit the review,
# :: the threads block the merge themselves (where threads must be resolved).
# ::
# ::   mr-review-hold.sh <mr-url> [--notify] [--dry-run]
# ::     --notify   send a desktop notification when auto-merge is cancelled
# ::     --dry-run  report what would happen, change nothing
# ::
# :: Run by mr-review-done.sh after drafting, and by mr-review-poll.sh on every poll
# :: for MRs with auto-merge on (the author may turn it on after my drafts exist).
# :: Cancelling shows on the MR as a system note. It does not stop a manual merge.
# :: Bash 3.2-compatible (stock macOS). Needs glab, jq.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"

url="${1:?usage: mr-review-hold.sh <mr-url> [--notify] [--dry-run]}"
shift
notify=0 dry=0
for a in "$@"; do
  case "$a" in --notify) notify=1 ;; --dry-run) dry=1 ;; *) echo "unknown option: $a" >&2; exit 2 ;; esac
done

# :: https://gitlab.com/<group/project>/-/merge_requests/<iid>
host="${url%%/-/*}"; host="${host#https://}"; host="${host%%/*}"
project="${url#https://$host/}"; project="${project%%/-/*}"
iid="${url##*/merge_requests/}"; iid="${iid%%[/?#]*}"
pid="${project//\//%2F}"
api="projects/$pid/merge_requests/$iid"

mr="$(glab api "$api")"
[[ "$(jq -r .state <<<"$mr")" == opened && "$(jq -r .merge_when_pipeline_succeeds <<<"$mr")" == true ]] || exit 0

# :: The draft_notes list only holds my own unsubmitted drafts.
drafts="$(glab api --paginate "$api/draft_notes?per_page=100" | jq -s '[.[][]?] | length')"
(( drafts > 0 )) || exit 0

ref="$project!$iid"
if (( dry )); then
  echo "would cancel auto-merge on $ref ($drafts draft(s) pending)"; exit 0
fi
if glab api --method POST "$api/cancel_merge_when_pipeline_succeeds" >/dev/null 2>&1; then
  msg="Cancelled auto-merge on $ref: $drafts draft comment(s) not submitted yet."
  title="⛔ Auto-merge held: $ref" status=0
else
  msg="Could not cancel auto-merge on $ref ($drafts draft(s) pending). It may merge before you submit."
  title="⚠ Auto-merge NOT held: $ref" status=1
fi
echo "$msg"
(( notify )) && { "$SCRIPT_DIR/notify.sh" -u critical "$title" "$msg"$'\n'"$url" || true; }
exit $status
