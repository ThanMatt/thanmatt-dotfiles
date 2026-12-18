# :: Termux (Android) only. Sourced by config.fish when $TERMUX_VERSION is set.
# :: Setup on the phone: ln -s ~/thanmatt-dotfiles/fish ~/.config/fish; chsh -s fish
# :: NOT `fisher update`: the plugin files (fisher, r20 prompt -- with local
# :: tweaks) are committed in functions/, and fisher tracks nothing here
# :: (no _fisher_plugins), so it refuses them as conflicts. They already work.

alias update='pkg update'
alias update-all='pkg upgrade'
alias open='termux-open'

# :: functions/rm.fish soft-deletes through trash-cli, which Termux doesn't
# :: package. Defining rm here, before anything calls it, means the autoloader
# :: never loads that file, so rm stays the real thing on the phone.
function rm --description 'plain rm: no trash-cli on Termux'
    command rm $argv
end

# :: The laptop's Emacs dashboards, over ssh (termux/emacs-remote.sh, installed
# :: as emacs-remote by termux/install.sh). Same as the Termux:Widget buttons.
alias em='emacs-remote'
alias reviews="emacs-remote '(my/gitlab-mr-reviews)'"
alias alerts="emacs-remote '(my/datadog-alerts)'"
