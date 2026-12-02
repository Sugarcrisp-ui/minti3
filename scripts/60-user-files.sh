# shellcheck shell=bash
# scripts/60-user-files.sh – curated config pack (managed vs seed), editor default,
# default apps, Thunar back key. Touches only files under $HOME.
step_user_files() {
  local profile=$1 src dst mode policy
  info "Config files for the '$profile' profile (managed = backed up + replaced, seed = only if absent)"
  while IFS='|' read -r src dst mode policy; do
    [ -n "$src" ] || continue
    install_file "$ROOT_DIR/files/$src" "$dst" "$mode" "$policy"
  done < <(minti3_file_map "$profile")

  info "Fresh as default terminal editor (EDITOR/VISUAL)"
  # shellcheck disable=SC2016  # the line must stay literal ($HOME expands when the shell starts)
  local hook='[ -f "$HOME/.config/minti3/editor.sh" ] && . "$HOME/.config/minti3/editor.sh"'
  add_line_once "$HOME/.profile" "$hook"
  add_line_once "$HOME/.bashrc" "$hook"

  info "Default apps: VLC for video/audio, Firefox for the web"
  if [ "$DRY_RUN" = 1 ]; then
    note "would run: xdg-mime default vlc.desktop <video/audio types>; xdg-settings set default-web-browser firefox.desktop"
  elif command -v xdg-mime >/dev/null 2>&1; then
    local t
    for t in video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg audio/mpeg audio/flac audio/ogg audio/x-wav; do
      xdg-mime default vlc.desktop "$t" 2>/dev/null || true
    done
    xdg-settings set default-web-browser firefox.desktop 2>/dev/null || true
  fi

  info "Thunar: mouse Back button navigates back"
  local accels="$HOME/.config/Thunar/accels.scm"
  add_line_once "$accels" '(gtk_accel_path "<Actions>/ThunarStandardView/back" "XF86Back")'

  info "RevPDF (AppImage) launcher"
  step_revpdf
}

# RevPDF: official AppImage from github.com/Pawandeep-prog/revpdf-release, kept in ~/Appimages
step_revpdf() {
  local dir="$HOME/Appimages" app="$HOME/Appimages/revpdf_editor-x86_64.AppImage"
  local desk="$HOME/.local/share/applications/revpdf.desktop" tmp
  if [ -f "$app" ]; then
    note "RevPDF AppImage present: $app"
  elif [ "${SKIP_PACKAGES:-0}" = 1 ]; then
    note "RevPDF AppImage missing (skipped download: --skip-packages/--only-files)"
  elif [ "$DRY_RUN" = 1 ]; then
    note "would download revpdf_editor-x86_64.AppImage (latest release) to $app"
  else
    ensure_dir "$dir"
    local part="$app.minti3-part"
    fetch https://github.com/Pawandeep-prog/revpdf-release/releases/latest/download/revpdf_editor-x86_64.AppImage "$part"
    chmod 755 "$part"
    manifest_add FILE_CREATED "$app" "$(sha256_of "$part")"
    mv -f -- "$part" "$app"
  fi
  tmp=$(mktemp)
  cat >"$tmp" <<EOD
[Desktop Entry]
Type=Application
Name=RevPDF
Comment=Offline PDF editor (AppImage)
Exec=$app %F
Icon=application-pdf
Terminal=false
Categories=Office;Viewer;
MimeType=application/pdf;
EOD
  install_file "$tmp" "$desk" 644 seed
  rm -f -- "$tmp"
}
