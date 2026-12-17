# :: Copy to ~/.config/emacs-remote/config.sh on the phone (install.sh does it
# :: once) and adjust. Plain bash, sourced by emacs-remote.
REMOTE_HOST="laptop"   # an ssh host or Host alias. A ~/.ssh/config entry is the place for
                       # the rest, e.g.:
                       # ::   Host laptop
                       # ::     HostName laptop.your-tailnet.ts.net
                       # ::     User thanmatt
                       # ::     ServerAliveInterval 15
EMACS_SERVER="notes"   # the daemon to attach to (emacsclient -s NAME)
TRANSPORT="ssh"        # ssh | mosh. mosh survives network switches and phone sleep, but needs
                       # mosh-server on the laptop and UDP 60000-61000 open to the phone
TRUECOLOR=0            # 1 = run with TERM=xterm-direct (24-bit colour; Termux supports it). Needs
                       # the xterm-direct terminfo on the laptop (Fedora: ncurses-term)
