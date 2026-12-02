# shellcheck shell=bash
# scripts/50-fonts.sh – fonts the i3/polybar/alacritty configs name:
#   "FiraCode Nerd Font" (ryanoasis/nerd-fonts) and "Font Awesome 6" (FortAwesome 6.5.2).
# Installed per user in ~/.local/share/fonts/minti3 (Mint's fonts-font-awesome is only 4.7).
FA_VERSION=6.5.2

step_fonts() {
  info "Fonts (FiraCode Nerd Font, Font Awesome $FA_VERSION)"
  local fdir="$HOME/.local/share/fonts/minti3" tmp fonts
  fonts="$(fc-list : family 2>/dev/null || true)"
  if grep -qi 'FiraCode Nerd Font' <<< "$fonts"; then
    note "FiraCode Nerd Font already installed"
  elif [ "$DRY_RUN" = 1 ]; then
    note "would download nerd-fonts FiraCode.tar.xz into $fdir/FiraCode"
  else
    ensure_dir "$fdir/FiraCode"
    tmp="$(dl_dir)/FiraCode.tar.xz"
    fetch https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.tar.xz "$tmp"
    tar -xJf "$tmp" -C "$fdir/FiraCode" --wildcards '*.ttf' || die "Could not unpack FiraCode"
  fi
  if grep -qi 'Font Awesome 6' <<< "$fonts"; then
    note "Font Awesome 6 already installed"
  elif [ "$DRY_RUN" = 1 ]; then
    note "would download fontawesome-free-$FA_VERSION-desktop.zip into $fdir/fontawesome6"
  else
    ensure_dir "$fdir/fontawesome6"
    tmp="$(dl_dir)/fa.zip"
    fetch "https://github.com/FortAwesome/Font-Awesome/releases/download/$FA_VERSION/fontawesome-free-$FA_VERSION-desktop.zip" "$tmp"
    unzip -q -j -o "$tmp" '*/otfs/*.otf' -d "$fdir/fontawesome6" || die "Could not unpack Font Awesome"
  fi
  run fc-cache -f "$fdir" >/dev/null 2>&1 || true
}
