# shellcheck shell=bash
# scripts/70-profile-desktop.sh – desktop-only (tower PC hardware)
#   solaar, Calibre desktop app (no content server), Shotcut, Anki,
#   Logitech receiver-reset sudo rule, bt-auto-sbc user service. No idle lock.
step_profile_desktop() {
  info "Desktop profile"
  if [ "${SKIP_PACKAGES:-0}" != 1 ]; then
    apt_install "${PKGS_DESKTOP[@]}"
    step_anki
  fi

  info "Logitech receiver reset (root helper + one-command sudo rule)"
  sys_install_file "$ROOT_DIR/files/desktop/system/logitech-receiver-reset" /usr/local/sbin/logitech-receiver-reset 755
  local tmp; tmp=$(mktemp)
  sed "s/@USER@/$(id -un)/" "$ROOT_DIR/files/desktop/system/logitech-receiver-reset.sudoers.in" >"$tmp"
  if [ "$DRY_RUN" != 1 ] && command -v visudo >/dev/null 2>&1; then
    visudo -cqf "$tmp" || { rm -f "$tmp"; die "Generated sudoers rule failed visudo -c"; }
  fi
  sys_install_file "$tmp" /etc/sudoers.d/logitech-receiver-reset 440
  rm -f -- "$tmp"

  info "bt-auto-sbc user service (forces SBC codec on known Bluetooth earbuds)"
  enable_user_unit bt-auto-sbc.service
}

# Anki: official Linux tarball (github.com/ankitects/anki) with its own install.sh
step_anki() {
  if [ -x "$SYSROOT/usr/local/bin/anki" ]; then note "Anki present (/usr/local/bin/anki)"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then note "would download anki-<latest>-linux-x86_64.tar.zst and run its install.sh (sudo)"; return 0; fi
  local tag tdir
  tag=$(github_latest_tag ankitects/anki) || { warn "Could not resolve the latest Anki release; skipped."; return 0; }
  tdir=$(dl_dir)
  fetch "https://github.com/ankitects/anki/releases/download/$tag/anki-$tag-linux-x86_64.tar.zst" "$tdir/anki.tar.zst"
  tar --zstd -xf "$tdir/anki.tar.zst" -C "$tdir" || die "Could not unpack Anki"
  ( cd "$tdir/anki-$tag-linux-x86_64" && sudo ./install.sh ) || warn "Anki install.sh failed; install it manually from apps.ankiweb.net"
}

enable_user_unit() {
  local unit=$1
  if [ "$DRY_RUN" = 1 ]; then note "would run: systemctl --user enable --now $unit"; return 0; fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    warn "No systemd user session here; run later: systemctl --user enable --now $unit"; return 0
  fi
  if systemctl --user is-enabled "$unit" >/dev/null 2>&1; then note "already enabled: $unit"; return 0; fi
  manifest_add USER_UNIT_ENABLED "$unit"
  systemctl --user daemon-reload
  systemctl --user enable --now "$unit" || warn "Could not enable $unit"
}
