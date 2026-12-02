#!/usr/bin/env bash
# lockscreen.sh – lock screen (desktop) or lock + suspend (laptop)
# Laptop vs desktop is detected from the hardware (a battery), never the hostname.
# Usage: lockscreen.sh [--dry-run]

set -euo pipefail

LOG_FILE="/tmp/lock-screen.log"
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE"; }

DRY_RUN=false
[[ "${1:-}" == "--dry-run" ]] && { DRY_RUN=true; shift; }

# betterlockscreen + i3lock-color live in /usr/local/bin
export PATH="/usr/local/bin:$PATH"
command -v betterlockscreen >/dev/null 2>&1 || { echo "Error: betterlockscreen missing" >&2; log "Error: betterlockscreen missing"; exit 1; }

is_laptop() {
    local b
    for b in /sys/class/power_supply/BAT*; do [ -e "$b" ] && return 0; done
    return 1
}

run_cmd() {
  if [[ $DRY_RUN = true ]]; then
    echo "DRY-RUN: $*" >&2
    log "DRY-RUN: $*"
  else
    "$@"
  fi
}

log "Lock initiated on $(hostname) (dry-run: $DRY_RUN)"

if is_laptop; then
    run_cmd betterlockscreen --lock &
    LOCK_PID=$!
    sleep 2  # Wait for lock to init
    if run_cmd systemctl suspend --no-wall; then
        log "Laptop locked + suspended"
    else
        log "Suspend failed; killing lock PID $LOCK_PID"
        kill "$LOCK_PID" 2>/dev/null || true
        exit 1
    fi
else
    run_cmd betterlockscreen --lock
    log "Desktop locked"
fi

log "Lock complete"
