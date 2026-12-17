#!/usr/bin/env bash
# :: Run INSIDE Termux on the phone, from a copy of this repo:
# ::   pkg install git && git clone <this repo> && bash <repo>/termux/install.sh
# :: Installs emacs-remote into $PREFIX/bin and the shortcuts/ into
# :: ~/.shortcuts, where the Termux:Widget app (F-Droid/GitHub, same source as
# :: Termux itself) shows them as home-screen buttons. Safe to re-run.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"

[[ -n "${PREFIX-}" && -x "$PREFIX/bin/termux-fix-shebang" ]] || {
  echo "install.sh: run this inside Termux on the phone" >&2; exit 1; }

command -v ssh >/dev/null || pkg install -y openssh

install -m 755 "$here/emacs-remote.sh" "$PREFIX/bin/emacs-remote"
termux-fix-shebang "$PREFIX/bin/emacs-remote"

# :: COPIES, not symlinks: Termux:Widget refuses a shortcut whose real path is
# :: outside ~/.shortcuts. So re-run this after changing shortcuts/.
mkdir -p "$HOME/.shortcuts"
for f in "$here"/shortcuts/*; do
  dest="$HOME/.shortcuts/$(basename "$f")"
  install -m 755 "$f" "$dest"
  termux-fix-shebang "$dest"
done

conf_dir="${XDG_CONFIG_HOME:-$HOME/.config}/emacs-remote"
if [[ ! -e "$conf_dir/config.sh" ]]; then
  mkdir -p "$conf_dir"
  cp "$here/config.example.sh" "$conf_dir/config.sh"
  echo "Wrote $conf_dir/config.sh: set REMOTE_HOST there."
fi

cat <<EOF
Installed emacs-remote and $(ls "$here/shortcuts" | wc -l) shortcuts.
Next:
  1. Edit $conf_dir/config.sh (REMOTE_HOST), and ~/.ssh/config if you use an alias.
  2. ssh-keygen -t ecdsa -b 384 (if you have no key yet), then copy ~/.ssh/id_*.pub into the laptop's ~/.ssh/authorized_keys.
  3. Test: emacs-remote '(my/gitlab-mr-reviews)'
  4. Long-press the home screen > Widgets > Termux:Widget.
EOF
