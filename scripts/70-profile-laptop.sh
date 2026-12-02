# shellcheck shell=bash
# scripts/70-profile-laptop.sh – laptop-only (ThinkPad T14)
#   brightnessctl (+ video group), F1 mute LED udev rule, fingerprint + Thunderbolt,
#   WiFi power saving off, .xprofile Super remap (seed), DPI 120 via displaysetup.sh.
step_profile_laptop() {
  info "Laptop profile"
  [ "${SKIP_PACKAGES:-0}" = 1 ] || apt_install "${PKGS_LAPTOP[@]}"

  info "Brightness keys: add $(id -un) to the 'video' group"
  local me; me=$(id -un)
  if id -nG "$me" 2>/dev/null | tr ' ' '\n' | grep -qx video; then
    note "$me is already in group video"
  else
    manifest_add GROUP_ADDED video "$me"
    as_root usermod -aG video "$me"
    [ "$DRY_RUN" = 1 ] || warn "Log out and back in once so the new 'video' group applies (brightness keys)."
  fi

  info "F1 mute LED udev rule"
  sys_install_file "$ROOT_DIR/files/laptop/system/90-thinkpad-mute-led.rules" /etc/udev/rules.d/90-thinkpad-mute-led.rules 644
  if [ -z "$SYSROOT" ]; then
    as_root udevadm control --reload-rules
    as_root udevadm trigger --subsystem-match=leds --action=add
  fi

  info "WiFi power saving off (NetworkManager)"
  sys_install_file "$ROOT_DIR/files/laptop/system/99-minti3-wifi-powersave-off.conf" /etc/NetworkManager/conf.d/99-minti3-wifi-powersave-off.conf 644
  note "takes effect after: sudo systemctl restart NetworkManager (or a reboot)"
}
