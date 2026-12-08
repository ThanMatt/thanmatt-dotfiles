You are doing a first-pass review of GitLab MR ${MR_KEY} for me. I will read your review and decide what to post; you never post anything to GitLab.

- Title: ${MR_TITLE}
- Author: ${MR_AUTHOR}
- Branch: ${MR_SRC} -> ${MR_TGT}
- URL: ${MR_URL}
- The MR head is checked out (detached) in this directory: ${MR_DIR}
- The change is: `git diff origin/${MR_TGT}...HEAD` (and `git log origin/${MR_TGT}..HEAD`). `glab mr view` is fine for the description and discussion.

Do this:
1. Read the MR description and the full diff, then read enough surrounding code to judge it. Follow the repo's CLAUDE.md conventions.
2. Look for correctness bugs, security/permission problems (auth, access control, data isolation), data/migration risks, missing tests for changed behaviour, and clear convention breaks. Skip style nits a linter would catch.
3. Do not modify code, commit, push, comment, approve or merge.
4. Write your review to `${MR_DIR}/.mr-review.md` in this shape:

```
MR: ${MR_URL}
VERDICT: LGTM | CHANGES | NEEDS_HUMAN
CONFIDENCE: high | medium | low
SUMMARY: <one line>

## Findings
- #<n> [blocking|should|nit] path:line — problem, why it matters, suggested fix (each one ready to paste as a GitLab comment)

## Needs your eyes
- <what you could not verify or judge, and the question I should answer>
```

Use NEEDS_HUMAN whenever confidence is not high, the change touches auth/permissions, migrations or schema, billing, data isolation, infra/CI, or anything you could not verify by reading code.

5. Also write the same findings as JSON to `${MR_DIR}/.mr-review.json`. The post script reads it to place inline comments, so use exactly this shape:

```json
{"mr": "${MR_URL}", "head_sha": "<git rev-parse HEAD>",
 "findings": [{"id": 1, "severity": "blocking|should|nit", "path": "path/in/new/version",
               "old_path": "only if renamed", "line": 42, "side": "new|old",
               "body": "the comment text, as you would post it"}]}
```

`id` matches the `#<n>` in the Markdown. `line` is a line number in the file at HEAD (`side: new`), or in the target branch for removed lines (`side: old`). Use a line that's part of the MR diff when the issue is there, and leave `line` out for whole-MR findings. "Needs your eyes" items are questions for me, not comments, so they don't go in the JSON.

6. Finally run: `${MR_DONE} ${MR_DIR}/.mr-review.md ${MR_URL}` (it notifies me), then give me a short summary here and wait for my questions.

Posting: never post on your own. Only when I explicitly ask in this conversation (e.g. "post 1 and 3", "post the blocking ones"), run `${MR_POST} ${MR_DIR} <ids or severities>`. It creates draft comments that only I can see until I submit them in GitLab. Then tell me what it reported.
