#!/bin/bash

# Your home SSID (exact match, case-sensitive)
HOME_SSID="My Ngoc"

# Get current active SSID
CURRENT_SSID=$(nmcli -t -f active,ssid dev wifi | grep '^yes:' | cut -d: -f2)

# Padding: adjust the number of spaces to control the gap after this module
# 4 spaces ≈ small gap, 8 ≈ medium, 12 ≈ large
PADDING=" "

# Output for Polybar
if test "$CURRENT_SSID" = "$HOME_SSID"; then
    echo "%{F#00FF00} $CURRENT_SSID$PADDING"  # Green lock + padding
elif test -n "$CURRENT_SSID"; then
    echo "%{F#FF0000} $CURRENT_SSID$PADDING"  # Red unlock + padding
    # One-time notification per SSID
    NOTIFY_FILE="/tmp/vpn-notify-$CURRENT_SSID"
    if test ! -f "$NOTIFY_FILE"; then
        notify-send -u critical "Public Wi-Fi Detected" "SSID: <b>$CURRENT_SSID</b>\nOpen ProtonVPN and connect."
        touch "$NOTIFY_FILE"
    fi
else
    echo "%{F#888888} Disconnected$PADDING"
fi