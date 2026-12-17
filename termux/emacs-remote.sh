#!/usr/bin/env bash
# :: From Termux on the phone: open a terminal frame on the laptop's "notes"
# :: Emacs daemon over ssh (or mosh), optionally running some elisp in it.
# ::   emacs-remote                           -- a plain frame
# ::   emacs-remote '(my/gitlab-mr-reviews)'  -- a frame showing that dashboard
# :: Installed as $PREFIX/bin/emacs-remote by install.sh; the Termux:Widget
# :: buttons in shortcuts/ call it. Settings: ~/.config/emacs-remote/config.sh.
# ::
# :: It attaches to the EXISTING daemon on purpose -- never `emacs -nw' there:
# :: a second full Emacs clobbers history/recentf/workspaces when it exits
# :: (see "Two-instance split" in doom/config.el). Closing the frame with
# :: `SPC q q' / `C-x C-c' only closes the phone's frame; `SPC q K' would kill
# :: the daemon, and reminders with it.
set -euo pipefail

REMOTE_HOST="laptop"   # an ssh host or Host alias from ~/.ssh/config
EMACS_SERVER="notes"   # emacsclient -s NAME
TRANSPORT="ssh"        # ssh | mosh
TRUECOLOR=0            # 1 = TERM=xterm-direct on the laptop, for 24-bit theme colours
conf="${XDG_CONFIG_HOME:-$HOME/.config}/emacs-remote/config.sh"
# shellcheck source=config.example.sh
[[ -r "$conf" ]] && . "$conf"

elisp="${1-}"
cmd=(emacsclient -t -s "$EMACS_SERVER")
[[ -n "$elisp" ]] && cmd+=(-e "$elisp")
(( TRUECOLOR )) && cmd=(env TERM=xterm-direct "${cmd[@]}")

case "$TRANSPORT" in
  ssh)
    # :: ssh hands the command to the laptop's login shell (fish) as one string.
    # :: Single-quoting each word is literal in fish and POSIX sh alike, which
    # :: only fails if a word holds a single quote itself -- so refuse those.
    remote=""
    for w in "${cmd[@]}"; do
      [[ "$w" != *"'"* ]] || { echo "emacs-remote: no single quotes, please: $w" >&2; exit 2; }
      remote+="'$w' "
    done
    run=(ssh -t "$REMOTE_HOST" "$remote")
    ;;
  mosh)
    # :: mosh-server execs the command itself, no shell: pass the words as-is.
    run=(mosh "$REMOTE_HOST" -- "${cmd[@]}")
    ;;
  *) echo "emacs-remote: TRANSPORT must be ssh or mosh, not '$TRANSPORT'" >&2; exit 2 ;;
esac

status=0
"${run[@]}" || status=$?
(( status == 0 )) && exit 0

echo >&2
if [[ "$TRANSPORT" == ssh && $status -eq 255 ]]; then
  echo "emacs-remote: couldn't reach $REMOTE_HOST. Is it awake, and is Tailscale/the VPN up on both ends?" >&2
else
  echo "emacs-remote: failed ($status). Is the \"$EMACS_SERVER\" daemon running on $REMOTE_HOST (i.e. is the sway session up)?" >&2
fi
exit "$status"
