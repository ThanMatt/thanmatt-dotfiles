#!/usr/bin/env bash
# :: Poll GitLab for open MRs where I'm a reviewer; for each new one, check it
# :: out as a worktree, start a Claude reviewer in a new tab of a herdr
# :: workspace and send a desktop notification. Machine-specific paths and the
# :: workspace name live in config.local.sh (gitignored; see config.example.sh).
# ::
# :: Run by systemd/thanmatt-mr-review.timer (Linux) or
# :: launchd/com.thanmatt.mr-review.plist (macOS). Usage:
# ::   mr-review-poll.sh            normal poll
# ::   mr-review-poll.sh --seed     mark every currently-open MR as seen, launch nothing
# ::   mr-review-poll.sh --dry-run  print what would launch, change nothing
# ::   mr-review-poll.sh --only <group/project!iid>   (re)review one MR now
# ::
# :: Needs: glab, jq, git, herdr, claude. Bash 3.2-compatible (stock macOS).
set -euo pipefail

# :: systemd and launchd both start with a bare PATH.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
if [[ -z "${HERDR_SOCKET_PATH:-}" && -S "$HOME/.config/herdr/herdr.sock" ]]; then
  export HERDR_SOCKET_PATH="$HOME/.config/herdr/herdr.sock"
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=/dev/null
[[ -f "$SCRIPT_DIR/config.local.sh" ]] && . "$SCRIPT_DIR/config.local.sh"
REPOS_ROOT="${REPOS_ROOT:-$HOME/dev}"                       # local clones: $REPOS_ROOT/<project>
WT_ROOT="${WT_ROOT:-$REPOS_ROOT/worktrees}"                  # keep under a dir Claude already trusts
HERDR_WORKSPACE_LABEL="${HERDR_WORKSPACE_LABEL:-work}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mr-review"
SEEN="$STATE_DIR/seen"                                        # lines: <project_path>!<iid>
LOG="$STATE_DIR/poll.log"

mkdir -p "$STATE_DIR"

# :: One poll at a time. mkdir is atomic everywhere (macOS has no flock); a lock
# :: older than 30 min is from a poll that was killed, so take it over.
LOCK="$STATE_DIR/lock.d"
if ! mkdir "$LOCK" 2>/dev/null; then
  [[ -n "$(find "$LOCK" -maxdepth 0 -mmin +30 2>/dev/null)" ]] || exit 0
  touch "$LOCK"
fi
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT

log() { printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*" >>"$LOG"; }
notify() { "$SCRIPT_DIR/notify.sh" "$@" || true; }

# :: Fill ${MR_*} placeholders in the prompt template (no envsubst on macOS).
render() {
  local text var pat
  text="$(cat "$1")"
  # :: Author-controlled fields last, so a title containing "${MR_URL}" stays literal.
  for var in MR_KEY MR_URL MR_DIR MR_DONE MR_TGT MR_SRC MR_AUTHOR MR_TITLE; do
    pat='${'"$var"'}'
    text="${text//"$pat"/"${!var}"}"
  done
  printf '%s' "$text"
}

mode=poll only=""
case "${1:-}" in
  --seed) mode=seed ;;
  --dry-run) mode=dry ;;
  --only) mode=only only="${2:?usage: --only group/project!iid}" ;;
  "") ;;
  *) echo "unknown arg: $1" >&2; exit 2 ;;
esac

me="$(glab api user | jq -r .username)"
mrs="$(glab api "merge_requests?scope=all&state=opened&reviewer_username=$me&per_page=100" \
  | jq -c '.[] | select(.draft | not) | {key: .references.full, iid, title, author: .author.username,
           source_branch, target_branch, web_url, project: (.references.full | split("!")[0])}')"

# :: First ever run: record what's already open so we don't open a dozen tabs.
if [[ ! -f "$SEEN" && "$mode" == poll ]]; then
  mode=seed
  log "no state yet; seeding instead of reviewing"
fi
touch "$SEEN"

workspace_id() {
  herdr workspace list 2>/dev/null \
    | jq -r --arg l "$HERDR_WORKSPACE_LABEL" '.result.workspaces[] | select(.label == $l) | .workspace_id' \
    | head -1
}

launch() {
  local mr="$1"
  local key iid title author src tgt url project repo dir name ws tab pane
  key=$(jq -r .key <<<"$mr");      iid=$(jq -r .iid <<<"$mr")
  title=$(jq -r .title <<<"$mr");  author=$(jq -r .author <<<"$mr")
  src=$(jq -r .source_branch <<<"$mr"); tgt=$(jq -r .target_branch <<<"$mr")
  url=$(jq -r .web_url <<<"$mr");  project=$(jq -r .project <<<"$mr")
  repo="$REPOS_ROOT/${project##*/}"
  dir="$WT_ROOT/${project##*/}-mr-$iid"
  name="mr-${project##*/}-$iid"; name="${name:0:32}"

  if [[ ! -d "$repo/.git" ]]; then
    log "$key: no local clone at $repo, notifying only"
    notify "New MR $key" "$title"$'\n'"No local clone at $repo — review it on GitLab: $url"
    return 0
  fi

  # :: merge-requests/<iid>/head works for fork MRs too
  git -C "$repo" fetch --quiet origin "$tgt" "+refs/merge-requests/$iid/head:refs/mr-review/$iid"
  if [[ -d "$dir" ]]; then
    git -C "$dir" checkout --quiet --detach "refs/mr-review/$iid"
  else
    git -C "$repo" worktree add --quiet --detach "$dir" "refs/mr-review/$iid"
  fi

  ws="$(workspace_id)"
  if [[ -z "$ws" ]]; then
    log "$key: herdr workspace '$HERDR_WORKSPACE_LABEL' not found, notifying only"
    notify "New MR $key" "$title"$'\n'"herdr '$HERDR_WORKSPACE_LABEL' workspace isn't running; worktree ready at $dir"
    return 0
  fi

  tab="$(herdr tab create --workspace "$ws" --cwd "$dir" --label "MR !$iid ${project##*/}" --no-focus)"
  pane="$(jq -r .result.root_pane.pane_id <<<"$tab")"

  local prompt MR_KEY="$key" MR_TITLE="$title" MR_AUTHOR="$author" MR_SRC="$src" MR_TGT="$tgt" \
        MR_URL="$url" MR_DIR="$dir" MR_DONE="$SCRIPT_DIR/mr-review-done.sh"
  prompt="$(render "$SCRIPT_DIR/review-prompt.md")"
  # :: Team/codebase-specific review focus, kept out of the public repo.
  [[ -f "$SCRIPT_DIR/review-prompt.local.md" ]] && prompt+=$'\n\n'"$(cat "$SCRIPT_DIR/review-prompt.local.md")"

  # :: The shell in a fresh tab can take a moment to reach its prompt.
  local tries=0
  until herdr agent start "$name" --kind claude --pane "$pane" --timeout 60000 -- \
      --name "$name" \
      --permission-mode auto \
      --allowedTools "Bash($SCRIPT_DIR/mr-review-done.sh:*)" \
      --disallowedTools "Bash(git push:*)" "Bash(glab mr note:*)" "Bash(glab mr approve:*)" \
        "Bash(glab mr merge:*)" "Bash(glab mr update:*)" "Bash(glab mr close:*)" "Bash(glab api:*)" \
        "mcp__claude_ai_GitLab__save_note" "mcp__claude_ai_GitLab__save_merge_request_review" \
        "mcp__claude_ai_GitLab__accept_merge_request" "mcp__claude_ai_GitLab__save_merge_request" \
      >/dev/null 2>>"$LOG"; do
    (( ++tries >= 3 )) && { log "$key: claude failed to start in $pane"; notify -u critical "MR review failed to start" "$key — see $LOG"; return 1; }
    sleep 3
  done

  herdr agent prompt "$name" "$prompt" >/dev/null 2>>"$LOG"
  log "$key: reviewing in $pane ($dir)"
  notify "New MR $key" "$title (by $author)"$'\n'"Claude is reviewing it in herdr → $HERDR_WORKSPACE_LABEL / MR !$iid"
}

while IFS= read -r mr; do
  [[ -z "$mr" ]] && continue
  key=$(jq -r .key <<<"$mr")
  if [[ "$mode" == only ]]; then
    [[ "$key" == "$only" ]] && launch "$mr"
    continue
  fi
  grep -qxF "$key" "$SEEN" && continue
  case "$mode" in
    seed) echo "$key" >>"$SEEN" ;;
    dry)  echo "would review: $key  $(jq -r .title <<<"$mr")" ;;
    poll) if launch "$mr"; then echo "$key" >>"$SEEN"; fi ;;
  esac
done <<<"$mrs"

[[ "$mode" == seed ]] && log "seeded $(wc -l <"$SEEN") MRs"
exit 0
