# minti3 v2 – design decisions (agreed with Brett, 2026-12-02)

1. **Two profiles, one shared system.**
   - Shared files live in `files/shared/`.
   - Hardware-specific files live in `files/desktop/` and `files/laptop/`.
   - Machine-specific i3 lines live ONLY in `~/.config/i3/host-$(hostname).conf`. That file is seeded once and never overwritten.
2. **Detect hardware, not names.**
   - A laptop is any machine with a battery or a DMI chassis type of 8, 9, 10, 11, 14, 31 or 32.
   - A docked ThinkPad stays a laptop.
3. **Install from the real source.** Each app is installed the way it's installed on the live desktop today:
   - **Vendor apt repos:** Warp, VS Code, Sublime, Spotify, Brave, Tailscale, Syncthing, Proton VPN and Grok Bot.
   - **GitHub release .debs:** fresh-editor and rustdesk.
   - **Flathub:** Bitwarden and Telegram.
   - **Official tarball:** Anki.
   - **Source builds:** i3lock-color, betterlockscreen and i3-logout.
   - Every URL and key was checked on 2026-12-02.
4. **Never clobber.**
   - Managed files are backed up first.
   - Seeds are created only when missing.
   - Dotfile symlinks are never written through.
   - Secrets are never in the repo.
   - `switchtohdmi.sh` is never managed.
5. **Never remove.**
   - The installer refuses any apt transaction that would remove a package.
   - uninstall lists packages but never removes them.
6. **Display manager:** Mint's LightDM is kept. minti3 writes
   `/etc/lightdm/lightdm-gtk-greeter.conf.d/99_minti3.conf` so it loads after
   `99_linuxmint.conf`. A stale `99-minti3.conf` is removed (`-` sorts before `_`).
   Existing SDDM drop-ins (`10-scale.conf`, `10-hidpi.conf`) are never touched.
7. **Syncthing is part of the design.**
   - `~/.config` (allow-list), `~/.bin-personal` and `~/dotfiles` sync between machines.
   - The pack is the bootstrap for the FIRST machine. Syncthing keeps the second machine identical afterwards.
   - The polybar `*-config.ini` files are Syncthing-ignored, so minti3 installs both bar configs on both machines and `launch.sh` picks one.

## App split

| | Desktop | Laptop |
|---|---|---|
| Shared | everything in README "Both machines" | same |
| Extra | solaar, calibre (no server), shotcut, anki, receiver-reset, bt-auto-sbc, HDMI audio, 4K TV readability (Xorg 1080p, Terminus TTY, GRUB), no idle lock | brightnessctl + video group, mute LED udev, fprintd, bolt, WiFi powersave off, .xprofile, DPI 120 |
| Dropped | epub_to_audiobook, RealVNC, Docker/Audiobookshelf, calibre-server, mpv, xfce4-*, pasystray, pinta | same |

## Known gaps / follow-ups
- The polybar `wifi-ssid` module exists in `laptop-config.ini`, but it isn't in `modules-right` yet. It's left as it is today, pending your decision.
- The gmail polybar module needs files that come through Syncthing, not through minti3.
- The qBittorrent auto-VPN start script isn't part of the pack. Only the watcher and the stop script are.
