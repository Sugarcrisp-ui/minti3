#!/bin/bash
# launch.sh – start one Polybar per connected monitor (minti3 v2)
# Laptop vs desktop comes from the hardware (battery / DMI chassis type).
# The bar configs read the monitor name from $MONITOR.

# Terminate already running bar instances
killall -q polybar

# Wait until the processes have been shut down
while pgrep -u "$UID" -x polybar >/dev/null; do sleep 1; done

is_laptop() {
    local b chassis
    for b in /sys/class/power_supply/BAT*; do [ -e "$b" ] && return 0; done
    chassis=$(cat /sys/class/dmi/id/chassis_type 2>/dev/null || echo 0)
    # 8=Portable 9=Laptop 10=Notebook 11=Hand Held 14=Sub Notebook 31=Convertible 32=Detachable
    [[ "$chassis" =~ ^(8|9|10|11|14|31|32)$ ]]
}

if is_laptop; then
    CONFIG="$HOME/.config/polybar/laptop-config.ini"
    BAR="mainbar-i3-laptop"
else
    # Desktops and VMs
    CONFIG="$HOME/.config/polybar/desktop-config.ini"
    BAR="mainbar-i3-desktop"
fi

LOG_DIR="$HOME/log-files/polybar"
mkdir -p "$LOG_DIR"

# Loop through monitors
for m in $(xrandr --query | grep " connected" | cut -d" " -f1); do
    LOG="$LOG_DIR/polybar-$m.log"
    [ -f "$LOG" ] && mv -f "$LOG" "$LOG.prev"   # keep last run's log (e.g. after a crash)
    MONITOR=$m polybar --reload "$BAR" -c "$CONFIG" >>"$LOG" 2>&1 &
done

echo "Polybar launched with $CONFIG"
