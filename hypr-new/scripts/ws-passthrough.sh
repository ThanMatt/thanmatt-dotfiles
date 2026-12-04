#!/usr/bin/env bash
# :: Ctrl+SUPER+h / Ctrl+SUPER+l -- prev/next workspace, with Emacs passthrough.
# :: Hyprland port of ../../sway/scripts/ws-passthrough.sh; read that header for
# :: the full story. Same idea: the coding Emacs gets first go at the keypress
# :: via `my/sway-workspace-passthrough' (doom/+linux.el -- WM-agnostic despite
# :: the name) and answers `handled' or `pass'; on `pass' Hyprland moves on, so
# :: Hyprland and Doom workspaces behave like one strip.
# ::
# :: Differences from the sway version:
# ::   - The "is Emacs focused?" check lives in hyprland.lua (in-process, no
# ::     spawn), which only runs this script when it is. So the focused
# ::     window's PID arrives as $2 instead of being dug out of get_tree.
# ::   - The fallback goes through `hyprctl eval' -- `hyprctl dispatch' and
# ::     `keyword' don't work with the Lua config parser.
# ::
# :: Socket lookup and the 0.3 s timeout are unchanged -- see the sway header.

set -u

case "${1:-}" in
    prev) ws="m-1" ;;
    next) ws="m+1" ;;
    *)    echo "usage: $0 prev|next PID" >&2; exit 2 ;;
esac
pid="${2:-}"

dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/emacs"

socket="$dir/server$pid"
[ -S "$socket" ] || socket="$dir/server"

if [ -n "$pid" ] && [ -S "$socket" ]; then
    verdict=$(timeout 0.3 emacsclient -s "$socket" \
        -e "(my/sway-workspace-passthrough '$1 $pid)" 2>/dev/null)
    [ "$verdict" = handled ] && exit 0
fi

exec hyprctl eval "hl.dispatch(hl.dsp.focus({ workspace = \"$ws\" }))" >/dev/null
