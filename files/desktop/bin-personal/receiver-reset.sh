#!/bin/bash
# Fix laggy Logitech K400 keyboard/touchpad: resets the USB receiver (same as replugging). Hotkey: $mod+Shift+u
if sudo -n /usr/local/sbin/logitech-receiver-reset; then
  notify-send -t 3000 "Logitech receiver reset" "Keyboard should be back to normal in a few seconds."
else
  notify-send -u critical "Logitech receiver reset failed" "Is the sudo rule installed? Re-run minti3 install.sh --profile desktop"
fi
