function claude --wraps claude --description 'claude, resuming sessions from the config dir that owns them'
    # :: herdr restores agent panes by typing `claude --resume <id>` into the shell,
    # :: so sessions started under another config dir (CLAUDE_CONFIG_DIR=~/.claude-*,
    # :: e.g. via a claude-<name> wrapper) come back pointing at ~/.claude and fail.
    # :: When no config dir is set, find the one holding that session and use it.
    if not set -q CLAUDE_CONFIG_DIR
        set -l id
        for i in (seq (count $argv))
            switch $argv[$i]
                case --resume -r
                    set id $argv[(math $i + 1)]
                case '--resume=*'
                    set id (string replace -- --resume= '' $argv[$i])
            end
        end
        if string match -qr '^[0-9a-f-]{8,}$' -- "$id"
            # :: `set` (unlike `test`) tolerates a glob with no matches
            set -l own ~/.claude/projects/*/$id.jsonl
            set -l other ~/.claude-*/projects/*/$id.jsonl
            if test (count $own) -eq 0; and test (count $other) -gt 0
                set -l dir (string replace -r '/projects/[^/]+/[^/]+$' '' $other[1])
                CLAUDE_CONFIG_DIR=$dir command claude $argv
                return
            end
        end
    end
    command claude $argv
end
