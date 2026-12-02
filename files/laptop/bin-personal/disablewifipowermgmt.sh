#!/bin/bash
# disablewifipowermgmt.sh – verify WiFi power saving is off (ThinkPad laptop)
# minti3 v2 turns it off permanently with
#   /etc/NetworkManager/conf.d/99-minti3-wifi-powersave-off.conf  (wifi.powersave = 2)
# This script only checks/logs, and tries a NON-interactive sudo fallback so it
# can never hang an i3 autostart waiting for a password.
# Log: ~/log-files/wifi-script/.wifi-script.log
set -uo pipefail

LOG_DIR="$HOME/log-files/wifi-script"
LOG="$LOG_DIR/.wifi-script.log"
mkdir -p "$LOG_DIR"
log() { echo "$(date): $*" >>"$LOG"; }
log "Script started"

# First wifi interface NetworkManager knows about (no hard-coded name)
IFACE=$(nmcli -t -f DEVICE,TYPE device status 2>/dev/null | awk -F: '$2=="wifi"{print $1; exit}')
[ -n "$IFACE" ] || { log "No wifi interface found"; exit 0; }

# Wait up to 60 s for the connection
for _ in $(seq 1 60); do
    nmcli -t -f DEVICE,STATE device status 2>/dev/null | grep -q "^$IFACE:connected" && break
    sleep 1
done

if command -v iw >/dev/null 2>&1 && iw dev "$IFACE" get power_save 2>/dev/null | grep -q 'Power save: on'; then
    if sudo -n iw dev "$IFACE" set power_save off 2>/dev/null; then
        log "$IFACE power save was on, turned off (sudo -n)"
    else
        log "$IFACE power save is ON; is /etc/NetworkManager/conf.d/99-minti3-wifi-powersave-off.conf installed? (re-run minti3 install.sh)"
    fi
else
    log "$IFACE power save already off"
fi
