# shellcheck shell=bash
# shellcheck disable=SC2034
# lib/packages.sh – every apt package minti3 v2 installs, by group.
# All names verified against Linux Mint 22 (noble) apt candidates on 2026-12-02.

# Core i3 session + shared tools (Ubuntu/Mint archive)
PKGS_CORE=(
  i3 i3lock xss-lock polybar rofi dunst feh flameshot
  policykit-1-gnome udiskie playerctl xinput ibus blueman copyq thunar
  x11-xserver-utils x11-xkb-utils x11-utils libnotify-bin network-manager-gnome
  gnome-keyring numlockx xclip xdotool dbus-x11
  pulseaudio-utils
  python3-i3ipc
  fontconfig fonts-noto-core fonts-noto-color-emoji
  curl wget gpg git jq ripgrep unzip zstd bc imagemagick
)

# Shared desktop apps (Ubuntu/Mint archive)
PKGS_APPS=(
  firefox alacritty vlc qbittorrent geany meld micro audacity yt-dlp
  restic rclone rsnapshot timeshift flatpak
)

# i3-logout (Sugarcrisp-ui/i3-logout) runtime deps
PKGS_I3LOGOUT=(python3 python3-gi gir1.2-wnck-3.0 python3-psutil python3-cairo python3-distro)

# i3lock-color build deps (Raymo111/i3lock-color)
PKGS_I3LOCK_BUILD=(
  autoconf automake pkg-config make gcc libpam0g-dev
  libcairo2-dev libxcb1-dev libxcb-util0-dev libev-dev libx11-xcb-dev libxcb-xrm-dev
  libxcb-randr0-dev libxcb-xinerama0-dev libxcb-composite0-dev libxcb-image0-dev
  libjpeg-dev libxcb-xkb-dev libxkbcommon-dev libxkbcommon-x11-dev libxcb-dpms0-dev libgif-dev
)

# Proton VPN tray icon support on i3 (NOT gnome-shell-extension-appindicator, which pulls GNOME)
PKGS_PROTON_TRAY=(libayatana-appindicator3-1 gir1.2-ayatanaappindicator3-0.1)

# Third-party apt repos (added by scripts/20-apt-repos.sh)
PKGS_THIRD_PARTY=(
  warp-terminal code sublime-text spotify-client tailscale syncthing
  proton-vpn-gnome-desktop grok-bot brave-browser
)

# Flatpaks (Flathub)
FLATPAKS=(com.bitwarden.desktop org.telegram.desktop)

# Profile extras
# fonts-terminus: Terminus 16x32 console font for the desktop 4K TV TTYs
PKGS_DESKTOP=(solaar calibre shotcut libxcb-cursor0 libnss3 fonts-terminus)
PKGS_LAPTOP=(brightnessctl brightness-udev fprintd libpam-fprintd bolt iw)
