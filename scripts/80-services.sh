# shellcheck shell=bash
# scripts/80-services.sh – shared background services
step_services() {
  step_lightdm_greeter
  info "Syncthing user service"
  enable_user_unit syncthing.service
  info "Tailscale"
  if [ "$DRY_RUN" = 1 ]; then note "would check tailscaled is enabled"; return 0; fi
  if command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files tailscaled.service >/dev/null 2>&1; then
    systemctl is-enabled tailscaled >/dev/null 2>&1 || as_root systemctl enable --now tailscaled || true
    note "sign in later with: sudo tailscale up"
  fi
}

# LightDM stays Mint's display manager. The GTK greeter loads conf.d drop-ins
# alphabetically, then /etc/lightdm/lightdm-gtk-greeter.conf last. 99_minti3.conf
# sorts after 99_linuxmint.conf so minti3's font/DPI actually win.
# Existing SDDM drop-ins (10-scale.conf, 10-hidpi.conf) are never touched.
step_lightdm_greeter() {
  info "LightDM GTK greeter (readable login screen; Mint LightDM kept)"
  sys_install_file "$ROOT_DIR/files/shared/system/99_minti3.conf" \
    /etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf 644
  sys_remove_file /etc/lightdm/lightdm-gtk-greeter.conf.d/99-minti3.conf
  if [ -e "$SYSROOT/etc/sddm.conf.d/10-scale.conf" ] || [ -e "$SYSROOT/etc/sddm.conf.d/10-hidpi.conf" ]; then
    note "existing SDDM scale/hidpi drop-in left unchanged"
  fi
}
