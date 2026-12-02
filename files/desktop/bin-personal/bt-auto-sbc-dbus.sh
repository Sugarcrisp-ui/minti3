#!/usr/bin/env bash

LOG="$HOME/log-files/bluetooth/setcodecsbc.log"

# Your devices
MACS=("41:42:84:E3:BC:26" "41:42:EB:13:29:6A" "C0:C2:0F:86:2A:7A")

dbus-monitor --system "type='signal',interface='org.freedesktop.DBus.Properties'" |
while read -r line; do

    # Look for Connected property change
    if echo "$line" | grep -q "Connected"; then

        read -r next_line

        if echo "$next_line" | grep -q "true"; then

            # Get device path line
            read -r device_line

            for mac in "${MACS[@]}"; do
                dev_path=$(echo "$mac" | tr ':' '_')

                if echo "$device_line" | grep -q "$dev_path"; then
                    echo "[$(date '+%Y-%m-%d %H:%M:%S')] D-Bus connect event for $mac" >> "$LOG"

                    # Wait until PulseAudio sees the device
                    for _ in {1..10}; do
                        if pactl list cards short | grep -q "$dev_path"; then
                            echo "[$(date '+%Y-%m-%d %H:%M:%S')] Card ready, enforcing SBC" >> "$LOG"
                            ~/.bin-personal/setcodecsbc.sh >> "$LOG" 2>&1
                            break
                        fi
                        sleep 1
                    done
                fi
            done
        fi
    fi
done