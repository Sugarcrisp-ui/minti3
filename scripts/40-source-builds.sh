# shellcheck shell=bash
# scripts/40-source-builds.sh – tools that are not packaged for Mint:
#   i3lock-color (built, installed to /usr/local), betterlockscreen (/usr/local/bin),
#   i3-logout (~/github-repos/i3-logout, run in place by $mod+x),
#   alacritty-theme (~/.config/alacritty/themes, used by alacritty.toml).
REPOS_DIR_DEFAULT="$HOME/github-repos"

step_source_builds() {
  local repos=${MINTI3_REPOS_DIR:-$REPOS_DIR_DEFAULT}

  info "i3lock-color (Raymo111/i3lock-color)"
  if [ -x "$SYSROOT/usr/local/bin/i3lock" ] && "$SYSROOT/usr/local/bin/i3lock" --version 2>&1 | grep -q '\.c\.'; then
    note "i3lock-color already in /usr/local/bin"
  else
    apt_install "${PKGS_I3LOCK_BUILD[@]}"
    git_sync https://github.com/Raymo111/i3lock-color.git "$repos/i3lock-color"
    if [ "$DRY_RUN" = 1 ]; then
      note "would build i3lock-color (autoreconf, configure, make) and sudo make install (prefix /usr/local)"
    else
      ( cd "$repos/i3lock-color" && autoreconf -fi && ./configure --prefix=/usr/local --sysconfdir=/etc &&
        make -j"$(nproc)" ) || die "i3lock-color build failed"
      sudo make -C "$repos/i3lock-color" install || die "i3lock-color install failed"
    fi
  fi

  info "betterlockscreen (betterlockscreen/betterlockscreen)"
  if [ -x "$SYSROOT/usr/local/bin/betterlockscreen" ]; then
    note "betterlockscreen already in /usr/local/bin"
  else
    git_sync https://github.com/betterlockscreen/betterlockscreen.git "$repos/betterlockscreen"
    as_root install -D -m 755 "$repos/betterlockscreen/betterlockscreen" "$SYSROOT/usr/local/bin/betterlockscreen"
  fi

  info "i3-logout (Sugarcrisp-ui/i3-logout)"
  apt_install "${PKGS_I3LOGOUT[@]}"
  git_sync https://github.com/Sugarcrisp-ui/i3-logout.git "$repos/i3-logout"
  run chmod +x "$repos/i3-logout/i3-logout.py"

  info "alacritty-theme (alacritty/alacritty-theme)"
  git_sync https://github.com/alacritty/alacritty-theme.git "$HOME/.config/alacritty/themes"
}

# git_sync URL DIR – clone if missing; fast-forward if it is a clean clone; never clobber.
git_sync() {
  local url=$1 dir=$2
  if [ -d "$dir/.git" ]; then
    if [ "$DRY_RUN" = 1 ]; then note "would update $dir (git pull --ff-only)"; return 0; fi
    git -C "$dir" pull --ff-only -q 2>/dev/null || warn "Could not fast-forward $dir (local changes?); left as is."
  elif [ -e "$dir" ]; then
    warn "$dir exists but is not a git clone; left as is."
  else
    ensure_dir "$(dirname "$dir")"
    if [ "$DRY_RUN" = 1 ]; then note "would clone $url -> $dir"; return 0; fi
    manifest_add DIR_CREATED "$dir"
    git clone -q --depth 1 "$url" "$dir" || die "git clone failed: $url"
  fi
}
