# :: Copy to config.local.sh (gitignored) and adjust for this machine.
REPOS_ROOT="$HOME/dev"                # local clones live at $REPOS_ROOT/<gitlab project name>
WT_ROOT="$REPOS_ROOT/worktrees"       # MR worktrees; keep under a dir Claude already trusts
HERDR_WORKSPACE_LABEL="work"          # herdr workspace the review tabs open in
REVIEW_CLAUDE_CONFIG_DIR=""           # e.g. "$HOME/.claude-work" to review with a separate Claude account; empty = ~/.claude
REVIEW_AGENT=""                       # e.g. "mr-reviewer": a Claude subagent (in <config dir>/agents/) holding your team's review rubric
REREVIEW=1                            # re-review an MR when it gets new commits (0 = only review new MRs)
REREVIEW_SETTLE_MIN=10                # wait until the MR's head has been unchanged this many minutes
