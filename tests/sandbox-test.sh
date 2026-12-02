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
  check "dry-run $prof leaves HOME empty" [ -z "$(ls -A "$HOME")" ]
  check "dry-run $prof writes no system files" [ -z "$(ls -A "$MINTI3_SYSROOT")" ]
  check "dry-run $prof never calls sudo" bash -c "! grep -q '^sudo' '$STUB_STATE/calls.log'"
  check "dry-run $prof plans the host file" has "$OUT" "host-$MINTI3_HOSTNAME.conf"
  check "dry-run $prof plans Warp/VS Code/Spotify repos" bash -c "grep -q warpdotdev '$OUT' && grep -q vscode.sources '$OUT' && grep -q spotify.list '$OUT'"
  check "dry-run $prof plans Fresh + RustDesk" bash -c "grep -q sinelaw/fresh '$OUT' && grep -q rustdesk/rustdesk '$OUT'"
  check "dry-run $prof never touches switchtohdmi.sh" bash -c "! grep -q 'switchtohdmi.sh' '$OUT'"
  if [ "$prof" = laptop ]; then
    check "dry-run laptop: video group + mute LED + wifi conf" bash -c "grep -q 'usermod -aG video' '$OUT' && grep -q 90-thinkpad-mute-led.rules '$OUT' && grep -q 99-minti3-wifi-powersave-off.conf '$OUT'"
    check "dry-run laptop: .xprofile planned" has "$OUT" "$HOME/.xprofile"
    check "dry-run laptop: no desktop-only bits" bash -c "! grep -qE 'solaar|logitech-receiver-reset|bt-auto-sbc' '$OUT'"
  else
    check "dry-run desktop: solaar/calibre + receiver-reset + bt-auto-sbc" bash -c "grep -q solaar '$OUT' && grep -q logitech-receiver-reset '$OUT' && grep -q bt-auto-sbc '$OUT'"
    check "dry-run desktop: no laptop-only bits" bash -c "! grep -qE 'brightnessctl|usermod|xprofile|mute-led' '$OUT'"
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
echo "# my desktop tweak" >>"$HOME/.config/i3/host-brett-MS-7D82.conf"
nb=$(find "$HOME/.local/share/minti3/backups" -type f | wc -l)
"$REPO/install.sh" --only-files --yes --profile desktop >"$OUT" 2>&1
check "re-run: seed host file kept with my tweak" grep -q 'my desktop tweak' "$HOME/.config/i3/host-brett-MS-7D82.conf"
check "re-run: unchanged managed files make no new backups" [ "$(find "$HOME/.local/share/minti3/backups" -type f | wc -l)" -eq "$nb" ]
check "re-run: EDITOR hook not duplicated" [ "$(grep -c 'minti3/editor.sh' "$HOME/.bashrc")" -eq 1 ]

echo "== doctor (desktop, sandbox)"
STUB_FONTS=1 "$REPO/doctor.sh" --profile desktop >"$OUT" 2>&1
check "doctor desktop prints a summary" has "$OUT" "Summary:"
check "doctor desktop: i3 config valid" has "$OUT" "PASS  i3 config valid"
check "doctor desktop: host file present" has "$OUT" "PASS  host file present"
check "doctor desktop: vol-control" has "$OUT" "PASS  vol-control"
check "doctor desktop: autotiling script checked" has "$OUT" "autotiling"
check "doctor desktop: desktop section (Solaar)" has "$OUT" "Solaar"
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
check "udev rule written" grep -q 'platform::mute' "$MINTI3_SYSROOT/etc/udev/rules.d/90-thinkpad-mute-led.rules"
check "NM wifi powersave=2 written" grep -q 'wifi.powersave = 2' "$MINTI3_SYSROOT/etc/NetworkManager/conf.d/99-minti3-wifi-powersave-off.conf"
check "usermod -aG video called via sudo" grep -q 'sudo usermod -aG video' "$STUB_STATE/calls.log"
check "no apt-get install with --skip-packages" bash -c "! grep -q '^apt-get' '$STUB_STATE/calls.log'"
"$REPO/uninstall.sh" --yes --system >"$OUT" 2>&1
check "uninstall --system removes the udev rule" [ ! -e "$MINTI3_SYSROOT/etc/udev/rules.d/90-thinkpad-mute-led.rules" ]
check "uninstall reports the group it will not undo" has "$OUT" "video:"

echo "== --skip-packages desktop (sudoers rule validated)"
new_env sys-desktop desktop
"$REPO/install.sh" --skip-packages --yes --profile desktop >"$OUT" 2>&1; rc=$?
check "skip-packages desktop exits 0" [ "$rc" -eq 0 ]
check "sudoers rule for this user, one command only" grep -qx "$(id -un) ALL=(root) NOPASSWD: /usr/local/sbin/logitech-receiver-reset" "$MINTI3_SYSROOT/etc/sudoers.d/logitech-receiver-reset"
check "sudoers rule mode 440" [ "$(stat -c %a "$MINTI3_SYSROOT/etc/sudoers.d/logitech-receiver-reset")" = 440 ]
check "visudo -c was run" grep -q '^visudo -cqf' "$STUB_STATE/calls.log"
check "receiver-reset helper installed" [ -x "$MINTI3_SYSROOT/usr/local/sbin/logitech-receiver-reset" ]
check "bt-auto-sbc user unit enabled" grep -q 'systemctl --user enable --now bt-auto-sbc.service' "$STUB_STATE/calls.log"

echo "== apt removal guard"
new_env guard desktop
STUB_APT_REMOVE=1 "$REPO/install.sh" --yes --profile desktop >"$OUT" 2>&1; rc=$?
check "install refuses when apt would remove a package" bash -c "[ $rc -ne 0 ] && grep -q 'would REMOVE: cinnamon' '$OUT'"
check "nothing installed after the refusal" bash -c "! grep -qE '^apt-get install -y' '$STUB_STATE/calls.log'"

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
dropped='mpv|xfce4-terminal|xfce4-panel|xfce4-power-manager|xfce4-settings|pasystray|pinta|brave|realvnc|vncviewer|docker|audiobookshelf|epub_to_audiobook|calibre-server'
hits=$(grep -rniE "$dropped" "$REPO/files" "$REPO/scripts" "$REPO/lib/packages.sh" "$REPO/install.sh" 2>/dev/null || true)
check "no dropped app referenced in files/, scripts/, packages, install.sh" [ -z "$hits" ]
[ -z "$hits" ] || printf '%s\n' "$hits" | head -n 10
check "no secrets in the pack" bash -c "! grep -rIliE 'apppass|password=|api[_-]?key|BEGIN [A-Z ]*PRIVATE KEY|client_secret' '$REPO/files'"
check "no hostname-based profile detection in install path" bash -c "! grep -nE 'hostname.*(desktop|laptop)|MS-7D82|thinkpad-t14' '$REPO/install.sh' '$REPO/lib/common.sh' '$REPO'/scripts/*.sh | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'"

echo
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
