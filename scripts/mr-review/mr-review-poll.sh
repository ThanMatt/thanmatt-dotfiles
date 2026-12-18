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
# ::   mr-review-poll.sh --only <group/project!iid> [--force]   (re)review one MR now, in a
# ::                                new tab; exits 4 if its session is still busy (--force: go ahead)
# ::
# :: New commits on a reviewed MR are sent to its open review session once the
# :: head has been stable for REREVIEW_SETTLE_MIN minutes (fresh tab if it was closed).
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
REVIEW_CLAUDE_CONFIG_DIR="${REVIEW_CLAUDE_CONFIG_DIR:-}"     # Claude account/config for reviews; empty = ~/.claude
REVIEW_AGENT="${REVIEW_AGENT:-}"                             # Claude subagent to review as (claude --agent); empty = none
REREVIEW="${REREVIEW:-1}"                                    # re-review when an MR gets new commits (1/0)
REREVIEW_SETTLE_MIN="${REREVIEW_SETTLE_MIN:-10}"             # ...once its head has been unchanged this long
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mr-review"
MR_STATE_DIR="$STATE_DIR/mrs"                                # one file per MR: what was reviewed, by which agent
SEEN="$STATE_DIR/seen"                                        # legacy (pre re-review) list of handled MRs
LOG="$STATE_DIR/poll.log"

mkdir -p "$MR_STATE_DIR"

mode=poll only="" force=0
case "${1:-}" in
  --seed) mode=seed ;;
  --dry-run) mode=dry ;;
  --only) mode=only only="${2:?usage: --only group/project!iid [--force]}"
          [[ "${3:-}" == --force ]] && force=1 ;;
  "") ;;
  *) echo "unknown arg: $1" >&2; exit 2 ;;
esac

# :: One poll at a time. mkdir is atomic everywhere (macOS has no flock); a lock
# :: older than 30 min is from a poll that was killed, so take it over. The timer
# :: just skips a turn; --only was asked for by hand, so it waits for the lock.
LOCK="$STATE_DIR/lock.d"
take_lock() {
  mkdir "$LOCK" 2>/dev/null && return 0
  [[ -n "$(find "$LOCK" -maxdepth 0 -mmin +30 2>/dev/null)" ]] && touch "$LOCK"
}
waited=0
until take_lock; do
  [[ "$mode" == only ]] || exit 0
  (( waited < 120 )) || { echo "another poll is still running; try again in a minute" >&2; exit 1; }
  sleep 2; waited=$((waited + 2))
done
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT

log() { printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*" >>"$LOG"; }
notify() { "$SCRIPT_DIR/notify.sh" "$@" || true; }

# :: Fill ${MR_*} placeholders in a prompt template (no envsubst on macOS).
render() {
  local text var pat
  text="$(cat "$1")"
  # :: Author-controlled fields last, so a title containing "${MR_URL}" stays literal.
  for var in MR_KEY MR_URL MR_DIR MR_DONE MR_POST MR_OLD MR_NEW MR_TGT MR_SRC MR_AUTHOR MR_TITLE; do
    pat='${'"$var"'}'
    text="${text//"$pat"/"${!var:-}"}"
  done
  printf '%s' "$text"
}

# :: ── per-MR state ─────────────────────────────────────────────
# :: REVIEWED_SHA  head commit the last review covered
# :: AGENT         herdr agent name of the review session
# :: PENDING_SHA / PENDING_SINCE  newer head waiting to settle
state_file() { local k="$1"; k="${k//\//_}"; printf '%s/%s' "$MR_STATE_DIR" "${k//!/_}"; }
state_load() {
  REVIEWED_SHA="" AGENT="" PENDING_SHA="" PENDING_SINCE=""
  local f; f="$(state_file "$1")"
  # shellcheck source=/dev/null
  [[ -f "$f" ]] && . "$f"
  return 0
}
state_save() {
  printf 'REVIEWED_SHA=%s\nAGENT=%s\nPENDING_SHA=%s\nPENDING_SINCE=%s\n' \
    "$REVIEWED_SHA" "$AGENT" "$PENDING_SHA" "$PENDING_SINCE" >"$(state_file "$1")"
}
known() { [[ -f "$(state_file "$1")" ]] || grep -qxF "$1" "$SEEN" 2>/dev/null; }

me="$(glab api user | jq -r .username)"
mrs="$(glab api "merge_requests?scope=all&state=opened&reviewer_username=$me&per_page=100" \
  | jq -c '.[] | select(.draft | not) | {key: .references.full, iid, sha, title, author: .author.username,
           source_branch, target_branch, web_url, project: (.references.full | split("!")[0])}')"

# :: First ever run: record what's already open so we don't open a dozen tabs.
if [[ ! -f "$SEEN" && -z "$(ls -A "$MR_STATE_DIR")" && "$mode" == poll ]]; then
  mode=seed
  log "no state yet; seeding instead of reviewing"
fi

workspace_id() {
  herdr workspace list 2>/dev/null \
    | jq -r --arg l "$HERDR_WORKSPACE_LABEL" '.result.workspaces[] | select(.label == $l) | .workspace_id' \
    | head -1
}

# :: Fields of the current MR as shell variables.
mr_vars() {
  key=$(jq -r .key <<<"$1");      iid=$(jq -r .iid <<<"$1");   sha=$(jq -r .sha <<<"$1")
  title=$(jq -r .title <<<"$1");  author=$(jq -r .author <<<"$1")
  src=$(jq -r .source_branch <<<"$1"); tgt=$(jq -r .target_branch <<<"$1")
  url=$(jq -r .web_url <<<"$1");  project=$(jq -r .project <<<"$1")
  repo="$REPOS_ROOT/${project##*/}"
  dir="$WT_ROOT/${project##*/}-mr-$iid"
  meta="$1"
}

# :: Title/author/branches next to the review, for the Emacs review dashboard
# :: (doom/modules/gitlab/reviews.el); the review files only carry the URL.
write_meta() { printf '%s\n' "$meta" >"$dir/.mr-meta.json" || true; }

# :: Fetch the MR head and check it out (detached) in its worktree.
checkout_head() {
  # :: merge-requests/<iid>/head works for fork MRs too
  git -C "$repo" fetch --quiet origin "$tgt" "+refs/merge-requests/$iid/head:refs/mr-review/$iid" || return 1
  if [[ -d "$dir" ]]; then
    git -C "$dir" checkout --quiet --detach "refs/mr-review/$iid"
  else
    git -C "$repo" worktree add --quiet --detach "$dir" "refs/mr-review/$iid"
  fi
}

# :: Keep the previous review next to the new one: .mr-review.<short-sha>.md
# :: (<short-sha>-2, -3... when the same commit was reviewed more than once).
archive_review() {
  local base="$dir/.mr-review.${1:0:8}" to n=1
  to="$base"
  while [[ -e "$to.md" || -e "$to.json" ]]; do n=$((n + 1)); to="$base-$n"; done
  [[ -f "$dir/.mr-review.md" ]] && mv "$dir/.mr-review.md" "$to.md"
  [[ -f "$dir/.mr-review.json" ]] && mv "$dir/.mr-review.json" "$to.json"
  return 0
}

# :: Reviewing the same commit again: rename its lines in .mr-review.posted to
# :: "<sha>.old", so mr-review-post.sh treats those drafts as an earlier review's
# :: (replaces them) instead of skipping the new findings as already drafted.
age_posted() {
  local f="$dir/.mr-review.posted"
  [[ -f "$f" ]] || return 0
  sed "s/^$sha /$sha.old /" "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}

# :: Status of a live review session: prefer the recorded agent name, else any
# :: agent sitting in this MR's worktree (idle ones first). Prints "name status".
find_agent() {
  herdr agent list 2>/dev/null | jq -r --arg n "$AGENT" --arg d "$dir" '
    [.result.agents[]? | select(.name != null)] as $a
    | ([$a[] | select(.name == $n)]
       + ([$a[] | select(.cwd == $d)] | sort_by(.agent_status | IN("idle","done") | not)))
    | first | select(.) | "\(.name) \(.agent_status)"'
}

LAUNCHED_AGENT=""
launch() {   # :: full review in a new tab; uses mr_vars + $1 = which prompt
  local template="${1:-review-prompt.md}" name ws tab pane
  LAUNCHED_AGENT=""
  name="mr-${project##*/}-$iid"; name="${name:0:26}"
  # :: Agent names must be unique among live agents (an old tab of the same MR
  # :: may still be open), so add a suffix when it's taken.
  if herdr agent list 2>/dev/null | jq -e --arg n "$name" '.result.agents[]? | select(.name == $n)' >/dev/null; then
    name="$name-$(date +%H%M)"
  fi

  if [[ ! -d "$repo/.git" ]]; then
    log "$key: no local clone at $repo, notifying only"
    notify "New MR $key" "$title"$'\n'"No local clone at $repo — review it on GitLab: $url"
    return 0
  fi
  checkout_head || { log "$key: fetch/checkout failed"; return 1; }
  write_meta

  ws="$(workspace_id)"
  if [[ -z "$ws" ]]; then
    log "$key: herdr workspace '$HERDR_WORKSPACE_LABEL' not found, notifying only"
    notify "New MR $key" "$title"$'\n'"herdr '$HERDR_WORKSPACE_LABEL' workspace isn't running; worktree ready at $dir"
    return 0
  fi

  local tab_env=()
  [[ -n "$REVIEW_CLAUDE_CONFIG_DIR" ]] && tab_env=(--env "CLAUDE_CONFIG_DIR=$REVIEW_CLAUDE_CONFIG_DIR")
  tab="$(herdr tab create --workspace "$ws" --cwd "$dir" --label "MR !$iid ${project##*/}" --no-focus \
         ${tab_env[@]+"${tab_env[@]}"})"
  pane="$(jq -r .result.root_pane.pane_id <<<"$tab")"

  local prompt MR_KEY="$key" MR_TITLE="$title" MR_AUTHOR="$author" MR_SRC="$src" MR_TGT="$tgt" \
        MR_URL="$url" MR_DIR="$dir" MR_DONE="$SCRIPT_DIR/mr-review-done.sh" MR_POST="$SCRIPT_DIR/mr-review-post.sh" MR_NEW="$sha" MR_OLD="${REVIEWED_SHA:-}"
  prompt="$(render "$SCRIPT_DIR/$template")"
  # :: Optional team/codebase-specific review focus, kept out of the public repo.
  [[ -f "$SCRIPT_DIR/review-prompt.local.md" ]] && prompt+=$'\n\n'"$(cat "$SCRIPT_DIR/review-prompt.local.md")"

  # :: The shell in a fresh tab can take a moment to reach its prompt.
  local tries=0 agent_args=()
  [[ -n "$REVIEW_AGENT" ]] && agent_args=(--agent "$REVIEW_AGENT")
  until herdr agent start "$name" --kind claude --pane "$pane" --timeout 60000 -- \
      --name "$name" ${agent_args[@]+"${agent_args[@]}"} \
      --permission-mode auto \
      --allowedTools "Bash($SCRIPT_DIR/mr-review-done.sh:*)" "Bash($SCRIPT_DIR/mr-review-post.sh:*)" \
      --disallowedTools "Bash(git push:*)" "Bash(glab mr note:*)" "Bash(glab mr approve:*)" \
        "Bash(glab mr merge:*)" "Bash(glab mr update:*)" "Bash(glab mr close:*)" "Bash(glab api:*)" \
        "mcp__claude_ai_GitLab__save_note" "mcp__claude_ai_GitLab__save_merge_request_review" \
        "mcp__claude_ai_GitLab__accept_merge_request" "mcp__claude_ai_GitLab__save_merge_request" \
      >/dev/null 2>>"$LOG"; do
    (( ++tries >= 3 )) && { log "$key: claude failed to start in $pane"; notify -u critical "MR review failed to start" "$key — see $LOG"; return 1; }
    sleep 3
  done

  herdr agent prompt "$name" "$prompt" >/dev/null 2>>"$LOG"
  LAUNCHED_AGENT="$name"
  log "$key: reviewing $sha in $pane ($dir)"
  notify "New MR $key" "$title (by $author)"$'\n'"Claude is reviewing it in herdr → $HERDR_WORKSPACE_LABEL / MR !$iid"
}

# :: New commits on a reviewed MR. Returns 0 when handled, 2 to retry next poll.
rereview() {
  local found agent status prompt
  found="$(find_agent)"; agent="${found%% *}"; status="${found#* }"

  # :: No live session (tab closed) or no worktree: fresh review that knows the old head.
  if [[ -z "$found" || ! -d "$dir" ]]; then
    archive_review "$REVIEWED_SHA"
    launch rereview-prompt.md || return 1
    [[ -n "$LAUNCHED_AGENT" ]] && AGENT="$LAUNCHED_AGENT"
    return 0
  fi
  case "$status" in working|blocked) log "$key: $agent is $status; re-review deferred"; return 2 ;; esac

  checkout_head || { log "$key: fetch/checkout failed"; return 2; }
  write_meta
  archive_review "$REVIEWED_SHA"
  local MR_KEY="$key" MR_TITLE="$title" MR_AUTHOR="$author" MR_SRC="$src" MR_TGT="$tgt" \
        MR_URL="$url" MR_DIR="$dir" MR_DONE="$SCRIPT_DIR/mr-review-done.sh" MR_POST="$SCRIPT_DIR/mr-review-post.sh" MR_NEW="$sha" MR_OLD="$REVIEWED_SHA"
  prompt="$(render "$SCRIPT_DIR/rereview-prompt.md")"
  herdr agent prompt "$agent" "$prompt" >/dev/null 2>>"$LOG" || { log "$key: prompting $agent failed"; return 2; }
  AGENT="$agent"
  log "$key: re-reviewing ${REVIEWED_SHA:0:8}..${sha:0:8} in $agent"
  notify "MR updated $key" "$title (by $author)"$'\n'"New commits — Claude is re-reviewing in $HERDR_WORKSPACE_LABEL / MR !$iid"
}

# :: --only: full review of one MR now, also when its head was already reviewed
# :: (e.g. the session died before it wrote anything). The old review is put away
# :: only once the new session is running, so a failed launch loses nothing.
review_now() {
  local found
  state_load "$key"
  found="$(find_agent)"
  case "${found#* }" in
    working|blocked)
      (( force )) || { echo "$key: ${found%% *} is still ${found#* }" >&2; return 4; } ;;
  esac
  launch || { echo "$key: the review didn't start; see $LOG" >&2; return 1; }
  [[ -n "$LAUNCHED_AGENT" ]] || { echo "$key: no session started (no local clone, or no herdr workspace '$HERDR_WORKSPACE_LABEL'); see $LOG" >&2; return 1; }
  archive_review "${REVIEWED_SHA:-previous}"
  age_posted
  REVIEWED_SHA="$sha" AGENT="$LAUNCHED_AGENT" PENDING_SHA="" PENDING_SINCE=""
  state_save "$key"
  echo "$key: reviewing ${sha:0:8} in $LAUNCHED_AGENT"
}

now="$(date +%s)" only_found=0
while IFS= read -r mr; do
  [[ -z "$mr" ]] && continue
  mr_vars "$mr"

  if [[ "$mode" == only ]]; then
    [[ "$key" == "$only" ]] || continue
    only_found=1
    review_now || exit $?
    break
  fi

  # :: ── never seen: full review ──
  if ! known "$key"; then
    case "$mode" in
      seed) REVIEWED_SHA="$sha" AGENT="" PENDING_SHA="" PENDING_SINCE=""; state_save "$key" ;;
      dry)  echo "would review:    $key  $title" ;;
      poll) REVIEWED_SHA="" AGENT="" PENDING_SHA="" PENDING_SINCE=""
            launch && { REVIEWED_SHA="$sha"; AGENT="$LAUNCHED_AGENT"; state_save "$key"; } ;;
    esac
    continue
  fi

  # :: ── seen before ──
  state_load "$key"
  if [[ -z "$REVIEWED_SHA" ]]; then          # :: legacy entry: adopt the current head, no review
    REVIEWED_SHA="$sha"; [[ "$mode" == dry ]] || state_save "$key"; continue
  fi
  [[ "$sha" == "$REVIEWED_SHA" || "$REREVIEW" != 1 || "$mode" == seed ]] && continue

  # :: New head. Wait until it has been stable for REREVIEW_SETTLE_MIN minutes.
  if [[ "$PENDING_SHA" != "$sha" ]]; then
    [[ "$mode" == dry ]] && { echo "new commits:     $key  (settling)"; continue; }
    PENDING_SHA="$sha" PENDING_SINCE="$now"; state_save "$key"
    log "$key: new head ${sha:0:8}; re-review in ${REREVIEW_SETTLE_MIN}m if no more pushes"
    continue
  fi
  if (( now - PENDING_SINCE < REREVIEW_SETTLE_MIN * 60 )); then
    [[ "$mode" == dry ]] && echo "new commits:     $key  (settling, $(( (now - PENDING_SINCE) / 60 ))m)"
    continue
  fi
  [[ "$mode" == dry ]] && { echo "would re-review: $key  ${REVIEWED_SHA:0:8}..${sha:0:8}"; continue; }

  if rereview; then
    REVIEWED_SHA="$sha" PENDING_SHA="" PENDING_SINCE=""; state_save "$key"
  fi
done <<<"$mrs"

if [[ "$mode" == only && $only_found -eq 0 ]]; then
  echo "$only isn't an open, non-draft MR with you as reviewer" >&2; exit 1
fi
[[ "$mode" == seed ]] && log "seeded $(ls "$MR_STATE_DIR" | wc -l | tr -d ' ') MRs"
exit 0
