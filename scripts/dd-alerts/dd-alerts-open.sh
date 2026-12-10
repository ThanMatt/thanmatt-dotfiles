#!/usr/bin/env bash
# :: Continue an alert investigation with Claude in herdr: focus its tab if it is
# :: still open, else resume its session in a new tab of the alerts workspace.
# :: That's how you ask about a background investigation. Used by `c' in the
# :: Emacs dashboard (SPC o D).
# ::   dd-alerts-open.sh <investigation dir>
# :: Exit status 3: the background investigation is still running.
set -euo pipefail
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib.sh"
dir="${1:?usage: dd-alerts-open.sh <investigation dir>}"; dir="${dir%/}"
[[ -f "$dir/meta.json" ]] || { echo "no meta.json in $dir: not an investigation folder" >&2; exit 1; }

sid="$(meta_get "$dir" .session_id)"
agent="$(meta_get "$dir" .agent)"
unit="$(meta_get "$dir" .unit)"
cwd="$(meta_get "$dir" .cwd)"; cwd="${cwd:-$INVESTIGATE_CWD}"
cc="$(meta_get "$dir" .claude_config_dir)"
title="$(meta_get "$dir" '.title // .monitor_name')"
[[ -n "$sid" ]] || { echo "no Claude session is recorded for this investigation" >&2; exit 1; }

if [[ -n "$agent" ]] && herdr agent get "$agent" >/dev/null 2>&1; then
  herdr agent focus "$agent" >/dev/null 2>&1 || true
  echo "Focused $agent in herdr → $HERDR_WORKSPACE_LABEL"
  exit 0
fi
if [[ -n "$unit" ]] && systemctl --user is-active --quiet "$unit" 2>/dev/null; then
  echo "Claude is still investigating in the background ($unit); open it when it has finished" >&2
  exit 3
fi

ws="$(herdr_workspace)" || { echo "herdr isn't running: start it, or resume by hand: cd $cwd && claude --resume $sid" >&2; exit 1; }
claude_args "$dir"
name="alert-$(meta_get "$dir" .monitor_id)"; name="${name:0:20}-$(date +%H%M)"
tab_env=(); [[ -n "$cc" ]] && tab_env=(--env "CLAUDE_CONFIG_DIR=$cc")
tab="$(herdr tab create --workspace "$ws" --cwd "$cwd" --label "alert: ${title:0:28}" --no-focus ${tab_env[@]+"${tab_env[@]}"})"
pane="$(jq -r '.result.root_pane.pane_id // empty' <<<"$tab")"
[[ -n "$pane" ]] || { echo "herdr didn't return a pane for the new tab" >&2; exit 1; }
tries=0
until herdr agent start "$name" --kind claude --pane "$pane" --timeout 60000 -- \
    --resume "$sid" --name "$name" "${CLAUDE_ARGS[@]}" >/dev/null 2>>"$LOG"; do
  (( ++tries >= 3 )) && { echo "Claude didn't start in the new tab; see $LOG" >&2; exit 1; }
  sleep 3
done
meta_set "$dir" '.agent = $a' --arg a "$name"
herdr agent focus "$name" >/dev/null 2>&1 || true
echo "Resumed in herdr → $HERDR_WORKSPACE_LABEL ($name)"
