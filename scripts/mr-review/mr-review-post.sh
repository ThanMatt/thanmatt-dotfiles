#!/usr/bin/env bash
# :: Turn chosen findings from a review into GitLab DRAFT comments on the MR,
# :: anchored to their lines. Drafts are visible only to you until you open the
# :: MR and click "Submit review", so nothing goes public from here.
# ::
# ::   mr-review-post.sh <worktree-or-.mr-review.json> <selection> [--force] [--again] [--replace] [--resolve]
# ::     selection: all | blocking | should | nit | 1,3,4 (finding ids; combine with commas) | none
# ::     --force    post even though the MR has new commits since the review
# ::     --again    re-post findings that were already drafted
# ::     --replace  first delete drafts this script made from EARLIER reviews that are
# ::                still unsubmitted (submitted comments and your own drafts are untouched)
# ::     --resolve  resolve the submitted threads of earlier findings listed under the
# ::                JSON's "resolved" (fixed by new commits); only threads you started
# ::
# :: A finding whose thread is already on the MR (submitted from an earlier review,
# :: matched by the hidden <!-- mr-review:KEY --> marker) is not drafted again.
# :: mr-review-done.sh runs this when a review finishes (AUTO_DRAFT / AUTO_RESOLVE).
# ::
# :: A finding whose line isn't part of the MR diff (GitLab only accepts inline
# :: comments there) becomes a general draft comment with a link to the line.
# :: Bash 3.2-compatible (stock macOS). Needs glab, jq.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

target="${1:?usage: mr-review-post.sh <worktree|.mr-review.json> <all|blocking|should|nit|1,3,...> [--force] [--again] [--replace] [--resolve]}"
selection="${2:?say which findings to post: all, blocking, should, nit or ids like 1,3}"
shift 2
force=0 again=0 replace=0 resolve=0
for a in "$@"; do
  case "$a" in --force) force=1 ;; --again) again=1 ;; --replace) replace=1 ;; --resolve) resolve=1 ;; *) echo "unknown option: $a" >&2; exit 2 ;; esac
done

json="$target"; [[ -d "$target" ]] && json="$target/.mr-review.json"
[[ -f "$json" ]] || { echo "no review data at $json (was the review written with findings JSON?)" >&2; exit 1; }
posted_file="$(dirname "$json")/.mr-review.posted"   # lines: <review head sha> <finding id> <draft note id>
touch "$posted_file"
worktree="$(dirname "$json")"

# :: Where a line sits in the MR diff, as "<old_line> <new_line>" ("-" = none),
# :: or nothing if GitLab wouldn't show it (only hunk lines can take inline comments).
diff_position() {   # path old_path line side
  git -C "$worktree" diff -U3 --no-color "$base_sha" "$head_sha" -- "$2" "$1" 2>/dev/null | awk -v want="$3" -v side="$4" '
    /^@@/ { split($2, a, ","); split($3, b, ","); o = -a[1] - 0; n = b[1] + 0; inh = 1; next }
    /^diff --git/ { inh = 0; next }
    !inh { next }
    /^\\/ { next }
    /^ / { if ((side == "new" && n == want) || (side == "old" && o == want)) { print o, n; exit } o++; n++; next }
    /^-/ { if (side == "old" && o == want) { print o, "-"; exit } o++; next }
    /^\+/ { if (side == "new" && n == want) { print "-", n; exit } n++; next }'
}

url="$(jq -r .mr "$json")"
review_sha="$(jq -r .head_sha "$json")"
# :: https://gitlab.com/<group/project>/-/merge_requests/<iid>
host="${url%%/-/*}"; host="${host#https://}"; host="${host%%/*}"
project="${url#https://$host/}"; project="${project%%/-/*}"
iid="${url##*/merge_requests/}"; iid="${iid%%[/?#]*}"
pid="${project//\//%2F}"

mr="$(glab api "projects/$pid/merge_requests/$iid")"
head_sha="$(jq -r .diff_refs.head_sha <<<"$mr")"
base_sha="$(jq -r .diff_refs.base_sha <<<"$mr")"
start_sha="$(jq -r .diff_refs.start_sha <<<"$mr")"

if [[ "$head_sha" != "$review_sha" && $force -eq 0 ]]; then
  echo "The MR has new commits (${review_sha:0:8} reviewed, now ${head_sha:0:8}); line numbers may be off." >&2
  echo "Wait for the re-review, or pass --force to post anyway." >&2
  exit 3
fi

# :: Every finding gets a stable key, kept across re-reviews (the re-reviewer copies
# :: it for findings still open). It goes into each comment as a hidden marker, so a
# :: submitted thread can be matched to its finding later. Written back into the JSON
# :: so the next review can read it from the archived copy.
# :: A second review of the same commit (<sha>.old lines, see mr-review-poll.sh) gets
# :: its own prefix, or its #1 would look like the first review's submitted #1.
prefix="${review_sha:0:8}"
grep -q "^$review_sha\.old " "$posted_file" && prefix+="-$(date +%m%d%H%M)"
tmp="$json.tmp.$$"
jq --arg r "$prefix" 'if .findings then .findings |= map(.key //= ($r + "-" + (.id | tostring))) else . end' \
  "$json" >"$tmp" && mv "$tmp" "$json"
marker() { printf '<!-- mr-review:%s -->' "$1"; }

# :: --replace: delete our drafts from earlier reviews that are still drafts. The
# :: draft_notes list holds only unsubmitted drafts, so submitted ones are never touched.
removed=0
if [[ $replace -eq 1 ]]; then
  drafts="$(glab api --paginate "projects/$pid/merge_requests/$iid/draft_notes?per_page=100" | jq -r '.[]?.id')"
  keep=""
  while read -r sha fid nid; do
    [[ -n "$sha" ]] || continue
    if [[ "$sha" != "$review_sha" && -n "$nid" ]] && grep -qx "$nid" <<<"$drafts"; then
      if glab api --method DELETE "projects/$pid/merge_requests/$iid/draft_notes/$nid" >/dev/null 2>&1; then
        echo "removed   outdated draft for #$fid of ${sha:0:8}"; removed=$((removed + 1)); continue
      fi
      echo "FAILED to remove outdated draft $nid (#$fid of ${sha:0:8})" >&2
    fi
    keep+="$sha $fid $nid"$'\n'
  done <"$posted_file"
  printf '%s' "$keep" >"$posted_file"
fi

# :: Submitted threads that I started and that carry a finding marker:
# :: one {key, id, resolved, resolvable} per thread.
me="$(glab api user | jq -r .username)"
threads="$(glab api --paginate "projects/$pid/merge_requests/$iid/discussions?per_page=100" | jq -s --arg me "$me" '
  [.[][]? | select(.notes[0].author.username == $me and (.notes[0].system | not)) as $d
   | ($d.notes[0].body | capture("<!-- mr-review:(?<k>[^ >]+) -->")?) as $m
   | {key: $m.k, id: $d.id, resolved: ($d.notes[0].resolved // false), resolvable: ($d.notes[0].resolvable // false)}]')"

# :: --resolve: resolve the threads of earlier findings that the re-review says the
# :: new commits fixed (the JSON's "resolved" list). Only threads I started.
resolved=0
if [[ $resolve -eq 1 ]]; then
  while IFS=$'\t' read -r key how; do
    [[ -n "$key" ]] || continue
    tids="$(jq -r --arg k "$key" '.[] | select(.key == $k and .resolvable and (.resolved | not)) | .id' <<<"$threads")"
    if [[ -z "$tids" ]]; then
      if jq -e --arg k "$key" 'any(.[]; .key == $k)' <<<"$threads" >/dev/null; then
        echo "resolved  $key already"
      else
        echo "skip      $key (no submitted thread)"
      fi
      continue
    fi
    for tid in $tids; do
      if glab api --method PUT "projects/$pid/merge_requests/$iid/discussions/$tid?resolved=true" >/dev/null 2>&1; then
        echo "resolved  $key — $how"; resolved=$((resolved + 1))
      else
        echo "FAILED to resolve thread $tid ($key)" >&2
      fi
    done
  done < <(jq -r '.resolved[]? | [.key, (.how // "")] | @tsv' "$json")
fi

summary() {   # :: one line; mr-review-done.sh puts it in the notification
  local s="$1"
  [[ $replace -eq 1 ]] && s+="; removed $removed outdated"
  [[ $resolve -eq 1 ]] && s+="; resolved $resolved thread(s)"
  echo "$s."
}

# :: Which findings: ids and/or severities, comma-separated ("none" drafts nothing).
ids="$(jq -r --arg sel "$selection" '
  ($sel | split(",") | map(gsub("^\\s+|\\s+$"; ""))) as $s
  | .findings[]? as $f
  | select(($s | index("all")) or ($s | index($f.severity)) or ($s | index($f.id | tostring)))
  | $f.id' "$json")"
if [[ -z "$ids" ]]; then
  # :: A clean re-review is a success: old drafts are gone, fixed threads resolved.
  if [[ $replace -eq 1 || $resolve -eq 1 || "$selection" == none ]]; then summary "No findings to draft"; exit 0; fi
  echo "no findings match '$selection'" >&2; exit 1
fi

inline=0 general=0 skipped=0
for id in $ids; do
  f="$(jq -c --argjson id "$id" '.findings[] | select(.id == $id)' "$json")"
  key="$(jq -r .key <<<"$f")"
  if [[ $again -eq 0 ]] && grep -q "^$review_sha $id " "$posted_file"; then
    echo "skip      #$id (already drafted; --again to re-post)"; skipped=$((skipped + 1)); continue
  fi
  # :: Still open from an earlier review and already submitted: the thread is on the MR.
  if [[ $again -eq 0 ]] && jq -e --arg k "$key" 'any(.[]; .key == $k)' <<<"$threads" >/dev/null; then
    echo "skip      #$id (thread already on the MR; --again to re-post)"; skipped=$((skipped + 1)); continue
  fi
  path="$(jq -r .path <<<"$f")"; old_path="$(jq -r '.old_path // .path' <<<"$f")"
  line="$(jq -r '.line // empty' <<<"$f")"; side="$(jq -r '.side // "new"' <<<"$f")"
  sev="$(jq -r .severity <<<"$f")"; body="$(jq -r .body <<<"$f")"
  [[ "$sev" == nit && "$body" != nit:* ]] && body="nit: $body"
  body+=$'\n\n'"$(marker "$key")"

  note_id=""
  pos=""; [[ -n "$line" ]] && pos="$(diff_position "$path" "$old_path" "$line" "$side")"
  if [[ -n "$pos" ]]; then
    # :: Context lines need both old_line and new_line; added/removed lines only one.
    # :: Nested `position` object, so send a JSON body (glab -f would flatten it).
    payload="$(jq -n --arg note "$body" --arg base "$base_sha" --arg start "$start_sha" --arg head "$head_sha" \
      --arg old "$old_path" --arg new "$path" --arg ol "${pos% *}" --arg nl "${pos#* }" '
      {note: $note, position: ({position_type: "text", base_sha: $base, start_sha: $start, head_sha: $head,
        old_path: $old, new_path: $new}
        + (if $ol == "-" then {} else {old_line: ($ol | tonumber)} end)
        + (if $nl == "-" then {} else {new_line: ($nl | tonumber)} end))}')"
    note_id="$(printf '%s' "$payload" | glab api --method POST "projects/$pid/merge_requests/$iid/draft_notes" \
      -H "Content-Type: application/json" --input - 2>/dev/null | jq -r 'select(.position.position_type == "text") | .id // empty')" || note_id=""
  fi
  if [[ -n "$note_id" ]]; then
    echo "inline    #$id  $path:$line"; inline=$((inline + 1))
  else
    # :: Not a diff line (or no line): general draft comment linking to the code.
    ref="$head_sha"; [[ "$side" == old ]] && ref="$base_sha"
    link="https://$host/$project/-/blob/$ref/$path${line:+#L$line}"
    payload="$(jq -n --arg note "**[\`$path${line:+:$line}\`]($link)**"$'\n\n'"$body" '{note: $note}')"
    note_id="$(printf '%s' "$payload" | glab api --method POST "projects/$pid/merge_requests/$iid/draft_notes" \
      -H "Content-Type: application/json" --input - | jq -r '.id // empty')"
    [[ -n "$note_id" ]] || { echo "FAILED  #$id  $path${line:+:$line}" >&2; continue; }
    echo "general   #$id  $path${line:+:$line} (line not in the diff; linked instead)"; general=$((general + 1))
  fi
  echo "$review_sha $id $note_id" >>"$posted_file"
done

echo
summary "Drafted $inline inline + $general general comment(s); skipped $skipped"
echo "Only you can see the drafts. Review and publish: $url/diffs  →  'Submit review'"
