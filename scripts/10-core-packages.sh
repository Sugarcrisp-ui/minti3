# shellcheck shell=bash
# scripts/10-core-packages.sh – core i3 session and shared apps from the Mint/Ubuntu archive.
step_core_packages() {
  info "Core i3 session + shared apps (apt)"
  apt_install "${PKGS_CORE[@]}"
  apt_install "${PKGS_APPS[@]}"
}
