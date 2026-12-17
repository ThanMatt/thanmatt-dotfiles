# :: Desktop/laptop only (Linux, or macOS) -- everything that's meaningless or
# :: broken on the phone. Sourced by config.fish when not in Termux.

alias Alacritty="vi ~/.config/alacritty/alacritty.toml"
alias Ghostty="vi ~/.config/ghostty/config"
alias Kitty="vi ~/.config/kitty/kitty.conf"
alias Nginx="cd /etc/nginx"
alias Logid="code /etc/logid.cfg"
alias dps='docker ps --format "table {{.ID | printf \"%.12s\"}}\t{{.Names | printf \"%.30s\"}}\t{{.Status | printf \"%.20s\"}}\t{{.Ports | printf \"%.30s\"}}\t{{.Image | printf \"%.20s\"}}"'
# alias claude="python ~/dev/personal/misc/claude/claude_chatbot_2.py"
alias I3="vi ~/.config/i3/config"
alias Polybar="vi ~/.config/polybar/config.ini"
alias Sway="vi ~/.config/sway/config"
alias Doom!="doom sync"
alias Niri="vi ~/.config/niri/config.kdl"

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

# source "$HOME/.cargo/env.fish"
# The next line updates PATH for the Google Cloud SDK.
if [ -f '/home/thanmatt/google-cloud-sdk/path.fish.inc' ]
    . '/home/thanmatt/google-cloud-sdk/path.fish.inc'
end

test -s /home/thanmatt/.nvm-fish/nvm.fish; and source /home/thanmatt/.nvm-fish/nvm.fish

set -gx PATH ~/.config/emacs/bin $PATH

set -gx MOZ_ENABLE_WAYLAND 1
set -gx LIBVA_DRIVER_NAME iHD

# pnpm
set -gx PNPM_HOME "/home/thanmatt/.local/share/pnpm"
if not string match -q -- $PNPM_HOME $PATH
    set -gx PATH "$PNPM_HOME" $PATH
end
# pnpm end
