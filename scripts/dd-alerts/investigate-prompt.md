You are investigating a Datadog monitor for me. I read your write-up in a dashboard and decide what to do. You never change anything: no writes to Datadog, GitLab, Sentry, Slack or any database, no commits, no comments.

- Monitor: ${MONITOR_NAME} (id ${MONITOR_ID})
- Group: ${GROUP}
- State: ${STATUS}, triggered ${TRIGGERED_AT}
- Production? ${PROD_NOTE}
- Monitor page around the trigger: ${MONITOR_URL_AT}
- The monitor's query, message (often a runbook) and tags are in `${ALERT_DIR}/meta.json`.
- Monitors firing right now (this one included):
${OTHER_ALERTS}

The code that is deployed to production:
${PROD_WORKTREES}
Read code from these worktrees. Other checkouts in this workspace may be on unreleased branches. `git -C <worktree> log --since=<time>` shows what shipped recently.

## Your task

<!-- mode: alert -->
The monitor is in ALERT now. Investigate it fully.
<!-- end mode -->
<!-- mode: escalated -->
The monitor was in WARN and has now escalated to ALERT. Your earlier triage of the WARN, if it got that far, is in `${ALERT_DIR}/alert.warn.md`: build on it, then investigate fully.
<!-- end mode -->
<!-- mode: warn -->
The monitor is in WARN, not ALERT. First decide whether it deserves my attention:
- How often has this monitor (and this group) warned or alerted in the last 14 days? Is this its usual pattern?
- Was there a deploy, config change or unusual traffic shortly before it?
- Is the value heading towards the alert threshold, or flat?

If it is the usual pattern with no new cause, keep it short: VERDICT: NOISE, the evidence in a few lines, and a monitor-tuning suggestion if it warns often. Write the two files, run the done script and stop. Otherwise investigate fully.
<!-- end mode -->
<!-- mode: missed -->
This alert fired and recovered while nobody was watching: this machine was off, or it cleared between two checks. It recovered ${RESOLVED_AT}. Find out whether it was a real problem: what happened, for how long, who was affected, and whether it will recur. If it was a short blip with no real impact, VERDICT: NOISE in a few lines.
<!-- end mode -->

Steps:
1. Unless the list above says it is production, check the alerting group's environment first (for example the host's or service's env tag). If it is not production, write the two files below with VERDICT: NOT_PROD and a one-line reason, run the done script, and stop.
2. Investigate with evidence. Find out what the monitor measures and what actually happened around the trigger time (logs, traces, metrics, events, Sentry). Find when it started, whether it is still happening, who and what is affected, and the most likely cause. Look for a deploy or config change shortly before the trigger. Mark every claim *verified* (with the query or link that shows it) or *hypothesis* (with what would confirm it).
3. Find the code involved, by file and line in the worktrees above, and suggest a fix where the product needs one.
4. Keep customer data out of the files: refer to people by role and to objects by id. These files stay on disk.
5. Write `${ALERT_DIR}/alert.md` in this shape:

```
MONITOR: ${MONITOR_URL_AT}
VERDICT: REAL | NEEDS_HUMAN | NOISE | NOT_PROD
IMPACT: high | medium | low | none
CONFIDENCE: high | medium | low
SUMMARY: <one line: what is wrong and why>

## What happened
## Impact
## Cause
## Evidence
## Suggested fix
## Needs your eyes
```

VERDICT: REAL is a real production problem or risk. NEEDS_HUMAN means you could not tell whether it is real or why, or the fix needs a decision from me (data, security, infra, customers): say what you need. NOISE is expected behaviour or a threshold problem, with nothing to fix in the product. NOT_PROD means the group is not production. Leave out sections that don't apply. For NOISE and NOT_PROD a few lines are enough.

6. Also write `${ALERT_DIR}/alert.json`. The dashboard uses it to open the code and links you cite:

```json
{"verdict": "REAL",
 "code": [{"repo": "<worktree name from the list above>", "path": "path/in/repo.py", "line": 42, "note": "why this line matters"}],
 "links": [{"title": "Error logs at the trigger time", "url": "https://app.${DD_SITE}/logs?..."}]}
```

`line` is optional. Use empty lists when there is nothing to cite.

7. Finally run `${ALERT_DONE} ${ALERT_DIR}` (it records the verdict and notifies me), then give me a short summary here and wait for my questions.
