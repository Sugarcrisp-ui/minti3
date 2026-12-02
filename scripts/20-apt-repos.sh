# shellcheck shell=bash
# shellcheck disable=SC2034  # APT_UPDATED / PROTON_* are read by lib/common.sh and this file
# scripts/20-apt-repos.sh – third-party apt repositories (key FIRST, then the source).
# Each repo matches what is live on the desktop (checked 2026-12-02); keys are the
# vendors' documented URLs. Existing source files are left alone (never duplicated).
step_apt_repos() {
  info "Third-party apt repositories"
  local arch codename=${UBUNTU_CODENAME:-noble}
  arch=$(dpkg --print-architecture 2>/dev/null || echo amd64)

  # Warp terminal
  add_apt_key https://releases.warp.dev/linux/keys/warp.asc /usr/share/keyrings/warpdotdev-archive-keyring.gpg
  add_apt_source /etc/apt/sources.list.d/warpdotdev.list <<EOT
deb [arch=$arch signed-by=/usr/share/keyrings/warpdotdev-archive-keyring.gpg] https://releases.warp.dev/linux/deb stable main
EOT

  # VS Code (the package itself later manages vscode.sources)
  add_apt_key https://packages.microsoft.com/keys/microsoft.asc /usr/share/keyrings/microsoft.gpg
  add_apt_source /etc/apt/sources.list.d/vscode.sources <<EOT
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64,arm64,armhf
Signed-By: /usr/share/keyrings/microsoft.gpg
EOT

  # Sublime Text (armored .asc key as Sublime documents)
  add_apt_key https://download.sublimetext.com/sublimehq-pub.gpg /etc/apt/keyrings/sublimehq-pub.asc armor
  add_apt_source /etc/apt/sources.list.d/sublime-text.sources <<EOT
Types: deb
URIs: https://download.sublimetext.com/
Suites: apt/stable/
Signed-By: /etc/apt/keyrings/sublimehq-pub.asc
EOT

  # Spotify (key per spotify.com/download/linux; the client package ships later keys itself)
  add_apt_key https://download.spotify.com/debian/pubkey_5384CE82BA52C83A.asc /etc/apt/trusted.gpg.d/spotify.gpg
  add_apt_source /etc/apt/sources.list.d/spotify.list <<EOT
deb https://repository.spotify.com stable non-free
EOT

  # Tailscale (key is already binary: noarmor)
  add_apt_key "https://pkgs.tailscale.com/stable/ubuntu/$codename.noarmor.gpg" /usr/share/keyrings/tailscale-archive-keyring.gpg armor
  add_apt_source /etc/apt/sources.list.d/tailscale.list <<EOT
deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://pkgs.tailscale.com/stable/ubuntu $codename main
EOT

  # Syncthing
  add_apt_key https://syncthing.net/release-key.gpg /etc/apt/keyrings/syncthing-archive-keyring.gpg armor
  add_apt_source /etc/apt/sources.list.d/syncthing.list <<EOT
deb [signed-by=/etc/apt/keyrings/syncthing-archive-keyring.gpg] https://apt.syncthing.net/ syncthing stable
EOT

  # Brave (backup browser; Firefox stays the default). The keyring is already binary: copied as-is.
  add_apt_key https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg /etc/apt/keyrings/brave-browser-archive-keyring.gpg armor
  add_apt_source /etc/apt/sources.list.d/brave-browser-release.list <<EOT
deb [signed-by=/etc/apt/keyrings/brave-browser-archive-keyring.gpg arch=amd64] https://brave-browser-apt-release.s3.brave.com/ stable main
EOT

  # Grok Bot (same Anysphere key the official .deb uses; the package keeps this file updated)
  add_apt_key https://downloads.cursor.com/keys/anysphere.asc /usr/share/keyrings/grok-bot.gpg
  add_apt_source /etc/apt/sources.list.d/grok-bot.sources <<EOT
Types: deb
URIs: https://downloads.cursor.com/aptrepo
Suites: grok-bot
Components: main
Signed-By: /usr/share/keyrings/grok-bot.gpg
EOT

  # Proton VPN: official repo-config package, sha256-checked (protonvpn.com/support/linux-vpn-debian-ubuntu)
  if pkg_installed protonvpn-stable-release; then
    note "Proton VPN repo package present"
  elif [ "$DRY_RUN" = 1 ]; then
    note "would download + sha256-check protonvpn-stable-release_${PROTON_REPO_VER}_all.deb and install it"
  else
    local deb; deb="$(dl_dir)/protonvpn-stable-release_${PROTON_REPO_VER}_all.deb"
    fetch "https://repo.protonvpn.com/debian/dists/stable/main/binary-all/protonvpn-stable-release_${PROTON_REPO_VER}_all.deb" "$deb"
    echo "$PROTON_REPO_SHA256  $deb" | sha256sum --check --quiet - || die "Proton VPN repo package checksum mismatch."
    apt_install_deb "$deb"
  fi

  APT_UPDATED=0
  apt_update_once
}

PROTON_REPO_VER=1.0.10
PROTON_REPO_SHA256=c8a9fffb4ebdd63db08ce7f11c9b0ac394064ae6a210feb9ab63a0f7d8d060a7
