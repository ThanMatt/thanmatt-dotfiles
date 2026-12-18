#!/usr/bin/env bash
# :: Poll Datadog for production monitors that are firing and have Claude
# :: investigate each new alert against the code that is deployed. Findings go
# :: to $OUT_ROOT/<episode>/ (meta.json from here; alert.md + alert.json from
# :: Claude); doom/modules/datadog-alerts.el (SPC o D) shows them all.
# :: Machine-specific values live in config.local.sh (gitignored; see config.example.sh).
# ::
# :: Run by systemd/thanmatt-dd-alerts.timer (Linux) or launchd (macOS). Usage:
# ::   dd-alerts-poll.sh                normal poll
# ::   dd-alerts-poll.sh --dry-run      print what would happen, change nothing
# ::   dd-alerts-poll.sh --only <id>    investigate monitor <id> now (its most recently
# ::                                    triggered group, whatever its state), in a tab
# ::
# :: One investigation per alert episode (monitor + group + trigger time):
# ::   ALERT       full investigation in a new tab of the herdr workspace, so you can
# ::               ask follow-up questions (in the background when herdr isn't running)
# ::   WARN        in the background: Claude first decides whether it's the monitor's
# ::               usual noise and investigates fully only if not. You're notified
# ::               only when it matters.
# ::   WARN→ALERT  a full investigation in a tab, building on the WARN triage
# ::   missed      fired and recovered while this machine was off or between polls:
# ::               investigated in the background, up to CATCHUP_MAX_HOURS back
# :: Groups whose env tag isn't production and muted monitors are skipped. When the
# :: monitor doesn't say which env a group is in, Claude checks that first.
# ::
# :: Needs: curl, jq, git, claude; herdr for tabs; systemd-run (else nohup) for
# :: background runs. macOS: launchd/com.thanmatt.dd-alerts.plist runs it.
# :: Testing: DD_ALERTS_HEADLESS=1 forces background runs, DD_ALERTS_NO_SYSTEMD=1
# :: takes the macOS (nohup) path, CLAUDE_BIN=<stub> swaps the claude binary.
set -euo pipefail
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib.sh"
ACTIVE_DIR="$STATE_DIR/active"    # one file per firing group we're tracking
mkdir -p "$ACTIVE_DIR"

mode=poll only=""
case "${1:-}" in
  --dry-run) mode=dry ;;
  --only) mode=only only="${2:?usage: --only <monitor id>}" ;;
  "") ;;
  *) echo "unknown arg: $1" >&2; exit 2 ;;
esac

# :: One poll at a time. mkdir is atomic everywhere (macOS has no flock); a lock
# :: older than 30 min is from a poll that was killed, so take it over.
LOCK="$STATE_DIR/lock.d"
if ! mkdir "$LOCK" 2>/dev/null; then
  if [[ -z "$(find "$LOCK" -maxdepth 0 -mmin +30 2>/dev/null)" ]]; then
    [[ "$mode" == poll ]] && exit 0
    echo "another poll is running; try again in a minute" >&2; exit 1
  fi
  touch "$LOCK"
fi
TMP="$(mktemp -d)"
trap 'rmdir "$LOCK" 2>/dev/null || true; rm -rf "$TMP"' EXIT

now="$(date +%s)"

# :: ── Datadog ─────────────────────────────────────────────────

# :: A rejected or missing token silently stops every investigation, so say so
# :: loudly, but at most every 6 hours.
auth_problem() {
  log "$1"
  [[ "$mode" == poll ]] || { echo "$1" >&2; return 0; }
  local stamp="$STATE_DIR/auth-alerted"
  if [[ ! -f "$stamp" || -n "$(find "$stamp" -mmin +360 2>/dev/null)" ]]; then
    notify -u critical "Datadog alert bot can't poll" "$1"$'\n'"Firing monitors won't be investigated until it's fixed. Log: $LOG"
    touch "$stamp"
  fi
}

DD_TOKEN="$(eval "$DD_TOKEN_CMD" 2>/dev/null || true)"
if [[ -z "$DD_TOKEN" ]]; then
  auth_problem "DD_TOKEN_CMD printed no token (is the keyring unlocked? see config.example.sh)"
  exit 1
fi

# :: dd_get <api path> <out file> [curl args...]: prints the HTTP status (000 = no connection).
dd_get() {
  local path="$1" out="$2" code; shift 2
  code="$(curl -sS -G --max-time 60 -o "$out" -w '%{http_code}' \
    -H "Authorization: Bearer $DD_TOKEN" "$@" "https://api.$DD_SITE$path" 2>>"$LOG")" || true
  printf '%s' "${code:-000}"
}

# :: Every monitor, with all its groups' states, into $TMP/monitors.json.
FETCH_CODE=""
fetch_monitors() {
  local page=0 n args=(--data-urlencode group_states=all --data-urlencode with_downtimes=true)
  if [[ "$mode" == only ]]; then
    FETCH_CODE="$(dd_get "/api/v1/monitor/$only" "$TMP/one.json" "${args[@]}")"
    [[ "$FETCH_CODE" == 200 ]] || return 1
    jq '[.]' "$TMP/one.json" >"$TMP/monitors.json"
    return 0
  fi
  [[ -n "$DD_MONITOR_TAGS" ]] && args+=(--data-urlencode "monitor_tags=$DD_MONITOR_TAGS")
  echo '[]' >"$TMP/monitors.json"
  while :; do
    FETCH_CODE="$(dd_get /api/v1/monitor "$TMP/page.json" "${args[@]}" \
      --data-urlencode page_size=500 --data-urlencode "page=$page")"
    [[ "$FETCH_CODE" == 200 ]] || return 1
    jq -s '.[0] + .[1]' "$TMP/monitors.json" "$TMP/page.json" >"$TMP/all.json"
    mv "$TMP/all.json" "$TMP/monitors.json"
    n="$(jq length "$TMP/page.json")"
    if (( n < 500 )); then break; fi
    page=$((page + 1))
  done
}

if ! fetch_monitors; then
  case "$FETCH_CODE" in
    401|403) auth_problem "Datadog rejected the token (HTTP $FETCH_CODE): expired, revoked, or missing the monitors_read scope" ;;
    404)     echo "no monitor with id $only" >&2 ;;
    *)       log "Datadog API unreachable (HTTP $FETCH_CODE); next poll will retry"
             [[ "$mode" == poll ]] || echo "Datadog API unreachable (HTTP $FETCH_CODE)" >&2 ;;
  esac
  exit 1
fi
rm -f "$STATE_DIR/auth-alerted"

# :: Alerts that fired and recovered since the last poll were missed (machine off,
# :: or too short to catch). Look back to the last poll, 5 minutes of overlap
# :: included, but never more than CATCHUP_MAX_HOURS.
since="$now"
if [[ "$mode" == only ]]; then
  since=0
elif [[ -f "$STATE_DIR/last_poll" ]] && (( CATCHUP_MAX_HOURS > 0 )); then
  since=$(( $(cat "$STATE_DIR/last_poll") - 300 ))
  if (( since < now - CATCHUP_MAX_HOURS * 3600 )); then since=$(( now - CATCHUP_MAX_HOURS * 3600 )); fi
fi

# :: One JSON line per monitor group worth a look: firing (Alert/Warn), or OK again
# :: after triggering since $since. Classifies the group as prod / not prod /
# :: unknown from its env tag, else the monitor's env tag, else env:<x> in its query.
read -r -d '' JQ_CANDIDATES <<'JQ' || true
def fill($g): reduce ($g | split(",")[] | select(contains(":")) | capture("^(?<k>[^:]+):(?<v>.*)$")) as $t
  (.; gsub("\\{\\{\\s*" + ($t.k | gsub("\\."; "\\.")) + "\\.name\\s*\\}\\}"; $t.v));
($prodenvs | split(" ") | map(select(. != ""))) as $penvs
| now as $now
| .[] as $m
| ($m.state.groups // {}) as $groups
| (if ($groups | length) == 0 then
     (if $m.overall_state == "Alert" or $m.overall_state == "Warn" then
        [{name: "*", status: $m.overall_state, last_resolved_ts: null,
          last_triggered_ts: (($m.overall_state_modified // "") | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z")
                              | (try fromdateiso8601 catch $now) | floor)}]
      else [] end)
   else [$groups | to_entries[] | .value + {name: (.value.name // .key)}] end)[]
| . as $g
| select($only or .status == "Alert" or .status == "Warn"
         or (.status == "OK" and (.last_triggered_ts // 0) > $since))
| ($g.name | split(",")) as $gtags
| [$gtags[] | select(startswith("env:")) | .[4:]] as $genv
| [($m.tags // [])[] | select(startswith("env:")) | .[4:]] as $tenv
| [($m.query // "") | scan("([!-]?)env:([A-Za-z0-9_.\\-]+)") | select(.[0] == "") | .[1]] as $qenv
| (if ($genv | length) > 0 then $genv elif ($tenv | length) > 0 then $tenv else $qenv end | unique) as $envs
| ($m.options.silenced // {}) as $sil
| ([$sil | to_entries[] | select((.key == "*" or .key == $g.name) and (.value == null or .value > $now))]
   | length > 0) as $silenced
| ([($m.matching_downtimes // [])[]
    | select((.start // 0) <= $now and (.end == null or .end > $now))
    | ((.scope // ["*"]) | if type == "string" then [.] else . end | map(split(",")[])) as $sc
    | select(($sc | index("*")) != null or all($sc[]; . as $t | ($gtags | index($t)) != null))]
   | length > 0) as $downtimed
| {id: $m.id, name: $m.name, title: ($m.name | fill($g.name)), type: $m.type, query: $m.query,
   message: $m.message, priority: $m.priority, tags: ($m.tags // []),
   group: $g.name, status: $g.status,
   triggered: ($g.last_triggered_ts // null), resolved: ($g.last_resolved_ts // null),
   envs: $envs,
   prod: (if ($envs | length) == 0 then "unknown"
          elif any($envs[]; . as $e | any($penvs[]; . == $e)) then "yes" else "no" end),
   muted: ($silenced or $downtimed),
   active: ($g.status == "Alert" or $g.status == "Warn")}
JQ

jq -c --argjson since "$since" --arg prodenvs "$PROD_ENVS" \
  --argjson only "$([[ "$mode" == only ]] && echo true || echo false)" \
  "$JQ_CANDIDATES" "$TMP/monitors.json" >"$TMP/candidates.jsonl"
if [[ "$mode" == only ]]; then
  jq -s -c 'max_by(.triggered // 0) // empty' "$TMP/candidates.jsonl" >"$TMP/one.jsonl"
  mv "$TMP/one.jsonl" "$TMP/candidates.jsonl"
  [[ -s "$TMP/candidates.jsonl" ]] || { echo "monitor $only has no groups to investigate" >&2; exit 1; }
fi

# :: Context for each investigation: what else is firing right now.
OTHER_ALERTS="$(jq -r 'select(.active and (.muted | not) and .prod != "no")
  | "- \(.title)\(if .group == "*" then "" else " [\(.group)]" end): \(.status) since \(.triggered // 0 | todate)"' \
  "$TMP/candidates.jsonl")"

# :: ── per-group state ─────────────────────────────────────────
# :: S_ID S_GROUP    monitor id and group
# :: S_TRIG          trigger time of the episode being tracked
# :: S_STATUS        Alert or Warn, as last investigated
# :: S_DIR           its investigation folder
# :: S_UNIT          systemd unit of a background run (empty for a tab)
state_file() { printf '%s/%s' "$ACTIVE_DIR" "$1"; }
state_load() {
  S_ID="" S_GROUP="" S_TRIG="" S_STATUS="" S_DIR="" S_UNIT=""
  local f; f="$(state_file "$1")"
  # shellcheck source=/dev/null
  [[ -f "$f" ]] && . "$f"
  return 0
}
state_save() {
  printf 'S_ID=%q\nS_GROUP=%q\nS_TRIG=%q\nS_STATUS=%q\nS_DIR=%q\nS_UNIT=%q\n' \
    "$S_ID" "$S_GROUP" "$S_TRIG" "$S_STATUS" "$S_DIR" "$S_UNIT" >"$(state_file "$1")"
}
group_key() { printf '%s_%s' "$1" "$(printf %s "$2" | cksum | cut -d' ' -f1)"; }

# :: ── the deployed code ───────────────────────────────────────
# :: Fetch each PROD_REPOS repo and check its deployed branch out (detached) in
# :: $PROD_WT_ROOT/<repo>. Once per poll. These worktrees belong to the bot: any
# :: local change in them is discarded.
PROD_DONE="" PROD_MD="" PROD_JSON='{}'
prepare_prod() {
  [[ -n "$PROD_DONE" ]] && return 0
  PROD_DONE=1
  local spec r branch repo wt sha when
  for spec in $PROD_REPOS; do
    r="${spec%%:*}"; branch="$PROD_BRANCH"; [[ "$spec" == *:* ]] && branch="${spec#*:}"
    repo="$REPOS_ROOT/$r"; wt="$PROD_WT_ROOT/$r"
    [[ -d "$repo/.git" ]] || { log "prod: no clone at $repo"; continue; }
    git -C "$repo" fetch --quiet origin "$branch" 2>>"$LOG" \
      || log "prod: fetching $r failed; using the last fetched origin/$branch"
    if [[ -e "$wt/.git" ]]; then
      git -C "$wt" checkout --quiet --force --detach "origin/$branch" 2>>"$LOG" || { log "prod: checkout in $wt failed"; continue; }
    else
      mkdir -p "$PROD_WT_ROOT"
      git -C "$repo" worktree add --quiet --detach "$wt" "origin/$branch" 2>>"$LOG" || { log "prod: worktree add $wt failed"; continue; }
    fi
    sha="$(git -C "$wt" rev-parse HEAD)"
    when="$(git -C "$wt" log -1 --format=%cd --date=format:'%Y-%m-%d %H:%M')"
    PROD_MD+="- $r: \`$wt\` (origin/$branch at ${sha:0:10}, committed $when)"$'\n'
    PROD_JSON="$(jq -c --arg r "$r" --arg p "$wt" --arg b "$branch" --arg s "$sha" \
      '. + {($r): {path: $p, branch: $b, sha: $s}}' <<<"$PROD_JSON")"
  done
  return 0
}

# :: ── launching an investigation ──────────────────────────────
# :: Uses the current candidate's c_* fields.

new_uuid() { { uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid; } | tr 'A-Z' 'a-z'; }

monitor_url_at() {   # :: monitor page from an hour before the trigger
  local to=$(( c_res > c_trig ? c_res + 900 : c_trig + 3600 ))
  printf 'https://app.%s/monitors/%s?from_ts=%s000&to_ts=%s000&live=false' "$DD_SITE" "$c_id" "$(( c_trig - 3600 ))" "$to"
}

# :: Fill ${VAR} placeholders and keep only this mode's "<!-- mode: ... -->" blocks.
render_prompt() {   # :: <mode> <dir>
  local text var pat
  text="$(awk -v m="$1" '
    /^<!-- mode:.*-->$/ { inb = 1; keep = 0; for (i = 3; i < NF; i++) if ($i == m) keep = 1; next }
    /^<!-- end mode -->$/ { inb = 0; next }
    !inb || keep { print }' "$DD_ALERTS_DIR/investigate-prompt.md")"
  local ALERT_MODE="$1" ALERT_DIR="$2" ALERT_DONE="$DD_ALERTS_DIR/dd-alerts-done.sh" \
        STATUS="$c_status" MONITOR_ID="$c_id" MONITOR_URL_AT TRIGGERED_AT RESOLVED_AT PROD_NOTE PROD_WORKTREES \
        MONITOR_NAME="$c_title" GROUP="$c_group"
  MONITOR_URL_AT="$(monitor_url_at)"
  TRIGGERED_AT="$(iso "$c_trig")"
  RESOLVED_AT="unknown"; (( c_res > 0 )) && RESOLVED_AT="$(iso "$c_res")"
  case "$c_prod" in
    yes) PROD_NOTE="yes (env: $c_envs)" ;;
    *)   PROD_NOTE="not stated by the monitor${c_envs:+ (env: $c_envs)}: check the group's environment first" ;;
  esac
  PROD_WORKTREES="${PROD_MD:-"(no prod worktrees configured: read the deployed code with git show origin/$PROD_BRANCH:<path>)"}"
  # :: Fields teammates write (monitor names, groups) last, so a "${...}" in them stays literal.
  for var in ALERT_MODE ALERT_DIR ALERT_DONE DD_SITE PROD_WORKTREES STATUS MONITOR_ID MONITOR_URL_AT \
             TRIGGERED_AT RESOLVED_AT PROD_NOTE OTHER_ALERTS MONITOR_NAME GROUP; do
    pat='${'"$var"'}'
    text="${text//"$pat"/"${!var:-none}"}"
  done
  # :: Optional codebase-specific guidance, kept out of the public repo.
  [[ -f "$DD_ALERTS_DIR/investigate-prompt.local.md" ]] && text+=$'\n\n'"$(cat "$DD_ALERTS_DIR/investigate-prompt.local.md")"
  printf '%s\n' "$text"
}

L_HOW="" L_AGENT="" L_UNIT="" L_PID=""

launch_tab() {   # :: <dir> <session id>
  local dir="$1" sid="$2" ws tab pane tabid name tries=0 tab_env=()
  ws="$(herdr_workspace)" || return 1
  name="alert-$c_id"; name="${name:0:26}"
  # :: Agent names must be unique among live agents.
  if herdr agent list 2>/dev/null | jq -e --arg n "$name" '.result.agents[]? | select(.name == $n)' >/dev/null; then
    name="${name:0:20}-$(date +%H%M)"
  fi
  [[ -n "$ALERT_CLAUDE_CONFIG_DIR" ]] && tab_env=(--env "CLAUDE_CONFIG_DIR=$ALERT_CLAUDE_CONFIG_DIR")
  tab="$(herdr tab create --workspace "$ws" --cwd "$INVESTIGATE_CWD" --label "alert: ${c_title:0:28}" --no-focus \
         ${tab_env[@]+"${tab_env[@]}"} 2>>"$LOG")" || return 1
  pane="$(jq -r '.result.root_pane.pane_id // empty' <<<"$tab")"
  tabid="$(jq -r '.result.tab.tab_id // .result.tab_id // empty' <<<"$tab")"
  [[ -n "$pane" ]] || return 1
  # :: The shell in a fresh tab can take a moment to reach its prompt.
  until herdr agent start "$name" --kind claude --pane "$pane" --timeout 60000 -- \
      --name "$name" --session-id "$sid" "${CLAUDE_ARGS[@]}" >/dev/null 2>>"$LOG"; do
    if (( ++tries >= 3 )); then
      [[ -n "$tabid" ]] && herdr tab close "$tabid" >/dev/null 2>&1
      return 1
    fi
    sleep 3
  done
  herdr agent prompt "$name" "$(cat "$dir/prompt.md")" >/dev/null 2>>"$LOG" || return 1
  L_AGENT="$name"
}

# :: Headless `claude -p` in its own transient systemd unit, so it outlives this
# :: oneshot poll service (systemd would kill a plain background child with it).
# :: Without systemd (macOS) it is a nohup'd child: the launchd job sets
# :: AbandonProcessGroup so it survives the poll, and its pid goes in meta.json.
launch_headless() {   # :: <dir> <session id>
  local dir="$1" sid="$2" bin unit e envs=("PATH=$PATH") se=()
  bin="$(command -v "$CLAUDE_BIN")" || return 1
  [[ -n "$ALERT_CLAUDE_CONFIG_DIR" ]] && envs+=("CLAUDE_CONFIG_DIR=$ALERT_CLAUDE_CONFIG_DIR")
  if [[ "${DD_ALERTS_NO_SYSTEMD:-0}" != 1 ]] && command -v systemd-run >/dev/null 2>&1; then
    unit="dd-alert-$key-$now"
    for e in "${envs[@]}"; do se+=(--setenv "$e"); done
    systemd-run --user --quiet --collect --unit "$unit" --working-directory "$INVESTIGATE_CWD" "${se[@]}" \
      --property "StandardInput=file:$dir/prompt.md" \
      --property "StandardOutput=append:$dir/claude.log" --property "StandardError=append:$dir/claude.log" \
      "$bin" -p --session-id "$sid" --name "alert-$c_id" "${CLAUDE_ARGS[@]}" 2>>"$LOG" || return 1
    L_UNIT="$unit"
  else
    ( cd "$INVESTIGATE_CWD" && exec env "${envs[@]}" nohup "$bin" -p --session-id "$sid" --name "alert-$c_id" \
        "${CLAUDE_ARGS[@]}" <"$dir/prompt.md" >>"$dir/claude.log" 2>&1 ) &
    L_PID=$!
    disown
  fi
}

launch() {   # :: <mode> <dir>
  local emode="$1" dir="$2" sid where
  prepare_prod
  sid="$(new_uuid)"
  render_prompt "$emode" "$dir" >"$dir/prompt.md"
  claude_args "$dir"
  L_HOW="" L_AGENT="" L_UNIT="" L_PID=""
  if [[ "$emode" == alert || "$emode" == escalated || "$mode" == only ]] \
     && [[ "${DD_ALERTS_HEADLESS:-0}" != 1 ]] && launch_tab "$dir" "$sid"; then
    L_HOW=tab
  elif launch_headless "$dir" "$sid"; then
    L_HOW=background
  else
    log "$key: could not start an investigation for $dir"
    notify -u critical "Couldn't start an alert investigation" "$c_title"$'\n'"See $LOG"
    return 1
  fi
  meta_set "$dir" '. + {session_id: $sid, launched: $how, agent: (if $a == "" then null else $a end),
      unit: (if $u == "" then null else $u end), pid: (if $p == "" then null else ($p | tonumber) end), cwd: $cwd,
      claude_config_dir: (if $cc == "" then null else $cc end), prod_worktrees: $wt, started_at: $t}' \
    --arg sid "$sid" --arg how "$L_HOW" --arg a "$L_AGENT" --arg u "$L_UNIT" --arg p "$L_PID" --arg cwd "$INVESTIGATE_CWD" \
    --arg cc "$ALERT_CLAUDE_CONFIG_DIR" --argjson wt "$PROD_JSON" --argjson t "$now"
  log "$key: $emode investigation started ($L_HOW ${L_AGENT}${L_UNIT}${L_PID:+pid $L_PID}) in $dir"
  where="in the background"; [[ "$L_HOW" == tab ]] && where="in herdr → $HERDR_WORKSPACE_LABEL"
  local grp=""; [[ "$c_group" != "*" ]] && grp=" · $c_group"
  case "$emode" in
    alert|escalated)
      notify "🔔 $c_title" "$(printf %s "$c_status" | tr a-z A-Z)$grp · Claude is investigating $where" ;;
  esac
  return 0
}

E_DIR=""
start_episode() {   # :: <mode>: new investigation folder for the current candidate, then launch
  local emode="$1" t="$c_trig"
  (( t > 0 )) || t="$now"
  E_DIR="$OUT_ROOT/$(fmt_ts "$t" %Y%m%d-%H%M)-$c_id-${key##*_}"
  [[ "$mode" == only && -d "$E_DIR" ]] && E_DIR="$E_DIR-r$now"
  mkdir -p "$E_DIR"
  jq -n --argjson c "$line" --arg mode "$emode" --arg site "$DD_SITE" --argjson t "$now" '
    {monitor_id: $c.id, monitor_name: $c.name, title: $c.title, monitor_type: $c.type,
     query: $c.query, message: $c.message, priority: $c.priority, tags: $c.tags,
     group: $c.group, status: $c.status, mode: $mode, prod: $c.prod, envs: $c.envs,
     triggered_at: $c.triggered, resolved_at: (if $c.active then null else $c.resolved end),
     detected_at: $t, monitor_url: "https://app.\($site)/monitors/\($c.id)"}' >"$E_DIR/meta.json"
  launch "$emode" "$E_DIR"
}

# :: ── handling each group ─────────────────────────────────────

# :: The WARN triage turned into an ALERT: investigate fully, in the same folder.
escalate() {
  if investigation_running "$S_DIR"; then
    log "$key: escalated to ALERT while the WARN triage is still running; next poll will take it"
    return 1
  fi
  if [[ "$(meta_get "$S_DIR" .verdict)" == NOT_PROD ]]; then
    meta_set "$S_DIR" '.status = "Alert"'
    return 0
  fi
  [[ -f "$S_DIR/alert.md" ]] && mv "$S_DIR/alert.md" "$S_DIR/alert.warn.md"
  [[ -f "$S_DIR/alert.json" ]] && mv "$S_DIR/alert.json" "$S_DIR/alert.warn.json"
  meta_set "$S_DIR" '.status = "Alert" | .mode = "escalated" | .escalated_at = $t | del(.verdict, .done_at)' --argjson t "$now"
  launch escalated "$S_DIR"
}

handle_firing() {
  local emode
  state_load "$key"
  if [[ -n "$S_TRIG" && "$S_TRIG" == "$c_trig" ]]; then        # :: already on it
    if [[ "$S_STATUS" == Warn && "$c_status" == Alert && -d "$S_DIR" ]]; then
      if [[ "$mode" == dry ]]; then echo "would escalate:  $c_title [$c_group]  WARN → ALERT"; return 0; fi
      if escalate; then S_STATUS=Alert; state_save "$key"; fi
    fi
    return 0
  fi
  emode=warn; [[ "$c_status" == Alert ]] && emode=alert
  if [[ "$mode" == dry ]]; then
    echo "would investigate ($emode): $c_title [$c_group]  triggered $(iso "$c_trig")  prod=$c_prod"
    return 0
  fi
  # :: The group re-triggered since we last looked: the earlier episode is over.
  [[ -n "$S_DIR" ]] && meta_set "$S_DIR" '.resolved_at = (.resolved_at // $t)' --argjson t "$c_trig"
  start_episode "$emode" || return 0
  S_ID="$c_id" S_GROUP="$c_group" S_TRIG="$c_trig" S_STATUS="$c_status" S_DIR="$E_DIR" S_UNIT="$L_UNIT"
  state_save "$key"
}

handle_missed() {
  state_load "$key"
  [[ -n "$S_TRIG" && "$S_TRIG" == "$c_trig" ]] && return 0      # :: tracked; the recovery pass closes it
  local t="$c_trig"; (( t > 0 )) || t="$now"
  [[ -d "$OUT_ROOT/$(fmt_ts "$t" %Y%m%d-%H%M)-$c_id-${key##*_}" ]] && return 0
  if [[ "$mode" == dry ]]; then
    echo "would investigate (missed): $c_title [$c_group]  $(iso "$c_trig") → recovered $(iso "$c_res")  prod=$c_prod"
    return 0
  fi
  start_episode missed || true
}

# :: A host group whose monitor names no env (e.g. a {*} by {host} query): look
# :: the host's env tag up, so a staging host costs no Claude run. The host list
# :: endpoint answers with monitors_read alone (the per-host tags one wants hosts_read).
HOST_LOOKUP_DENIED=""
classify_host() {
  local t h="" code envs e pe p=no
  for t in ${c_group//,/ }; do [[ "$t" == host:* ]] && { h="${t#host:}"; break; }; done
  [[ -n "$h" && -z "$HOST_LOOKUP_DENIED" ]] || return 0
  code="$(dd_get /api/v1/hosts "$TMP/host.json" --data-urlencode "filter=host:$h" --data-urlencode count=5)"
  if [[ "$code" != 200 ]]; then
    [[ "$code" == 403 ]] && { HOST_LOOKUP_DENIED=1; log "host env lookup denied (HTTP 403); Claude will check host envs"; }
    return 0
  fi
  envs="$(jq -r --arg h "$h" '[.host_list[]? | select(.host_name == $h or ((.aliases // []) | index($h)) != null)
      | (.tags_by_source // {})[][] | select(startswith("env:")) | .[4:]] | unique | join(",")' "$TMP/host.json")"
  [[ -n "$envs" ]] || return 0
  for e in ${envs//,/ }; do for pe in $PROD_ENVS; do [[ "$e" == "$pe" ]] && p=yes; done; done
  c_prod="$p" c_envs="$envs"
  line="$(jq -c --arg p "$p" --arg e "$envs" '.prod = $p | .envs = ($e | split(","))' <<<"$line")"
}

active_keys=""
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  eval "$(jq -r '@sh "c_id=\(.id) c_title=\(.title) c_group=\(.group) c_status=\(.status) c_trig=\(.triggered // 0) c_res=\(.resolved // 0) c_prod=\(.prod) c_envs=\(.envs | join(",")) c_muted=\(.muted) c_active=\(.active)"' <<<"$line")"
  key="$(group_key "$c_id" "$c_group")"
  [[ "$c_active" == true ]] && active_keys+="$key"$'\n'

  if [[ "$mode" == only ]]; then
    emode=missed
    case "$c_status" in Alert) emode=alert ;; Warn) emode=warn ;; esac
    start_episode "$emode"
    echo "Investigating $c_title [$c_group] ($emode, $L_HOW${L_AGENT:+: herdr agent $L_AGENT}${L_UNIT:+: unit $L_UNIT}${L_PID:+: pid $L_PID})"
    echo "  $E_DIR"
    continue
  fi
  [[ "$c_prod" == unknown && "$c_muted" != true ]] && classify_host
  if [[ "$c_muted" == true || "$c_prod" == no ]]; then
    [[ "$mode" == dry ]] && echo "skip ($([[ "$c_muted" == true ]] && echo muted || echo "env $c_envs")): $c_title [$c_group] $c_status"
    continue
  fi
  if [[ "$c_active" == true ]]; then handle_firing; else handle_missed; fi
done <"$TMP/candidates.jsonl"

[[ "$mode" == only ]] && exit 0

# :: ── recoveries ──────────────────────────────────────────────
# :: A tracked group that is no longer firing (or whose monitor is gone) recovered.
for f in "$ACTIVE_DIR"/*; do
  [[ -f "$f" ]] || continue
  key="${f##*/}"
  grep -qxF "$key" <<<"$active_keys" && continue
  state_load "$key"
  if [[ "$mode" == dry ]]; then echo "recovered:       ${S_DIR##*/}"; continue; fi
  res="$(jq -r --argjson id "${S_ID:-0}" --arg g "$S_GROUP" \
    'first(.[] | select(.id == $id) | .state.groups[$g].last_resolved_ts // empty) // empty' "$TMP/monitors.json")"
  meta_set "$S_DIR" '.resolved_at = (.resolved_at // $t)' --argjson t "${res:-$now}"
  rm -f "$f"
  log "$key: recovered"
done

[[ "$mode" == poll ]] && printf '%s\n' "$now" >"$STATE_DIR/last_poll"
exit 0
