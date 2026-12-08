#!/usr/bin/env bash
# :: Clean up review worktrees whose MR is finished (merged or closed):
# :: close the review tab in herdr, keep the review files, remove the worktree,
# :: its refs/mr-review/<iid> ref and the bot's state for that MR.
# ::
# ::   mr-review-clean.sh               clean every finished review
# ::   mr-review-clean.sh -n            dry run: show what would happen
# ::   mr-review-clean.sh <name>...     only these worktrees (e.g. api-mr-123),
# ::                                    even if the MR is still open
# ::   mr-review-clean.sh -f ...        also when the worktree has other changes,
# ::                                    or its Claude session is still working
# ::
# :: Only touches <repo>-mr-<iid> folders under WT_ROOT (the ones the poller makes).
# :: Review files (.mr-*) are moved to $STATE_DIR/archive/<repo>-mr-<iid>/ first.
# :: Bash 3.2-compatible (stock macOS). Needs glab, jq, git; herdr optional.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
if [[ -z "${HERDR_SOCKET_PATH:-}" && -S "$HOME/.config/herdr/herdr.sock" ]]; then
  export HERDR_SOCKET_PATH="$HOME/.config/herdr/herdr.sock"
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=/dev/null
[[ -f "$SCRIPT_DIR/config.local.sh" ]] && . "$SCRIPT_DIR/config.local.sh"
REPOS_ROOT="${REPOS_ROOT:-$HOME/dev}"
WT_ROOT="${WT_ROOT:-$REPOS_ROOT/worktrees}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mr-review"
MR_STATE_DIR="$STATE_DIR/mrs"
ARCHIVE="$STATE_DIR/archive"

dry=0 force=0 names=()
for a in "$@"; do
  case "$a" in
    -n|--dry-run) dry=1 ;;
    -f|--force) force=1 ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# :: \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $a" >&2; exit 2 ;;
    *) names+=("${a%/}") ;;
  esac
done

run() { if (( dry )); then echo "    would: $*" >&2; else "$@"; fi; }

agents="$(herdr agent list 2>/dev/null || echo '{}')"

if (( ${#names[@]} )); then
  dirs=(); for n in "${names[@]}"; do dirs+=("$WT_ROOT/${n##*/}"); done
else
  dirs=("$WT_ROOT"/*-mr-*)
fi

cleaned=0 kept=0
for wt in "${dirs[@]}"; do
  name="${wt##*/}"
  [[ "$name" =~ ^(.+)-mr-([0-9]+)$ ]] || { [[ -e "$wt" ]] && echo "skip  $name (not a review worktree)"; continue; }
  repo="$REPOS_ROOT/${BASH_REMATCH[1]}" iid="${BASH_REMATCH[2]}"
  [[ -d "$wt" ]] || { echo "skip  $name (no such worktree)"; continue; }

  mr="$(cd "$wt" && glab mr view "$iid" -F json 2>/dev/null)" || mr=""
  [[ -n "$mr" ]] || mr='{}'
  state="$(jq -r '.state // "unknown"' <<<"$mr")"
  key="$(jq -r '.references.full // empty' <<<"$mr")"
  if [[ "$state" == opened && ${#names[@]} -eq 0 ]]; then
    kept=$((kept + 1)); continue
  fi
  if [[ "$state" == unknown && ${#names[@]} -eq 0 ]]; then
    echo "skip  $name (couldn't get MR state from GitLab)"; kept=$((kept + 1)); continue
  fi

  # :: Anything besides the bot's own .mr-* files is someone's work: keep it.
  dirty="$(git -C "$wt" status --porcelain --untracked-files=all | grep -v ' \.mr-' || true)"
  if [[ -n "$dirty" && $force -eq 0 ]]; then
    echo "skip  $name ($state; has other changes, -f to remove anyway):"; sed 's/^/        /' <<<"$dirty"
    kept=$((kept + 1)); continue
  fi

  # :: The review session(s) sitting in this worktree.
  sessions="$(jq -r --arg d "$wt" '.result.agents[]? | select(.cwd == $d) | "\(.tab_id) \(.agent_status) \(.name // "-")"' <<<"$agents")"
  if grep -q ' working ' <<<"$sessions" && [[ $force -eq 0 ]]; then
    echo "skip  $name ($state; its Claude session is still working, -f to remove anyway)"
    kept=$((kept + 1)); continue
  fi

  echo "clean $name ($state${key:+, $key})"
  while read -r tab _ agent; do
    [[ -n "$tab" ]] || continue
    echo "    close herdr tab $tab ($agent)"; run herdr tab close "$tab" >/dev/null || true
  done <<<"$sessions"

  files="$(cd "$wt" && find . -maxdepth 1 -name '.mr-*' -type f)"
  if [[ -n "$files" ]]; then
    echo "    keep review files in ${ARCHIVE/#$HOME/~}/$name/"
    run mkdir -p "$ARCHIVE/$name"
    while read -r f; do run mv -f "$wt/${f#./}" "$ARCHIVE/$name/"; done <<<"$files"
  fi

  echo "    remove worktree"
  run git -C "$repo" worktree remove --force "$wt"
  git -C "$repo" show-ref --quiet "refs/mr-review/$iid" && run git -C "$repo" update-ref -d "refs/mr-review/$iid"

  # :: Forget a finished MR; for an open one keep the state, so the bot doesn't
  # :: review it from scratch (a new push still re-reviews it in a fresh tab).
  if [[ -n "$key" && "$state" != opened ]]; then
    k="${key//\//_}"; sf="$MR_STATE_DIR/${k//!/_}"
    [[ -f "$sf" ]] && run rm -f "$sf"
  fi
  cleaned=$((cleaned + 1))
done

(( dry )) && echo "(dry run: nothing changed)"
echo "Cleaned $cleaned, kept $kept."
