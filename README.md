# Setup

## New machine (CachyOS/Arch or Fedora)

```
git clone https://github.com/ThanMatt/thanmatt-dotfiles.git ~/thanmatt-dotfiles
cd ~/thanmatt-dotfiles
./install.sh --dry-run links   # see what would be replaced
./install.sh                   # packages, links, tools, services
```

Safe to re-run. Anything in the way of a link is moved to `~/.dotfiles-backup/`.
`./install.sh --help` lists the separate steps. Package lists are in `packages/`.
`./install.sh herdr` builds the personal herdr fork; it takes a while, so it only
runs when asked.

On other systems: `termux/install.sh` (phone), `launchd/install.sh` (macOS agents).

## Settings for one machine

These files are gitignored and optional. Copy the `.example` next to each:

| File | For |
|---|---|
| `fish/local.fish` | env vars, aliases; loaded last, so it overrides everything |
| `hypr-new/local.lua` | Hyprland monitors, laptop panel |
| `sway/local.conf` | Sway outputs |
| `sway/scripts/session-env.local.sh` | session environment for both compositors |
| `doom/+local.el` | Emacs paths and projects |
| `scripts/*/config.local.sh` | the MR review and Datadog bots (`config.example.sh`) |

## Pulling lazyvim config (optional)

```
git submodule update --init --recursive
```

To install Rofi, install the following dependencies:

```
sudo apt update && sudo apt install -y \
  build-essential \
  autoconf \
  automake \
  pkg-config \
  flex \
  bison \
  check \
  libpango1.0-dev \
  libcairo2-dev \
  libglib2.0-dev \
  libgdk-pixbuf2.0-dev \
  libstartup-notification0-dev \
  libxkbcommon-dev \
  libxkbcommon-x11-dev \
  libxcb1-dev \
  libxcb-xkb-dev \
  libxcb-randr0-dev \
  libxcb-xinerama0-dev \
  libxcb-util-dev \
  libxcb-ewmh-dev \
  libxcb-icccm4-dev \
  libxcb-cursor-dev \
  xcb-proto \
  libxcb-imdkit-dev
```
