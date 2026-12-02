#!/usr/bin/env bash
# doctor.sh – minti3 v2 health check. Read-only: changes nothing, never uses sudo.
#   ./doctor.sh [--profile desktop|laptop]
# Prints PASS / WARN / FAIL per check; exit status 1 if anything FAILs.
set -uo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT_DIR/lib/common.sh"

PROFILE=''
while [ $# -gt 0 ]; do
  case $1 in
    --profile) PROFILE=${2:-}; shift 2 ;;
    --profile=*) PROFILE=${1#--profile=}; shift ;;
    -h | --help) sed -n '2,4p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done
minti3_init_paths
[ -n "$PROFILE" ] || PROFILE=$(detect_profile)
case $PROFILE in desktop | laptop) ;; *) die "--profile must be desktop or laptop" ;; esac

NP=0 NW=0 NF=0
pass() { printf '%sPASS%s  %s\n' "$C_G" "$C_0" "$*"; NP=$((NP + 1)); }
wrn()  { printf '%sWARN%s  %s\n' "$C_Y" "$C_0" "$*"; NW=$((NW + 1)); }
fail() { printf '%sFAIL%s  %s\n' "$C_R" "$C_0" "$*"; NF=$((NF + 1)); }
have() { command -v "$1" >/dev/null 2>&1; }
# chk_cmd CMD LABEL [fail|warn]
chk_cmd() { if have "$1"; then pass "$2 ($1)"; elif [ "${3:-fail}" = warn ]; then wrn "$2 missing ($1)"; else fail "$2 missing ($1)"; fi; }
chk_exec() { if [ -x "$1" ]; then pass "$2"; else fail "$2 missing or not executable: $1"; fi; }
chk_file() { if [ -e "$SYSROOT$1" ]; then pass "$2"; else fail "$2 missing: $1"; fi; }
in_session() { [ -n "${DISPLAY:-}" ]; }

HOST=$(minti3_hostname)
HOSTCONF="$HOME/.config/i3/host-$HOST.conf"
say "minti3 doctor v$MINTI3_VERSION – profile: $PROFILE, host: $HOST"
say

say "== i3 session"
chk_cmd i3 "i3 window manager"
if have i3 && [ -f "$HOME/.config/i3/config" ]; then
  if out=$(i3 -C -c "$HOME/.config/i3/config" 2>&1) && ! grep -qi 'error' <<<"$out"; then pass "i3 config valid (i3 -C)"
  else fail "i3 -C reports problems in ~/.config/i3/config: $(head -n 3 <<<"$out" | tr '\n' ' ')"; fi
elif [ ! -f "$HOME/.config/i3/config" ]; then fail "$HOME/.config/i3/config missing"
fi
if [ -f "$HOSTCONF" ]; then
  pass "host file present: ${HOSTCONF/#$HOME/\~}"
  case $PROFILE in
    desktop) for k in solaar receiver-reset; do grep -q "$k" "$HOSTCONF" || wrn "host file has no '$k' line (an older host file was kept; compare with files/desktop/i3/host.conf)"; done ;;
    laptop) for k in brightnessctl TrackPoint XF86WakeUp; do grep -q "$k" "$HOSTCONF" || wrn "host file has no '$k' line (compare with files/laptop/i3/host.conf)"; done ;;
  esac
else
  fail "host file missing: $HOSTCONF (re-run ./install.sh --only-files)"
fi
POLKIT=/usr/lib/policykit-1-gnome/polkit-gnome-authentication-agent-1
if [ -x "$SYSROOT$POLKIT" ]; then
  if in_session && ! pgrep -f polkit-gnome-authentication-agent-1 >/dev/null 2>&1; then wrn "polkit agent installed but not running in this session"
  else pass "polkit agent (policykit-1-gnome)"; fi
else fail "polkit agent missing ($POLKIT)"; fi
if have pactl && pactl info >/dev/null 2>&1; then
  srv=$(pactl info 2>/dev/null | sed -n 's/^Server Name: //p')
  case $srv in *PipeWire*) pass "audio server: $srv" ;; *) wrn "audio server is not PipeWire: ${srv:-unknown}" ;; esac
elif have pactl; then wrn "pactl present but no audio server reachable (not in a desktop session?)"
else fail "pactl missing (pulseaudio-utils)"; fi
chk_exec "$HOME/.bin-personal/vol-control" "vol-control (volume keys)"
if [ -x "$HOME/.bin-personal/displaysetup.sh" ] && bash -n "$HOME/.bin-personal/displaysetup.sh" 2>/dev/null; then pass "displaysetup.sh"
else fail "displaysetup.sh missing or has a syntax error"; fi
chk_exec "$HOME/.bin-personal/lockscreen.sh" "lockscreen.sh"
chk_cmd polybar "polybar"
chk_exec "$HOME/.config/polybar/launch.sh" "polybar launch.sh"
cfg="$HOME/.config/polybar/$PROFILE-config.ini"
if [ -f "$cfg" ]; then pass "polybar config: ${cfg/#$HOME/\~}"; else fail "polybar config missing: $cfg"; fi
if [ -f "$HOME/.config/polybar/scripts/gmail-unread.py" ] && [ -x "$HOME/.config/polybar/scripts/venv/bin/python" ]; then pass "polybar gmail module (synced, not managed)"
else wrn "polybar gmail module not set up yet (arrives via Syncthing ~/.config/polybar/scripts; secrets are never in minti3)"; fi
if have python3 && python3 -c 'import i3ipc' 2>/dev/null && [ -f "$HOME/.bin-personal/autotiling.py" ]; then pass "autotiling (python3-i3ipc + ~/.bin-personal/autotiling.py)"
else fail "autotiling not ready (needs python3-i3ipc and ~/.bin-personal/autotiling.py)"; fi
if have fc-list; then
  _fonts="$(fc-list : family 2>/dev/null || true)"
  if grep -qi 'FiraCode Nerd Font' <<< "$_fonts"; then pass "font: FiraCode Nerd Font"; else fail "font missing: FiraCode Nerd Font"; fi
  if grep -qi 'Font Awesome 6' <<< "$_fonts"; then pass "font: Font Awesome 6"; else wrn "font missing: Font Awesome 6 (polybar icons)"; fi
else fail "fc-list missing (fontconfig)"; fi
chk_cmd rofi "rofi"; chk_cmd dunst "dunst"; chk_cmd flameshot "flameshot"; chk_cmd copyq "copyq"; chk_cmd udiskie "udiskie"
if [ -x "$SYSROOT/usr/local/bin/betterlockscreen" ] || have betterlockscreen; then pass "betterlockscreen"; else fail "betterlockscreen missing"; fi
if PATH="/usr/local/bin:$PATH" i3lock --version 2>&1 | grep -q '\.c\.'; then pass "i3lock-color"; else wrn "i3lock-color not found (plain i3lock only)"; fi
if [ -f "$HOME/github-repos/i3-logout/i3-logout.py" ]; then pass "i3-logout (\$mod+x)"; else fail "i3-logout missing: ~/github-repos/i3-logout"; fi

say; say "== Editor and apps"
chk_cmd fresh "Fresh editor"
ed=${EDITOR:-}
if [ -z "$ed" ]; then
  if grep -qs 'minti3/editor.sh' "$HOME/.profile" "$HOME/.bashrc" || grep -qsE '^export (EDITOR|VISUAL)=.*fresh' "$HOME/.bashrc-personal" "$HOME/.profile" "$HOME/.bashrc"; then
    pass "EDITOR → fresh is configured for new shells"
  else wrn "EDITOR is not set to fresh (re-run ./install.sh --only-files)"; fi
else
  case $ed in *fresh*) pass "EDITOR=$ed" ;; *) wrn "EDITOR=$ed (expected fresh)" ;; esac
fi
chk_cmd warp-terminal "Warp terminal"; chk_cmd alacritty "Alacritty (backup terminal)"
chk_cmd firefox "Firefox"; chk_cmd brave-browser "Brave browser"; chk_cmd vlc "VLC"; chk_cmd spotify "Spotify (spotify-client)"
chk_cmd rustdesk "RustDesk"; chk_cmd code "VS Code"; chk_cmd subl "Sublime Text"
chk_cmd protonvpn-app "Proton VPN" warn; chk_cmd grok-bot "Grok Bot" warn
chk_cmd restic "restic"; chk_cmd rclone "rclone"; chk_cmd timeshift "Timeshift"
for app in com.bitwarden.desktop org.telegram.desktop; do
  if have flatpak && flatpak info "$app" >/dev/null 2>&1; then pass "flatpak $app"; else fail "flatpak $app missing"; fi
done
if [ -x "$HOME/Appimages/revpdf_editor-x86_64.AppImage" ]; then pass "RevPDF AppImage"; else wrn "RevPDF AppImage missing (~/Appimages/revpdf_editor-x86_64.AppImage)"; fi

say; say "== Services"
if have syncthing; then
  if systemctl --user is-active syncthing.service >/dev/null 2>&1; then pass "Syncthing (user service active)"
  else wrn "Syncthing installed but user service not active (systemctl --user enable --now syncthing)"; fi
else fail "Syncthing missing"; fi
if have tailscale; then
  if systemctl is-active tailscaled >/dev/null 2>&1; then pass "Tailscale (tailscaled active)"; else wrn "tailscaled not active"; fi
else fail "Tailscale missing"; fi

say; say "== $PROFILE profile"
if [ "$PROFILE" = laptop ]; then
  chk_cmd brightnessctl "brightnessctl"
  if id -nG "$(id -un)" 2>/dev/null | tr ' ' '\n' | grep -qx video; then pass "user is in group video (active in this session)"
  elif getent group video 2>/dev/null | cut -d: -f4 | tr ',' '\n' | grep -qx "$(id -un)"; then wrn "added to group video, but log out/in to activate it"
  else fail "user not in group video (brightness keys will fail)"; fi
  chk_file /etc/udev/rules.d/90-thinkpad-mute-led.rules "mute LED udev rule"
  led=/sys/class/leds/platform::mute/brightness
  if [ -e "$led" ]; then if [ -w "$led" ]; then pass "mute LED writable"; else wrn "mute LED not writable yet (reboot or udevadm trigger)"; fi; fi
  chk_file /etc/NetworkManager/conf.d/99-minti3-wifi-powersave-off.conf "WiFi powersave-off config"
  if [ -f "$HOME/.xprofile" ] && grep -q 'mod4' "$HOME/.xprofile"; then pass ".xprofile Super remap"; else wrn ".xprofile Super remap missing ($HOME/.xprofile)"; fi
  chk_exec "$HOME/.bin-personal/disablewifipowermgmt.sh" "disablewifipowermgmt.sh"
  chk_cmd fprintd-enroll "fingerprint (fprintd)" warn
  chk_cmd boltctl "Thunderbolt (bolt)" warn
else
  chk_cmd solaar "Solaar"; chk_cmd calibre "Calibre"; chk_cmd shotcut "Shotcut"
  if [ -x "$SYSROOT/usr/local/bin/anki" ] || have anki; then pass "Anki"
  elif have flatpak && flatpak info net.ankiweb.Anki >/dev/null 2>&1; then pass "Anki (flatpak net.ankiweb.Anki)"
  else wrn "Anki missing (re-run ./install.sh, or install the official tarball from apps.ankiweb.net)"; fi
  chk_file /usr/local/sbin/logitech-receiver-reset "receiver-reset helper"
  chk_file /etc/sudoers.d/logitech-receiver-reset "receiver-reset sudo rule"
  chk_exec "$HOME/.bin-personal/receiver-reset.sh" "receiver-reset.sh"
  if systemctl --user is-enabled bt-auto-sbc.service >/dev/null 2>&1; then pass "bt-auto-sbc user service enabled"; else wrn "bt-auto-sbc user service not enabled"; fi
  if [ -x "$HOME/.bin-personal/switchtohdmi.sh" ]; then pass "switchtohdmi.sh present (yours, not managed)"; else wrn "switchtohdmi.sh not present yet (synced via ~/.bin-personal)"; fi
fi

say; say "== Dropped items (should be gone)"
left=()
for p in "${MINTI3_DROPPED_PKGS[@]}"; do pkg_installed "$p" && left+=("$p"); done
if [ "${#left[@]}" -eq 0 ]; then pass "no dropped packages installed"
else wrn "dropped packages still installed: ${left[*]} (remove manually if unused: sudo apt remove ${left[*]})"; fi
for d in "$HOME/github-repos/epub_to_audiobook" "$HOME/i3ipc-venv" "$HOME/autotiling"; do
  [ -e "$d" ] && wrn "leftover from v1: ${d/#$HOME/\~} (safe to delete once v2 works)"
done
[ -e "$SYSROOT/etc/apt/sources.list.d/docker.list" ] && wrn "leftover apt source: /etc/apt/sources.list.d/docker.list"

say
say "Summary: $NP pass, $NW warn, $NF fail"
[ "$NF" -eq 0 ]
