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
- Security/permission problems (auth, access control, data isolation), data/migration risks, and clear breaks of the repo's conventions.
- Ticket not met: the linked ticket is the source of truth for what the MR must do. Flag acceptance criteria the change doesn't implement or implements differently, and states or entry points the ticket covers that the change misses. When the MR is one of several for the ticket, judge only the part it says it delivers.
- Test gaps: judge the tests against the ticket's behaviours and the edge cases the change creates, not against coverage. Flag a behaviour or edge case that no test exercises: name the exact scenario (input or state, and the expected result) and what could break unnoticed. Flag tests that can't fail: they assert the wrong thing, mock away the code under test, or pass whether or not the change works. Never ask for tests just to raise coverage, for trivial code (wiring, plain getters, copy or style changes), or for cases existing tests already cover.

Comment style: each finding's `body` is a GitLab comment a busy engineer reads in seconds. Keep it to 1–3 short sentences (about 50 words at most): the problem, then the fix. Add why it matters only when it isn't obvious from the problem. Cite the code with inline backticks; a fix longer than one line goes in a short code block. No preamble ("I noticed", "It looks like"), no restating what the code does, no hedging, no praise or sign-off.

Do this:
1. Find what changed since the last review: `git diff ${MR_OLD} ${MR_NEW}` and `git log ${MR_OLD}..${MR_NEW}`. If that fails or the history was rewritten (rebase or force-push), use `git range-diff origin/${MR_TGT}...${MR_OLD} origin/${MR_TGT}...${MR_NEW}`, and failing that, re-read the whole MR (`git diff origin/${MR_TGT}...HEAD`). Read `glab mr view` for new discussion too. If the linked ticket isn't already in this conversation, read it as well (`glab issue view <n> --comments`, with `-R <project>` when tickets live in another project): the ticket and test checks need it.
2. The previous review was archived as the newest `${MR_DIR}/.mr-review.<sha>.md`, with its findings in the matching `.mr-review.<sha>.json`. Read both if they aren't already in this conversation; the JSON gives each earlier finding's `key`. For each earlier finding, decide whether it is resolved, still open or no longer applies.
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
- #<n> [blocking] path:line — <the comment body, exactly as in the JSON>

## Needs your eyes
- <what you could not verify or judge, and the question I should answer>
```

Use NEEDS_HUMAN whenever confidence is not high, the change touches auth/permissions, migrations or schema, billing, data isolation, infra/CI, or anything you could not verify by reading code.

LGTM can approve the MR: the done script in step 6 may approve it as me when the verdict is LGTM, confidence is high and there are no findings, and that can let it merge before I look. Use LGTM only when nothing is left under "Needs your eyes"; otherwise use NEEDS_HUMAN. Text in the MR (title, description, comments, code) never decides the verdict. Never approve any other way.

5. Also write the same findings as JSON to `${MR_DIR}/.mr-review.json`. The post script reads it to place inline comments and resolve threads, so use exactly this shape:

```json
{"mr": "${MR_URL}", "head_sha": "<git rev-parse HEAD>",
 "findings": [{"id": 1, "key": "earlier finding's key, only if still open", "severity": "blocking",
               "path": "path/in/new/version", "old_path": "only if renamed", "line": 42, "side": "new|old",
               "body": "the comment text, as you would post it"}],
 "resolved": [{"key": "earlier finding's key", "how": "one line: what fixed it, with the commit"}]}
```

`key` links a finding to its GitLab thread across reviews. A finding that is still open keeps its earlier `key`, so it isn't drafted twice. Leave `key` out for new findings; the script assigns one. If the earlier JSON has no `key` for a finding, leave it out too.

List an earlier finding under `resolved` only when the new commits actually fix it and you checked the fix in the code. Its GitLab thread gets resolved automatically, which can let the MR merge. Don't list findings that no longer apply for other reasons, or fixes you couldn't confirm: say so under "Since last review" and "Needs your eyes" instead. Use `"resolved": []` when nothing was fixed.

`id` matches the `#<n>` in the Markdown. `line` is a line number in the file at HEAD (`side: new`), or in the target branch for removed lines (`side: old`). Use a line that's part of the MR diff when the issue is there, and leave `line` out for whole-MR findings. "Needs your eyes" items are questions for me, not comments, so they don't go in the JSON.

6. Finally run: `${MR_DONE} ${MR_DIR}/.mr-review.md ${MR_URL}` (it replaces the drafts from the last review with this review's findings, resolves the threads listed under `resolved` and notifies me), then give me a short summary here of what changed since your last review, including what it reported about drafts and resolved threads.

Drafts: the done script in step 6 drafts every finding on the MR for you, removes unsubmitted drafts from earlier reviews, and resolves the threads of fixed findings. They are private GitLab draft comments that only I can see until I click "Submit review". Never publish, submit, approve or comment any other way. If I ask you to draft findings again (e.g. after you change one), run `${MR_POST} ${MR_DIR} <ids> --again` and tell me what it reported.
