#!/usr/bin/env bash
# :: Set up a Linux machine (CachyOS/Arch or Fedora) from this repo.
# ::   ./install.sh                     packages, links, tools, then trash-cleanup
# ::   ./install.sh packages            install packages/<distro>.txt
# ::   ./install.sh links               symlink configs into place
# ::   ./install.sh tools               lazyvim, Doom Emacs, tmux plugins, asdf
# ::   ./install.sh services [name...]  enable user units (default: trash-cleanup)
# ::                                    others: mr-review dd-alerts herdr
# ::   ./install.sh herdr               build the personal herdr fork (takes a while,
# ::                                    so it's not part of a plain ./install.sh)
# ::   ./install.sh --dry-run [step]    print what would change, touch nothing
# :: Safe to re-run. Whatever is in the way of a link is moved to
# :: ~/.dotfiles-backup/<time>/, never deleted.
# :: Phone: termux/install.sh. macOS agents: launchd/install.sh.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
backup="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"
dry=0

say()  { printf '%s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*" >&2; }
die()  { printf 'install.sh: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
# :: Run a command, or only print it under --dry-run.
run()  { if (( dry )); then say "WOULD $*"; else "$@"; fi; }

# ---------------------------------------------------------------- links

# :: link <path in repo> <path under $HOME>
link() {
  local src="$here/$1" dst="$HOME/$2"
  [[ -e "$src" ]] || { warn "$1 is not in the repo, skipped"; return 0; }
  if [[ "$(readlink -f "$dst" 2>/dev/null || true)" == "$(readlink -f "$src")" ]]; then
    say "ok    ~/$2"; return 0
  fi
  if [[ -e "$dst" || -L "$dst" ]]; then
    run mkdir -p "$(dirname "$backup/$2")"
    run mv "$dst" "$backup/$2"
    (( dry )) || say "BACKUP ~/$2 -> ${backup/#$HOME/\~}/$2"
  fi
  run mkdir -p "$(dirname "$dst")"
  run ln -s "$src" "$dst"
  (( dry )) || say "LINK  ~/$2"
}

do_links() {
  link fish            .config/fish
  link lazyvim         .config/nvim
  link doom            .config/doom
  link kitty           .config/kitty
  link fastfetch       .config/fastfetch
  link lazygit         .config/lazygit
  link herdr           .config/herdr
  link tmux/.tmux.conf .tmux.conf
  link tmux/tmuxline   tmuxline

  link sway            .config/sway
  link hypr-new        .config/hypr
  link noctalia-v5     .config/noctalia
  link gammastep       .config/gammastep
  link swappy          .config/swappy

  # :: The `VPN' fish function runs it from there.
  link scripts/vpn-killswitch.sh .local/bin/vpn-killswitch.sh

  # :: Noctalia's config points here. A folder you already have is left alone.
  if [[ -e "$HOME/Pictures/wallpapers" ]]; then say "ok    ~/Pictures/wallpapers"
  else link wallpapers Pictures/wallpapers; fi
}

# ------------------------------------------------------------- packages

# :: Lines of packages/$1 without comments and blanks.
list() { grep -vE '^[[:space:]]*(#|$)' "$here/packages/$1"; }

do_packages() {
  local pkgs=() line
  if have pacman; then
    mapfile -t pkgs < <(list arch.txt)
    have paru || run sudo pacman -S --needed paru \
      || die "paru is not in this machine's repos; install it from the AUR first"
    # :: -Syu, not -Sy: Arch doesn't support partial upgrades.
    run paru -Syu --needed "${pkgs[@]}"
  elif have dnf; then
    while IFS= read -r line; do
      case "$line" in
        copr:*) run sudo dnf copr enable -y "${line#copr:}" ;;
        url:*)  run sudo dnf config-manager addrepo --overwrite --from-repofile="${line#url:}" ;;
        *)      pkgs+=("$line") ;;
      esac
    done < <(list fedora.txt)
    run sudo dnf install "${pkgs[@]}"
  else
    die "no pacman or dnf here; install the packages by hand (see packages/)"
  fi
}

# ---------------------------------------------------------------- tools

do_tools() {
  # :: Over https, so a new machine needs no GitHub key yet. The remote stays
  # :: git@github.com, which pushing does need.
  if [[ -e "$here/lazyvim/init.lua" ]]; then say "ok    lazyvim"
  else run git -C "$here" -c url.https://github.com/.insteadOf=git@github.com: \
         submodule update --init lazyvim; fi

  local emacs="$HOME/.config/emacs"
  if [[ -x "$emacs/bin/doom" ]]; then say "ok    Doom Emacs"
  elif ! have emacs; then warn "emacs is missing, skipped Doom (run the packages step)"
  else
    if [[ -e "$emacs" ]]; then
      run mkdir -p "$backup/.config"; run mv "$emacs" "$backup/.config/emacs"
    fi
    run git clone --depth 1 https://github.com/doomemacs/doomemacs "$emacs"
    run "$emacs/bin/doom" install --no-config --env --force
  fi

  local tpm="$HOME/.tmux/plugins/tpm"
  if [[ -d "$tpm" ]]; then say "ok    tmux plugins"
  elif ! have tmux; then warn "tmux is missing, skipped its plugins (run the packages step)"
  else
    run git clone --depth 1 https://github.com/tmux-plugins/tpm "$tpm"
    run "$tpm/bin/install_plugins"
  fi

  if have asdf; then
    local plugin
    for plugin in nodejs python; do
      if asdf plugin list 2>/dev/null | grep -qx "$plugin"; then say "ok    asdf $plugin"
      else run asdf plugin add "$plugin"; fi
    done
  else warn "asdf is missing, skipped its plugins"; fi
}

# ---------------------------------------------------------------- herdr

herdr_repo=https://github.com/ThanMatt/herdr.git
herdr_branch=copy-mode-vim
# :: The exact Zig its vendored libghostty-vt needs (crates/ghostty-vt/build.rs).
# :: Arch ships a newer one. Checksum: https://ziglang.org/download/index.json
zig_version=0.16.0
zig_sha256=70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00

# :: Re-run to pull and rebuild. Don't use `herdr update' or the AUR package:
# :: both install the official release over the fork.
do_herdr() {
  local src="$HOME/herdr" bin="$HOME/.local/bin/herdr" zig branch
  [[ "$(uname -m)" == x86_64 ]] || die "herdr: this step only knows the x86_64 Zig download"

  if ! have cargo; then
    if have pacman; then run sudo pacman -S --needed rustup # :: honours rust-toolchain.toml
    elif have dnf; then run sudo dnf install cargo
    else die "herdr: install Rust first"; fi
  fi

  zig="$HOME/.local/opt/zig-x86_64-linux-$zig_version/zig"
  if have zig && [[ "$(zig version)" == "$zig_version" ]]; then zig="$(command -v zig)"
  elif [[ ! -x "$zig" ]]; then
    local tar="$HOME/.local/opt/zig-x86_64-linux-$zig_version.tar.xz"
    run mkdir -p "$HOME/.local/opt"
    run curl -fL -o "$tar" "https://ziglang.org/download/$zig_version/${tar##*/}"
    (( dry )) || echo "$zig_sha256  $tar" | sha256sum -c --quiet - || die "herdr: bad Zig checksum: $tar"
    run tar -xf "$tar" -C "$HOME/.local/opt"
    run rm -f "$tar"
  fi

  if [[ -d "$src/.git" ]]; then
    branch="$(git -C "$src" branch --show-current)"
    [[ "$branch" == "$herdr_branch" ]] || die "herdr: ~/herdr is on '$branch', not $herdr_branch"
    run git -C "$src" pull --ff-only || die "herdr: couldn't fast-forward ~/herdr, sort it out there first"
  else
    run git clone -b "$herdr_branch" "$herdr_repo" "$src"
  fi

  run env -C "$src" ZIG="$zig" cargo build --release
  if cmp -s "$src/target/release/herdr" "$bin"; then say "ok    ~/.local/bin/herdr"; return 0; fi
  # :: Keeps the one it replaces as herdr.prev.
  run install -D -m 755 --backup=simple --suffix=.prev "$src/target/release/herdr" "$bin"
}

# ------------------------------------------------------------- services

do_services() {
  local names=("$@") name unit
  (( ${#names[@]} )) || names=(trash-cleanup)
  for name in "${names[@]}"; do
    case "$name" in
      trash-cleanup) ;;
      # :: These act on your GitLab / Datadog account, so run each on ONE machine.
      mr-review|dd-alerts)
        [[ -f "$here/scripts/$name/config.local.sh" ]] || {
          warn "$name: no scripts/$name/config.local.sh (copy config.example.sh), skipped"; continue; } ;;
      herdr)
        [[ -x "$HOME/.local/bin/herdr" ]] || {
          warn "herdr: no ~/.local/bin/herdr (./install.sh herdr builds it), skipped"; continue; } ;;
      *) die "unknown service: $name (trash-cleanup, mr-review, dd-alerts, herdr)" ;;
    esac
    link "systemd/thanmatt-$name.service" ".config/systemd/user/thanmatt-$name.service"
    unit="thanmatt-$name.service"
    if [[ -f "$here/systemd/thanmatt-$name.timer" ]]; then
      link "systemd/thanmatt-$name.timer" ".config/systemd/user/thanmatt-$name.timer"
      unit="thanmatt-$name.timer"
    fi
    run systemctl --user daemon-reload
    if [[ "$unit" == *.timer ]]; then run systemctl --user enable --now "$unit"
    else run systemctl --user enable "$unit"; fi # :: starts at the next login
  done
}

# ----------------------------------------------------------------- main

next_steps() {
  cat <<TXT

Next, by hand:
  - Login shell:      chsh -s "$(command -v fish || echo /usr/bin/fish)"
  - System services:  sudo systemctl enable --now docker tailscaled
                      systemctl --user enable --now syncthing
  - This machine only (all optional, copy the .example next to each):
      fish/local.fish  hypr-new/local.lua  sway/local.conf  doom/+local.el
  - herdr, from your fork:  ./install.sh herdr
TXT
}

if [[ "${1:-}" == --dry-run ]]; then dry=1; shift; fi
step="${1:-all}"; (( $# )) && shift

case "$step" in -h|--help|help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# :: \{0,1\}//'; exit 0 ;; esac
[[ "$(uname -s)" == Linux && -z "${TERMUX_VERSION:-}" ]] || die "Linux desktops only (phone: termux/install.sh)"
[[ $EUID -ne 0 ]] || die "run it as your own user; it calls sudo itself"
# :: systemd/, noctalia, ghostty and tmux refer to these by full path.
[[ "$here" == "$(readlink -f "$HOME/thanmatt-dotfiles" 2>/dev/null || true)" ]] \
  || die "clone this repo to ~/thanmatt-dotfiles (it is in $here)"
[[ "$HOME" == /home/thanmatt ]] \
  || warn "your home is $HOME, but some configs say /home/thanmatt: git grep -n /home/thanmatt"

case "$step" in
  all)      do_packages; do_links; do_tools; do_services; next_steps ;;
  packages) do_packages ;;
  links)    do_links ;;
  tools)    do_tools ;;
  herdr)    do_herdr ;;
  services) do_services "$@" ;;
  *)        die "unknown step: $step (see --help)" ;;
esac
