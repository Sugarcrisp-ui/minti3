# minti3 v2: Fresh is the default terminal editor on both machines.
# Sourced from ~/.profile and ~/.bashrc (one guarded line each). If your own
# dotfiles already export EDITOR (e.g. ~/.bashrc-personal), those win.
if [ -z "${EDITOR:-}" ] && command -v fresh >/dev/null 2>&1; then
    export EDITOR=fresh
    export VISUAL=fresh
fi
