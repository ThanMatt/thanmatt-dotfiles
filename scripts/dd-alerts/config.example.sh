# :: Copy to config.local.sh (gitignored) and adjust for this machine.
DD_SITE="datadoghq.com"               # Datadog site: datadoghq.com (US1), us5.datadoghq.com, datadoghq.eu, ...
# :: A command that prints a Datadog personal access token (scope: monitors_read).
# :: The default reads it from the keyring, where you store it with:
# ::   Linux: secret-tool store --label='Datadog PAT (dd-alerts)' service datadog-pat account dd-alerts
# ::   macOS: security add-generic-password -s datadog-pat -a dd-alerts -U -w
# DD_TOKEN_CMD="secret-tool lookup service datadog-pat account dd-alerts"   # macOS: security find-generic-password -s datadog-pat -a dd-alerts -w
DD_MONITOR_TAGS=""                    # only monitors with these tags, comma-separated (e.g. "team:core"); empty = all
PROD_ENVS="prod production"           # env tag values that count as production; other envs are ignored
REPOS_ROOT="$HOME/dev"                # local clones live at $REPOS_ROOT/<repo>
PROD_REPOS="api web infra:main"       # checked out as deployed for Claude to read; repo:branch overrides PROD_BRANCH
PROD_BRANCH="main"                    # the branch that is deployed to production
PROD_WT_ROOT="$REPOS_ROOT/worktrees/prod"  # prod worktrees, owned by the bot (reset on every investigation)
INVESTIGATE_CWD="$REPOS_ROOT"         # Claude's working directory: where your CLAUDE.md and .claude/ live
HERDR_WORKSPACE_LABEL="alerts"        # herdr workspace for investigation tabs (created if missing)
ALERT_CLAUDE_CONFIG_DIR=""            # e.g. "$HOME/.claude-work" to investigate with a separate Claude account; empty = ~/.claude
ALERT_AGENT=""                        # e.g. "incident-investigator": a Claude subagent holding your investigation playbook
CATCHUP_MAX_HOURS=24                  # also investigate alerts that fired and recovered while this machine was off,
                                      # up to this many hours back (0 = only alerts still firing)
# OUT_ROOT="$HOME/.local/state/dd-alerts/alerts"   # where investigations are written (default shown)
