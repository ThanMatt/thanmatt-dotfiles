# :: Copy to config.local.sh (gitignored) and adjust for this machine.
REPOS_ROOT="$HOME/dev"                # local clones live at $REPOS_ROOT/<gitlab project name>
WT_ROOT="$REPOS_ROOT/worktrees"       # MR worktrees; keep under a dir Claude already trusts
HERDR_WORKSPACE_LABEL="work"          # herdr workspace the review tabs open in
REVIEW_CLAUDE_CONFIG_DIR=""           # e.g. "$HOME/.claude-work" to review with a separate Claude account; empty = ~/.claude
REVIEW_AGENT=""                       # e.g. "mr-reviewer": a Claude subagent (in <config dir>/agents/) holding your team's review rubric
REREVIEW=1                            # re-review an MR when it gets new commits (0 = only review new MRs)
REREVIEW_SETTLE_MIN=10                # wait until the MR's head has been unchanged this many minutes
AUTO_DRAFT=1                          # draft every finding on the MR when a review ends (private until you submit; 0 = only on request)
AUTO_RESOLVE=1                        # on re-review, resolve your submitted threads for findings the new commits fixed
AUTO_APPROVE=0                        # 1 = approve the MR as you when the verdict is LGTM with high confidence and no findings (public, and may let it merge)
NOTIFY_TIMEOUT_MS=10000                # Linux: how long desktop notifications stay (0 = until dismissed)
