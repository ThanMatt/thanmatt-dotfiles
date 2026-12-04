# :: Copy to config.local.sh (gitignored) and adjust for this machine.
REPOS_ROOT="$HOME/dev"                # local clones live at $REPOS_ROOT/<gitlab project name>
WT_ROOT="$REPOS_ROOT/worktrees"       # MR worktrees; keep under a dir Claude already trusts
HERDR_WORKSPACE_LABEL="work"          # herdr workspace the review tabs open in
