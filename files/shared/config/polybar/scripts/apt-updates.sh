#!/usr/bin/env bash
# apt-updates.sh – Polybar module for pending APT + Flatpak updates
# Logging never goes to stdout/stderr so a full /tmp cannot paint the bar.

set -u

LOG_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/apt-update.log"
mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || LOG_FILE="/dev/null"

log() {
  printf '%s %s\n' "$(date '+%H:%M:%S')" "$*" >>"$LOG_FILE" 2>/dev/null || true
}

if [[ -f "$LOG_FILE" ]]; then
  size=$(stat -c %s "$LOG_FILE" 2>/dev/null || echo 0)
  if (( size > 1048576 )); then
    : >"$LOG_FILE" 2>/dev/null || true
  fi
fi

log "Script run"

effective_apt_count=0
if output=$(apt upgrade --simulate 2>/dev/null); then
  effective_apt_count=$(printf '%s\n' "$output" | grep -c '^Inst ' || true)
  phased_count=$(printf '%s\n' "$output" | grep -c '(phased' || true)
  effective_apt_count=$((effective_apt_count - phased_count))
  ((effective_apt_count < 0)) && effective_apt_count=0
else
  log "apt upgrade --simulate failed"
fi

log "APT effective count: $effective_apt_count"

flatpak_count=0
if command -v flatpak >/dev/null 2>&1; then
  flatpak_output=$(flatpak list --updates 2>/dev/null || true)
  if [[ -n "$flatpak_output" ]]; then
    flatpak_count=$(printf '%s\n' "$flatpak_output" | grep -c .)
  fi
  log "Flatpak count: $flatpak_count"
fi

total_count=$((effective_apt_count + flatpak_count))
log "TOTAL = $total_count"

if ((total_count > 0)); then
  printf '%%{T6}%%{T-} %%{T6}%s  %%{T-}\n' "$total_count"
else
  printf '\n'
fi
