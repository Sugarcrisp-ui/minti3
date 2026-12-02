#!/usr/bin/env bash
# connected-audio.sh - Auto-switch to Bluetooth when connected + clean display

# Known Bluetooth devices
declare -A BT_DEVICES=(
  ["41:42:FF:36:97:AE"]="Buds-3"
  ["41:42:84:E3:BC:26"]="Buds-G"
  ["C0:C2:0F:86:2A:7A"]="AP-B"
)

# Check for any connected Bluetooth device and auto-switch
for mac in "${!BT_DEVICES[@]}"; do
  if bluetoothctl info "$mac" 2>/dev/null | grep -q "Connected: yes"; then
    NAME="${BT_DEVICES[$mac]}"
    
    # Auto-switch to this Bluetooth sink
    SINK_MAC=$(echo "$mac" | tr ':' '_')
    BT_SINK="bluez_output.${SINK_MAC}.1"
    pactl set-default-sink "$BT_SINK" 2>/dev/null || true
    
    # Get battery with retry
    BATTERY=""
    for _ in {1..8}; do
      BATTERY=$(bluetoothctl info "$mac" 2>/dev/null | grep "Battery Percentage" | awk '{print $4}' | tr -d '()%')
      if [[ -n "$BATTERY" ]]; then
        break
      fi
      sleep 1
    done
    
    if [[ -n "$BATTERY" ]]; then
      echo "${NAME}:${BATTERY}% "
    else
      echo "${NAME} "
    fi
    exit 0
  fi
done

# No Bluetooth connected → show wired output
DEFAULT_SINK=$(pactl get-default-sink 2>/dev/null || echo "")

if [[ "$DEFAULT_SINK" == *"hdmi"* ]]; then
  echo "HDMI "
elif [[ "$DEFAULT_SINK" == *"analog"* ]]; then
  echo "AUX "
else
  echo "Audio "
fi