#!/bin/bash
# Watch qBittorrent → stop the VPN tunnel (qbittorrentautostop.sh) when it closes
STOP="$HOME/.bin-personal/qbittorrentautostop.sh"

while :; do
    # Wait for qBittorrent to be running
    while ! pgrep -x qbittorrent >/dev/null; do
        sleep 3
    done

    # Wait for it to exit
    while pgrep -x qbittorrent >/dev/null; do
        sleep 3
    done

    # Run stop script
    [ -x "$STOP" ] && "$STOP"
done
