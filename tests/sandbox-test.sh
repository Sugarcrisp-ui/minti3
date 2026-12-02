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
  echo "OLD vol" >"$h/.bin-personal/vol-control"; echo "HDMI" >"$h/.bin-personal/switchtohdmi.sh"; echo "mine" >"$h/.bin-personal/custom.sh"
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
"$REPO/restore-data.sh" --source ultimate --profile desktop >"$OUT" 2>&1; rc=$?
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
check "hermes: only the listed items restored" bash -c "cd '$HOME/.hermes' && [ -f memories/m.md ] && [ -f topic-memory/t.md ] && [ -f state.db ] && [ -f state.db-wal ] && [ -f config.yaml ] && [ -f SOUL.md ] && [ -f auth.json ] && [ ! -e sessions.log ]"
check ".ssh dir 700" [ "$(perm "$HOME/.ssh")" = 700 ]
check ".ssh private key 600" [ "$(perm "$HOME/.ssh/id_ed25519")" = 600 ]
check ".ssh public key 644" [ "$(perm "$HOME/.ssh/id_ed25519.pub")" = 644 ]
check ".ssh config 600" [ "$(perm "$HOME/.ssh/config")" = 600 ]
check ".gnupg dir 700 + subdir 700 + files 600" bash -c "[ \"\$(stat -c %a '$HOME/.gnupg')\" = 700 ] && [ \"\$(stat -c %a '$HOME/.gnupg/private-keys-v1.d')\" = 700 ] && [ \"\$(stat -c %a '$HOME/.gnupg/pubring.kbx')\" = 600 ]"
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
check "laptop does not touch fstab" [ ! -e "$MINTI3_FSTAB" ]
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
  ( cd / && restic backup -q -r "$REPO_DIR" --password-file "$PWSRC" "$SRCH/Documents" "$SRCH/Videos" "$SRCH/.ssh" "$SRCH/.gnupg" "$SRCH/.bin-personal" "$SRCH/.config" "$SRCH/Calibre-Library" "$SRCH/Trading" "$SRCH/.hermes" "$SRCH"/.local/share/applications/WebApp-* >/dev/null 2>&1 )
  check "test restic repo created" [ -d "$REPO_DIR/snapshots" ]
  mk_live_home
  # --- preview with the password supplied by RESTIC_PASSWORD_FILE
  RESTIC_PASSWORD_FILE=$PWSRC "$REPO/restore-data.sh" --profile desktop >"$OUT" 2>&1; rc=$?
  check "restic preview (auto source) exits 0" [ "$rc" -eq 0 ]
  check "auto prefers the restic repo over ULTIMATE" has "$OUT" "restic repo"
  check "restic preview opened repo + snapshot" has "$OUT" "restic repo opened"
  check "restic preview found the snapshot home" has "$OUT" "snapshot home folder: $SRCH"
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
  check "restic: safe config restored, dunst not" bash -c "[ -f '$HOME/.config/rclone/rclone.conf' ] && [ ! -e '$HOME/.config/dunst/dunstrc' ]"
  check "restic: .hermes only listed items" bash -c "cd '$HOME/.hermes' && [ -f memories/m.md ] && [ -f state.db ] && [ ! -e sessions.log ]"
  check "restic: WebApp launcher restored" [ -f "$HOME/.local/share/applications/WebApp-x.desktop" ]
  check "restic: ssh/gnupg perms fixed" bash -c "[ \"\$(stat -c %a '$HOME/.ssh')\" = 700 ] && [ \"\$(stat -c %a '$HOME/.ssh/id_ed25519')\" = 600 ] && [ \"\$(stat -c %a '$HOME/.ssh/id_ed25519.pub')\" = 644 ] && [ \"\$(stat -c %a '$HOME/.gnupg/pubring.kbx')\" = 600 ]"
  check "restic: staging dir cleaned up" bash -c "[ -z \"\$(find '$HOME/.local/share/minti3' -name 'restore-stage.*' 2>/dev/null)\" ]"
  check "restic: repo not modified by restore (no locks left)" bash -c "[ -z \"\$(ls -A '$REPO_DIR/locks' 2>/dev/null)\" ]"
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
dropped='mpv|xfce4-terminal|xfce4-panel|xfce4-power-manager|xfce4-settings|pasystray|pinta|brave|realvnc|vncviewer|docker|audiobookshelf|epub_to_audiobook|calibre-server'
hits=$(grep -rniE "$dropped" "$REPO/files" "$REPO/scripts" "$REPO/lib/packages.sh" "$REPO/install.sh" 2>/dev/null || true)
check "no dropped app referenced in files/, scripts/, packages, install.sh" [ -z "$hits" ]
[ -z "$hits" ] || printf '%s\n' "$hits" | head -n 10
check "no secrets in the pack" bash -c "! grep -rIliE 'apppass|password=|api[_-]?key|BEGIN [A-Z ]*PRIVATE KEY|client_secret' '$REPO/files'"
check "no hostname-based profile detection in install path" bash -c "! grep -nE 'hostname.*(desktop|laptop)|MS-7D82|thinkpad-t14' '$REPO/install.sh' '$REPO/lib/common.sh' '$REPO'/scripts/*.sh | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'"

echo
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
