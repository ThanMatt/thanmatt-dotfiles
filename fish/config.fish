# :: Shared by every machine, the phone (Termux) included. Load order:
# ::   modules/*.fish    shared topics, e.g. git
# ::   platform/*.fish   desktop + linux, desktop + macos, or termux
# ::   local.fish        this machine only: gitignored, loaded last so it wins
# ::                     (copy local.fish.example)
# :: Not conf.d/ for overrides: fish runs that BEFORE this file.

function fish_greeting
    # fastfetch -s title:separator:os:cpu:kernel:uptime:shell:display:theme:memory:disk:separator:colors
    command -q fastfetch; and fastfetch --logo-type small
end

alias l="ls -aslh"
alias pls="sudo"
alias pip="pip3"
alias vi="nvim"
# :: Windows config
# alias adb="adb.exe"
alias Fish="vi ~/.config/fish/config.fish"
# alias Fish="code ~/.config/fish/config.fish"
alias Fish!="source ~/.config/fish/config.fish"
alias Vim="cd ~/.config/nvim"
# alias Vim!="source ~/.config/nvim/init.vim"
alias Tmux="vi ~/.tmux.conf"
alias Tmux!="tmux source ~/.tmux.conf"
#alias tmux="tmux attach -t base"
alias Timestamp="date -u +\"%Y%m%d%H%M%S\""
alias vim="nvim"

set -U fish_color_autosuggestion 5a7f70

source $__fish_config_dir/modules/git.fish

set --export FZF_DEFAULT_COMMAND 'rg --files --follow --no-ignore-vcs --hidden -g !{"node_modules/*,.git/*}"''}'
set --export EDITOR nvim

if not contains $HOME/bin $PATH
    set -gx --prepend PATH $HOME/bin
end

function history
    builtin history --show-time='%F %T ' $argv
end

#determines search program for fzf
if type ag &>/dev/null
    set --export FZF_DEFAULT_COMMAND 'ag -p ~/.gitignore -g ""'
end
#refer rg over ag
if type rg &>/dev/null
    set --export FZF_DEFAULT_COMMAND 'rg --files --hidden'
end

# :: GPG -- tell gpg-agent which terminal to prompt on
# :: Without this, a pinentry that falls back to curses/tty has no terminal to
# :: draw on and dies with "Inappropriate ioctl for device". Interactive-only:
# :: in a non-interactive shell `tty' prints "not a tty", which would poison the
# :: var for everything downstream.
if status is-interactive
    set -gx GPG_TTY (tty)
end

# :: Platform: Termux sets $TERMUX_VERSION in every session it starts; nothing
# :: else does. Loaded HERE, not at the end, so desktop.fish's PATH prepends
# :: land between $HOME/bin and ~/.local/bin exactly as they did inline.
if set -q TERMUX_VERSION
    source $__fish_config_dir/platform/termux.fish
else
    source $__fish_config_dir/platform/desktop.fish
    switch (uname)
        case Linux
            source $__fish_config_dir/platform/linux.fish
        case Darwin
            source $__fish_config_dir/platform/macos.fish
    end
end

export PATH="$HOME/.local/bin:$PATH"

set -gx COLORTERM truecolor
command -q zoxide; and zoxide init fish | source

# :: This machine only. Keep last.
if test -r $__fish_config_dir/local.fish
    source $__fish_config_dir/local.fish
end
