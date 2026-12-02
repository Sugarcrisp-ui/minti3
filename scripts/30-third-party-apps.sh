# shellcheck shell=bash
# shellcheck disable=SC2016  # ${TAG}/${VER}/${ARCH} are literal templates, expanded by envsubst_lite
# scripts/30-third-party-apps.sh – apps from the vendor repos, GitHub .debs and Flathub.
step_third_party_apps() {
  info "Third-party apps (vendor apt repos)"
  apt_install "${PKGS_THIRD_PARTY[@]}"
  apt_install "${PKGS_PROTON_TRAY[@]}"

  info "Fresh editor (sinelaw/fresh .deb, sha256-checked) – default terminal editor"
  install_github_deb fresh-editor sinelaw/fresh 'fresh-editor_${VER}-1_${ARCH}.deb' sha256

  info "RustDesk (rustdesk/rustdesk .deb) – remote desktop"
  install_github_deb rustdesk rustdesk/rustdesk 'rustdesk-${TAG}-x86_64.deb' none

  info "Flatpaks (Flathub)"
  if [ "$DRY_RUN" = 1 ]; then
    note "would add Flathub remote (if missing) and install: ${FLATPAKS[*]}"
  else
    command -v flatpak >/dev/null 2>&1 || die "flatpak missing (core step failed?)"
    sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    local app
    for app in "${FLATPAKS[@]}"; do
      if flatpak info "$app" >/dev/null 2>&1; then note "flatpak present: $app"
      else sudo flatpak install -y --noninteractive flathub "$app" || warn "flatpak install failed: $app"
      fi
    done
  fi
}

# install_github_deb PKG OWNER/REPO NAME_TEMPLATE sha256|none
# NAME_TEMPLATE may use ${TAG} (release tag), ${VER} (tag without leading v), ${ARCH}.
install_github_deb() {
  local pkg=$1 repo=$2 tmpl=$3 check=$4 TAG VER ARCH name url deb
  if pkg_installed "$pkg"; then
    manifest_has PKG_PRESENT "$pkg" || manifest_has PKG_INSTALLED "$pkg" || manifest_add PKG_PRESENT "$pkg"
    note "already installed: $pkg"; return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then note "would download latest $repo release .deb and install $pkg"; return 0; fi
  TAG=$(github_latest_tag "$repo") || { warn "Could not find the latest $repo release; skipped $pkg."; return 0; }
  VER=${TAG#v}; ARCH=$(dpkg --print-architecture)
  name=$(TAG=$TAG VER=$VER ARCH=$ARCH envsubst_lite "$tmpl")
  url="https://github.com/$repo/releases/download/$TAG/$name"
  deb="$(dl_dir)/$name"
  fetch "$url" "$deb"
  if [ "$check" = sha256 ]; then
    fetch "$url.sha256" "$deb.sha256"
    local want; want=$(awk '{print $1; exit}' "$deb.sha256")
    [ "$(sha256_of "$deb")" = "$want" ] || die "Checksum mismatch for $name"
    note "sha256 verified: $name"
  fi
  apt_install_deb "$deb"
}

# Tiny ${TAG}/${VER}/${ARCH} substitution (avoids needing gettext's envsubst)
envsubst_lite() {
  local s=$1
  s=${s//'${TAG}'/$TAG}; s=${s//'${VER}'/$VER}; s=${s//'${ARCH}'/$ARCH}
  printf '%s' "$s"
}
