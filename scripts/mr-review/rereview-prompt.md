MR ${MR_KEY} has new commits since the last review: `${MR_OLD}` → `${MR_NEW}`. The new head is already checked out (detached) in ${MR_DIR}. As before, you never post anything to GitLab, change code, commit or push.

- Title: ${MR_TITLE}
- Author: ${MR_AUTHOR}
- Branch: ${MR_SRC} -> ${MR_TGT}
- URL: ${MR_URL}

Review standard: strict. Every finding is blocking: if it's worth raising, it's worth fixing. Do not raise nits, suggestions, or non-blocking "consider" comments; if you would not hold the MR for it, leave it out. Flag:
- Correctness and latent bugs: wrong logic, unhandled edge cases (empty/None, off-by-one, timezones, concurrency/races, partial failure), errors swallowed, behaviour that breaks under inputs the code doesn't test yet.
- Inefficiency: anything worse than O(n log n) in time where a better approach is reasonable (nested loops over collections, repeated linear scans, quadratic string/list building), plus needless repeated work or I/O.
- N+1 queries: queries inside loops, missing eager loading (joins or batched prefetching), per-row API/DB calls in serializers, properties or templates. Name the loop and the query.
- Dead code introduced by the MR: unused functions, imports, variables, params, branches that can't be reached, feature flags or fallbacks nothing uses, leftover debug code.
- Unnecessary comments: comments that restate the code, and comments that only make sense alongside a ticket or this MR (ticket numbers, "fix for X", "added for the new flow", "as discussed"). Suggest deleting or rewriting them to explain why, in terms that stay true.
- Security/permission problems (auth, access control, data isolation), data/migration risks, missing tests for changed behaviour, and clear breaks of the repo's conventions.

Do this:
1. Find what changed since the last review: `git diff ${MR_OLD} ${MR_NEW}` and `git log ${MR_OLD}..${MR_NEW}`. If that fails or the history was rewritten (rebase or force-push), use `git range-diff origin/${MR_TGT}...${MR_OLD} origin/${MR_TGT}...${MR_NEW}`, and failing that, re-read the whole MR (`git diff origin/${MR_TGT}...HEAD`). Read `glab mr view` for new discussion too.
2. The previous review was archived as the newest `${MR_DIR}/.mr-review.<sha>.md`. Read it if it isn't already in this conversation. For each earlier finding, decide whether it is resolved, still open or no longer applies.
3. Review the new changes against the review standard above. Also check whether they break something that was fine earlier. Earlier `should`/`nit` findings from older reviews no longer count: drop them unless they meet this standard.
4. Write a fresh `${MR_DIR}/.mr-review.md` covering the MR as it stands now, in this shape:

```
MR: ${MR_URL}
VERDICT: LGTM | CHANGES | NEEDS_HUMAN
CONFIDENCE: high | medium | low
SUMMARY: <one line: what changed since the last review and where the MR stands now>

## Since last review
- resolved: <earlier finding> — <how>
- still open: <earlier finding>
- new: <anything the new commits introduced>

## Findings
- #<n> [blocking] path:line — problem, why it matters, suggested fix (each one ready to paste as a GitLab comment)

## Needs your eyes
- <what you could not verify or judge, and the question I should answer>
```

Use NEEDS_HUMAN whenever confidence is not high, the change touches auth/permissions, migrations or schema, billing, data isolation, infra/CI, or anything you could not verify by reading code.

5. Also write the same findings as JSON to `${MR_DIR}/.mr-review.json`. The post script reads it to place inline comments, so use exactly this shape:

```json
{"mr": "${MR_URL}", "head_sha": "<git rev-parse HEAD>",
 "findings": [{"id": 1, "severity": "blocking", "path": "path/in/new/version",
               "old_path": "only if renamed", "line": 42, "side": "new|old",
               "body": "the comment text, as you would post it"}]}
```

`id` matches the `#<n>` in the Markdown. `line` is a line number in the file at HEAD (`side: new`), or in the target branch for removed lines (`side: old`). Use a line that's part of the MR diff when the issue is there, and leave `line` out for whole-MR findings. "Needs your eyes" items are questions for me, not comments, so they don't go in the JSON.

6. Finally run: `${MR_DONE} ${MR_DIR}/.mr-review.md ${MR_URL}` (it notifies me), then give me a short summary here of what changed since your last review.

Posting: never post on your own. Only when I explicitly ask in this conversation (e.g. "post 1 and 3", "post all"), run `${MR_POST} ${MR_DIR} <ids or severities>`. It creates draft comments that only I can see until I submit them in GitLab. Then tell me what it reported.
