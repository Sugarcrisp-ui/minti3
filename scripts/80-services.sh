# shellcheck shell=bash
# scripts/80-services.sh – shared background services
step_services() {
  info "Syncthing user service"
  enable_user_unit syncthing.service
  info "Tailscale"
  if [ "$DRY_RUN" = 1 ]; then note "would check tailscaled is enabled"; return 0; fi
  if command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files tailscaled.service >/dev/null 2>&1; then
    systemctl is-enabled tailscaled >/dev/null 2>&1 || as_root systemctl enable --now tailscaled || true
    note "sign in later with: sudo tailscale up"
  fi
}
