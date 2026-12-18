# :: Shared by the dd-alerts scripts: config, defaults and small helpers.
# :: Sourced, not run. Machine-specific values live in config.local.sh
# :: (gitignored; see config.example.sh).

# :: systemd and launchd both start with a bare PATH.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
if [[ -z "${HERDR_SOCKET_PATH:-}" && -S "$HOME/.config/herdr/herdr.sock" ]]; then
  export HERDR_SOCKET_PATH="$HOME/.config/herdr/herdr.sock"
fi

DD_ALERTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=/dev/null
[[ -f "$DD_ALERTS_DIR/config.local.sh" ]] && . "$DD_ALERTS_DIR/config.local.sh"

DD_SITE="${DD_SITE:-datadoghq.com}"                          # Datadog site (app.<site>, api.<site>)
# :: Prints the Datadog token: the macOS Keychain, else the Secret Service keyring.
if [[ "$(uname -s)" == Darwin ]]; then
  DD_TOKEN_CMD="${DD_TOKEN_CMD:-security find-generic-password -s datadog-pat -a dd-alerts -w}"
else
  DD_TOKEN_CMD="${DD_TOKEN_CMD:-secret-tool lookup service datadog-pat account dd-alerts}"
fi
DD_MONITOR_TAGS="${DD_MONITOR_TAGS:-}"                       # only monitors with these tags (comma-separated)
PROD_ENVS="${PROD_ENVS:-prod production}"                    # env tag values that mean production
REPOS_ROOT="${REPOS_ROOT:-$HOME/dev}"                        # local clones: $REPOS_ROOT/<repo>
PROD_REPOS="${PROD_REPOS:-}"                                 # repos to check out as deployed: "api web infra:main"
PROD_BRANCH="${PROD_BRANCH:-main}"                           # deployed branch, unless a repo names its own
PROD_WT_ROOT="${PROD_WT_ROOT:-$REPOS_ROOT/worktrees/prod}"   # prod worktrees: $PROD_WT_ROOT/<repo>
INVESTIGATE_CWD="${INVESTIGATE_CWD:-$REPOS_ROOT}"            # Claude's working directory
HERDR_WORKSPACE_LABEL="${HERDR_WORKSPACE_LABEL:-alerts}"     # herdr workspace for investigation tabs
ALERT_CLAUDE_CONFIG_DIR="${ALERT_CLAUDE_CONFIG_DIR:-}"       # Claude account/config; empty = ~/.claude
ALERT_AGENT="${ALERT_AGENT:-}"                               # Claude subagent to investigate as; empty = none
CATCHUP_MAX_HOURS="${CATCHUP_MAX_HOURS:-24}"                 # look back this far for alerts missed while off
CLAUDE_BIN="${CLAUDE_BIN:-claude}"                           # claude executable for background runs
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dd-alerts"
OUT_ROOT="${OUT_ROOT:-$STATE_DIR/alerts}"                    # one folder per alert episode
LOG="$STATE_DIR/poll.log"

mkdir -p "$STATE_DIR" "$OUT_ROOT"

log() { printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*" >>"$LOG"; }

# :: Desktop notification through the MR review bot's cross-platform notify.sh.
notify() { NOTIFY_APP="Datadog alerts" "$DD_ALERTS_DIR/../mr-review/notify.sh" "$@" || true; }

# :: Epoch seconds -> UTC text (GNU date, then BSD date).
fmt_ts() { date -u -d "@$1" "+$2" 2>/dev/null || date -u -r "$1" "+$2"; }
iso() { fmt_ts "$1" '%Y-%m-%d %H:%M UTC'; }

meta_get() { jq -r "($2) // empty" "$1/meta.json" 2>/dev/null || true; }
# :: meta_set <dir> <jq filter> [jq args...]: rewrite meta.json in place. A folder
# :: archived from the dashboard is simply skipped.
meta_set() {
  local dir="$1" filter="$2"; shift 2
  [[ -f "$dir/meta.json" ]] || return 0
  jq "$@" "$filter" "$dir/meta.json" >"$dir/meta.json.tmp" && mv "$dir/meta.json.tmp" "$dir/meta.json"
}

# :: Is the background investigation in <dir> still running? A systemd unit on
# :: Linux; a process id elsewhere (launchd, or no systemd-run).
investigation_running() {
  local unit pid
  unit="$(meta_get "$1" .unit)"; pid="$(meta_get "$1" .pid)"
  if [[ -n "$unit" ]]; then
    systemctl --user is-active --quiet "$unit" 2>/dev/null
  elif [[ -n "$pid" ]]; then
    kill -0 "$pid" 2>/dev/null && [[ "$(ps -p "$pid" -o command= 2>/dev/null)" == *claude* ]]
  else
    return 1
  fi
}

# :: Print the id of the herdr workspace for investigations, creating it if needed.
# :: Fails when herdr isn't running.
herdr_workspace() {
  local id list='first(.result.workspaces[]? | select(.label == $l) | .workspace_id) // empty'
  command -v herdr >/dev/null 2>&1 || return 1
  id="$(herdr workspace list 2>/dev/null | jq -r --arg l "$HERDR_WORKSPACE_LABEL" "$list")" || return 1
  if [[ -z "$id" ]]; then
    herdr workspace create --label "$HERDR_WORKSPACE_LABEL" --cwd "$INVESTIGATE_CWD" --no-focus >/dev/null 2>>"$LOG" || return 1
    id="$(herdr workspace list 2>/dev/null | jq -r --arg l "$HERDR_WORKSPACE_LABEL" "$list")" || return 1
  fi
  [[ -n "$id" ]] && printf '%s' "$id"
}

# :: claude_args <investigation dir>: fill CLAUDE_ARGS with what every
# :: investigation session gets. Investigations are read-only: the prompt and the
# :: agent say so, and these block the obvious ways to change things.
claude_args() {
  CLAUDE_ARGS=(--permission-mode auto --add-dir "$1")
  [[ -d "$PROD_WT_ROOT" ]] && CLAUDE_ARGS+=(--add-dir "$PROD_WT_ROOT")
  [[ -n "$ALERT_AGENT" ]] && CLAUDE_ARGS+=(--agent "$ALERT_AGENT")
  CLAUDE_ARGS+=(
    --allowedTools "Bash($DD_ALERTS_DIR/dd-alerts-done.sh:*)"
    --disallowedTools
      "Bash(git push:*)" "Bash(git commit:*)" "Bash(git checkout:*)" "Bash(git switch:*)" "Bash(git reset:*)"
      "Bash(glab mr note:*)" "Bash(glab mr approve:*)" "Bash(glab mr merge:*)" "Bash(glab mr update:*)"
      "Bash(glab mr close:*)" "Bash(glab issue create:*)" "Bash(glab issue note:*)" "Bash(glab issue update:*)"
      "Bash(glab issue close:*)"
      "mcp__claude_ai_GitLab__save_note" "mcp__claude_ai_GitLab__save_work_item"
      "mcp__claude_ai_GitLab__save_merge_request" "mcp__claude_ai_GitLab__accept_merge_request"
      "mcp__claude_ai_GitLab__add_commit" "mcp__claude_ai_Slack__slack_send_message"
      "mcp__claude_ai_Slack__slack_schedule_message" "mcp__claude_ai_Sentry__update_issue"
      "mcp__claude_ai_Sentry__add_issue_note"
  )
}
