#!/usr/bin/env bash
# restore-data.sh – OPTIONAL: bring your personal data back from your external backup drives.
# Never run by install.sh. PREVIEW by default; nothing is written until you pass --apply.
# Never uses rsync --delete. Any file it overwrites is kept as <name>.pre-restore-<timestamp>.
#
#   ./restore-data.sh                                   # preview, auto-detect source + profile
#   ./restore-data.sh --apply                           # really restore
#   ./restore-data.sh --source restic  [--snapshot latest|<id>] [--from <repo>]
#   ./restore-data.sh --source ultimate [--from <backup2 | ULTIMATE-DATE | home-dir>]
#   ./restore-data.sh --profile desktop|laptop          # default: auto-detected (hardware)
#   ./restore-data.sh --only "Documents .ssh" | --also "Some/Folder"   (paths relative to $HOME)
#   ./restore-data.sh --restore-timers                  # restore + enable systemd --user timers
#   ./restore-data.sh --restore-cron                    # desktop: merge leftover crontab lines (compat)
#   ./restore-data.sh --setup-fstab                     # desktop: add nofail mounts for backup/backup2
#   ./restore-data.sh --overwrite-managed               # also replace minti3-managed configs/scripts
#   ./restore-data.sh --save-password --yes             # save the restic password without asking
#
# Sources: restic (primary, /media/$USER/backup/restic-repo, password from Bitwarden ->
# ~/.restic-password) and the weekly rsync mirror ULTIMATE-* (fallback, plain files).
# The password is read hidden, kept only in a 0600 temp file, and never printed or logged.
set -euo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT_DIR/lib/common.sh"

SOURCE=auto FROM='' SNAPSHOT=latest SNAP_HOME_OVERRIDE='' PROFILE=''
APPLY=0 RESTORE_CRON=0 RESTORE_TIMERS=0 SETUP_FSTAB=0 OVERWRITE_MANAGED=0 SAVE_PW=0
ONLY='' ALSO=''
while [ $# -gt 0 ]; do
  case $1 in
    --source) SOURCE=${2:-}; shift 2 ;;
    --from) FROM=${2:-}; shift 2 ;;
    --snapshot) SNAPSHOT=${2:-}; shift 2 ;;
    --snapshot-home) SNAP_HOME_OVERRIDE=${2:-}; shift 2 ;;
    --profile) PROFILE=${2:-}; shift 2 ;;
    --apply) APPLY=1; shift ;;
    --dry-run) APPLY=0; shift ;;
    --yes | -y) ASSUME_YES=1; shift ;;
    --only) ONLY=${2:-}; shift 2 ;;
    --also) ALSO="$ALSO ${2:-}"; shift 2 ;;
    --restore-cron) RESTORE_CRON=1; shift ;;
    --restore-timers) RESTORE_TIMERS=1; shift ;;
    --setup-fstab) SETUP_FSTAB=1; shift ;;
    --overwrite-managed) OVERWRITE_MANAGED=1; shift ;;
    --save-password) SAVE_PW=1; shift ;;
    -h | --help) sed -n '2,20p' "$0"; exit 0 ;;
    *) die "Unknown option: $1 (see --help)" ;;
  esac
done

minti3_init_paths
preflight_not_root
case $SOURCE in auto | restic | ultimate) ;; *) die "--source must be auto, restic or ultimate" ;; esac
[ -n "$PROFILE" ] || PROFILE=$(detect_profile)
case $PROFILE in desktop | laptop) ;; *) die "--profile must be desktop or laptop" ;; esac
command -v rsync >/dev/null 2>&1 || die "rsync is required (sudo apt install rsync)."

ME=$(id -un)
MEDIA=${MINTI3_MEDIA_DIR:-/media/$ME}
STAMP=$(date +%Y%m%d-%H%M%S)
STAGE='' PWTMP='' CRON_TMP='' CRON_FILE='' CRON_SRC='' PWFILE='' PW_PROMPTED=0 ULT_ROOT='' SRC_HOME='' SNAP_HOME='' REPO=''
MODE_NAME=''

cleanup() {
  [ -z "$PWTMP" ] || rm -f -- "$PWTMP"
  [ -z "$CRON_TMP" ] || rm -f -- "$CRON_TMP"
  if [ -n "$STAGE" ] && [ -d "$STAGE" ]; then chmod -R u+rwX -- "$STAGE" 2>/dev/null || true; rm -rf -- "$STAGE"; fi
  [ -z "${DL_DIR:-}" ] || rm -rf -- "$DL_DIR"
  return 0
}
trap cleanup EXIT

# ------------------------------------------------------------ what to restore ----
# Paths relative to $HOME. Same folders the nightly restic job and ultimatebackup.sh cover.
ITEMS_SHARED=(
  Documents Pictures Videos Desktop Downloads Appimages github-repos dotfiles
  .bin-personal .ssh .gnupg .mozilla .local/share/applications
  # app data under ~/.config that Syncthing does NOT carry (see ~/.config/.stignore)
  .config/rclone .config/Code .config/sublime-text .config/sublime-merge .config/vlc
  .config/copyq .config/geany .config/fresh .config/micro .config/flameshot .config/gh
  .config/rustdesk .config/spotify .config/qBittorrent .config/Proton ".config/Proton Mail"
  # fill-in-only (never replace what minti3 or Syncthing already put there)
  .config/warp-terminal .config/polybar/scripts .config/systemd .config/autostart
  .config/betterlockscreen .config/i3-logout .config/bluetooth-connect
)
ITEMS_DESKTOP=(
  Calibre-Library Trading .local/share/Anki2
  .hermes/memories .hermes/topic-memory .hermes/state.db .hermes/state.db-shm .hermes/state.db-wal
  .hermes/config.yaml .hermes/SOUL.md .hermes/auth.json
  .config/calibre .config/Meltytech .config/solaar
)
ITEMS_MANAGED_EXTRA=(.config/i3 .config/polybar .config/rofi .config/dunst .config/alacritty)

# keep = only add what is missing (rsync --ignore-existing); merge = overwrite, old copy kept
item_mode() {
  case $1 in
    .config/warp-terminal | .config/polybar/scripts | .config/systemd | .config/autostart | \
    .config/betterlockscreen | .config/i3-logout | .config/bluetooth-connect | .local/share/applications) echo keep ;;
    *) echo merge ;;
  esac
}

build_items() {
  ITEMS=()
  if [ -n "$ONLY" ]; then
    read -r -a ITEMS <<<"$ONLY"
  else
    ITEMS=("${ITEMS_SHARED[@]}")
    [ "$PROFILE" = desktop ] && ITEMS+=("${ITEMS_DESKTOP[@]}")
    [ "$OVERWRITE_MANAGED" = 1 ] && ITEMS+=("${ITEMS_MANAGED_EXTRA[@]}")
  fi
  if [ -n "${ALSO// /}" ]; then local a; read -r -a _also <<<"$ALSO"; for a in "${_also[@]}"; do ITEMS+=("$a"); done; fi
  local i
  for i in "${ITEMS[@]}"; do
    case $i in /* | .. | ../* | */../* | */.. | '') die "Unsupported path (must be relative to \$HOME, no '..'): '$i'" ;; esac
  done
}

# ------------------------------------------------------------ source detection ----
is_restic_repo() { [ -f "$1/config" ] && [ -d "$1/keys" ] && [ -d "$1/snapshots" ]; }

newest_ultimate() { # newest ULTIMATE-* directory under $1 (empty if none)
  local d best=''
  for d in "$1"/ULTIMATE-*; do [ -d "$d" ] && best=$d; done   # glob sorts by name = by date
  printf '%s' "$best"
}

# Fills ULT_ROOT (the ULTIMATE-DATE dir, or '' for a plain home dir) and SRC_HOME.
resolve_ultimate() {
  local p=$1 n
  [ -d "$p" ] || die "Not a directory: $p"
  p=$(cd -- "$p" && pwd)
  if [ ! -d "$p/user/home" ]; then
    n=$(newest_ultimate "$p")
    [ -z "$n" ] || p=$n
  fi
  if [ -d "$p/user/home" ]; then
    ULT_ROOT=$p
    if [ -d "$p/user/home/$ME" ]; then SRC_HOME="$p/user/home/$ME"
    else
      local homes=() h
      for h in "$p"/user/home/*/; do [ -d "$h" ] && homes+=("${h%/}"); done
      [ "${#homes[@]}" -eq 1 ] || die "Cannot tell which home to use in $p/user/home (found ${#homes[@]}); pass --from <that home dir>."
      SRC_HOME=${homes[0]}
    fi
  else
    ULT_ROOT=''; SRC_HOME=$p      # a plain copy of a home folder (v2.0 behaviour)
  fi
  [ "$SRC_HOME" != "$HOME" ] || die "The backup source must not be your live home folder."
}

resolve_source() {
  local r="$MEDIA/backup/restic-repo"
  if [ "$SOURCE" = auto ]; then
    if [ -n "$FROM" ]; then
      if is_restic_repo "$FROM"; then SOURCE=restic; else SOURCE=ultimate; fi
    elif is_restic_repo "$r" && command -v restic >/dev/null 2>&1; then SOURCE=restic
    elif [ -n "$(newest_ultimate "$MEDIA/backup2")" ]; then SOURCE=ultimate
    elif is_restic_repo "$r"; then die "Found $r but restic is not installed (sudo apt install restic), and no ULTIMATE-* mirror under $MEDIA/backup2."
    else die "No backup found: looked for $r and $MEDIA/backup2/ULTIMATE-*. Plug in/mount the drives or use --from."
    fi
  fi
  if [ "$SOURCE" = restic ]; then
    command -v restic >/dev/null 2>&1 || die "restic is not installed (sudo apt install restic)."
    REPO=${FROM:-$r}
    is_restic_repo "$REPO" || die "Not a restic repository: $REPO"
    MODE_NAME="restic repo $REPO (snapshot $SNAPSHOT)"
  else
    resolve_ultimate "${FROM:-$MEDIA/backup2}"
    if [ -n "$ULT_ROOT" ]; then MODE_NAME="ULTIMATE mirror $ULT_ROOT"; else MODE_NAME="plain home backup $SRC_HOME"; fi
  fi
}

# ------------------------------------------------------------ restic helpers ----
ask() { # ask "question [y/N]" default(y|n)   (--yes answers yes)
  [ "$ASSUME_YES" = 1 ] && return 0
  local r=''
  printf '%s ' "$1" >&2
  read -r r || r=''
  case ${r:-$2} in y | Y | yes | YES) return 0 ;; *) return 1 ;; esac
}

R() { restic --no-lock -r "$REPO" --password-file "$PWFILE" "$@"; }

setup_restic_password() {
  if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
    [ -r "$RESTIC_PASSWORD_FILE" ] || die "RESTIC_PASSWORD_FILE is set but not readable."
    PWFILE=$RESTIC_PASSWORD_FILE
  elif [ -r "$HOME/.restic-password" ]; then
    PWFILE="$HOME/.restic-password"
  else
    local pw=''
    info "No ~/.restic-password yet. Open Bitwarden and copy your restic repository password."
    read -rsp "Restic repository password (hidden): " pw || true
    printf '\n' >&2
    [ -n "$pw" ] || die "No password entered."
    PWTMP=$(umask 077 && mktemp "${TMPDIR:-/tmp}/minti3-restic-pw.XXXXXX")
    ( umask 077; printf '%s\n' "$pw" >"$PWTMP" )
    pw=''
    PWFILE=$PWTMP; PW_PROMPTED=1
  fi
}

maybe_save_password() {
  [ "$PW_PROMPTED" = 1 ] || return 0
  if [ "$APPLY" != 1 ]; then note "preview: the password was not saved (use --apply to save it to ~/.restic-password)"; return 0; fi
  [ ! -e "$HOME/.restic-password" ] || return 0
  if [ "$SAVE_PW" = 1 ] || { [ "$ASSUME_YES" != 1 ] && ask "Save it to ~/.restic-password (chmod 600) so the nightly restic backup works right away? [Y/n]" y; }; then
    ( umask 077; cat -- "$PWFILE" >"$HOME/.restic-password" )
    chmod 600 -- "$HOME/.restic-password"
    ok "saved ~/.restic-password (mode 600)"
  else
    note "not saved; create ~/.restic-password yourself before the nightly backup runs"
  fi
}

# Home directory the snapshot was taken from (restic stores absolute paths).
detect_snapshot_home() {
  [ -z "$SNAP_HOME_OVERRIDE" ] || { SNAP_HOME=${SNAP_HOME_OVERRIDE%/}; return 0; }
  local json p re='^(.+)/(Documents|Pictures|Videos|Desktop|Downloads|Calibre-Library|Trading|github-repos|dotfiles|Appimages|\.bin-personal|\.ssh|\.gnupg|\.mozilla|\.config|\.hermes|\.local/share/applications|\.local/share/Anki2)(/.*)?$'
  json=$(R snapshots "$SNAPSHOT" --json 2>/dev/null) || return 1
  while IFS= read -r p; do
    p=${p//\"/}
    if [[ $p =~ $re ]]; then SNAP_HOME=${BASH_REMATCH[1]}; return 0; fi
  done < <(grep -oE '"/[^"]*"' <<<"$json" || true)
  return 1
}

prepare_restic() {
  setup_restic_password
  local out
  if ! out=$(R snapshots "$SNAPSHOT" 2>&1); then
    err "Cannot open the restic repository or snapshot '$SNAPSHOT':"
    printf '%s\n' "$out" | tail -n 4 >&2
    die "Check the password (Bitwarden), the drive, and the --snapshot value."
  fi
  ok "restic repo opened; snapshot $SNAPSHOT found"
  printf '%s\n' "$out" | tail -n 4 | sed 's/^/     /'
  detect_snapshot_home || die "Could not work out the home folder inside the snapshot; pass --snapshot-home /home/<user>."
  note "snapshot home folder: $SNAP_HOME  ->  restoring into $HOME"
  maybe_save_password
}

# ------------------------------------------------------------ merging ----
# Existing minti3-managed ~/.bin-personal files are excluded so fresh v2 scripts stay;
# everything else in .bin-personal (switchtohdmi.sh, your own scripts) is restored.
BIN_EXCLUDES=()
build_bin_excludes() {
  BIN_EXCLUDES=()
  [ "$OVERWRITE_MANAGED" != 1 ] || return 0
  local dst rel
  while IFS='|' read -r _ dst _ _; do
    case $dst in "$HOME/.bin-personal/"*)
      rel=${dst#"$HOME"/}
      if [ -e "$dst" ]; then BIN_EXCLUDES+=("--exclude=/$rel"); fi ;;
    esac
  done < <(minti3_file_map "$PROFILE")
  return 0
}

RSYNC_BASE=(-a --human-readable --exclude=.cache/ '--exclude=*.sync-conflict-*' --exclude=.stversions/)
TOTAL_FILES=0 KEPT_FOR_V2=0

# merge_item SRC_ROOT REL  (SRC_ROOT/REL is a file or dir; result goes to $HOME/REL)
merge_item() {
  local root=$1 rel=$2 src mode opts n parent
  src="$root/$rel"
  if [ ! -e "$src" ] && [ ! -L "$src" ]; then note "not in backup: $rel"; return 0; fi
  mode=$(item_mode "$rel")
  parent=$(dirname -- "$rel")
  opts=("${RSYNC_BASE[@]}")
  if [ "$mode" = keep ]; then opts+=(--ignore-existing); else opts+=(--backup "--suffix=.pre-restore-$STAMP"); fi
  [ "$rel" != .bin-personal ] || opts+=("${BIN_EXCLUDES[@]}")
  [ "$rel" != .bin-personal ] || KEPT_FOR_V2=${#BIN_EXCLUDES[@]}
  if [ "$APPLY" = 1 ]; then
    mkdir -p -- "$HOME/$parent"
    rsync "${opts[@]}" -- "$src" "$HOME/$parent/"
    note "restored: $rel ($mode)"
  else
    n=$(rsync "${opts[@]}" --dry-run --itemize-changes -- "$src" "$HOME/$parent/" | grep -c '^[<>c]f' || true)
    note "$rel: $n file(s) would be copied or updated ($mode)"
    TOTAL_FILES=$((TOTAL_FILES + n))
  fi
}

restore_from_ultimate() {
  local rel
  for rel in "${ITEMS[@]}"; do merge_item "$SRC_HOME" "$rel"; done
}

restore_from_restic() {
  local rel stagepath cnt
  if [ "$APPLY" = 1 ]; then
    mkdir -p -- "$STATE_DIR"
    STAGE=$(mktemp -d "$STATE_DIR/restore-stage.XXXXXX")
    chmod 700 -- "$STAGE"
  fi
  for rel in "${ITEMS[@]}"; do
    if [ "$APPLY" = 1 ]; then
      R restore "$SNAPSHOT" --target "$STAGE" --include "$SNAP_HOME/$rel" >/dev/null || die "restic restore failed for $rel"
      stagepath="$STAGE$SNAP_HOME"
      merge_item "$stagepath" "$rel"
      # one item at a time keeps the temporary space needed small
      chmod -R u+rwX -- "$STAGE" 2>/dev/null || true
      find "$STAGE" -mindepth 1 -delete
    else
      cnt=$(R ls -q "$SNAPSHOT" "$SNAP_HOME/$rel" 2>/dev/null | grep -c . || true)
      if [ "$cnt" -gt 0 ]; then note "$rel: $cnt entr(ies) in the snapshot would be restored ($(item_mode "$rel"))"
      else note "not in snapshot: $rel"; fi
    fi
  done
}

# ------------------------------------------------------------ post-restore ----
fix_perms() {
  local d
  for d in .ssh .gnupg; do
    [ -d "$HOME/$d" ] || continue
    case " ${ITEMS[*]} " in *" $d "*) ;; *) continue ;; esac
    if [ "$APPLY" != 1 ]; then note "would fix permissions on ~/$d (dir 700, files 600, *.pub 644)"; continue; fi
    chmod 700 -- "$HOME/$d"
    find "$HOME/$d" -mindepth 1 -type d -exec chmod 700 {} +
    find "$HOME/$d" -type f -exec chmod 600 {} +
    if [ "$d" = .ssh ]; then find "$HOME/$d" -type f -name '*.pub' -exec chmod 644 {} +; fi
    note "fixed permissions on ~/$d"
  done
}

# The nightly restic job dumps `crontab -l` to this file (inside ~/.bin-personal, which both
# restic and ULTIMATE already back up). Path relative to $HOME; see README "Backing up the crontab".
CRON_BACKUP_REL=".bin-personal/cron-backup/$ME.cron"

# Sets CRON_FILE (path to read) and CRON_SRC (human label), or leaves CRON_FILE empty.
# restic: the crontab dump inside the snapshot first, then the newest ULTIMATE-* mirror.
# ULTIMATE: user/cron/<user>.cron (what ultimatebackup.sh writes), then the dump in the mirrored home.
find_cron_file() {
  CRON_FILE='' CRON_SRC=''
  local root=$ULT_ROOT f c
  if [ "$SOURCE" = restic ]; then
    CRON_TMP=$(mktemp "${TMPDIR:-/tmp}/minti3-cron.XXXXXX")
    if R dump "$SNAPSHOT" "$SNAP_HOME/$CRON_BACKUP_REL" >"$CRON_TMP" 2>/dev/null && [ -s "$CRON_TMP" ]; then
      CRON_FILE=$CRON_TMP CRON_SRC="restic snapshot $SNAPSHOT: $SNAP_HOME/$CRON_BACKUP_REL"
      return 0
    fi
    rm -f -- "$CRON_TMP"; CRON_TMP=''
    note "no crontab dump (~/$CRON_BACKUP_REL) in the restic snapshot; looking for an ULTIMATE-* mirror"
  fi
  [ -n "$root" ] || root=$(newest_ultimate "$MEDIA/backup2")
  if [ -n "$root" ]; then
    f="$root/user/cron/$ME.cron"
    if [ -f "$f" ]; then CRON_FILE=$f CRON_SRC=$f; return 0; fi
    local all=()
    for c in "$root"/user/cron/*.cron; do [ -f "$c" ] && all+=("$c"); done
    if [ "${#all[@]}" -eq 1 ]; then CRON_FILE=${all[0]} CRON_SRC=${all[0]}; return 0; fi
  fi
  if [ -n "$SRC_HOME" ] && [ -f "$SRC_HOME/$CRON_BACKUP_REL" ]; then
    CRON_FILE="$SRC_HOME/$CRON_BACKUP_REL" CRON_SRC="$SRC_HOME/$CRON_BACKUP_REL"
  fi
  return 0
}

# systemd --user timers are first-class. Expected units (from Brett's live machines):
#   desktop: restic-local-daily, restic-offsite-backup, ultimate-backup,
#            proton-backup-cleanup, dimmonitor-night/morning, backup-failure-notify@
#   laptop:  dimmonitor-night/morning
timer_units() {
  case $PROFILE in
    desktop) printf '%s\n' restic-local-daily.timer restic-offsite-backup.timer ultimate-backup.timer proton-backup-cleanup.timer dimmonitor-night.timer dimmonitor-morning.timer backup-failure-notify@.service ;;
    laptop) printf '%s\n' dimmonitor-night.timer dimmonitor-morning.timer ;;
  esac
}

# Copy ~/.config/systemd/user units from the backup source when --restore-timers
# (or a full restore that already includes .config/systemd). Never deletes.
restore_timer_units() {
  local src_root=$1 unit src dst
  mkdir -p -- "$HOME/.config/systemd/user"
  while IFS= read -r unit; do
    [ -n "$unit" ] || continue
    src="$src_root/.config/systemd/user/$unit"
    dst="$HOME/.config/systemd/user/$unit"
    if [ ! -e "$src" ] && [ ! -L "$src" ]; then
      # also accept a matching .service next to a .timer
      note "timer unit not in backup: $unit"
      continue
    fi
    if [ -e "$dst" ] && cmp -s -- "$src" "$dst"; then note "timer unit unchanged: $unit"; continue; fi
    if [ "$APPLY" != 1 ]; then
      if [ -e "$dst" ]; then note "preview: would update ~/.config/systemd/user/$unit (old kept as *.pre-restore-$STAMP)"
      else note "preview: would restore ~/.config/systemd/user/$unit"; fi
      continue
    fi
    if [ -e "$dst" ]; then cp -a -- "$dst" "$dst.pre-restore-$STAMP"; fi
    cp -a -- "$src" "$dst"
    note "restored timer unit: $unit"
    # matching service for a timer
    case $unit in
      *.timer)
        svc=${unit%.timer}.service
        if [ -e "$src_root/.config/systemd/user/$svc" ]; then
          if [ -e "$HOME/.config/systemd/user/$svc" ]; then
            cmp -s -- "$src_root/.config/systemd/user/$svc" "$HOME/.config/systemd/user/$svc" ||
              cp -a -- "$HOME/.config/systemd/user/$svc" "$HOME/.config/systemd/user/$svc.pre-restore-$STAMP"
          fi
          cp -a -- "$src_root/.config/systemd/user/$svc" "$HOME/.config/systemd/user/$svc"
          note "restored timer unit: $svc"
        fi
        ;;
    esac
  done < <(timer_units)
}

enable_timer_units() {
  local unit
  if [ "$APPLY" != 1 ]; then note "preview: would daemon-reload and enable restored user timers"; return 0; fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    warn "No systemd user session; enable timers later with: systemctl --user enable --now <timer>"
    return 0
  fi
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  while IFS= read -r unit; do
    case $unit in *.timer) ;; *) continue ;; esac
    [ -f "$HOME/.config/systemd/user/$unit" ] || continue
    if systemctl --user enable --now "$unit" >/dev/null 2>&1; then note "enabled user timer: $unit"
    else warn "could not enable $unit"; fi
  done < <(timer_units)
}

timers_section() {
  info "systemd user timers"
  local timers_wanted=0
  case " ${ITEMS[*]} " in *" .config/systemd "*) timers_wanted=1 ;; esac
  [ "$RESTORE_TIMERS" = 1 ] && timers_wanted=1
  if [ "$timers_wanted" != 1 ]; then
    note "timers not in this restore set (add --restore-timers, or restore .config/systemd)"
    return 0
  fi
  if [ "$SOURCE" = restic ]; then
    if [ "$APPLY" = 1 ] && [ "$RESTORE_TIMERS" = 1 ]; then
      case " ${ITEMS[*]} " in
        *" .config/systemd "*) ;; # already merged with the rest of the restore
        *)
          mkdir -p -- "$STATE_DIR"
          [ -n "$STAGE" ] || { STAGE=$(mktemp -d "$STATE_DIR/restore-stage.XXXXXX"); chmod 700 -- "$STAGE"; }
          R restore "$SNAPSHOT" --target "$STAGE" --include "$SNAP_HOME/.config/systemd" >/dev/null ||
            die "restic restore failed for .config/systemd"
          restore_timer_units "$STAGE$SNAP_HOME"
          chmod -R u+rwX -- "$STAGE" 2>/dev/null || true
          find "$STAGE" -mindepth 1 -delete
          ;;
      esac
    elif [ "$APPLY" != 1 ]; then
      note "preview: systemd user timers would be restored from the restic snapshot (~/.config/systemd)"
    fi
  elif [ -n "$SRC_HOME" ]; then
    restore_timer_units "$SRC_HOME"
  fi
  local unit found=0
  while IFS= read -r unit; do
    [ -f "$HOME/.config/systemd/user/$unit" ] && found=1 && note "present: $unit"
  done < <(timer_units)
  [ "$found" = 1 ] || note "no expected user timer units in $HOME/.config/systemd/user yet"
  enable_timer_units
}

cron_section() {
  info "Crontab (legacy compatibility)"
  note "scheduled jobs now live in systemd --user timers; --restore-cron only merges leftover crontab lines"
  if [ "$PROFILE" != desktop ]; then note "laptop profile: backup crons are not restored (they belong to the desktop)"; return 0; fi
  find_cron_file
  local f=$CRON_FILE
  if [ -z "$f" ]; then
    [ "$RESTORE_CRON" = 0 ] || warn "--restore-cron: no saved crontab found (restic: ~/$CRON_BACKUP_REL in the snapshot; ULTIMATE: user/cron/$ME.cron)."
    return 0
  fi
  local lines; lines=$(grep -cvE '^[[:space:]]*(#|$)' "$f" || true)
  note "crontab in backup: $CRON_SRC ($lines active line(s))"
  if [ "$RESTORE_CRON" = 0 ]; then
    if [ "$APPLY" = 1 ] && [ -t 0 ] && ask "Merge this crontab into your user crontab? [y/N]" n; then RESTORE_CRON=1
    else note "not restored (add --restore-cron to merge it)"; return 0; fi
  fi
  grep -vE '^[[:space:]]*(#|$)' "$f" | grep -viE 'pass(word|wd)?=|token|secret|api[_-]?key' | sed 's/^/       | /' || true
  if [ "$APPLY" != 1 ]; then note "preview: would merge these lines into your crontab (existing lines kept, duplicates skipped)"; return 0; fi
  command -v crontab >/dev/null 2>&1 || { warn "crontab command not found; skipped"; return 0; }
  ask "Install/merge the crontab now? [y/N]" n || { note "crontab left alone"; return 0; }
  mkdir -p -- "$STATE_DIR"
  local cur new; cur=$(mktemp); new=$(mktemp)
  crontab -l >"$cur" 2>/dev/null || true
  if [ -s "$cur" ]; then ( umask 077; cp -- "$cur" "$STATE_DIR/crontab.pre-restore-$STAMP" ); fi
  cp -- "$cur" "$new"
  local line
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    grep -qxF -- "$line" "$cur" || printf '%s\n' "$line" >>"$new"
  done <"$f"
  crontab "$new" && ok "crontab merged (previous one saved in $STATE_DIR if it existed)"
  rm -f -- "$cur" "$new"
}

# ~/dotfiles/.* -> symlinks in $HOME (same rules as create-dotfiles-symlinks.sh, but safe):
# skips ., .., .git, .Xauthority and directories; a correct symlink is left alone;
# anything else already at the destination is moved to <name>.pre-restore-<timestamp> first.
dotfile_names() { # prints candidate file names (one per line) from the live and backed-up dotfiles
  local d f n seen=$'\n' out=''
  local dirs=("$HOME/dotfiles")
  [ -z "$SRC_HOME" ] || dirs+=("$SRC_HOME/dotfiles")
  for d in "${dirs[@]}"; do
    [ -d "$d" ] || continue
    for f in "$d"/.[!.]* "$d"/..?*; do
      [ -e "$f" ] || [ -L "$f" ] || continue
      [ -d "$f" ] && continue
      n=${f##*/}
      case $n in . | .. | .git | .Xauthority) continue ;; esac
      case $seen in *$'\n'"$n"$'\n'*) continue ;; esac
      seen+="$n"$'\n'; out+="$n"$'\n'
    done
  done
  if [ "$APPLY" != 1 ] && [ "$SOURCE" = restic ] && [ -n "$SNAP_HOME" ]; then   # preview: ask the snapshot
    local t p
    while read -r t p; do
      case $t in -*) ;; *) continue ;; esac
      n=${p##*/}
      [ "$p" = "$SNAP_HOME/dotfiles/$n" ] || continue
      case $n in .git | .Xauthority) continue ;; .[!.]* | ..?*) ;; *) continue ;; esac
      case $seen in *$'\n'"$n"$'\n'*) continue ;; esac
      seen+="$n"$'\n'; out+="$n"$'\n'
    done < <(R ls --long "$SNAPSHOT" "$SNAP_HOME/dotfiles" 2>/dev/null | awk 'NF>=7 {print substr($1,1,1), $NF}')
  fi
  printf '%s' "$out"
}

dotfiles_section() {
  case " ${ITEMS[*]} " in *" dotfiles "*) ;; *) return 0 ;; esac
  info "Dotfile symlinks (~/dotfiles/.* -> ~/)"
  local names n dst tgt bak made=0 kept=0
  names=$(dotfile_names)
  if [ -z "$names" ]; then note "no dotfiles found in ~/dotfiles (or the backup); nothing to link"; return 0; fi
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    dst="$HOME/$n"; tgt="$HOME/dotfiles/$n"
    if [ -L "$dst" ] && [ -e "$tgt" ] && [ "$(readlink -f -- "$dst")" = "$(readlink -f -- "$tgt")" ]; then
      note "already linked: ~/$n"; kept=$((kept + 1)); continue
    fi
    bak="$dst.pre-restore-$STAMP"
    if [ "$APPLY" != 1 ]; then
      if [ -e "$dst" ] || [ -L "$dst" ]; then note "preview: would back up ~/$n to ~/$n.pre-restore-$STAMP, then symlink ~/$n -> ~/dotfiles/$n"
      else note "preview: would symlink ~/$n -> ~/dotfiles/$n"; fi
      made=$((made + 1)); continue
    fi
    if [ ! -e "$tgt" ] && [ ! -L "$tgt" ]; then warn "$HOME/dotfiles/$n is not there; skipped"; continue; fi
    if [ -e "$dst" ] || [ -L "$dst" ]; then
      mv -- "$dst" "$bak"
      note "backed up ~/$n -> ~/$n.pre-restore-$STAMP"
    fi
    ln -s -- "$tgt" "$dst"
    note "linked ~/$n -> ~/dotfiles/$n"
    made=$((made + 1))
  done <<<"$names"
  if [ "$APPLY" = 1 ]; then ok "dotfile symlinks: $made created, $kept already correct"
  else note "preview: $made symlink(s) would be created, $kept already correct"; fi
}

fstab_section() {
  info "External drive mounts (/etc/fstab)"
  if [ "$PROFILE" != desktop ]; then note "laptop profile: not touching /etc/fstab"; return 0; fi
  local fstab=${MINTI3_FSTAB:-/etc/fstab} name mp dev uuid fst opts line
  local new=()
  for name in backup backup2; do
    mp="$MEDIA/$name"
    dev=$(findmnt -n -o SOURCE "$mp" 2>/dev/null || true)
    if [ -z "$dev" ]; then warn "$mp is not mounted; plug the drive in, mount it, and re-run --setup-fstab."; continue; fi
    uuid=''; fst=''
    read -r uuid fst < <(lsblk -rno UUID,FSTYPE "$dev" 2>/dev/null | head -n1) || true
    [ -n "$uuid" ] || uuid=$(blkid -s UUID -o value "$dev" 2>/dev/null || true)
    [ -n "$fst" ] || fst=$(blkid -s TYPE -o value "$dev" 2>/dev/null || true)
    if [ -z "$uuid" ] || [ -z "$fst" ]; then warn "could not read UUID/filesystem of $dev for $mp; skipped."; continue; fi
    case $fst in ext4 | ext3 | xfs | btrfs) opts=defaults,nofail,noatime ;; *) warn "$mp is $fst; add it to fstab manually (only Linux filesystems are automated)."; continue ;; esac
    if awk -v u="UUID=$uuid" -v m="$mp" '!/^[[:space:]]*#/ && ($1==u || $2==m) {f=1} END{exit !f}' "$fstab" 2>/dev/null; then
      note "already in fstab: $mp (UUID=$uuid)"; continue
    fi
    line="UUID=$uuid $mp $fst $opts 0 2"
    new+=("$line")
    note "would add: $line"
  done
  [ "${#new[@]}" -gt 0 ] || { note "nothing to add"; return 0; }
  if [ "$APPLY" != 1 ]; then note "preview only; re-run with --apply --setup-fstab to write them"; return 0; fi
  ask "Append the line(s) above to $fstab (a backup is made first)? [y/N]" n || { note "fstab left alone"; return 0; }
  as_root cp -a -- "$fstab" "$fstab.minti3-bak-$STAMP"
  { printf '# added by minti3 restore-data.sh %s\n' "$STAMP"; printf '%s\n' "${new[@]}"; } | as_root tee -a "$fstab" >/dev/null
  ok "fstab updated (backup: $fstab.minti3-bak-$STAMP). Test with: sudo findmnt --verify"
}

# ------------------------------------------------------------ main ----
build_items
resolve_source
[ "$APPLY" != 1 ] || minti3_lock

say "restore-data: $MODE_NAME"
say "  into $HOME   profile: $PROFILE   $([ "$APPLY" = 1 ] && echo 'APPLY' || echo 'PREVIEW only – add --apply to restore')"
if [ "$PROFILE" = laptop ]; then
  note "laptop: skipping desktop-only data (Calibre-Library, Trading, ~/.local/share/Anki2, ~/.hermes, backup crons, fstab mounts)."
  note "laptop: dimmonitor user timers are restored with ~/.config/systemd."
  note "Syncthing will bring the shared ~/.config, ~/.bin-personal and ~/dotfiles once paired."
fi
if [ "$APPLY" = 1 ] && [ "$ASSUME_YES" != 1 ] && [ -t 0 ]; then
  ask "Restore into $HOME now? Overwritten files are kept as *.pre-restore-$STAMP. [y/N]" n || die "Cancelled; nothing changed."
fi

build_bin_excludes
info "Data (${#ITEMS[@]} item(s))"
if [ "$SOURCE" = restic ]; then
  prepare_restic
  restore_from_restic
else
  restore_from_ultimate
fi
[ "$APPLY" = 1 ] || note "preview total: $TOTAL_FILES file(s) would change (restic preview lists snapshot entries instead)"
[ "$KEPT_FOR_V2" -eq 0 ] || note "kept $KEPT_FOR_V2 minti3-managed script(s) in ~/.bin-personal as installed (use --overwrite-managed to replace)"

dotfiles_section
fix_perms
timers_section
cron_section
[ "$SETUP_FSTAB" = 0 ] || fstab_section

say
if [ "$APPLY" = 1 ]; then
  ok "Restore complete. Overwritten files were kept as *.pre-restore-$STAMP (find them with: find ~ -name '*.pre-restore-$STAMP')"
  note "Next: log out/in, run ./doctor.sh, and sign in to apps (rclone/syncthing may need a restart)."
else
  ok "Preview complete – nothing was changed."
fi
