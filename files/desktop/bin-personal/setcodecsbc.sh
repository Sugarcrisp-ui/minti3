#!/bin/bash
# setcodecsbc.sh – Force SBC codec reliably (handles renegotiation)

set -u

LOG_DIR="$HOME/log-files/bluetooth"
LOG="$LOG_DIR/setcodecsbc.log"

mkdir -p "$LOG_DIR"

# Rotate log if >1MB
if [[ -f "$LOG" && $(stat -c%s "$LOG" 2>/dev/null || echo 0) -gt 1048576 ]]; then
    mv "$LOG" "$LOG.old"
fi

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG"; }

log "==== SBC enforcement triggered ===="

# Your Bluetooth devices
# shellcheck disable=SC2034  # kept for reference
MACS=(
    "41:42:84:E3:BC:26"
    "41:42:EB:13:29:6A"
    "C0:C2:0F:86:2A:7A"
)

# Wait for PulseAudio to see a Bluetooth card
for _ in {1..10}; do
    CARD=$(pactl list cards short | grep bluez_card | awk '{print $2}')
    [[ -n "$CARD" ]] && break
    sleep 1
done

if [[ -z "${CARD:-}" ]]; then
    log "No Bluetooth card found"
    exit 0
fi

log "Using card: $CARD"

# Force A2DP profile first
pactl set-card-profile "$CARD" a2dp_sink >> "$LOG" 2>&1
sleep 1

# 🔥 HARD enforcement loop (beats renegotiation)
for attempt in {1..10}; do

    current=$(pactl send-message /card/"$CARD"/bluez get-codec 2>/dev/null | tr -d '"')
    log "Attempt $attempt → current codec: ${current:-none}"

    if [[ "$current" == "sbc" ]]; then
        log "SBC locked in successfully"
        exit 0
    fi

    log "Forcing SBC (attempt $attempt)"
    pactl send-message /card/"$CARD"/bluez switch-codec '"sbc"' >> "$LOG" 2>&1

    sleep 1
done

log "Finished attempts (may still be overridden)"