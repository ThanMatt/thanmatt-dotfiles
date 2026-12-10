#!/usr/bin/env bash
# :: Called by Claude when it has written alert.md: records the verdict in
# :: meta.json and notifies you, with an urgency that depends on the verdict.
# :: NOISE on a WARN or a missed alert, and NOT_PROD, stay quiet: they're in the
# :: dashboard (SPC o D, press a) if you want them.
# ::   dd-alerts-done.sh <investigation dir>
set -euo pipefail
# shellcheck source=lib.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib.sh"
dir="${1:?usage: dd-alerts-done.sh <investigation dir>}"; dir="${dir%/}"
md="$dir/alert.md"
[[ -f "$dir/meta.json" ]] || { echo "no meta.json in $dir: not an investigation folder" >&2; exit 1; }
[[ -f "$md" ]] || { echo "no alert.md in $dir: write it first" >&2; exit 1; }

# :: Make sure the write-up links back to the monitor even if Claude left the line out.
if ! grep -q '^MONITOR:' "$md"; then
  { printf 'MONITOR: %s\n' "$(meta_get "$dir" .monitor_url)"; cat "$md"; } >"$md.tmp" && mv "$md.tmp" "$md"
fi

field() { awk -v k="$1:" 'index($0, k) == 1 { v = substr($0, length(k) + 1); gsub(/^[ \t]+|[ \t]+$/, "", v); print v; exit }' "$md"; }
verdict="$(field VERDICT)"; impact="$(field IMPACT)"; summary="$(field SUMMARY)"
title="$(meta_get "$dir" '.title // .monitor_name')"
group="$(meta_get "$dir" .group)"; [[ "$group" == "*" ]] && group=""
emode="$(meta_get "$dir" .mode)"
meta_set "$dir" '.verdict = $v | .done_at = $t' --arg v "$verdict" --argjson t "$(date +%s)"

body="${summary:-See $md}${impact:+ (impact: $impact)}${group:+$'\n'$group}"
case "$verdict" in
  REAL)        notify -u critical "🚨 $title" "$body"; said="notified (critical)" ;;
  NEEDS_HUMAN) notify -u critical "👀 $title needs your eyes" "$body"; said="notified (critical)" ;;
  NOISE)
    if [[ "$emode" == alert || "$emode" == escalated ]]; then
      notify -u low "🔕 $title: looks like noise" "$body"; said="notified (low)"
    else
      said="no notification (NOISE on a $emode)"
    fi ;;
  NOT_PROD)    said="no notification (not production)" ;;
  *)           notify -u critical "❓ $title: investigation ended without a verdict" "See $md"; said="notified (no verdict found)" ;;
esac
log "${dir##*/}: ${verdict:-no verdict}; $said"
echo "recorded ${verdict:-no verdict}; $said"
