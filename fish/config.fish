function fish_greeting
    # fastfetch -s title:separator:os:cpu:kernel:uptime:shell:display:theme:memory:disk:separator:colors
    fastfetch --logo-type small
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
alias Alacritty="vi ~/.config/alacritty/alacritty.toml"
alias Ghostty="vi ~/.config/ghostty/config"
alias Kitty="vi ~/.config/kitty/kitty.conf"
alias Nginx="cd /etc/nginx"
#alias tmux="tmux attach -t base"
alias Logid="code /etc/logid.cfg"
alias dps='docker ps --format "table {{.ID | printf \"%.12s\"}}\t{{.Names | printf \"%.30s\"}}\t{{.Status | printf \"%.20s\"}}\t{{.Ports | printf \"%.30s\"}}\t{{.Image | printf \"%.20s\"}}"'
# alias claude="python ~/dev/personal/misc/claude/claude_chatbot_2.py"
alias I3="vi ~/.config/i3/config"
alias Polybar="vi ~/.config/polybar/config.ini"
alias Sway="vi ~/.config/sway/config"
alias Doom!="doom sync"
alias Niri="vi ~/.config/niri/config.kdl"
alias Timestamp="date -u +\"%Y%m%d%H%M%S\""
alias vim="nvim"

# :: Arch
alias update='yay -Sy'
alias update-all='yay -Syu'

# :: Waydroid shortcuts
alias wd='waydroid'
alias wdstart='waydroid show-full-ui'
alias wdstart-detach='waydroid show-full-ui &> /dev/null & disown'
alias wdstop='waydroid session stop'
alias wdrestart='waydroid session stop && waydroid show-full-ui'
alias wdstatus='waydroid status'
alias wdshell='waydroid shell'

# :: Waydroid + ADB
alias wdconnect='adb connect 192.168.240.112'
alias wddevices='adb devices'

# :: Waydroid resolution presets
alias wdphone='waydroid session stop && waydroid prop set persist.waydroid.width 506 && waydroid prop set persist.waydroid.height 2400 && waydroid show-full-ui'
# alias wdsmall='waydroid session stop && waydroid prop set persist.waydroid.width 720 && waydroid prop set persist.waydroid.height 1600 && waydroid show-full-ui'

# :: Waydroid cleanup (nuclear option)
alias wdclean='waydroid session stop && sudo systemctl stop waydroid-container && sudo rm -rf /var/lib/waydroid /home/.waydroid ~/waydroid ~/.share/waydroid ~/.local/share/waydroid'

alias vpn-killswitch='sudo ~/.local/bin/vpn-killswitch.sh'

alias test-killswitch='~/.local/bin/test-killswitch'

# :: Hyprland

alias Hypr="vi ~/.config/hypr/"

# migrating from https://github.com/robbyrussell/oh-my-zsh/blob/master/plugins/git/git.plugin.zsh

# Aliases
alias g='git'
#compdef g=git
alias gst='git status'
#compdef _git gst=git-status
alias gd='git diff'
#compdef _git gd=git-diff
alias gdc='git diff --cached'
#compdef _git gdc=git-diff
alias gl='git pull'
#compdef _git gl=git-pull
alias gup='git pull --rebase'
#compdef _git gup=git-fetch
alias gp='git push'
#compdef _git gp=git-push
alias gd='git diff'
alias gundo='git reset --soft HEAD^'
alias gconfig="git config user.email & git config user.name"

function gdv
    git diff -w $argv | view -
end

set -U fish_color_autosuggestion 5a7f70

function mock_merge
    git merge --no-commit --no-ff $argv
end

#compdef _git gdv=git-diff
alias gc='git commit -v'
#compdef _git gc=git-commit
alias gc!='git commit -v --amend'
#compdef _git gc!=git-commit
alias gca='git commit -v -a'
#compdef _git gc=git-commit
alias gca!='git commit -v -a --amend'
#compdef _git gca!=git-commit
alias gcmsg='git commit -m'
#compdef _git gcmsg=git-commit
alias gco='git checkout'
#compdef _git gco=git-checkout
alias gcm='git checkout master'
alias gr='git remote'
#compdef _git gr=git-remote
alias grv='git remote -v'
#compdef _git grv=git-remote
alias grmv='git remote rename'
#compdef _git grmv=git-remote
alias grrm='git remote remove'
#compdef _git grrm=git-remote
alias grset='git remote set-url'
#compdef _git grset=git-remote
alias grup='git remote update'
#compdef _git grset=git-remote
alias grbi='git rebase -i'
#compdef _git grbi=git-rebase
alias grbc='git rebase --continue'
#compdef _git grbc=git-rebase
alias grba='git rebase --abort'
#compdef _git grba=git-rebase
alias gb='git branch'
#compdef _git gb=git-branch
alias gba='git branch -a'
#compdef _git gba=git-branch
alias gcount='git shortlog -sn'
#compdef gcount=git
alias gcl='git config --list'
alias gcp='git cherry-pick'
#compdef _git gcp=git-cherry-pick
alias glg='git log --stat --max-count=10'
#compdef _git glg=git-log
alias glgg='git log --graph --max-count=10'
#compdef _git glgg=git-log
alias glgga='git log --graph --decorate --all'
#compdef _git glgga=git-log
alias glo='git log --oneline'
#compdef _git glo=git-log
alias gss='git status -s'
#compdef _git gss=git-status
alias ga='git add'
#compdef _git ga=git-add
alias gm='git merge'
#compdef _git gm=git-merge
alias grh='git reset HEAD'
alias grhh='git reset HEAD --hard'
alias gclean='git reset --hard; and git clean -dfx'
alias gwc='git whatchanged -p --abbrev-commit --pretty=medium'

#remove the gf alias
#alias gf='git ls-files | grep'

alias gpoat='git push origin --all; and git push origin --tags'
alias gmt='git mergetool --no-prompt'
#compdef _git gm=git-mergetool

alias gg='git gui citool'
alias gga='git gui citool --amend'
alias gk='gitk --all --branches'

alias gsts='git stash show --text'
alias gsta='git stash'
alias gstp='git stash pop'
alias gstd='git stash drop'

# Will cd into the top of the current repository
# or submodule.
alias grt='cd (git rev-parse --show-toplevel or echo ".")'

# Git and svn mix
alias git-svn-dcommit-push='git svn dcommit; and git push github master:svntrunk'
#compdef git-svn-dcommit-push=git

alias gsr='git svn rebase'
alias gsd='git svn Dcommit'
#
# Will return the current branch name
# Usage example: git pull origin $(current_branch)
#
function current_branch
    git rev-parse --abbrev-ref HEAD
    # set ref (git symbolic-ref HEAD 2> /dev/null); or \
    # set ref (git rev-parse --short HEAD 2> /dev/null); or return
    # echo ref | sed s-refs/heads--
end

function current_repository
    set ref (git symbolic-ref HEAD 2> /dev/null); or set ref (git rev-parse --short HEAD 2> /dev/null); or return
    echo (git remote -v | cut -d':' -f 2)
end

# these aliases take advantage of the previous function
alias ggpull='git pull origin (current_branch)'
#compdef ggpull=git
alias ggpur='git pull --rebase origin (current_branch)'
#compdef ggpur=git
alias ggpush='git push origin (current_branch)'
#compdef ggpush=git
alias ggpnp='git pull origin (current_branch); and git push origin (current_branch)'
#compdef ggpnp=git
alias gfetch='git fetch origin && git pull --rebase origin (current_branch)'
alias glog='git log -p'

# Pretty log messages
function _git_log_prettily
    if ! [ -z $1 ]
        then
        git log --pretty=$1
    end
end

alias glp="_git_log_prettily"
#compdef _git glp=git-log

# Work In Progress (wip)
# These features allow to pause a branch development and switch to another one (wip)
# When you want to go back to work, just unwip it
#
# This function return a warning if the current branch is a wip
function work_in_progress
    if git log -n 1 | grep -q -c wip
        then
        echo "WIP!!"
    end
end

function nvm
    bass source ~/.nvm/nvm.sh --no-use ';' nvm $argv
end

# :: Windows Config
# set --export ANDROID /mnt/c/Users/belph/AppData/Local/Android;
# set --export ANDROID_HOME $ANDROID/Sdk;
# set --export JAVA_HOME /usr/lib/jvm/java-1.8.0-openjdk-amd64;
# set -gx PATH $ANDROID_HOME/tools $PATH;
# set -gx PATH $ANDROID_HOME/tools/bin $PATH;
# set -gx PATH $ANDROID_HOME/platform-tools $PATH;
# set -gx PATH $ANDROID_HOME/emulator $PATH;

# set -gx PATH /home/thanmatt/.asdf/installs/nodejs/16.3.0/.npm/bin $PATH

# :: Start Niri on TTY1 login
# if status is-login
#     if test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test "$XDG_VTNR" = 1
#         exec niri
#     end
# end

# # :: Start Sway on TTY1 login
# if status is-login
#     if test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test "$XDG_VTNR" = 1
#         exec sway
#     end
# end

# # Flutter
# set -gx PATH $HOME/Applications/flutter/bin $PATH;
# set -gx PATH $HOME/Applications/android/cmdline-tools/6.0/bin $PATH;
# set -gx PATH $HOME/Applications/android/emulator $PATH;
# set -gx PATH $HOME/Applications/android/platform-tools $PATH;
# set -gx PATH $HOME/.cargo/bin $PATH;
# set -gx PATH $HOME/

# :: Arch flutter config
set -gx PATH $PATH ~/develop/flutter/bin
# set -gx ANDROID_HOME $HOME/Android/Sdk
# set -gx PATH $PATH $ANDROID_HOME/cmdline-tools/latest/bin $ANDROID_HOME/platform-tools

# :: Windows Config
# set --export WSL_HOST (tail -1 /etc/resolv.conf | cut -d' ' -f2)
# set --export ADB_SERVER_SOCKET tcp:$WSL_HOST:5037

set --export FZF_DEFAULT_COMMAND 'rg --files --follow --no-ignore-vcs --hidden -g !{"node_modules/*,.git/*}"''}'
set --export EDITOR nvim
set --export GTK_IM_MODULE xim
set --export MONITOR DP-0

# Ubuntu
# set -gx PATH $HOME/android-studio/bin $PATH
# set --export ANDROID $HOME/Android
# set --export ANDROID_HOME $ANDROID/Sdk
# set --export ANDROID_SDK_ROOT $ANDROID/Sdk/platform-tools
# set --export JAVA_HOME $HOME/android-studio/jbr
# set -gx PATH $ANDROID/Sdk/platform-tools $PATH
# set -gx PATH $JAVA_HOME/bin $PATH
# set -x PATH $PATH /usr/bin

set -x DOCKER_BUILDKIT 1
set -x COMPOSE_DOCKER_CLI_BUILD 1
# eval keychain --eval --agents ssh id_ed25519
# fish_ssh_agent
# source ~/.asdf/asdf.fish

# ASDF configuration code
if not contains $HOME/bin $PATH
    set -gx --prepend PATH $HOME/bin
end

if test -z $ASDF_DATA_DIR
    set _asdf_shims "$HOME/.asdf/shims"
else
    set _asdf_shims "$ASDF_DATA_DIR/shims"
end

# Do not use fish_add_path (added in Fish 3.2) because it
# potentially changes the order of items in PATH
if not contains $_asdf_shims $PATH
    set -gx --prepend PATH $_asdf_shims
end

set --erase _asdf_shims

# :: Wayland + tmux restoration
if set -q TMUX
    # Update WAYLAND_DISPLAY from tmux environment
    if tmux show-environment -g WAYLAND_DISPLAY 2>/dev/null | grep -q "^WAYLAND_DISPLAY="
        set -gx WAYLAND_DISPLAY (tmux show-environment -g WAYLAND_DISPLAY | cut -d= -f2)
    end

    # Update DISPLAY from tmux environment
    if tmux show-environment -g DISPLAY 2>/dev/null | grep -q "^DISPLAY="
        set -gx DISPLAY (tmux show-environment -g DISPLAY | cut -d= -f2)
    end
end

function history
    builtin history --show-time='%F %T ' $argv
end

# source "$HOME/.cargo/env.fish"
# The next line updates PATH for the Google Cloud SDK.
if [ -f '/home/thanmatt/google-cloud-sdk/path.fish.inc' ]
    . '/home/thanmatt/google-cloud-sdk/path.fish.inc'
end

test -s /home/thanmatt/.nvm-fish/nvm.fish; and source /home/thanmatt/.nvm-fish/nvm.fish

#determines search program for fzf
if type ag &>/dev/null
    set --export FZF_DEFAULT_COMMAND 'ag -p ~/.gitignore -g ""'
end
#refer rg over ag
if type rg &>/dev/null
    set --export FZF_DEFAULT_COMMAND 'rg --files --hidden'
end

set -gx PATH ~/.config/emacs/bin $PATH

set -gx MOZ_ENABLE_WAYLAND 1
set -gx LIBVA_DRIVER_NAME iHD

# :: GPG -- tell gpg-agent which terminal to prompt on
# :: Without this, a pinentry that falls back to curses/tty has no terminal to
# :: draw on and dies with "Inappropriate ioctl for device". Interactive-only:
# :: in a non-interactive shell `tty' prints "not a tty", which would poison the
# :: var for everything downstream.
if status is-interactive
    set -gx GPG_TTY (tty)
end

# pnpm
set -gx PNPM_HOME "/home/thanmatt/.local/share/pnpm"
if not string match -q -- $PNPM_HOME $PATH
    set -gx PATH "$PNPM_HOME" $PATH
end
# pnpm end
export PATH="$HOME/.local/bin:$PATH"

set -gx COLORTERM truecolor
zoxide init fish | source
