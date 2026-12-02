#!/bin/bash
# displaysetup.sh – desktop (4K TV at 1920x1080@60, DPI 96) and laptop (native eDP, DPI 120)
# Mode comes from the hardware, never the hostname:
#   laptop  = a battery exists OR an internal panel (eDP/LVDS/DSI) is connected
#   desktop = neither (a docked ThinkPad with HDMI therefore stays in laptop mode)

set -euo pipefail

USER_HOME="${HOME:?}"
WALLPAPER_BASE="$USER_HOME/Pictures/background-images"
LOG_FILE="$USER_HOME/log-files/displaysetup.log"
mkdir -p "$(dirname "$LOG_FILE")"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE"
}

log "displaysetup.sh started on $(hostname)"

INTERNAL_OUTPUT=""
EXTERNAL_OUTPUT=""
while read -r output status; do
    [ "$status" = connected ] || continue
    case $output in
        eDP*|LVDS*|DSI*)
            [ -z "$INTERNAL_OUTPUT" ] && INTERNAL_OUTPUT=$output
            ;;
        *)
            [ -z "$EXTERNAL_OUTPUT" ] && EXTERNAL_OUTPUT=$output
            ;;
    esac
done < <(xrandr --query 2>/dev/null | awk '$2=="connected"||$2=="disconnected"{print $1,$2}')

HAS_BATTERY=0
for b in /sys/class/power_supply/BAT*; do [ -e "$b" ] && HAS_BATTERY=1; done

log "Internal output: ${INTERNAL_OUTPUT:-none}  External output: ${EXTERNAL_OUTPUT:-none}  Battery: $HAS_BATTERY"

is_desktop=1
if [ "$HAS_BATTERY" = 1 ] || [ -n "$INTERNAL_OUTPUT" ]; then
    is_desktop=0
fi

WALLPAPER_1080="$WALLPAPER_BASE/1920x1080/tesla-car-red-1920x1080.jpeg"

if [ "$is_desktop" = 1 ]; then
    log "Desktop mode: 1920x1080@60, DPI 96"
    if [ -n "$EXTERNAL_OUTPUT" ]; then
        if xrandr --output "$EXTERNAL_OUTPUT" --mode 1920x1080 --rate 60 --primary 2>>"$LOG_FILE"; then
            log "Set $EXTERNAL_OUTPUT to 1920x1080@60Hz"
        else
            log "Could not set 1920x1080@60 on $EXTERNAL_OUTPUT; leaving its current mode"
        fi
    fi
    echo "Xft.dpi: 96" | xrdb -merge
    log "Set DPI to 96 (desktop)"
else
    log "Laptop mode: native resolution, DPI 120"
    echo "Xft.dpi: 120" | xrdb -merge
    log "Set DPI to 120 (laptop)"
fi

if [ -f "$WALLPAPER_1080" ]; then
    feh --bg-fill "$WALLPAPER_1080"
    log "Set wallpaper: $WALLPAPER_1080"
else
    log "Wallpaper not found: $WALLPAPER_1080 (restore ~/Pictures with restore-data.sh)"
fi

log "displaysetup.sh complete"
