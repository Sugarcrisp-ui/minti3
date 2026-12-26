# shellcheck shell=bash
# scripts/70-profile-desktop.sh – desktop-only (tower PC hardware)
#   solaar, Calibre desktop app (no content server), Shotcut, Anki,
#   Logitech receiver-reset sudo rule, bt-auto-sbc user service. No idle lock.
#   4K TV readability: Xorg 1080p on HDMI-1, Terminus TTY font, GRUB 720p +
#   kernel framebuffer 1920x1080@60 on HDMI-A-1.
step_profile_desktop() {
  info "Desktop profile"
  if [ "${SKIP_PACKAGES:-0}" != 1 ]; then
    apt_install "${PKGS_DESKTOP[@]}"
    step_anki
  fi

  step_desktop_tv_readability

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

# Desktop 4K TV: GRUB, TTY and the login screen were tiny because the TV
# advertises 4K as native while the desktop is used at 1920x1080@60.
step_desktop_tv_readability() {
  info "Desktop 4K TV readability (Xorg 1080p, TTY font, GRUB)"

  sys_install_file "$ROOT_DIR/files/desktop/system/10-hdmi-1080p.conf" \
    /etc/X11/xorg.conf.d/10-hdmi-1080p.conf 644

  if [ "$DRY_RUN" = 1 ]; then
    note "would set /etc/default/console-setup FONTFACE=\"Terminus\" FONTSIZE=\"16x32\""
    note "would run (sudo): setupcon -f --save-only"
    note "would set /etc/default/grub GRUB_GFXMODE=1280x720"
    note "would ensure GRUB_CMDLINE_LINUX_DEFAULT includes video=HDMI-A-1:1920x1080@60"
    note "would run (sudo): update-grub"
    return 0
  fi

  sys_set_kv /etc/default/console-setup FONTFACE '"Terminus"'
  sys_set_kv /etc/default/console-setup FONTSIZE '"16x32"'
  if [ -z "$SYSROOT" ]; then
    as_root setupcon -f --save-only || warn "setupcon -f --save-only failed; TTY font applies after reboot"
  else
    note "sandbox: skipped setupcon"
  fi

  sys_set_kv /etc/default/grub GRUB_GFXMODE 1280x720
  sys_ensure_quoted_token /etc/default/grub GRUB_CMDLINE_LINUX_DEFAULT 'video=HDMI-A-1:1920x1080@60'
  if [ -z "$SYSROOT" ]; then
    as_root update-grub || warn "update-grub failed; reboot may still use the old GRUB menu"
  else
    note "sandbox: skipped update-grub"
  fi
}

# Anki: official Linux tarball (github.com/ankitects/anki) with its own install.sh
step_anki() {
  if [ -x "$SYSROOT/usr/local/bin/anki" ]; then note "Anki present (/usr/local/bin/anki)"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then note "would download anki-<latest>-linux-x86_64.tar.zst and run its install.sh (sudo)"; return 0; fi
  local tag tdir inst
  tag=$(github_latest_tag ankitects/anki) || { warn "Could not resolve the latest Anki release; skipped."; return 0; }
  tdir=$(dl_dir)
  fetch "https://github.com/ankitects/anki/releases/download/$tag/anki-$tag-linux-x86_64.tar.zst" "$tdir/anki.tar.zst"
  mkdir -p -- "$tdir/anki"
  tar --zstd -xf "$tdir/anki.tar.zst" -C "$tdir/anki" || { warn "Could not unpack the Anki tarball; install it manually from apps.ankiweb.net"; return 0; }
  # The unpacked folder name does NOT match the release tag (tag 26.09.5 unpacks to
  # anki-26.9.5-linux-x86_64.tar), so locate install.sh instead of guessing the folder.
  inst=$(find "$tdir/anki" -maxdepth 2 -name install.sh -type f | head -n1)
  [ -n "$inst" ] || { warn "No install.sh in the Anki tarball; install it manually from apps.ankiweb.net"; return 0; }
  ( cd "$(dirname -- "$inst")" && sudo ./install.sh ) || { warn "Anki install.sh failed; install it manually from apps.ankiweb.net"; return 0; }
  [ -x "$SYSROOT/usr/local/bin/anki" ] || warn "Anki install finished but /usr/local/bin/anki is missing"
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
