#!/usr/bin/env bash
# install.sh – minti3 v2: Linux Mint 22 + i3, near-identical desktop and laptop installs.
#
# Run as your normal user (NOT with sudo) from a Cinnamon/X11 session on a fresh Mint 22.x:
#   ./install.sh --dry-run          # show everything it would do, change nothing
#   ./install.sh                    # full install (asks once before changing anything)
# See ./install.sh --help and README.md.
set -euo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT_DIR/lib/common.sh"
# shellcheck source=lib/packages.sh
. "$ROOT_DIR/lib/packages.sh"
for _s in "$ROOT_DIR"/scripts/[0-9][0-9]-*.sh; do
  # shellcheck source=/dev/null
  . "$_s"
done
unset _s

usage() {
  cat <<'USAGE'
Usage: ./install.sh [options]

  --profile desktop|laptop  Force a profile. Default: auto-detect from hardware
                            (battery or DMI chassis type; never the hostname).
  --dry-run                 Print every action; change nothing (no sudo prompt).
  --yes, -y                 Do not ask for confirmation.
  --only-files              Only deploy the config pack under $HOME (no apt, no sudo).
  --skip-packages           Everything except package/app/font downloads
                            (config pack + system config files, groups, services).
  --help, -h                This help.

Logs:      ~/log-files/minti3/install-<date>.log
State:     ~/.local/share/minti3/  (manifest.tsv + dated backups, used by uninstall.sh)
Check:     ./doctor.sh            Undo files: ./uninstall.sh
USAGE
}

PROFILE=''
ONLY_FILES=0
SKIP_PACKAGES=0
while [ $# -gt 0 ]; do
  case $1 in
    --profile) [ $# -ge 2 ] || die "--profile needs desktop or laptop"; PROFILE=$2; shift 2 ;;
    --profile=*) PROFILE=${1#--profile=}; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --yes | -y) ASSUME_YES=1; shift ;;
    --only-files) ONLY_FILES=1; SKIP_PACKAGES=1; shift ;;
    --skip-packages) SKIP_PACKAGES=1; shift ;;
    --help | -h) usage; exit 0 ;;
    *) usage >&2; die "Unknown option: $1" ;;
  esac
done

minti3_init_paths
case ${PROFILE:-auto} in
  auto) PROFILE=$(detect_profile); PROFILE_SRC="auto-detected" ;;
  desktop | laptop) PROFILE_SRC="forced" ;;
  *) die "--profile must be desktop or laptop (got '$PROFILE')" ;;
esac

# Log everything (not in dry-run, which writes nothing)
if [ "$DRY_RUN" != 1 ]; then
  LOG_DIR="$HOME/log-files/minti3"
  mkdir -p -- "$LOG_DIR"
  LOG_FILE="$LOG_DIR/install-$RUN_ID.log"
  exec > >(tee -a "$LOG_FILE") 2>&1
fi

SUDO_KEEPALIVE_PID=''
cleanup() {
  [ -z "$SUDO_KEEPALIVE_PID" ] || kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
  [ -z "${DL_DIR:-}" ] || rm -rf -- "$DL_DIR"
  return 0
}
trap cleanup EXIT

say "minti3 v$MINTI3_VERSION – profile: $PROFILE ($PROFILE_SRC), host: $(minti3_hostname)$([ "$DRY_RUN" = 1 ] && echo ', DRY RUN')"
info "Preflight"
preflight_not_root
preflight_tools
[ "$DRY_RUN" = 1 ] || minti3_lock
if [ "$ONLY_FILES" = 1 ]; then
  ok "--only-files: no apt, no sudo"
else
  preflight_os
  preflight_disk
  [ "$SKIP_PACKAGES" = 1 ] || [ "$DRY_RUN" = 1 ] || preflight_network
fi

say
say "Plan:"
if [ "$ONLY_FILES" = 1 ]; then
  note "1. Config pack for '$PROFILE' under $HOME (managed files backed up first)"
else
  [ "$SKIP_PACKAGES" = 1 ] || note "1. apt: core i3 session + shared apps; vendor repos (Warp, VS Code, Sublime, Spotify, Brave, Tailscale, Syncthing, Proton VPN, Grok Bot)"
  [ "$SKIP_PACKAGES" = 1 ] || note "2. Fresh + RustDesk (.deb), Bitwarden + Telegram (Flatpak), i3lock-color, betterlockscreen, i3-logout, fonts"
  note "3. Config pack for '$PROFILE' under $HOME (managed files backed up first, seeds only if absent)"
  note "4. '$PROFILE' system bits ($([ "$PROFILE" = laptop ] && echo 'video group, mute-LED udev rule, WiFi powersave off' || echo 'receiver-reset sudo rule, bt-auto-sbc service, 4K TV readability: Xorg 1080p, TTY font, GRUB'))"
  note "5. LightDM GTK greeter drop-in (Mint LightDM kept), Syncthing user service, Tailscale daemon"
  note "Display manager stays Mint LightDM. Existing SDDM scale/hidpi drop-ins are left alone."
fi
if [ "$DRY_RUN" != 1 ] && [ "$ASSUME_YES" != 1 ]; then
  [ -t 0 ] || die "Not interactive; re-run with --yes to confirm."
  printf 'Continue? [y/N] '
  read -r reply
  case $reply in y | Y | yes | YES) ;; *) die "Cancelled; nothing changed." ;; esac
fi

manifest_add RUN "$RUN_ID" "$MINTI3_VERSION" "$PROFILE"

if [ "$ONLY_FILES" != 1 ]; then
  preflight_sudo
  # Keep the sudo timestamp fresh during long apt/build steps (unattended bare-metal run)
  if [ "$DRY_RUN" != 1 ]; then
    # fd 9 (run lock) and the log pipe are closed so this helper never outlives the run's lock/log
    ( exec 9>&- >/dev/null 2>&1; while kill -0 "$$" 2>/dev/null; do sudo -n true; sleep 50; done ) &
    SUDO_KEEPALIVE_PID=$!
  fi
  if [ "$SKIP_PACKAGES" != 1 ]; then
    step_core_packages
    step_apt_repos
    step_third_party_apps
    step_source_builds
    step_fonts
  fi
fi

step_user_files "$PROFILE"

if [ "$ONLY_FILES" != 1 ]; then
  case $PROFILE in
    desktop) step_profile_desktop ;;
    laptop) step_profile_laptop ;;
  esac
  step_services
fi

say
if [ "$DRY_RUN" = 1 ]; then
  ok "Dry run complete – nothing was changed."
else
  ok "minti3 v$MINTI3_VERSION install complete ($PROFILE). Log: $LOG_FILE"
  [ -z "$BACKUP_DIR" ] || note "Backups of replaced files: $BACKUP_DIR"
  note "Next steps:"
  note "  1. Review the doctor summary below (re-run any time: ./doctor.sh)."
  note "  2. Restore your personal data from the backup drives: ./restore-data.sh (preview), then ./restore-data.sh --apply"
  note "  3. Log out and pick the i3 session (see README 'After install')."
fi
if [ "${#WARNINGS[@]}" -gt 0 ]; then
  say; warn_count=${#WARNINGS[@]}; say "$warn_count warning(s):"
  for w in "${WARNINGS[@]}"; do note "- $w"; done
fi

# Real runs end with the verification summary (never fails the install itself).
if [ "$DRY_RUN" != 1 ]; then
  say; info "Verifying the install (doctor.sh)"
  "$ROOT_DIR/doctor.sh" --profile "$PROFILE" || true   # read-only; its exit code never fails the install
fi
