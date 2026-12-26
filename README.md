# minti3 v2

A Linux Mint 22 + i3 setup that installs the **same system on the desktop and the ThinkPad**.
Only real hardware differences are kept apart: brightness and the mute LED on the laptop,
the Logitech receiver and HDMI audio on the desktop.

* One command, safe to run again (idempotent). `--dry-run` shows every step first.
* The laptop/desktop profile is **detected from the hardware** (a battery or the DMI chassis
  type), never from the hostname.
* Every config file it replaces is backed up first. `uninstall.sh` puts the backups back.
* Before installing anything, apt does a dry run. If apt would remove a package, the install stops.
* The display manager stays Mint's LightDM. minti3 writes a greeter drop-in that loads after Mint's `99_linuxmint.conf`.

## Quick start (bare metal)

1. Install **Linux Mint 22.x Cinnamon**, log in, connect to the network, and update once
   (`sudo apt update && sudo apt upgrade`). Reboot if the kernel was updated.
2. Get this repo:
   ```bash
   sudo apt update && sudo apt install -y git     # a fresh Linux Mint does not ship git
   mkdir -p ~/github-repos && cd ~/github-repos
   git clone https://github.com/Sugarcrisp-ui/minti3.git && cd minti3
   git checkout v2-rebuild        # until v2 is merged into main
   ```
3. Preview, then install (as your normal user, **not** with sudo):
   ```bash
   ./install.sh --dry-run          # nothing is changed
   ./install.sh                    # asks once, then runs; sudo password once
   ```
4. The install ends by running `./doctor.sh` for you. Fix anything marked FAIL (re-run `./doctor.sh` any time).
   Its closing checklist also reminds you to run `./restore-data.sh` to bring your personal data back.
5. Log out, choose the **i3** session in the login screen, and log in.

The full install takes roughly 15–30 minutes, depending on the network.
The log is saved to `~/log-files/minti3/install-<date>.log`.

## Options

| Flag | What it does |
|---|---|
| `--profile desktop\|laptop` | Use this profile instead of auto-detecting it |
| `--dry-run` | Print every action and change nothing (no sudo prompt) |
| `--yes`, `-y` | Don't ask for confirmation |
| `--only-files` | Only deploy the config pack under `$HOME` (no apt, no sudo) |
| `--skip-packages` | Do everything except package, app and font downloads |
| `--help` | Show the help |

## What gets installed

**Both machines:**

* **i3 session:** i3, polybar, rofi, dunst, feh, flameshot, the polkit agent (policykit-1-gnome), udiskie, playerctl, copyq, blueman, ibus, Thunar, nm-applet and gnome-keyring
* **Apps (Mint archive):** Firefox (the default browser), Alacritty, VLC (the only video player), qBittorrent, Geany, Meld, micro, Audacity, yt-dlp, restic, rclone, rsnapshot and Timeshift
* **Vendor apt repos:**
  * Warp, the main terminal (your `user_preferences.json` is never touched)
  * VS Code and Sublime Text
  * spotify-client
  * Brave (`brave-browser`, backup browser; Firefox stays the default)
  * Tailscale and Syncthing
  * Proton VPN (repo package sha256-checked, with tray support for i3)
  * Grok Bot
* **GitHub release .debs:**
  * **Fresh** (`fresh-editor`, sha256-checked), set as `EDITOR`/`VISUAL`
  * **RustDesk**, which replaces RealVNC
* **Flatpak:** Bitwarden and Telegram
* **AppImage:** RevPDF, saved to `~/Appimages`, with a menu launcher
* **Built from source:**
  * i3lock-color, installed to `/usr/local`
  * betterlockscreen
  * i3-logout, run from `~/github-repos/i3-logout` with `$mod+x`
* **Fonts:**
  * FiraCode Nerd Font
  * Font Awesome 6.5.2 (Mint's package is only 4.7)
* **autotiling:** the system `python3-i3ipc` apt package plus `~/.bin-personal/autotiling.py` (no `~/i3ipc-venv`)

**Desktop only:**

* Solaar, the Calibre desktop app (no content server), Shotcut and Anki (official tarball from github.com/ankitects/anki, installed to `/usr/local/share/anki` with `/usr/local/bin/anki`, the same way as on your desktop)
* The Logitech receiver reset on `$mod+Shift+u`. It uses a root helper plus a sudo rule that allows only that one command, checked with `visudo -c`.
* The `bt-auto-sbc` user service
* HDMI audio on login, through your own `switchtohdmi.sh`, which minti3 never manages
* **4K TV readability** (`--profile desktop`): Xorg prefers `1920x1080` on `HDMI-1`
  (`/etc/X11/xorg.conf.d/10-hdmi-1080p.conf`), TTY consoles use Terminus `16x32`,
  and GRUB uses `GRUB_GFXMODE=1280x720` plus `video=HDMI-A-1:1920x1080@60`
* LightDM GTK greeter: `Noto Sans 11` and `xft-dpi = 120` in
  `/etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf` (sorts after `99_linuxmint.conf`)
* No idle lock

**Laptop only:**

* `brightnessctl` and `brightness-udev`
* Your user is **added to the `video` group**, so the brightness keys work after one re-login
* A udev rule that makes the F1 mute LED work
* fprintd and bolt
* WiFi power saving turned off through NetworkManager (`wifi.powersave = 2`)
* A `.xprofile` that remaps the Super key
* DPI 120 (set by `displaysetup.sh`)
* The same LightDM greeter drop-in as the desktop (`99_minti3.conf`)

**Dropped, and no longer installed:** epub_to_audiobook, RealVNC, Docker and Audiobookshelf,
the Calibre content server, mpv, the xfce4 tools, pasystray and pinta.
`doctor.sh` warns if any of them are still installed.

## The config pack (`files/`)

| Policy | Meaning | Files |
|---|---|---|
| **managed** | Backed up to `~/.local/share/minti3/backups/<date>/`, then replaced when the content differs | `~/.config/i3/config`, polybar (launcher, both bar configs, scripts), rofi, dunst, alacritty, `~/.bin-personal/{vol-control,displaysetup.sh,lockscreen.sh,freshwrapper.sh,autotiling.py,qbittorrent*}`, plus the profile scripts |
| **seed** | Written only if missing, never overwritten | `~/.config/i3/host-$(hostname).conf` (from `files/<profile>/i3/host.conf`), laptop `~/.xprofile`, the RevPDF launcher |

Machine-specific i3 settings live **only** in `host-$(hostname).conf`, which the shared config
loads with `include`. Laptop-only lines never reach the desktop, and desktop-only lines never
reach the laptop.

Your dotfiles are never edited through a symlink. The `EDITOR` hook line goes only into a
regular `~/.profile` or `~/.bashrc`.

Secrets are **never** part of minti3. That includes the Gmail polybar credentials, restic and
rclone, SSH and API keys. The Gmail module's files reach a new machine through Syncthing
(`~/.config/polybar/scripts`). `doctor.sh` warns until they're there.

## doctor.sh

```bash
./doctor.sh                 # auto-detected profile
./doctor.sh --profile laptop
```

It is read-only and never uses sudo. It prints PASS, WARN or FAIL for each check:

* The i3 config, checked with `i3 -C`, including the host file
* The host file, compared against the template
* The polkit agent and PipeWire
* `vol-control`, `displaysetup.sh`, the polybar config, fonts and autotiling
* Fresh and `EDITOR`, plus every app listed above (including Brave)
* Syncthing and Tailscale
* LightDM greeter drop-in `99_minti3.conf` (and that a stale `99-minti3.conf` is gone)
* systemd `--user` timers for the profile (WARN until `restore-data.sh` brings them back)
* The system `python3-i3ipc` package
* **Laptop:** brightnessctl, membership of the `video` group, the mute-LED udev rule and the WiFi config
* **Desktop:** Solaar, Calibre, Anki (`/usr/local/bin/anki`, `anki` in PATH or the `net.ankiweb.Anki` Flatpak), the receiver-reset rule, bt-auto-sbc, and the 4K TV readability files (Xorg, console-setup, GRUB)
* Leftover dropped packages and a leftover `~/i3ipc-venv`

It exits with status 1 if anything FAILs.

## uninstall.sh

```bash
./uninstall.sh --dry-run          # preview
./uninstall.sh --yes              # restore user files
./uninstall.sh --yes --system     # also restore/remove system files (sudo)
```

It replays `~/.local/share/minti3/manifest.tsv`, newest entry first:

* Replaced files are restored from their backups.
* Created files are removed.
* Removed leftover system files (such as a stale `99-minti3.conf`) are put back from their backups.
* Added lines are taken out again.
* After `--system`, GRUB and the console font are regenerated if minti3 had changed them.

It only does this while a file still holds exactly what minti3 wrote, so your later edits are
kept (`--force` overrides this). Packages, group memberships and apt repos are only *listed*,
never removed automatically.

## restore-data.sh (optional, after a fresh install)

`restore-data.sh` brings your personal data back from your two external drives. It is a **preview by
default**; only `--apply` writes. It never uses `rsync --delete`, and every file it overwrites is first
saved next to it as `*.pre-restore-<timestamp>`.

| Source | Where | Notes |
|---|---|---|
| **restic (primary)** | `/media/$USER/backup/restic-repo` | nightly 03:15 backup; needs the repo password |
| **ULTIMATE (fallback)** | newest `/media/$USER/backup2/ULTIMATE-YYYY-MM-DD` | weekly rsync mirror; also holds leftover crontab dumps (`user/cron/<user>.cron`) |
| plain folder | `--from <home-folder>` | any copy of a home directory |

`--source auto` (the default) uses the restic repo when it exists and falls back to the newest ULTIMATE mirror.

```bash
./restore-data.sh                                   # preview from the best source
./restore-data.sh --apply                           # restore (asks once before writing)
./restore-data.sh --source ultimate --apply         # force the weekly mirror
./restore-data.sh --snapshot 1a2b3c4d --apply       # a specific restic snapshot (default: latest)
./restore-data.sh --only "Documents .ssh" --apply   # just these items
./restore-data.sh --also "Trading" --apply          # add an item to the profile's set
./restore-data.sh --restore-timers --apply          # restore + enable systemd --user timers
./restore-data.sh --restore-cron --apply            # compat: merge leftover crontab lines (desktop)
./restore-data.sh --setup-fstab --apply             # add nofail,noatime mounts for backup/backup2 (desktop)
```

**restic password.** It is not stored in the ULTIMATE mirror. Open Bitwarden, copy the restic repository
password and paste it at the hidden prompt (or put it in `~/.restic-password`, `chmod 600`, or point
`RESTIC_PASSWORD_FILE` at a file). After a successful `--apply` the script offers to save it to
`~/.restic-password` so the nightly backup works straight away (`--save-password` does it without asking).
The password is never echoed, logged or passed on a command line. The repository is opened read-only
(`--no-lock`), so the backup drive is never written to.

**What is restored** (profile auto-detected, override with `--profile desktop|laptop`):

* both profiles: Documents, Pictures, Videos, Desktop, Downloads, Appimages, github-repos, dotfiles,
  `~/.bin-personal` (your custom scripts incl. `switchtohdmi.sh`), `.ssh`, `.gnupg`, `.mozilla`, WebApp launchers
* desktop only: Calibre-Library, Trading, `~/.local/share/Anki2`, `~/.hermes` (memories, topic-memory, state.db*, config.yaml, SOUL.md, auth.json),
  desktop app data in `~/.config`, systemd user timers, optional leftover crontab lines and fstab mounts
* laptop: skips the desktop-only data; Syncthing then brings the shared `~/.config`, `~/.bin-personal` and `~/dotfiles`
* `~/.config`: only app data (rclone, calibre, Meltytech/Shotcut, warp-terminal, polybar/scripts incl. the Gmail module and its venv, qBittorrent, …).
  The v2-managed `i3`, `polybar`, `rofi`, `dunst` and `alacritty` configs and v2-managed `~/.bin-personal` scripts are **not** overwritten
  (unless you pass `--overwrite-managed`); files that already exist and are v2-owned are kept.
* afterwards: **dotfile symlinks.** Every regular file in `~/dotfiles/.*` (not `.git`, `.Xauthority` or directories) is symlinked into `~/`:
  a link that already points at `~/dotfiles/<file>` is left alone (safe to re-run); anything else already at `~/<file>` is first moved to
  `~/<file>.pre-restore-<timestamp>`. The preview only lists what it would link. This replaces running `create-dotfiles-symlinks.sh` by hand
  (note: a symlinked `~/.bashrc` comes from your dotfiles, so the EDITOR hook lives in `~/.bashrc-personal` there; `doctor.sh` accepts either).
* afterwards: `~/.ssh` is set to 700 (private keys and config 600, `*.pub` 644) and `~/.gnupg` to 700 (files 600).

**Scheduled jobs are systemd `--user` timers**, not crontab. They live in `~/.config/systemd/user/`
and log to `journalctl --user`:

* Desktop: `restic-local-daily.timer` (03:15), `restic-offsite-backup.timer` (05:30),
  `ultimate-backup.timer` (Fri 01:00), `proton-backup-cleanup.timer` (12:15) — all `Persistent=true`,
  with `OnFailure=backup-failure-notify@%n` — plus `dimmonitor-night.timer` (21:00) and
  `dimmonitor-morning.timer` (07:00)
* Laptop: `dimmonitor-night.timer` (21:00) and `dimmonitor-morning.timer` (07:00)

A full restore copies `~/.config/systemd` (fill-in only) and then enables the timers that are present.
`--restore-timers` does that even when `--only` skipped systemd. `--restore-cron` is kept so an old
crontab dump can still be merged; new machines should not need it.

Crontab (`--restore-cron`) and fstab (`--setup-fstab`) are never changed without the flag or a confirmation.
The crontab is merged (no duplicate lines, the old one is saved first); fstab entries use UUIDs, `nofail,noatime`,
skip anything already present and keep a dated backup of `/etc/fstab`.

## After install (checklist)

1. **Log out and back in** to the i3 session. On the laptop this also activates the `video` group, so brightness works.
2. **Syncthing:** open http://127.0.0.1:8384 and pair with the other machine. The `~/.config`, `~/.bin-personal` and `~/dotfiles` folders then fill in, including the Gmail polybar module and `switchtohdmi.sh`.
3. **Restore your data:** plug in the backup drives, then
   * Bitwarden: copy the restic repository password;
   * `./restore-data.sh` (preview), then `./restore-data.sh --apply` and paste the password at the hidden prompt
     (let it save `~/.restic-password`); the nightly restic backup then works immediately;
   * `restore-data.sh` also symlinks your `~/dotfiles/.*` into `~/` (existing files are backed up as `*.pre-restore-<timestamp>`).
   * systemd `--user` timers in `~/.config/systemd/user/` are restored and enabled (`--restore-timers` if you skipped that folder).
4. **Sign in** to the apps:
   * Tailscale: `sudo tailscale up`
   * Proton VPN
   * Spotify
   * Bitwarden
   * Telegram
   * Grok Bot
   * RustDesk
   * Warp
5. **Desktop:**
   * `sudo tailscale serve --bg --https=443 ~/Videos/youtube-videos` (see `docs/v1-followup-notes.md`)
   * The backup drives in `/etc/fstab` (UUIDs are in the same notes)
   * Run `betterlockscreen -u <wallpaper>` once
6. **Laptop:**
   * Enrol your fingerprint (`fprintd-enroll`)
   * `sudo systemctl restart NetworkManager`, or reboot, to apply the WiFi power-save setting
7. Run `./doctor.sh` again.

## Layout

```
install.sh  doctor.sh  uninstall.sh  restore-data.sh  VERSION  CHANGELOG.md
lib/common.sh        logging, dry-run, flock, backups, manifest, apt guard, profile detection
lib/packages.sh      every apt package by group (names verified on Mint 22)
scripts/10-core-packages.sh   20-apt-repos.sh   30-third-party-apps.sh   40-source-builds.sh
scripts/50-fonts.sh  60-user-files.sh  70-profile-desktop.sh  70-profile-laptop.sh  80-services.sh
files/shared/  files/desktop/  files/laptop/     the curated config pack
tests/sandbox-test.sh + tests/stubs/             fake HOME + fake sysroot, no real changes
docs/                                            design notes, v1 follow-up notes
```

Run the tests with `tests/sandbox-test.sh`. Lint with
`shellcheck -x install.sh doctor.sh uninstall.sh restore-data.sh lib/*.sh scripts/*.sh`.
