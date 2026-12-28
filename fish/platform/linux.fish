# :: Linux desktop/laptop only, any distro. Sourced by config.fish after
# :: desktop.fish. Tools that aren't on every machine are guarded, so nothing
# :: here breaks where they're missing.

alias Logid="code /etc/logid.cfg"
alias I3="vi ~/.config/i3/config"
alias Polybar="vi ~/.config/polybar/config.ini"
alias Sway="vi ~/.config/sway/config"
alias Niri="vi ~/.config/niri/config.kdl"
alias Hypr="vi ~/.config/hypr/"

# :: `update` refreshes package info, `update-all` upgrades everything.
if command -q paru # :: CachyOS / Arch
    alias update='paru -Sy'
    alias update-all='paru -Syu'
else if command -q yay
    alias update='yay -Sy'
    alias update-all='yay -Syu'
else if command -q dnf # :: Fedora
    alias update='sudo dnf makecache --refresh'
    alias update-all='sudo dnf upgrade --refresh'
end

if command -q waydroid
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
end

if test -x ~/.local/bin/vpn-killswitch.sh
    alias vpn-killswitch='sudo ~/.local/bin/vpn-killswitch.sh'
end
if test -x ~/.local/bin/test-killswitch
    alias test-killswitch='~/.local/bin/test-killswitch'
end

set --export GTK_IM_MODULE xim
set -gx MOZ_ENABLE_WAYLAND 1
# :: LIBVA_DRIVER_NAME is NOT set here: hyprland.lua and sway's session-env.sh
# :: set it on NVIDIA machines, and Intel/AMD pick the right driver themselves.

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
