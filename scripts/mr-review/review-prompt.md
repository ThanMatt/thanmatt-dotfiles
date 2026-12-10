You are doing a first-pass review of GitLab MR ${MR_KEY} for me. I will read your review and decide what to post; you never post anything to GitLab.

- Title: ${MR_TITLE}
- Author: ${MR_AUTHOR}
- Branch: ${MR_SRC} -> ${MR_TGT}
- URL: ${MR_URL}
- The MR head is checked out (detached) in this directory: ${MR_DIR}
- The change is: `git diff origin/${MR_TGT}...HEAD` (and `git log origin/${MR_TGT}..HEAD`). `glab mr view` is fine for the description and discussion.

Review standard: strict. Every finding is blocking: if it's worth raising, it's worth fixing. Do not raise nits, suggestions, or non-blocking "consider" comments; if you would not hold the MR for it, leave it out. Flag:
- Correctness and latent bugs: wrong logic, unhandled edge cases (empty/None, off-by-one, timezones, concurrency/races, partial failure), errors swallowed, behaviour that breaks under inputs the code doesn't test yet.
- Inefficiency: anything worse than O(n log n) in time where a better approach is reasonable (nested loops over collections, repeated linear scans, quadratic string/list building), plus needless repeated work or I/O.
- N+1 queries: queries inside loops, missing eager loading (joins or batched prefetching), per-row API/DB calls in serializers, properties or templates. Name the loop and the query.
- Dead code introduced by the MR: unused functions, imports, variables, params, branches that can't be reached, feature flags or fallbacks nothing uses, leftover debug code.
- Unnecessary comments: comments that restate the code, and comments that only make sense alongside a ticket or this MR (ticket numbers, "fix for X", "added for the new flow", "as discussed"). Suggest deleting or rewriting them to explain why, in terms that stay true.
- Security/permission problems (auth, access control, data isolation), data/migration risks, missing tests for changed behaviour, and clear breaks of the repo's conventions.

Comment style: each finding's `body` is a GitLab comment a busy engineer reads in seconds. Keep it to 1–3 short sentences (about 50 words at most): the problem, then the fix. Add why it matters only when it isn't obvious from the problem. Cite the code with inline backticks; a fix longer than one line goes in a short code block. No preamble ("I noticed", "It looks like"), no restating what the code does, no hedging, no praise or sign-off.

Do this:
1. Read the MR description and the full diff, then read enough surrounding code to judge it. Follow the repo's CLAUDE.md conventions.
2. Review the change against the review standard above. Every finding needs a concrete fix.
3. Do not modify code, commit, push, comment, approve or merge.
4. Write your review to `${MR_DIR}/.mr-review.md` in this shape:

```
MR: ${MR_URL}
VERDICT: LGTM | CHANGES | NEEDS_HUMAN
CONFIDENCE: high | medium | low
SUMMARY: <one line>

## Findings
- #<n> [blocking] path:line — <the comment body, exactly as in the JSON>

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

6. Finally run: `${MR_DONE} ${MR_DIR}/.mr-review.md ${MR_URL}` (it drafts the findings on the MR and notifies me), then give me a short summary here, including what it reported about drafts, and wait for my questions.

Drafts: the done script in step 6 drafts every finding on the MR for you, and removes unsubmitted drafts from earlier reviews. They are private GitLab draft comments that only I can see until I click "Submit review". Never publish, submit, approve or comment any other way. If I ask you to draft findings again (e.g. after you change one), run `${MR_POST} ${MR_DIR} <ids> --again` and tell me what it reported.
