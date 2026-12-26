# Changelog

## Unreleased – desktop TV readability, LightDM greeter, systemd user timers

### Added
- **Desktop 4K TV readability** (`--profile desktop`): idempotent, `--dry-run`-safe, backup-before-edit
  - `/etc/X11/xorg.conf.d/10-hdmi-1080p.conf` prefers `1920x1080` on `HDMI-1`
  - `/etc/default/console-setup` sets `FONTFACE="Terminus"` and `FONTSIZE="16x32"` (`setupcon -f --save-only`)
  - `/etc/default/grub` sets `GRUB_GFXMODE=1280x720` and adds `video=HDMI-A-1:1920x1080@60` (`update-grub`)
  - `fonts-terminus` on the desktop profile
- LightDM GTK greeter drop-in `/etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf` (`Noto Sans 11`, `xft-dpi = 120`). Mint LightDM is kept; SDDM is not installed.
- systemd `--user` timers are first-class: `restore-data.sh` restores `~/.config/systemd` and enables the profile timers; `--restore-timers` restores them on their own. `doctor.sh` checks the expected units.
- `doctor.sh` checks the TV readability files, the greeter drop-in sort order, and the system `python3-i3ipc` package.

### Fixed
- LightDM greeter drop-in sort order: a `99-minti3.conf` name loads *before* Mint's `99_linuxmint.conf` because ASCII `-` sorts before `_`, so Mint's `Ubuntu 11` / `xft-dpi=96` silently overwrote minti3. The drop-in is now `99_minti3.conf`, and a stale `99-minti3.conf` is backed up and removed. Existing `/etc/sddm.conf.d/10-scale.conf` and `10-hidpi.conf` are left alone.

### Changed
- `--restore-cron` remains for leftover crontab dumps; docs now describe systemd user timers as the scheduled-job path.
- autotiling continues to use the apt package `python3-i3ipc` (no `~/i3ipc-venv`).

### Tests
- Sandbox suite: 258 -> 305 checks (TV readability, LightDM drop-in sort order, SDDM drop-ins left alone, systemd timer restore/enable, doctor checks).

## Unreleased – post-VM fixes (branch v2-rebuild)

Found by a clean Linux Mint VM run (48 pass, 5 warn, 0 fail) and the first i3 login.

### Fixed
- **Anki was never installed** on the desktop profile: the official tarball for tag `26.09.5` unpacks into `anki-26.9.5-linux-x86_64.tar/`, but the step did `cd anki-<tag>-linux-x86_64`. It now unpacks into its own folder, finds `install.sh` there and warns (instead of failing silently) if anything is off. `doctor.sh` also accepts `anki` in PATH and the `net.ankiweb.Anki` Flatpak.
- **Polybar** printed `/bin/sh: ... venv/bin/python: not found` on a fresh install. The Gmail module (desktop and laptop configs) now has an `exec-if` guard: hidden and silent until `~/.config/polybar/scripts/venv/bin/python` and `gmail-unread.py` arrive (Syncthing or `restore-data.sh`), then it appears by itself.

### Added
- **Brave** (`brave-browser`) is back as the backup browser (Firefox stays the default): keyring `/etc/apt/keyrings/brave-browser-archive-keyring.gpg`, source `/etc/apt/sources.list.d/brave-browser-release.list`. It is no longer in the dropped list; `doctor.sh` checks it.
- `restore-data.sh --restore-cron` reads the crontab from the restic snapshot (`~/.bin-personal/cron-backup/<user>.cron`, written by the nightly job), falling back to `ULTIMATE-*/user/cron/<user>.cron`.
- `restore-data.sh` symlinks `~/dotfiles/.*` into `~/` (skips `.git`, `.Xauthority`, directories; correct links left alone; anything else backed up as `*.pre-restore-<timestamp>`; preview-only without `--apply`).
- `install.sh` ends a real run by running `doctor.sh` (never fails the install) and its checklist reminds you to run `./restore-data.sh`.
- README quick start installs `git` first (not on a fresh Mint).

### Tests
- Sandbox suite: 208 -> 258 checks (polybar guard, Brave, Anki step incl. the odd folder name, doctor auto-run, dotfile symlinks in preview/apply/backup/idempotency/laptop/restic, restic and ULTIMATE crontab restore).

## Earlier – restore-data.sh upgrade (branch v2-rebuild)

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
