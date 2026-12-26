#!/usr/bin/env bash
# tests/sandbox-test.sh – minti3 v2 installer tests in a throw-away sandbox.
# Fake HOME, fake system root (MINTI3_SYSROOT), stubbed apt/sudo/curl/git/systemctl…
# Never touches the real system. Run:  tests/sandbox-test.sh
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/minti3-test.XXXXXX")
trap 'rm -rf -- "$SANDBOX"' EXIT
PASS=0 FAIL=0
t_ok()   { PASS=$((PASS + 1)); printf 'ok    %s\n' "$*"; }
t_fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$*"; }
check()  { local d=$1; shift; if "$@"; then t_ok "$d"; else t_fail "$d"; fi; }
has()    { grep -qF -- "$2" "$1"; }

# new_env NAME PROFILE-HW  -> sets HOME, STUB_STATE, MINTI3_* for a fresh sandbox
new_env() {
  local name=$1 hw=$2
  export HOME="$SANDBOX/$name/home" STUB_STATE="$SANDBOX/$name/state"
  export MINTI3_SYSROOT="$SANDBOX/$name/sysroot" MINTI3_DMI_DIR="$SANDBOX/$name/dmi" MINTI3_POWER_DIR="$SANDBOX/$name/power"
  export MINTI3_MEDIA_DIR="$SANDBOX/$name/media" MINTI3_FSTAB="$SANDBOX/$name/fstab"
  export MINTI3_OS_RELEASE="$SANDBOX/os-release" MINTI3_MIN_FREE_MB=1 NO_COLOR=1 TMPDIR="$SANDBOX/tmp"
  mkdir -p "$HOME" "$STUB_STATE" "$MINTI3_SYSROOT" "$MINTI3_DMI_DIR" "$MINTI3_POWER_DIR" "$TMPDIR"
  : >"$STUB_STATE/calls.log"
  if [ "$hw" = laptop ]; then
    echo 10 >"$MINTI3_DMI_DIR/chassis_type"; mkdir -p "$MINTI3_POWER_DIR/BAT0"
    export MINTI3_HOSTNAME=thinkpad-t14
  else
    echo 3 >"$MINTI3_DMI_DIR/chassis_type"
    export MINTI3_HOSTNAME=brett-MS-7D82
  fi
}
printf 'ID=linuxmint\nVERSION_ID="22.2"\nUBUNTU_CODENAME=noble\n' >"$SANDBOX/os-release"
export PATH="$REPO/tests/stubs:$PATH"
OUT="$SANDBOX/out.txt"

echo "== syntax"
for f in "$REPO"/install.sh "$REPO"/doctor.sh "$REPO"/uninstall.sh "$REPO"/restore-data.sh "$REPO"/lib/*.sh "$REPO"/scripts/*.sh; do
  check "bash -n ${f#"$REPO"/}" bash -n "$f"
done

echo "== profile auto-detection (hardware, never hostname)"
new_env detect laptop
check "battery => laptop" bash -c ". '$REPO/lib/common.sh'; minti3_init_paths; [ \"\$(detect_profile)\" = laptop ]"
new_env detect2 desktop
check "chassis 3, no battery => desktop" bash -c ". '$REPO/lib/common.sh'; minti3_init_paths; [ \"\$(detect_profile)\" = desktop ]"
export MINTI3_HOSTNAME=thinkpad-t14
check "desktop hardware with laptop hostname => still desktop" bash -c ". '$REPO/lib/common.sh'; minti3_init_paths; [ \"\$(detect_profile)\" = desktop ]"

for prof in desktop laptop; do
  echo "== dry-run ($prof)"
  new_env "dry-$prof" "$prof"
  "$REPO/install.sh" --dry-run --profile "$prof" >"$OUT" 2>&1; rc=$?
  check "dry-run $prof exits 0" [ "$rc" -eq 0 ]
  check "dry-run $prof reports completion" has "$OUT" "Dry run complete"
  check "dry-run $prof does NOT run doctor.sh" bash -c "! grep -q 'Summary:' '$OUT' && ! grep -q 'Verifying the install' '$OUT'"
  check "dry-run $prof leaves HOME empty" [ -z "$(ls -A "$HOME")" ]
  check "dry-run $prof writes no system files" [ -z "$(ls -A "$MINTI3_SYSROOT")" ]
  check "dry-run $prof never calls sudo" bash -c "! grep -q '^sudo' '$STUB_STATE/calls.log'"
  check "dry-run $prof plans the host file" has "$OUT" "host-$MINTI3_HOSTNAME.conf"
  check "dry-run $prof plans Warp/VS Code/Spotify repos" bash -c "grep -q warpdotdev '$OUT' && grep -q vscode.sources '$OUT' && grep -q spotify.list '$OUT'"
  check "dry-run $prof plans Fresh + RustDesk" bash -c "grep -q sinelaw/fresh '$OUT' && grep -q rustdesk/rustdesk '$OUT'"
  check "dry-run $prof plans the Brave repo (keyring + source + package)" bash -c "grep -q 'brave-browser-archive-keyring.gpg' '$OUT' && grep -q 'brave-browser-release.list' '$OUT' && grep -q 'brave-browser' '$OUT'"
  check "dry-run $prof keeps Firefox in the plan" bash -c "grep -q firefox '$OUT' || grep -q 'shared apps' '$OUT'"
  check "dry-run $prof never touches switchtohdmi.sh" bash -c "! grep -q 'switchtohdmi.sh' '$OUT'"
  check "dry-run $prof plans LightDM greeter drop-in 99_minti3.conf" has "$OUT" "99_minti3.conf"
  check "dry-run $prof plans python3-i3ipc" has "$OUT" "python3-i3ipc"
  if [ "$prof" = laptop ]; then
    check "dry-run laptop: video group + mute LED + wifi conf" bash -c "(grep -q 'usermod -aG video' '$OUT' || grep -q 'already in group video' '$OUT') && grep -q 90-thinkpad-mute-led.rules '$OUT' && grep -q 99-minti3-wifi-powersave-off.conf '$OUT'"
    check "dry-run laptop: .xprofile planned" has "$OUT" "$HOME/.xprofile"
    check "dry-run laptop: no desktop-only bits" bash -c "! grep -qE 'solaar|logitech-receiver-reset|bt-auto-sbc' '$OUT'"
    check "dry-run laptop: no 4K TV readability files" bash -c "! grep -qE '10-hdmi-1080p|console-setup|GRUB_GFXMODE|HDMI-A-1' '$OUT'"
  else
    check "dry-run desktop: solaar/calibre + receiver-reset + bt-auto-sbc" bash -c "grep -q solaar '$OUT' && grep -q logitech-receiver-reset '$OUT' && grep -q bt-auto-sbc '$OUT'"
    check "dry-run desktop: no laptop-only bits" bash -c "! grep -qE 'brightnessctl|usermod|xprofile|mute-led' '$OUT'"
    check "dry-run desktop: plans Xorg 1080p + Terminus TTY + GRUB 720p/HDMI-A-1" bash -c "grep -q 10-hdmi-1080p.conf '$OUT' && grep -q 'FONTFACE=\"Terminus\"' '$OUT' && grep -q 'FONTSIZE=\"16x32\"' '$OUT' && grep -q 'GRUB_GFXMODE=1280x720' '$OUT' && grep -q 'video=HDMI-A-1:1920x1080@60' '$OUT'"
    check "dry-run desktop: plans setupcon and update-grub" bash -c "grep -q 'setupcon -f --save-only' '$OUT' && grep -q 'update-grub' '$OUT'"
    check "dry-run desktop: plans fonts-terminus" has "$OUT" "fonts-terminus"
  fi
done

echo "== --only-files desktop (managed vs seed, backups, manifest)"
new_env files-desktop desktop
mkdir -p "$HOME/.config/i3"; echo "OLD i3 CONFIG" >"$HOME/.config/i3/config"
printf 'ORIGINAL BASHRC\n' >"$HOME/.bashrc"
mkdir -p "$HOME/dotfiles"; printf 'DOTFILES PROFILE\n' >"$HOME/dotfiles/.profile"; ln -s dotfiles/.profile "$HOME/.profile"
"$REPO/install.sh" --only-files --yes --profile desktop >"$OUT" 2>&1; rc=$?
M="$HOME/.local/share/minti3/manifest.tsv"
check "only-files desktop exits 0" [ "$rc" -eq 0 ]
check "i3 config replaced by the pack" cmp -s "$HOME/.config/i3/config" "$REPO/files/shared/config/i3/config"
bk=$(find "$HOME/.local/share/minti3/backups" -path '*/.config/i3/config' 2>/dev/null | head -n1)
check "old i3 config backed up" bash -c "[ -n '$bk' ] && grep -qx 'OLD i3 CONFIG' '$bk'"
check "manifest records FILE_REPLACED" bash -c "grep -q \$'^FILE_REPLACED\t$HOME/.config/i3/config' '$M'"
check "host-brett-MS-7D82.conf seeded from desktop template" cmp -s "$HOME/.config/i3/host-brett-MS-7D82.conf" "$REPO/files/desktop/i3/host.conf"
check "no laptop host file on desktop" [ ! -e "$HOME/.config/i3/host-thinkpad-t14.conf" ]
check "vol-control + displaysetup executable" bash -c "[ -x '$HOME/.bin-personal/vol-control' ] && [ -x '$HOME/.bin-personal/displaysetup.sh' ]"
check "desktop scripts deployed (receiver-reset, bt-auto-sbc)" bash -c "[ -x '$HOME/.bin-personal/receiver-reset.sh' ] && [ -f '$HOME/.config/systemd/user/bt-auto-sbc.service' ]"
check "laptop-only files absent on desktop" bash -c "[ ! -e '$HOME/.xprofile' ] && [ ! -e '$HOME/.bin-personal/disablewifipowermgmt.sh' ]"
check "EDITOR hook added to regular ~/.bashrc" grep -q 'minti3/editor.sh' "$HOME/.bashrc"
check "symlinked ~/.profile (dotfiles) NOT edited" bash -c "[ -L '$HOME/.profile' ] && ! grep -q minti3 '$HOME/dotfiles/.profile'"
check "switchtohdmi.sh never created" [ ! -e "$HOME/.bin-personal/switchtohdmi.sh" ]
check "only-files never calls sudo/apt" bash -c "! grep -qE '^(sudo|apt-get)' '$STUB_STATE/calls.log'"
check "only-files writes no LightDM/Xorg/GRUB system files" bash -c "[ ! -e '$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf' ] && [ ! -e '$MINTI3_SYSROOT/etc/X11/xorg.conf.d/10-hdmi-1080p.conf' ]"
echo "# my desktop tweak" >>"$HOME/.config/i3/host-brett-MS-7D82.conf"
nb=$(find "$HOME/.local/share/minti3/backups" -type f | wc -l)
"$REPO/install.sh" --only-files --yes --profile desktop >"$OUT" 2>&1
check "re-run: seed host file kept with my tweak" grep -q 'my desktop tweak' "$HOME/.config/i3/host-brett-MS-7D82.conf"
check "re-run: unchanged managed files make no new backups" [ "$(find "$HOME/.local/share/minti3/backups" -type f | wc -l)" -eq "$nb" ]
check "re-run: EDITOR hook not duplicated" [ "$(grep -c 'minti3/editor.sh' "$HOME/.bashrc")" -eq 1 ]

echo "== polybar gmail guard (fresh install has no venv/script yet)"
# prints the exec-if / exec lines of [module/gmail] in a polybar config
gmail_key() { awk -v k="$2" '/^\[module\/gmail\]/{m=1;next} /^\[/{m=0} m && $0 ~ "^"k" *="{sub("^"k" *= *",""); print; exit}' "$1"; }
gmail_exec_if_first() { awk '/^\[module\/gmail\]/{m=1;next} /^\[/{m=0} m&&/^exec-if *=/{i=NR} m&&/^exec *=/{e=NR} END{exit !(i&&e&&i<e)}' "$1"; }
for cfg in desktop laptop; do
  pf="$HOME/.config/polybar/$cfg-config.ini"
  guard=$(gmail_key "$pf" exec-if)
  check "$cfg-config.ini: gmail module has an exec-if guard" [ -n "$guard" ]
  check "$cfg-config.ini: exec-if is set before exec" gmail_exec_if_first "$pf"
  check "$cfg-config.ini: guard tests the venv python and the script" bash -c "[[ '$guard' == *scripts/venv/bin/python* && '$guard' == *scripts/gmail-unread.py* ]]"
  out=$(sh -c "$guard" 2>&1); rc=$?
  check "$cfg gmail guard: silent + false with no venv/script (module hidden)" bash -c "[ $rc -ne 0 ] && [ -z '$out' ]"
  mkdir -p "$HOME/.config/polybar/scripts/venv/bin"
  printf '#!/bin/sh\n' >"$HOME/.config/polybar/scripts/venv/bin/python"; chmod 755 "$HOME/.config/polybar/scripts/venv/bin/python"
  sh -c "$guard"; rc=$?
  check "$cfg gmail guard: still hidden when only the venv exists" [ "$rc" -ne 0 ]
  : >"$HOME/.config/polybar/scripts/gmail-unread.py"
  sh -c "$guard"; rc=$?
  check "$cfg gmail guard: module shows once venv + script arrive" [ "$rc" -eq 0 ]
  rm -rf "$HOME/.config/polybar/scripts/venv" "$HOME/.config/polybar/scripts/gmail-unread.py"
done

echo "== doctor (desktop, sandbox)"
STUB_FONTS=1 "$REPO/doctor.sh" --profile desktop >"$OUT" 2>&1
check "doctor desktop prints a summary" has "$OUT" "Summary:"
check "doctor desktop: i3 config valid" has "$OUT" "PASS  i3 config valid"
check "doctor desktop: host file present" has "$OUT" "PASS  host file present"
check "doctor desktop: vol-control" has "$OUT" "PASS  vol-control"
check "doctor desktop: autotiling script checked" has "$OUT" "autotiling"
check "doctor desktop: desktop section (Solaar)" has "$OUT" "Solaar"
check "doctor desktop: Brave is checked (chk_cmd brave-browser)" has "$OUT" "Brave browser"
check "doctor desktop: Anki recognised via flatpak net.ankiweb.Anki" has "$OUT" "PASS  Anki (flatpak net.ankiweb.Anki)"
check "doctor desktop: LightDM greeter section present" has "$OUT" "LightDM greeter"
check "doctor desktop: systemd user timers section present" has "$OUT" "systemd user timers"
check "doctor desktop: python3-i3ipc package is checked" has "$OUT" "python3-i3ipc"
mkdir -p "$MINTI3_SYSROOT/usr/local/bin"; printf '#!/bin/sh\n' >"$MINTI3_SYSROOT/usr/local/bin/anki"; chmod 755 "$MINTI3_SYSROOT/usr/local/bin/anki"
STUB_FONTS=1 "$REPO/doctor.sh" --profile desktop >"$OUT.anki" 2>&1
check "doctor desktop: Anki recognised via /usr/local/bin/anki" has "$OUT.anki" "PASS  Anki"
rm -f "$MINTI3_SYSROOT/usr/local/bin/anki"
check "doctor does not flag Brave's apt source as a leftover" bash -c "! grep -q 'leftover apt source: /etc/apt/sources.list.d/brave' '$OUT'"
check "doctor desktop: no laptop checks" bash -c "! grep -q brightnessctl '$OUT'"
check "doctor never writes (no new files)" bash -c "[ -z \"\$(find '$HOME' -newer '$OUT' -type f 2>/dev/null)\" ]"

echo "== uninstall round-trip (desktop)"
"$REPO/uninstall.sh" --dry-run >"$OUT" 2>&1
check "uninstall --dry-run changes nothing" grep -q 'minti3/editor.sh' "$HOME/.bashrc"
"$REPO/uninstall.sh" --yes >"$OUT" 2>&1; rc=$?
check "uninstall exits 0" [ "$rc" -eq 0 ]
check "i3 config restored to the original" grep -qx 'OLD i3 CONFIG' "$HOME/.config/i3/config"
check ".bashrc restored byte-for-byte" bash -c "[ \"\$(cat '$HOME/.bashrc')\" = 'ORIGINAL BASHRC' ]"
check "edited seed host file kept (my tweak)" grep -q 'my desktop tweak' "$HOME/.config/i3/host-brett-MS-7D82.conf"
check "unchanged created file removed (vol-control)" [ ! -e "$HOME/.bin-personal/vol-control" ]
check "manifest archived" bash -c "ls '$HOME/.local/share/minti3/' | grep -q 'manifest.tsv.undone-'"
check "dotfiles untouched" bash -c "[ \"\$(cat '$HOME/dotfiles/.profile')\" = 'DOTFILES PROFILE' ]"

echo "== --only-files laptop (host file, .xprofile seed, wifi script)"
new_env files-laptop laptop
printf 'MY OWN XPROFILE\n' >"$HOME/.xprofile"
"$REPO/install.sh" --only-files --yes --profile laptop >"$OUT" 2>&1; rc=$?
check "only-files laptop exits 0" [ "$rc" -eq 0 ]
check "host-thinkpad-t14.conf seeded from laptop template" cmp -s "$HOME/.config/i3/host-thinkpad-t14.conf" "$REPO/files/laptop/i3/host.conf"
check "laptop host file has brightnessctl --min-value=1" grep -q 'brightnessctl --min-value=1' "$HOME/.config/i3/host-thinkpad-t14.conf"
check "existing ~/.xprofile kept (seed)" grep -qx 'MY OWN XPROFILE' "$HOME/.xprofile"
check "disablewifipowermgmt.sh deployed + executable" [ -x "$HOME/.bin-personal/disablewifipowermgmt.sh" ]
check "desktop-only files absent on laptop" bash -c "[ ! -e '$HOME/.bin-personal/receiver-reset.sh' ] && [ ! -e '$HOME/.config/systemd/user/bt-auto-sbc.service' ]"
check "new ~/.bashrc created with EDITOR hook" grep -q 'minti3/editor.sh' "$HOME/.bashrc"
rm -f "$HOME/.xprofile"
"$REPO/install.sh" --only-files --yes --profile laptop >"$OUT" 2>&1
check "missing ~/.xprofile seeded on re-run" cmp -s "$HOME/.xprofile" "$REPO/files/laptop/home/xprofile"

echo "== doctor (laptop, sandbox)"
"$REPO/doctor.sh" --profile laptop >"$OUT" 2>&1
check "doctor laptop prints a summary" has "$OUT" "Summary:"
check "doctor laptop: brightnessctl/video/udev checks present" bash -c "grep -q brightnessctl '$OUT' && grep -q 'group video' '$OUT' && grep -q 'mute LED udev rule' '$OUT'"
check "doctor laptop: .xprofile PASS" has "$OUT" "PASS  .xprofile Super remap"
check "doctor laptop: no desktop checks" bash -c "! grep -q Solaar '$OUT'"

echo "== uninstall round-trip (laptop)"
"$REPO/uninstall.sh" --yes >"$OUT" 2>&1; rc=$?
check "uninstall laptop exits 0" [ "$rc" -eq 0 ]
check "created ~/.bashrc removed (it was empty apart from our line)" [ ! -e "$HOME/.bashrc" ]
check "seeded .xprofile removed (unchanged)" [ ! -e "$HOME/.xprofile" ]
check "laptop host file removed" [ ! -e "$HOME/.config/i3/host-thinkpad-t14.conf" ]
check "no stray minti3 temp files" bash -c "[ -z \"\$(find '$HOME' -name '*.minti3-tmp.*')\" ]"

echo "== --skip-packages laptop (system files into sandbox sysroot)"
new_env sys-laptop laptop
"$REPO/install.sh" --skip-packages --yes --profile laptop >"$OUT" 2>&1; rc=$?
check "skip-packages laptop exits 0" [ "$rc" -eq 0 ]
check "laptop LightDM greeter drop-in written" grep -q 'Noto Sans 11' "$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf"
check "laptop does not write desktop TV Xorg file" [ ! -e "$MINTI3_SYSROOT/etc/X11/xorg.conf.d/10-hdmi-1080p.conf" ]
check "udev rule written" grep -q 'platform::mute' "$MINTI3_SYSROOT/etc/udev/rules.d/90-thinkpad-mute-led.rules"
check "NM wifi powersave=2 written" grep -q 'wifi.powersave = 2' "$MINTI3_SYSROOT/etc/NetworkManager/conf.d/99-minti3-wifi-powersave-off.conf"
check "real install ends by running doctor.sh (summary printed)" bash -c "grep -q 'Verifying the install' '$OUT' && grep -q 'Summary:' '$OUT'"
check "install closing checklist reminds about ./restore-data.sh" bash -c "grep -q 'Next steps' '$OUT' && grep -q './restore-data.sh' '$OUT'"
check "usermod -aG video called via sudo (or user already in video)" bash -c "grep -q 'sudo usermod -aG video' '$STUB_STATE/calls.log' || grep -q 'already in group video' '$OUT'"
check "no apt-get install with --skip-packages" bash -c "! grep -q '^apt-get' '$STUB_STATE/calls.log'"
"$REPO/uninstall.sh" --yes --system >"$OUT" 2>&1
check "uninstall --system removes the udev rule" [ ! -e "$MINTI3_SYSROOT/etc/udev/rules.d/90-thinkpad-mute-led.rules" ]
check "uninstall reports the group it will not undo" bash -c "grep -q 'video:' '$OUT' || id -nG | tr ' ' '\n' | grep -qx video"

echo "== --skip-packages desktop (sudoers rule validated)"
new_env sys-desktop desktop
seed_desktop_sysroot() {
  mkdir -p "$MINTI3_SYSROOT/etc/default" "$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d" "$MINTI3_SYSROOT/etc/sddm.conf.d"
  printf 'GRUB_DEFAULT=0\nGRUB_CMDLINE_LINUX_DEFAULT="quiet splash"\nGRUB_CMDLINE_LINUX=""\n' >"$MINTI3_SYSROOT/etc/default/grub"
  printf 'ACTIVE_CONSOLES="/dev/tty[1-6]"\nFONTFACE="Fixed"\nFONTSIZE="8x16"\n' >"$MINTI3_SYSROOT/etc/default/console-setup"
  printf '[greeter]\nfont-name = Ubuntu 11\nxft-dpi = 96\n' >"$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99_linuxmint.conf"
  printf '[greeter]\nfont-name = Noto Sans 11\n' >"$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99-minti3.conf"
  printf '[General]\nGreeterEnvironment=QT_SCALE_FACTOR=1\n' >"$MINTI3_SYSROOT/etc/sddm.conf.d/10-scale.conf"
  printf '[X11]\nServerArguments=-dpi 120\n' >"$MINTI3_SYSROOT/etc/sddm.conf.d/10-hidpi.conf"
}
seed_desktop_sysroot
"$REPO/install.sh" --skip-packages --yes --profile desktop >"$OUT" 2>&1; rc=$?
check "skip-packages desktop exits 0" [ "$rc" -eq 0 ]
check "sudoers rule for this user, one command only" grep -qx "$(id -un) ALL=(root) NOPASSWD: /usr/local/sbin/logitech-receiver-reset" "$MINTI3_SYSROOT/etc/sudoers.d/logitech-receiver-reset"
check "sudoers rule mode 440" [ "$(stat -c %a "$MINTI3_SYSROOT/etc/sudoers.d/logitech-receiver-reset")" = 440 ]
check "visudo -c was run" grep -q '^visudo -cqf' "$STUB_STATE/calls.log"
check "receiver-reset helper installed" [ -x "$MINTI3_SYSROOT/usr/local/sbin/logitech-receiver-reset" ]
check "bt-auto-sbc user unit enabled" grep -q 'systemctl --user enable --now bt-auto-sbc.service' "$STUB_STATE/calls.log"
check "Xorg HDMI-1 1080p drop-in written" bash -c "grep -q 'Identifier \"HDMI-1\"' '$MINTI3_SYSROOT/etc/X11/xorg.conf.d/10-hdmi-1080p.conf' && grep -q 'PreferredMode\" \"1920x1080\"' '$MINTI3_SYSROOT/etc/X11/xorg.conf.d/10-hdmi-1080p.conf'"
check "console-setup Terminus 16x32" bash -c "grep -qx 'FONTFACE=\"Terminus\"' '$MINTI3_SYSROOT/etc/default/console-setup' && grep -qx 'FONTSIZE=\"16x32\"' '$MINTI3_SYSROOT/etc/default/console-setup'"
check "GRUB_GFXMODE=1280x720" grep -qx 'GRUB_GFXMODE=1280x720' "$MINTI3_SYSROOT/etc/default/grub"
check "GRUB cmdline has video=HDMI-A-1:1920x1080@60" grep -q 'video=HDMI-A-1:1920x1080@60' "$MINTI3_SYSROOT/etc/default/grub"
check "GRUB cmdline kept quiet splash" grep -q 'quiet splash' "$MINTI3_SYSROOT/etc/default/grub"
check "LightDM greeter drop-in is 99_minti3.conf" grep -q 'xft-dpi = 120' "$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf"
check "stale 99-minti3.conf removed" [ ! -e "$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99-minti3.conf" ]
check "99_minti3.conf sorts after 99_linuxmint.conf" [ "$(printf '%s\n' 99_linuxmint.conf 99_minti3.conf | LC_ALL=C sort | tail -n1)" = 99_minti3.conf ]
check "Mint 99_linuxmint.conf left in place" grep -q 'Ubuntu 11' "$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99_linuxmint.conf"
check "existing SDDM 10-scale.conf left alone" grep -q QT_SCALE_FACTOR "$MINTI3_SYSROOT/etc/sddm.conf.d/10-scale.conf"
check "existing SDDM 10-hidpi.conf left alone" grep -q 'dpi 120' "$MINTI3_SYSROOT/etc/sddm.conf.d/10-hidpi.conf"
check "sandbox skipped live update-grub/setupcon" bash -c "grep -q 'sandbox: skipped update-grub' '$OUT' && grep -q 'sandbox: skipped setupcon' '$OUT'"
check "doctor after desktop skip-packages sees TV + greeter files" bash -c "grep -q 'PASS  Xorg HDMI-1 PreferredMode 1920x1080' '$OUT' && grep -q 'PASS  TTY console font Terminus 16x32' '$OUT' && grep -q 'PASS  GRUB_GFXMODE=1280x720' '$OUT' && grep -q 'PASS  LightDM greeter drop-in: 99_minti3.conf' '$OUT'"
nb=$(find "$HOME/.local/share/minti3/backups" -type f | wc -l)
"$REPO/install.sh" --skip-packages --yes --profile desktop >"$OUT" 2>&1
check "desktop TV/greeter re-run is idempotent (no new backups)" [ "$(find "$HOME/.local/share/minti3/backups" -type f | wc -l)" -eq "$nb" ]
check "re-run did not duplicate the GRUB video token" [ "$(grep -o 'video=HDMI-A-1:1920x1080@60' "$MINTI3_SYSROOT/etc/default/grub" | wc -l)" -eq 1 ]
"$REPO/uninstall.sh" --yes --system >"$OUT" 2>&1
check "uninstall --system removes Xorg 1080p drop-in" [ ! -e "$MINTI3_SYSROOT/etc/X11/xorg.conf.d/10-hdmi-1080p.conf" ]
check "uninstall --system removes 99_minti3.conf" [ ! -e "$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf" ]
check "uninstall --system restores stale 99-minti3.conf from backup" [ -f "$MINTI3_SYSROOT/etc/lightdm/lightdm-gtk-greeter.conf.d/99-minti3.conf" ]
check "uninstall --system restores original grub cmdline" grep -qx 'GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"' "$MINTI3_SYSROOT/etc/default/grub"
check "uninstall --system restores original console-setup font" grep -qx 'FONTFACE="Fixed"' "$MINTI3_SYSROOT/etc/default/console-setup"
check "uninstall --system leaves SDDM drop-ins alone" bash -c "[ -f '$MINTI3_SYSROOT/etc/sddm.conf.d/10-scale.conf' ] && [ -f '$MINTI3_SYSROOT/etc/sddm.conf.d/10-hidpi.conf' ]"

echo "== Anki installer step (tag 26.09.5 unpacks to anki-26.9.5-linux-x86_64.tar/)"
new_env anki desktop
FAKE="$SANDBOX/fake-anki"; mkdir -p "$FAKE/anki-26.9.5-linux-x86_64.tar"
cat >"$FAKE/anki-26.9.5-linux-x86_64.tar/install.sh" <<'EOS'
#!/bin/bash
[ "$(dirname "$(realpath "$0")")" = "$(realpath "$PWD")" ] || { echo "run from the folder"; exit 1; }
mkdir -p "$MINTI3_SYSROOT/usr/local/bin"; printf '#!/bin/sh\n' >"$MINTI3_SYSROOT/usr/local/bin/anki"; chmod 755 "$MINTI3_SYSROOT/usr/local/bin/anki"
EOS
chmod 755 "$FAKE/anki-26.9.5-linux-x86_64.tar/install.sh"
( cd "$FAKE" && tar --zstd -cf "$SANDBOX/anki-ok.tar.zst" anki-26.9.5-linux-x86_64.tar ) 2>/dev/null
mkdir -p "$FAKE/empty/some-dir"; echo x >"$FAKE/empty/some-dir/README"
( cd "$FAKE/empty" && tar --zstd -cf "$SANDBOX/anki-bad.tar.zst" some-dir ) 2>/dev/null
run_anki() { # run_anki TARBALL [DRY]
  FAKE_TARBALL=$1 DRY=${2:-0} bash -c '
    . "$0/lib/common.sh"; . "$0/lib/packages.sh"; . "$0/scripts/70-profile-desktop.sh"; minti3_init_paths
    [ "$DRY" != 1 ] || DRY_RUN=1
    github_latest_tag() { printf 26.09.5; }
    fetch() { cp -- "$FAKE_TARBALL" "$2"; }
    step_anki' "$REPO"
}
if command -v zstd >/dev/null 2>&1; then
  run_anki "$SANDBOX/anki-ok.tar.zst" 1 >"$OUT" 2>&1
  check "Anki dry-run: announces the tarball install, installs nothing" bash -c "grep -q 'would download anki' '$OUT' && [ ! -e '$MINTI3_SYSROOT/usr/local/bin/anki' ]"
  run_anki "$SANDBOX/anki-ok.tar.zst" >"$OUT" 2>&1; rc=$?
  check "Anki install finds install.sh despite the odd folder name" bash -c "[ $rc -eq 0 ] && [ -x '$MINTI3_SYSROOT/usr/local/bin/anki' ] && ! grep -qi 'warn\|failed' '$OUT'"
  check "Anki install.sh was run through sudo" grep -q '^sudo ./install.sh' "$STUB_STATE/calls.log"
  : >"$STUB_STATE/calls.log"
  run_anki "$SANDBOX/anki-ok.tar.zst" >"$OUT" 2>&1
  check "Anki already installed => nothing to do" bash -c "grep -q 'Anki present' '$OUT' && ! grep -q '^sudo' '$STUB_STATE/calls.log'"
  rm -f "$MINTI3_SYSROOT/usr/local/bin/anki"
  run_anki "$SANDBOX/anki-bad.tar.zst" >"$OUT" 2>&1; rc=$?
  check "tarball without install.sh => warning, no crash" bash -c "[ $rc -eq 0 ] && grep -q 'No install.sh' '$OUT'"
else
  echo "skip  Anki step tests (zstd not installed)"
fi

echo "== apt removal guard"
new_env guard desktop
STUB_APT_REMOVE=1 "$REPO/install.sh" --yes --profile desktop >"$OUT" 2>&1; rc=$?
check "install refuses when apt would remove a package" bash -c "[ $rc -ne 0 ] && grep -q 'would REMOVE: cinnamon' '$OUT'"
check "nothing installed after the refusal" bash -c "! grep -qE '^apt-get install -y' '$STUB_STATE/calls.log'"


# ======================================================================= restore-data.sh
# mk_home_tree DIR – a fake backed-up home folder (what ULTIMATE-*/user/home/<user>/ holds)
mk_home_tree() {
  local h=$1 f
  mkdir -p "$h"/{Documents,Videos,Desktop,Downloads,Appimages,Pictures,github-repos/r,dotfiles,.bin-personal,.ssh,.gnupg/private-keys-v1.d,.mozilla/firefox/p,.local/share/applications}
  mkdir -p "$h"/.config/{i3,polybar/scripts,rclone,calibre,Meltytech,warp-terminal,qBittorrent,dunst} "$h"/{Calibre-Library,Trading,.local/share/Anki2/User1}
  mkdir -p "$h"/.hermes/{memories,topic-memory}
  echo "BACKUP doc a" >"$h/Documents/a.txt"; echo "BACKUP doc b" >"$h/Documents/b.txt"
  echo v >"$h/Videos/v.mp4"; echo d >"$h/Desktop/d.txt"; echo dl >"$h/Downloads/dl.txt"; echo ai >"$h/Appimages/x.AppImage"
  echo r >"$h/github-repos/r/readme"; echo dot >"$h/dotfiles/.bashrc-personal"
  for f in .bashrc .profile .Xresources .dircolors .dmrc .fehbg .gtkrc-2.0.mine .bash_logout .Xauthority; do echo "DOT $f" >"$h/dotfiles/$f"; done
  mkdir -p "$h/dotfiles/.git" "$h/dotfiles/.hiddendir"; echo "gitcfg" >"$h/dotfiles/.git/config"; echo "x" >"$h/dotfiles/.hiddendir/x"
  # crontab dump the nightly restic job writes inside ~/.bin-personal (so restic AND ULTIMATE carry it)
  mkdir -p "$h/.bin-personal/cron-backup"
  printf 'MAILTO=""\n15 3 * * * /home/%s/.bin-personal/resticlocaldaily.sh\n30 5 * * * /home/%s/RESTIC-DUMP-MARKER.sh\n' "$(basename "$h")" "$(basename "$h")" >"$h/.bin-personal/cron-backup/$(basename "$h").cron"
  echo "OLD vol" >"$h/.bin-personal/vol-control"; echo "HDMI" >"$h/.bin-personal/switchtohdmi.sh"; echo "mine" >"$h/.bin-personal/custom.sh"
  mkdir -p "$h/.config/systemd/user"
  printf '[Timer]\nOnCalendar=*-*-* 03:15:00\nPersistent=true\n' >"$h/.config/systemd/user/restic-local-daily.timer"
  printf '[Service]\nExecStart=/bin/true\n' >"$h/.config/systemd/user/restic-local-daily.service"
  printf '[Timer]\nOnCalendar=*-*-* 05:30:00\nPersistent=true\n' >"$h/.config/systemd/user/restic-offsite-backup.timer"
  printf '[Timer]\nOnCalendar=Fri *-*-* 01:00:00\nPersistent=true\n' >"$h/.config/systemd/user/ultimate-backup.timer"
  printf '[Timer]\nOnCalendar=*-*-* 12:15:00\nPersistent=true\n' >"$h/.config/systemd/user/proton-backup-cleanup.timer"
  printf '[Timer]\nOnCalendar=*-*-* 21:00:00\nPersistent=false\n' >"$h/.config/systemd/user/dimmonitor-night.timer"
  printf '[Timer]\nOnCalendar=*-*-* 07:00:00\nPersistent=false\n' >"$h/.config/systemd/user/dimmonitor-morning.timer"
  printf '[Service]\nExecStart=notify-send -u critical backup-failed\n' >"$h/.config/systemd/user/backup-failure-notify@.service"
  echo "PRIVATE" >"$h/.ssh/id_ed25519"; echo "PUBLIC" >"$h/.ssh/id_ed25519.pub"; echo "Host x" >"$h/.ssh/config"; echo k >"$h/.ssh/known_hosts"
  echo kbx >"$h/.gnupg/pubring.kbx"; echo key >"$h/.gnupg/private-keys-v1.d/k.key"
  chmod 755 "$h/.ssh" "$h/.gnupg"; chmod 644 "$h/.ssh/id_ed25519" "$h/.gnupg/pubring.kbx"; chmod 600 "$h/.ssh/id_ed25519.pub"
  echo moz >"$h/.mozilla/firefox/p/prefs.js"; echo "WebApp" >"$h/.local/share/applications/WebApp-x.desktop"; echo "OLD revpdf" >"$h/.local/share/applications/revpdf.desktop"
  echo "BACKUP I3" >"$h/.config/i3/config"; echo "BACKUP gmail" >"$h/.config/polybar/scripts/gmail-unread.py"; echo "OLD apt" >"$h/.config/polybar/scripts/apt-updates.sh"
  echo "TOKEN-NOT-PRINTED" >"$h/.config/rclone/rclone.conf"; echo c >"$h/.config/calibre/global.py"; echo m >"$h/.config/Meltytech/s.conf"
  echo "OLD prefs" >"$h/.config/warp-terminal/user_preferences.json"; echo q >"$h/.config/qBittorrent/q.conf"; echo "BACKUP dunst" >"$h/.config/dunst/dunstrc"
  echo book >"$h/Calibre-Library/book.epub"; echo deck >"$h/.local/share/Anki2/User1/collection.anki2"; echo t >"$h/Trading/t.csv"
  echo mem >"$h/.hermes/memories/m.md"; echo top >"$h/.hermes/topic-memory/t.md"
  for f in state.db state.db-shm state.db-wal config.yaml SOUL.md auth.json; do echo "$f" >"$h/.hermes/$f"; done
  echo "junk-not-in-backup-list" >"$h/.hermes/sessions.log"
}
# mk_ultimate MEDIA USERNAME – backup2 with an old and a new ULTIMATE-* mirror (+ cron)
mk_ultimate() {
  local media=$1 u=$2
  mkdir -p "$media/backup2/ULTIMATE-2026-11-20/user/home/$u/Documents" "$media/backup2/ULTIMATE-2026-11-27/user/cron"
  echo "OLD MIRROR" >"$media/backup2/ULTIMATE-2026-11-20/user/home/$u/Documents/a.txt"
  mk_home_tree "$media/backup2/ULTIMATE-2026-11-27/user/home/$u"
  printf 'MAILTO=""\n15 3 * * * /home/%s/.bin-personal/resticlocaldaily.sh\n0 4 * * 5 /home/%s/.bin-personal/ultimatebackup.sh\n' "$u" "$u" >"$media/backup2/ULTIMATE-2026-11-27/user/cron/$u.cron"
}
# mk_live_home – what a fresh minti3 v2 install already put in $HOME
mk_live_home() {
  mkdir -p "$HOME"/{Documents,.bin-personal,.config/i3,.config/polybar/scripts,.config/warp-terminal,.local/share/applications}
  echo "LOCAL a" >"$HOME/Documents/a.txt"; echo "KEEP ME" >"$HOME/Documents/only-here.txt"
  echo "V2 vol" >"$HOME/.bin-personal/vol-control"; echo "V2 I3 CONFIG" >"$HOME/.config/i3/config"
  echo "V2 apt" >"$HOME/.config/polybar/scripts/apt-updates.sh"; echo "NEW prefs" >"$HOME/.config/warp-terminal/user_preferences.json"
  echo "V2 revpdf" >"$HOME/.local/share/applications/revpdf.desktop"
}
perm() { stat -c %a "$1"; }
unset RESTIC_PASSWORD_FILE RESTIC_PASSWORD RESTIC_REPOSITORY   # tests pass these explicitly
have_restic=0; command -v restic >/dev/null 2>&1 && have_restic=1

echo "== restore-data.sh --source ultimate (desktop)"
new_env rd-desk desktop; U=$(id -un)
mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
# dotfile-symlink pre-state: a real file, a foreign symlink, and an already-correct symlink
printf 'MY OLD BASHRC\n' >"$HOME/.bashrc"; ln -s /etc/hostname "$HOME/.profile"; ln -s "$HOME/dotfiles/.Xresources" "$HOME/.Xresources"
"$REPO/restore-data.sh" --source ultimate --profile desktop >"$OUT" 2>&1; rc=$?
check "preview logs the dotfile symlinks it would make" bash -c "grep -q 'would symlink ~/.dircolors -> ~/dotfiles/.dircolors' '$OUT' && grep -q 'would back up ~/.bashrc' '$OUT' && grep -q 'would back up ~/.profile' '$OUT'"
check "preview touched no dotfile in HOME" bash -c "[ ! -L '$HOME/.dircolors' ] && [ ! -e '$HOME/.dircolors' ] && [ \"\$(cat '$HOME/.bashrc')\" = 'MY OLD BASHRC' ] && [ \"\$(readlink '$HOME/.profile')\" = /etc/hostname ]"
check "preview skips .git/.Xauthority/directories" bash -c "! grep -qE 'symlink ~/(\.git|\.Xauthority|\.hiddendir)' '$OUT'"
check "preview exits 0" [ "$rc" -eq 0 ]
check "preview picks the NEWEST ULTIMATE mirror" has "$OUT" "ULTIMATE-2026-11-27"
check "preview says it is a preview" has "$OUT" "Preview complete"
check "preview wrote nothing (Documents/b.txt absent)" [ ! -e "$HOME/Documents/b.txt" ]
check "preview wrote nothing (switchtohdmi.sh absent)" [ ! -e "$HOME/.bin-personal/switchtohdmi.sh" ]
check "preview left local file alone" grep -qx "LOCAL a" "$HOME/Documents/a.txt"
check "preview made no backups/stage" bash -c "[ -z \"\$(find '$HOME' -name '*.pre-restore-*')\" ]"
check "preview never printed secret file content" bash -c "! grep -q 'TOKEN-NOT-PRINTED' '$OUT'"
"$REPO/restore-data.sh" --profile desktop --apply --yes >"$OUT" 2>&1; rc=$?     # auto source, --from omitted
check "apply (auto source, desktop) exits 0" [ "$rc" -eq 0 ]
check "auto found the ULTIMATE mirror (no restic repo)" has "$OUT" "ULTIMATE mirror"
check "overwritten file replaced from backup" grep -qx "BACKUP doc a" "$HOME/Documents/a.txt"
bkf=$(find "$HOME/Documents" -name 'a.txt.pre-restore-*' | head -n1)
check "overwritten file kept as .pre-restore-*" bash -c "[ -n '$bkf' ] && grep -qx 'LOCAL a' '$bkf'"
check "file only on this machine kept (no --delete)" grep -qx "KEEP ME" "$HOME/Documents/only-here.txt"
check "other folders restored (Videos Desktop Downloads Appimages github-repos dotfiles)" bash -c "cd '$HOME' && [ -f Videos/v.mp4 ] && [ -f Desktop/d.txt ] && [ -f Downloads/dl.txt ] && [ -f Appimages/x.AppImage ] && [ -f github-repos/r/readme ] && [ -f dotfiles/.bashrc-personal ] && [ -f .mozilla/firefox/p/prefs.js ]"
check "switchtohdmi.sh IS restored" grep -qx HDMI "$HOME/.bin-personal/switchtohdmi.sh"
check "custom script restored" [ -f "$HOME/.bin-personal/custom.sh" ]
check "v2-managed vol-control NOT clobbered" grep -qx "V2 vol" "$HOME/.bin-personal/vol-control"
check "v2 i3 config NOT clobbered" grep -qx "V2 I3 CONFIG" "$HOME/.config/i3/config"
check "dunst/polybar/rofi/alacritty dirs not blasted in" [ ! -e "$HOME/.config/dunst/dunstrc" ]
check "safe app config restored (rclone, qBittorrent)" bash -c "[ -f '$HOME/.config/rclone/rclone.conf' ] && [ -f '$HOME/.config/qBittorrent/q.conf' ]"
check "polybar gmail module restored (fill-in)" grep -qx "BACKUP gmail" "$HOME/.config/polybar/scripts/gmail-unread.py"
check "existing v2 polybar script kept" grep -qx "V2 apt" "$HOME/.config/polybar/scripts/apt-updates.sh"
check "existing warp prefs kept" grep -qx "NEW prefs" "$HOME/.config/warp-terminal/user_preferences.json"
check "WebApp launcher restored, v2 revpdf.desktop kept" bash -c "[ -f '$HOME/.local/share/applications/WebApp-x.desktop' ] && grep -qx 'V2 revpdf' '$HOME/.local/share/applications/revpdf.desktop'"
check "desktop-only data restored (Calibre-Library Trading Anki2)" bash -c "cd '$HOME' && [ -f Calibre-Library/book.epub ] && [ -f .local/share/Anki2/User1/collection.anki2 ] && [ -f Trading/t.csv ]"
check "desktop config restored (calibre, Meltytech)" bash -c "[ -f '$HOME/.config/calibre/global.py' ] && [ -f '$HOME/.config/Meltytech/s.conf' ]"
check "desktop restored systemd user timers" bash -c "[ -f '$HOME/.config/systemd/user/restic-local-daily.timer' ] && [ -f '$HOME/.config/systemd/user/dimmonitor-morning.timer' ]"
check "desktop enabled restic-local-daily.timer" grep -q 'systemctl --user enable --now restic-local-daily.timer' "$STUB_STATE/calls.log"
check "hermes: only the listed items restored" bash -c "cd '$HOME/.hermes' && [ -f memories/m.md ] && [ -f topic-memory/t.md ] && [ -f state.db ] && [ -f state.db-wal ] && [ -f config.yaml ] && [ -f SOUL.md ] && [ -f auth.json ] && [ ! -e sessions.log ]"
check ".ssh dir 700" [ "$(perm "$HOME/.ssh")" = 700 ]
check ".ssh private key 600" [ "$(perm "$HOME/.ssh/id_ed25519")" = 600 ]
check ".ssh public key 644" [ "$(perm "$HOME/.ssh/id_ed25519.pub")" = 644 ]
check ".ssh config 600" [ "$(perm "$HOME/.ssh/config")" = 600 ]
check ".gnupg dir 700 + subdir 700 + files 600" bash -c "[ \"\$(stat -c %a '$HOME/.gnupg')\" = 700 ] && [ \"\$(stat -c %a '$HOME/.gnupg/private-keys-v1.d')\" = 700 ] && [ \"\$(stat -c %a '$HOME/.gnupg/pubring.kbx')\" = 600 ]"
dot_ok() { [ -L "$HOME/$1" ] && [ "$(readlink -f "$HOME/$1")" = "$(readlink -f "$HOME/dotfiles/$1")" ] && [ "$(readlink "$HOME/$1")" = "$HOME/dotfiles/$1" ]; }
check "dotfiles symlinked into HOME (all 9 listed files)" bash -c "$(declare -f dot_ok); for f in .bash_logout .bashrc .bashrc-personal .dircolors .dmrc .fehbg .gtkrc-2.0.mine .profile .Xresources; do HOME='$HOME' dot_ok \$f || { echo missing \$f; exit 1; }; done"
check "dotfiles: .git, .Xauthority and directories NOT linked" bash -c "[ ! -e '$HOME/.git' ] && [ ! -L '$HOME/.Xauthority' ] && [ ! -e '$HOME/.hiddendir' ] && [ ! -L '$HOME/.hiddendir' ]"
check "dotfiles: existing real ~/.bashrc backed up before linking" bash -c "ls '$HOME'/.bashrc.pre-restore-* >/dev/null && grep -qx 'MY OLD BASHRC' \"\$(ls '$HOME'/.bashrc.pre-restore-* | head -n1)\""
check "dotfiles: foreign symlink ~/.profile backed up (kept as symlink)" bash -c "[ -L \"\$(ls '$HOME'/.profile.pre-restore-* | head -n1)\" ]"
check "dotfiles: already-correct ~/.Xresources left alone (no backup)" bash -c "ls '$HOME'/.Xresources.pre-restore-* >/dev/null 2>&1; [ \$? -ne 0 ]"
check "dotfile content still intact in ~/dotfiles" grep -qx "DOT .bashrc" "$HOME/dotfiles/.bashrc"
nbk=$(find "$HOME" -maxdepth 1 -name '.*.pre-restore-*' | wc -l)
"$REPO/restore-data.sh" --profile desktop --apply --yes >"$OUT" 2>&1
check "dotfiles idempotent: 2nd apply makes no new backups, reports already linked" bash -c "[ \"\$(find '$HOME' -maxdepth 1 -name '.*.pre-restore-*' | wc -l)\" = '$nbk' ] && grep -q 'already linked: ~/.bashrc' '$OUT' && grep -q '0 created' '$OUT'"
check "second apply is safe (no new backups for identical files)" bash -c "n1=\$(find '$HOME' -name '*.pre-restore-*' | wc -l); sleep 1; '$REPO/restore-data.sh' --profile desktop --apply --yes >/dev/null 2>&1; [ \"\$(find '$HOME' -name '*.pre-restore-*' | wc -l)\" = \"\$n1\" ]"
check "no stray temp/stage dirs left" bash -c "[ -z \"\$(find '$HOME/.local/share/minti3' -name 'restore-stage.*' 2>/dev/null)\" ]"

echo "== restore-data.sh --overwrite-managed / --only / --also"
new_env rd-ow desktop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --overwrite-managed --only ".bin-personal .config/i3" >"$OUT" 2>&1
check "--overwrite-managed replaces vol-control (old kept as backup)" bash -c "grep -qx 'OLD vol' '$HOME/.bin-personal/vol-control' && ls '$HOME'/.bin-personal/vol-control.pre-restore-* >/dev/null"
check "--only limited the run (no Documents restore)" [ ! -e "$HOME/Documents/b.txt" ]
new_env rd-only desktop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --only "Documents" --also "Trading" >"$OUT" 2>&1
check "--only + --also restore exactly those" bash -c "[ -f '$HOME/Documents/b.txt' ] && [ -f '$HOME/Trading/t.csv' ] && [ ! -e '$HOME/Videos/v.mp4' ] && [ ! -e '$HOME/.ssh' ]"
check "--only Documents does not touch dotfile symlinks" bash -c "[ ! -L '$HOME/.bashrc' ] && ! grep -q 'Dotfile symlinks' '$OUT'"
check "path traversal rejected" bash -c "! '$REPO/restore-data.sh' --source ultimate --from '$MINTI3_MEDIA_DIR/backup2' --only '../etc' >/dev/null 2>&1"

echo "== restore-data.sh --source ultimate (laptop)"
new_env rd-lap laptop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
"$REPO/restore-data.sh" --source ultimate --profile laptop --apply --yes --restore-cron --setup-fstab >"$OUT" 2>&1; rc=$?
check "laptop apply exits 0" [ "$rc" -eq 0 ]
check "laptop mentions Syncthing" has "$OUT" "Syncthing"
check "laptop restored shared data" bash -c "cd '$HOME' && [ -f Documents/b.txt ] && [ -f Videos/v.mp4 ] && [ -f .ssh/id_ed25519 ] && [ -f .config/rclone/rclone.conf ] && [ -f .bin-personal/switchtohdmi.sh ]"
check "laptop skips Calibre-Library/Trading/Anki2" bash -c "cd '$HOME' && [ ! -e Calibre-Library ] && [ ! -e .local/share/Anki2 ] && [ ! -e Trading ]"
check "laptop skips ~/.hermes and desktop app configs" bash -c "cd '$HOME' && [ ! -e .hermes ] && [ ! -e .config/calibre ] && [ ! -e .config/Meltytech ]"
check "laptop does not touch the crontab" bash -c "! grep -q '^crontab' '$STUB_STATE/calls.log'"
check "laptop restored dimmonitor user timers" bash -c "[ -f '$HOME/.config/systemd/user/dimmonitor-night.timer' ] && [ -f '$HOME/.config/systemd/user/dimmonitor-morning.timer' ]"
check "laptop enabled dimmonitor timers" bash -c "grep -q 'systemctl --user enable --now dimmonitor-night.timer' '$STUB_STATE/calls.log' && grep -q 'systemctl --user enable --now dimmonitor-morning.timer' '$STUB_STATE/calls.log'"
check "laptop does not touch fstab" [ ! -e "$MINTI3_FSTAB" ]
check "laptop also symlinks ~/dotfiles/.* into HOME" bash -c "[ -L '$HOME/.bashrc' ] && [ -L '$HOME/.Xresources' ] && [ ! -e '$HOME/.git' ]"
check "laptop ssh perms fixed too" [ "$(perm "$HOME/.ssh/id_ed25519")" = 600 ]

echo "== restore-data.sh --from variants + plain home backup (v2.0 compatible)"
new_env rd-from desktop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
"$REPO/restore-data.sh" --from "$MINTI3_MEDIA_DIR/backup2/ULTIMATE-2026-11-20" --profile desktop --apply --yes --only Documents >"$OUT" 2>&1
check "--from <ULTIMATE-date> uses that older mirror" grep -qx "OLD MIRROR" "$HOME/Documents/a.txt"
new_env rd-plain desktop; mk_live_home; mk_home_tree "$SANDBOX/plain-home-backup"
"$REPO/restore-data.sh" --from "$SANDBOX/plain-home-backup" --profile desktop --apply --yes --only "Documents .ssh" >"$OUT" 2>&1; rc=$?
check "plain home-dir --from still works" bash -c "[ $rc -eq 0 ] && grep -qx 'BACKUP doc a' '$HOME/Documents/a.txt' && has_plain=1"
check "plain backup reported as plain" has "$OUT" "plain home backup"
new_env rd-single desktop; mk_live_home; mkdir -p "$MINTI3_MEDIA_DIR/backup2/ULTIMATE-2026-11-27/user/home"; mk_home_tree "$MINTI3_MEDIA_DIR/backup2/ULTIMATE-2026-11-27/user/home/brett"
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --only Documents >"$OUT" 2>&1
check "single differently-named home dir under user/home/ is used" grep -qx "BACKUP doc b" "$HOME/Documents/b.txt"
new_env rd-live desktop
check "refuses the live home folder as source" bash -c "! '$REPO/restore-data.sh' --from '$HOME' >/dev/null 2>&1"
check "no backup found => clear error" bash -c "'$REPO/restore-data.sh' >'$OUT' 2>&1; grep -q 'No backup found' '$OUT'"

echo "== restore-data.sh crontab (desktop, ULTIMATE only)"
new_env rd-cron desktop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
printf '0 1 * * * /existing/job\n' >"$STUB_STATE/crontab"
"$REPO/restore-data.sh" --source ultimate --profile desktop --only Documents >"$OUT" 2>&1
check "preview mentions the crontab, does not install" bash -c "grep -q 'crontab in backup' '$OUT' && ! grep -q '^crontab -$' '$STUB_STATE/calls.log' && [ \"\$(cat '$STUB_STATE/crontab')\" = '0 1 * * * /existing/job' ]"
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --only Documents >"$OUT" 2>&1
check "apply WITHOUT --restore-cron never installs a crontab" bash -c "[ \"\$(cat '$STUB_STATE/crontab')\" = '0 1 * * * /existing/job' ]"
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --restore-cron --only Documents >"$OUT" 2>&1
check "--restore-cron merges: existing job kept" grep -qxF '0 1 * * * /existing/job' "$STUB_STATE/crontab"
check "--restore-cron merges: backup jobs added" bash -c "grep -q 'resticlocaldaily.sh' '$STUB_STATE/crontab' && grep -q 'ultimatebackup.sh' '$STUB_STATE/crontab'"
check "previous crontab saved" bash -c "ls '$HOME/.local/share/minti3/'crontab.pre-restore-* >/dev/null"
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --restore-cron --only Documents >"$OUT" 2>&1
check "re-merge adds no duplicates" [ "$(grep -c resticlocaldaily.sh "$STUB_STATE/crontab")" -eq 1 ]

echo "== restore-data.sh systemd user timers (desktop)"
new_env rd-timers desktop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
"$REPO/restore-data.sh" --source ultimate --profile desktop --only Documents >"$OUT" 2>&1
check "timer preview without systemd in --only says timers are out of set" has "$OUT" "timers not in this restore set"
"$REPO/restore-data.sh" --source ultimate --profile desktop --restore-timers --only Documents >"$OUT" 2>&1
check "--restore-timers preview lists desktop timers" bash -c "grep -q 'would restore ~/.config/systemd/user/restic-local-daily.timer' '$OUT' && grep -q 'would restore ~/.config/systemd/user/dimmonitor-night.timer' '$OUT'"
check "--restore-timers preview wrote nothing" [ ! -e "$HOME/.config/systemd/user/restic-local-daily.timer" ]
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --restore-timers --only Trading >"$OUT" 2>&1
check "--restore-timers apply restores desktop timer units" bash -c "[ -f '$HOME/.config/systemd/user/restic-local-daily.timer' ] && [ -f '$HOME/.config/systemd/user/ultimate-backup.timer' ] && [ -f '$HOME/.config/systemd/user/backup-failure-notify@.service' ]"
check "--restore-timers apply enables desktop timers" grep -q 'systemctl --user enable --now restic-local-daily.timer' "$STUB_STATE/calls.log"
check "--restore-timers --only Trading did not restore Documents" [ ! -e "$HOME/Documents/b.txt" ]
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --only Documents >"$OUT" 2>&1
check "apply WITHOUT --restore-cron still never installs a crontab" bash -c "! grep -q '^crontab -$' '$STUB_STATE/calls.log'"

echo "== restore-data.sh crontab: saved dump inside the mirrored home (no user/cron)"
new_env rd-cron2 desktop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
rm -rf "$MINTI3_MEDIA_DIR"/backup2/ULTIMATE-*/user/cron
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --restore-cron --only Documents >"$OUT" 2>&1
check "ULTIMATE without user/cron falls back to ~/.bin-personal/cron-backup/<user>.cron" bash -c "grep -q 'RESTIC-DUMP-MARKER' '$STUB_STATE/crontab' && grep -q 'cron-backup/$U.cron' '$OUT'"
new_env rd-cron3 desktop; U=$(id -un); mk_ultimate "$MINTI3_MEDIA_DIR" "$U"; mk_live_home
"$REPO/restore-data.sh" --source ultimate --profile desktop --apply --yes --restore-cron --only Documents >"$OUT" 2>&1
check "ULTIMATE user/cron/<user>.cron still wins when both exist" bash -c "grep -q 'ultimatebackup.sh' '$STUB_STATE/crontab' && ! grep -q 'RESTIC-DUMP-MARKER' '$STUB_STATE/crontab'"

echo "== restore-data.sh --setup-fstab (desktop)"
new_env rd-fstab desktop
mkdir -p "$MINTI3_MEDIA_DIR/backup" "$MINTI3_MEDIA_DIR/backup2"; mk_live_home
printf 'UUID=root-uuid / ext4 defaults 0 1\n' >"$MINTI3_FSTAB"
export STUB_MOUNTED="$MINTI3_MEDIA_DIR/backup $MINTI3_MEDIA_DIR/backup2"
mk_ultimate "$MINTI3_MEDIA_DIR" "$(id -un)"
"$REPO/restore-data.sh" --source ultimate --profile desktop --only Documents --setup-fstab >"$OUT" 2>&1
check "fstab preview lists both mounts" bash -c "grep -c 'would add: UUID=' '$OUT' | grep -qx 2"
check "fstab preview wrote nothing" [ "$(wc -l <"$MINTI3_FSTAB")" -eq 1 ]
"$REPO/restore-data.sh" --source ultimate --profile desktop --only Documents --apply --yes --setup-fstab >"$OUT" 2>&1
check "fstab got backup + backup2 with nofail,noatime" bash -c "grep -q ' $MINTI3_MEDIA_DIR/backup ext4 defaults,nofail,noatime 0 2' '$MINTI3_FSTAB' && grep -q ' $MINTI3_MEDIA_DIR/backup2 ext4 defaults,nofail,noatime 0 2' '$MINTI3_FSTAB'"
check "fstab backup file made, root line kept" bash -c "ls '$MINTI3_FSTAB'.minti3-bak-* >/dev/null && grep -q root-uuid '$MINTI3_FSTAB'"
n=$(wc -l <"$MINTI3_FSTAB")
"$REPO/restore-data.sh" --source ultimate --profile desktop --only Documents --apply --yes --setup-fstab >"$OUT" 2>&1
check "second --setup-fstab adds no duplicates" [ "$(wc -l <"$MINTI3_FSTAB")" -eq "$n" ]
STUB_FSTYPE=ntfs "$REPO/restore-data.sh" --source ultimate --profile desktop --only Documents --setup-fstab >"$OUT" 2>&1
check "non-Linux filesystem is not automated (warning)" bash -c "grep -q 'add it to fstab manually' '$OUT' || grep -q 'already in fstab' '$OUT'"
unset STUB_MOUNTED
new_env rd-fstab2 desktop; mkdir -p "$MINTI3_MEDIA_DIR/backup2"; echo x >"$MINTI3_FSTAB"; mk_ultimate "$MINTI3_MEDIA_DIR" "$(id -un)"
"$REPO/restore-data.sh" --source ultimate --profile desktop --only Documents --setup-fstab >"$OUT" 2>&1
check "unmounted drive => warning, no fstab line" bash -c "grep -q 'is not mounted' '$OUT'"

echo "== restore-data.sh --source restic (real local restic repo)"
if [ "$have_restic" = 1 ]; then
  new_env rd-restic desktop; U=$(id -un)
  SRCH="$SANDBOX/restic-src/home/$U"; mk_home_tree "$SRCH"
  REPO_DIR="$MINTI3_MEDIA_DIR/backup/restic-repo"; mkdir -p "$MINTI3_MEDIA_DIR/backup"
  PWSRC="$SANDBOX/rpw"; printf 'sandbox-pw-123\n' >"$PWSRC"; chmod 600 "$PWSRC"
  restic init -q -r "$REPO_DIR" --password-file "$PWSRC" >/dev/null 2>&1
  ( cd / && restic backup -q -r "$REPO_DIR" --password-file "$PWSRC" "$SRCH/Documents" "$SRCH/Videos" "$SRCH/dotfiles" "$SRCH/.ssh" "$SRCH/.gnupg" "$SRCH/.bin-personal" "$SRCH/.config" "$SRCH/Calibre-Library" "$SRCH/Trading" "$SRCH/.hermes" "$SRCH"/.local/share/applications/WebApp-* >/dev/null 2>&1 )
  check "test restic repo created" [ -d "$REPO_DIR/snapshots" ]
  mk_live_home
  # --- preview with the password supplied by RESTIC_PASSWORD_FILE
  RESTIC_PASSWORD_FILE=$PWSRC "$REPO/restore-data.sh" --profile desktop >"$OUT" 2>&1; rc=$?
  check "restic preview (auto source) exits 0" [ "$rc" -eq 0 ]
  check "auto prefers the restic repo over ULTIMATE" has "$OUT" "restic repo"
  check "restic preview opened repo + snapshot" has "$OUT" "restic repo opened"
  check "restic preview found the snapshot home" has "$OUT" "snapshot home folder: $SRCH"
  check "restic preview lists dotfile symlinks from the snapshot" bash -c "grep -q 'would symlink ~/.bashrc -> ~/dotfiles/.bashrc' '$OUT' && ! grep -qE 'symlink ~/(\.git|\.Xauthority|\.hiddendir)' '$OUT'"
  check "restic preview finds the crontab dump in the snapshot" has "$OUT" "restic snapshot latest: $SRCH/.bin-personal/cron-backup/$U.cron"
  check "restic preview wrote nothing" bash -c "[ ! -e '$HOME/Documents/b.txt' ] && [ ! -e '$HOME/.ssh' ] && [ -z \"\$(find '$HOME' -name '*.pre-restore-*')\" ]"
  check "restic preview created no stage" bash -c "[ -z \"\$(find '$HOME' -name 'restore-stage.*' 2>/dev/null)\" ]"
  # --- wrong password
  printf 'wrong-pw\n' | "$REPO/restore-data.sh" --profile desktop --apply --yes >"$OUT" 2>&1; rc=$?
  check "wrong password fails cleanly" bash -c "[ $rc -ne 0 ] && grep -qi 'Cannot open the restic repository' '$OUT'"
  check "wrong password is not echoed or saved" bash -c "! grep -q 'wrong-pw' '$OUT' && [ ! -e '$HOME/.restic-password' ]"
  # --- apply, password typed (hidden prompt from stdin), saved with --save-password
  printf 'sandbox-pw-123\n' | "$REPO/restore-data.sh" --profile desktop --apply --yes --save-password >"$OUT" 2>&1; rc=$?
  check "restic apply (typed password) exits 0" [ "$rc" -eq 0 ]
  check "password never printed" bash -c "! grep -q 'sandbox-pw-123' '$OUT'"
  check "restic-password file saved, mode 600" bash -c "[ \"\$(stat -c %a '$HOME/.restic-password')\" = 600 ] && [ \"\$(cat '$HOME/.restic-password')\" = sandbox-pw-123 ]"
  check "no leftover password temp file" bash -c "[ -z \"\$(find '${TMPDIR:-/tmp}' -maxdepth 1 -name 'minti3-restic-pw.*' 2>/dev/null)\" ]"
  check "restic restore merged data (Documents, Videos, Trading, Calibre)" bash -c "cd '$HOME' && grep -qx 'BACKUP doc a' Documents/a.txt && [ -f Videos/v.mp4 ] && [ -f Trading/t.csv ] && [ -f Calibre-Library/book.epub ]"
  check "restic: overwritten file kept as .pre-restore-*" bash -c "ls '$HOME'/Documents/a.txt.pre-restore-* >/dev/null && grep -qx 'LOCAL a' \"\$(ls '$HOME'/Documents/a.txt.pre-restore-* | head -n1)\""
  check "restic: local-only file kept (no --delete)" grep -qx "KEEP ME" "$HOME/Documents/only-here.txt"
  check "restic: v2-managed files NOT clobbered" bash -c "grep -qx 'V2 vol' '$HOME/.bin-personal/vol-control' && grep -qx 'V2 I3 CONFIG' '$HOME/.config/i3/config' && grep -qx 'NEW prefs' '$HOME/.config/warp-terminal/user_preferences.json'"
  check "restic: switchtohdmi.sh restored" grep -qx HDMI "$HOME/.bin-personal/switchtohdmi.sh"
  check "restic: systemd user timers restored" [ -f "$HOME/.config/systemd/user/restic-local-daily.timer" ]
  check "restic: safe config restored, dunst not" bash -c "[ -f '$HOME/.config/rclone/rclone.conf' ] && [ ! -e '$HOME/.config/dunst/dunstrc' ]"
  check "restic: .hermes only listed items" bash -c "cd '$HOME/.hermes' && [ -f memories/m.md ] && [ -f state.db ] && [ ! -e sessions.log ]"
  check "restic: WebApp launcher restored" [ -f "$HOME/.local/share/applications/WebApp-x.desktop" ]
  check "restic: ssh/gnupg perms fixed" bash -c "[ \"\$(stat -c %a '$HOME/.ssh')\" = 700 ] && [ \"\$(stat -c %a '$HOME/.ssh/id_ed25519')\" = 600 ] && [ \"\$(stat -c %a '$HOME/.ssh/id_ed25519.pub')\" = 644 ] && [ \"\$(stat -c %a '$HOME/.gnupg/pubring.kbx')\" = 600 ]"
  check "restic: dotfiles symlinked into HOME (.git/.Xauthority/dirs skipped)" bash -c "[ -L '$HOME/.bashrc' ] && [ \"\$(readlink '$HOME/.bashrc')\" = '$HOME/dotfiles/.bashrc' ] && [ -L '$HOME/.fehbg' ] && [ ! -e '$HOME/.git' ] && [ ! -L '$HOME/.Xauthority' ] && [ ! -L '$HOME/.hiddendir' ]"
  check "restic: staging dir cleaned up" bash -c "[ -z \"\$(find '$HOME/.local/share/minti3' -name 'restore-stage.*' 2>/dev/null)\" ]"
  check "restic: repo not modified by restore (no locks left)" bash -c "[ -z \"\$(ls -A '$REPO_DIR/locks' 2>/dev/null)\" ]"
  # --- crontab restored from the restic snapshot (no ULTIMATE mirror exists in this sandbox)
  new_env rd-restic-cron desktop; mk_live_home; printf '0 1 * * * /existing/job\n' >"$STUB_STATE/crontab"
  RESTIC_PASSWORD_FILE=$PWSRC "$REPO/restore-data.sh" --source restic --from "$REPO_DIR" --profile desktop --only Documents >"$OUT" 2>&1
  check "restic crontab preview: shows lines, installs nothing" bash -c "grep -q 'crontab in backup: restic snapshot' '$OUT' && ! grep -q RESTIC-DUMP-MARKER '$STUB_STATE/crontab'"
  RESTIC_PASSWORD_FILE=$PWSRC "$REPO/restore-data.sh" --source restic --from "$REPO_DIR" --profile desktop --apply --yes --restore-cron --only Documents >"$OUT" 2>&1; rc=$?
  check "restic --restore-cron merges the snapshot crontab (existing job kept)" bash -c "[ $rc -eq 0 ] && grep -q RESTIC-DUMP-MARKER '$STUB_STATE/crontab' && grep -qxF '0 1 * * * /existing/job' '$STUB_STATE/crontab'"
  check "restic crontab temp file removed" bash -c "[ -z \"\$(find '$TMPDIR' -maxdepth 1 -name 'minti3-cron.*' 2>/dev/null)\" ]"
  RESTIC_PASSWORD_FILE=$PWSRC "$REPO/restore-data.sh" --source restic --from "$REPO_DIR" --profile desktop --apply --yes --restore-cron --only Documents >/dev/null 2>&1
  check "restic re-merge adds no duplicate cron lines" [ "$(grep -c RESTIC-DUMP-MARKER "$STUB_STATE/crontab")" -eq 1 ]
  # --- existing ~/.restic-password is used without prompting; explicit snapshot id
  sid=$(restic snapshots -r "$REPO_DIR" --password-file "$PWSRC" --json 2>/dev/null | grep -oE '"short_id":"[0-9a-f]+"' | head -n1 | cut -d'"' -f4)
  new_env rd-restic2 desktop; mk_live_home; printf 'sandbox-pw-123\n' >"$HOME/.restic-password"; chmod 600 "$HOME/.restic-password"
  "$REPO/restore-data.sh" --source restic --from "$REPO_DIR" --snapshot "$sid" --profile laptop --apply --yes --only Documents </dev/null >"$OUT" 2>&1; rc=$?
  check "existing ~/.restic-password used, no prompt (stdin closed), explicit --snapshot id" bash -c "[ $rc -eq 0 ] && grep -qx 'BACKUP doc b' '$HOME/Documents/b.txt' && ! grep -qi 'Restic repository password' '$OUT'"
  check "sid captured" [ -n "$sid" ]
  check "--snapshot bogus id fails" bash -c "! '$REPO/restore-data.sh' --source restic --from '$REPO_DIR' --snapshot deadbeef0 --profile laptop --only Documents </dev/null >/dev/null 2>&1"
  # --- explicit --from repo path
  new_env rd-restic3 laptop; mk_live_home
  RESTIC_PASSWORD_FILE=$PWSRC "$REPO/restore-data.sh" --from "$REPO_DIR" --profile laptop --apply --yes --only Documents >"$OUT" 2>&1
  check "--from <repo> auto-detects restic" bash -c "grep -q 'restic repo' '$OUT' && grep -qx 'BACKUP doc b' '$HOME/Documents/b.txt'"
  check "laptop restic run skips desktop-only data" [ ! -e "$HOME/Trading" ]
else
  echo "skip  restic tests (restic not installed)"
fi

echo "== restore-data.sh never uses --delete / never logs password"
check "no rsync --delete in restore-data.sh" bash -c "! grep -nE 'rsync.*--delete|--delete' '$REPO/restore-data.sh' | grep -v '^[0-9]*:#'"
check "password only read hidden (read -rsp), never echoed" bash -c "grep -q 'read -rsp' '$REPO/restore-data.sh' && ! grep -nE 'echo .*\\\$pw|printf .*\\\$pw.*>&2' '$REPO/restore-data.sh'"

echo "== safety"
check "install refuses root" bash -c "grep -q 'preflight_not_root' '$REPO/install.sh'"
new_env lock desktop
mkdir -p "$HOME/.local/share/minti3"
( exec 9>"$HOME/.local/share/minti3/run.lock"; flock 9; sleep 3 ) & lp=$!; sleep 0.5
"$REPO/install.sh" --only-files --yes --profile desktop >"$OUT" 2>&1; rc=$?
wait "$lp"
check "second concurrent run blocked by flock" bash -c "[ $rc -ne 0 ] && grep -q 'Another minti3 run' '$OUT'"
check "unknown flag rejected" bash -c "! '$REPO/install.sh' --bogus >/dev/null 2>&1"
check "bad profile rejected" bash -c "! '$REPO/install.sh' --profile server --dry-run >/dev/null 2>&1"

echo "== dropped items are gone from the pack"
dropped='mpv|xfce4-terminal|xfce4-panel|xfce4-power-manager|xfce4-settings|pasystray|pinta|realvnc|vncviewer|docker|audiobookshelf|epub_to_audiobook|calibre-server'
hits=$(grep -rniE "$dropped" "$REPO/files" "$REPO/scripts" "$REPO/lib/packages.sh" "$REPO/install.sh" 2>/dev/null || true)
check "no dropped app referenced in files/, scripts/, packages, install.sh" [ -z "$hits" ]
[ -z "$hits" ] || printf '%s\n' "$hits" | head -n 10
check "no secrets in the pack" bash -c "! grep -rIliE 'apppass|password=|api[_-]?key|BEGIN [A-Z ]*PRIVATE KEY|client_secret' '$REPO/files'"
check "no hostname-based profile detection in install path" bash -c "! grep -nE 'hostname.*(desktop|laptop)|MS-7D82|thinkpad-t14' '$REPO/install.sh' '$REPO/lib/common.sh' '$REPO'/scripts/*.sh | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'"

echo
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
