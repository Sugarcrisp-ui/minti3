#!/bin/bash
NAMESPACE="qbittorrent"

# Kill OpenVPN inside namespace
sudo ip netns exec $NAMESPACE pkill -f openvpn 2>/dev/null || true

# Wait a moment
sleep 2

# Delete namespace
sudo ip netns delete $NAMESPACE 2>/dev/null || true

# LOUD notification
notify-send -u critical "qBittorrent Auto-VPN" "SG-89 tunnel DOWN — real IP active"
