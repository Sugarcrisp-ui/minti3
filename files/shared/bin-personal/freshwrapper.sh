#!/bin/bash
# Wrapper to launch Fresh with your full personal shell environment
# This ensures PATH modifications (like ~/.npm-global/bin) and other settings are loaded

# Load your personal bash config (which includes PATH updates, variables, etc.)
if [ -f "$HOME/.bashrc-personal" ]; then
    # shellcheck source=/dev/null
    source "$HOME/.bashrc-personal"
fi

# Optional: also load the system/default .bashrc if you need anything from there
# (uncomment if you ever rely on settings only in ~/.bashrc)
# if [ -f "$HOME/.bashrc" ]; then
#     source "$HOME/.bashrc"
# fi

# Launch Fresh, replacing the wrapper process
exec fresh "$@"