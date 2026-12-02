# Changelog

## Unreleased – restore-data.sh upgrade (branch v2-rebuild)

### Changed
- `restore-data.sh` now restores from the real backup drives:
  - restic repo (`/media/$USER/backup/restic-repo`) as the primary source, the newest `ULTIMATE-*` mirror as the fallback, or any home folder with `--from`.
  - `--source auto|restic|ultimate`, `--snapshot latest|<id>`, `--snapshot-home`, `--profile desktop|laptop`.
  - The restic password comes from `$RESTIC_PASSWORD_FILE`, `~/.restic-password` or a hidden prompt, and can be saved afterwards (mode 600). It is never printed or logged.
  - restic restores into a temporary stage, which is merged with a safe rsync (no `--delete`, overwritten files kept as `*.pre-restore-<timestamp>`) and removed on exit.
  - Preview by default; v2-managed configs and `~/.bin-personal` scripts are never clobbered (`--overwrite-managed` to override).
  - Profile-aware folder sets: the laptop skips Calibre-Library, Trading, `~/.local/share/Anki2`, `~/.hermes`, crons and fstab.
  - Safe selective `~/.config` restore of app data only.
  - Automatic `.ssh` and `.gnupg` permission fix.
  - `--restore-cron` (merges the ULTIMATE crontab) and `--setup-fstab` (UUID, `nofail,noatime` entries for `backup` and `backup2`).
- README: new restore section and a Bitwarden → `~/.restic-password` step in the post-install checklist.

### Tests
- Sandbox suite grew from 112 to 208 checks: ULTIMATE and real local restic repos, desktop and laptop, password handling, cleanup, crontab and fstab.
- New stubs: `crontab`, `findmnt`, `lsblk`, `blkid`.

## 2.0.0 – 2026-12-02 (branch v2-rebuild)

Complete rebuild for reliable bare-metal installs on the desktop and the laptop.

### Added
- `install.sh` profiles (`desktop`/`laptop`) auto-detected from the hardware (battery or DMI chassis), never the hostname.
- `--dry-run`, `--yes`, `--only-files`, `--skip-packages` and `--help` flags.
- Preflight checks (Mint 22.x, not root, sudo, disk space, network), a `flock` run lock and a sudo keep-alive.
- An `apt-get -s` removal guard, `DEBIAN_FRONTEND=noninteractive` and `--no-install-recommends`.
- A curated `files/` pack with `managed`/`seed` policies, dated backups and `manifest.tsv`.
- `doctor.sh`, which reports PASS/WARN/FAIL for each check.
- `uninstall.sh`, which replays the manifest; `--system` also handles system files.
- `restore-data.sh`, an explicit helper that previews by default and never deletes.
- New installs:
  - Fresh as the default editor.
  - spotify-client, RustDesk and Grok Bot.
  - Proton VPN with i3 tray support.
  - Bitwarden and Telegram flatpaks, and the RevPDF AppImage.
- Laptop:
  - Membership of the `video` group, so brightness works.
  - A udev rule for the mute LED.
  - WiFi power saving turned off through NetworkManager instead of `sudo iwconfig`.
- `tests/sandbox-test.sh`: 112 checks in a fake HOME and sysroot.

### Changed
- `displaysetup.sh`, `lockscreen.sh` and polybar `launch.sh` pick desktop or laptop mode from the hardware, not the hostname.
- Polybar bars use `${env:MONITOR}`, so each connected monitor gets its own bar.
- autotiling runs from `~/.bin-personal/autotiling.py` with the system `python3-i3ipc`; the `~/i3ipc-venv` venv is gone.
- `disablewifipowermgmt.sh` detects the WiFi interface and never blocks on a sudo prompt.
- Desktop-only i3 lines (Solaar, receiver reset, HDMI audio) moved into the desktop host template.
- The Docker/Audiobookshelf line was dropped from the desktop host template.
- The installer no longer runs a blanket `rsync --delete` restore of `/home/brett`.

### Removed
- epub_to_audiobook, RealVNC, Docker and Audiobookshelf, the Calibre content server.
- mpv, the xfce4 tools, pasystray, pinta and Brave.
- The broken `installflatpaks.sh` and the stale v1 `config`.
- The v1 follow-up notes moved to `docs/`.
