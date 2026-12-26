# shellcheck shell=bash
# shellcheck disable=SC2034  # variables are used by the scripts that source this file
# lib/common.sh – shared helpers for install.sh / uninstall.sh / doctor.sh (minti3 v2).
# Sourced, never executed. Patterns adapted from the Tilewright i3 Setup Kit v0.1.9.
#
# Test hooks (used by tests/sandbox-test.sh, harmless otherwise):
#   MINTI3_OS_RELEASE     os-release file            (default /etc/os-release)
#   MINTI3_SYSROOT        prefix for system files    (default "", i.e. /)
#   MINTI3_DMI_DIR        DMI dir                    (default /sys/class/dmi/id)
#   MINTI3_POWER_DIR      power_supply dir           (default /sys/class/power_supply)
#   MINTI3_HOSTNAME       hostname override          (default `hostname`)
#   MINTI3_MIN_FREE_MB    free-space requirement     (default 4000)

MINTI3_VERSION="2.0.0"

# ---------------------------------------------------------------- output ----
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_R=$'\e[31m'; C_G=$'\e[32m'; C_Y=$'\e[33m'; C_B=$'\e[34m'; C_0=$'\e[0m'
else
  C_R=''; C_G=''; C_Y=''; C_B=''; C_0=''
fi
say()  { printf '%s\n' "${1:-}"; }
info() { printf '%s==>%s %s\n' "$C_B" "$C_0" "$*"; }
ok()   { printf '%s ok%s  %s\n' "$C_G" "$C_0" "$*"; }
note() { printf '     %s\n' "$*"; }
warn() { printf '%swarn%s %s\n' "$C_Y" "$C_0" "$*" >&2; WARNINGS+=("$*"); }
err()  { printf '%sERROR%s %s\n' "$C_R" "$C_0" "$*" >&2; }
die()  { err "$*"; exit 1; }

DRY_RUN=0
ASSUME_YES=0
WARNINGS=()
declare -A DRY_SEEN=()

# ----------------------------------------------------------------- paths ----
minti3_init_paths() {
  [ -n "${HOME:-}" ] || die "HOME is not set."
  case $HOME in
    /) die "HOME is '/', refusing to continue." ;;
    /*) ;;
    *) die "HOME must be an absolute path." ;;
  esac
  case $HOME in *$'\t'* | *$'\n'*) die "HOME contains a tab or newline; unsupported." ;; esac
  [ -d "$HOME" ] || die "HOME ($HOME) is not a directory."
  STATE_DIR="$HOME/.local/share/minti3"
  MANIFEST="$STATE_DIR/manifest.tsv"
  BACKUPS_ROOT="$STATE_DIR/backups"
  BACKUP_DIR=''
  RUN_ID=$(date +%Y%m%d-%H%M%S)
  SYSROOT=${MINTI3_SYSROOT:-}
  DMI_DIR=${MINTI3_DMI_DIR:-/sys/class/dmi/id}
  POWER_DIR=${MINTI3_POWER_DIR:-/sys/class/power_supply}
  DL_DIR=''
}

minti3_hostname() {
  if [ -n "${MINTI3_HOSTNAME:-}" ]; then printf '%s' "$MINTI3_HOSTNAME"
  elif command -v hostname >/dev/null 2>&1; then hostname
  else cat /etc/hostname
  fi
}

# A user path we may touch: absolute, strictly below $HOME, no "..", no tab/newline.
path_ok() {
  local p=$1
  case $p in "$HOME"/*) ;; *) return 1 ;; esac
  case $p in *$'\t'* | *$'\n'* | */../* | */.. | */./*) return 1 ;; esac
  return 0
}

sha256_of() { sha256sum -- "$1" | cut -d' ' -f1; }

# -------------------------------------------------------------- run lock ----
# One installer/uninstaller at a time (fd 9 stays open for the life of the script).
minti3_lock() {
  mkdir -p -- "$STATE_DIR"
  exec 9>"$STATE_DIR/run.lock"
  flock -n 9 || die "Another minti3 run is in progress (lock: $STATE_DIR/run.lock)."
}

# ------------------------------------------------------------ run helpers ----
# run CMD...      : execute, or print it in dry-run
# as_root CMD...  : same, through sudo
run() {
  if [ "$DRY_RUN" = 1 ]; then note "would run: $*"; return 0; fi
  "$@"
}
as_root() {
  if [ "$DRY_RUN" = 1 ]; then note "would run (sudo): $*"; return 0; fi
  sudo "$@"
}

# ------------------------------------------------------- profile detection ----
# Hardware only (battery or DMI chassis type), never the hostname.
detect_profile() {
  local b chassis
  for b in "$POWER_DIR"/BAT*; do
    [ -e "$b" ] && { printf 'laptop'; return 0; }
  done
  chassis=$(cat "$DMI_DIR/chassis_type" 2>/dev/null || echo 0)
  case $chassis in
    8 | 9 | 10 | 11 | 14 | 31 | 32) printf 'laptop' ;;
    *) printf 'desktop' ;;
  esac
}

# ------------------------------------------------------------ preflight -----
preflight_os() {
  local f=${MINTI3_OS_RELEASE:-/etc/os-release} id='' ver='' codename='' line
  [ -r "$f" ] || die "Cannot read $f; is this Linux Mint?"
  while IFS= read -r line; do
    case $line in
      ID=*) id=${line#ID=}; id=${id//\"/} ;;
      VERSION_ID=*) ver=${line#VERSION_ID=}; ver=${ver//\"/} ;;
      UBUNTU_CODENAME=*) codename=${line#UBUNTU_CODENAME=}; codename=${codename//\"/} ;;
    esac
  done <"$f"
  case $id in
    linuxmint)
      case $ver in
        22 | 22.*) ok "Linux Mint $ver (base: ${codename:-noble})" ;;
        *) die "minti3 v2 targets Linux Mint 22.x (found $ver)." ;;
      esac ;;
    ubuntu)
      [ "$ver" = 24.04 ] || die "minti3 v2 targets Linux Mint 22.x / Ubuntu 24.04 (found Ubuntu $ver)."
      warn "Ubuntu 24.04 detected; minti3 is tested on Linux Mint 22.x." ;;
    *) die "minti3 v2 targets Linux Mint 22.x (found ID=$id)." ;;
  esac
  UBUNTU_CODENAME=${codename:-noble}
}

preflight_not_root() {
  [ "$(id -u)" -ne 0 ] || die "Do not run this as root or with sudo. Run it as your normal user; it asks for sudo when needed."
  ok "running as normal user $(id -un)"
}

preflight_sudo() {
  command -v sudo >/dev/null 2>&1 || die "sudo is not installed."
  if [ "$DRY_RUN" = 1 ]; then ok "sudo present (dry-run: not asking for your password)"; return 0; fi
  info "sudo is needed. You may be asked for your password."
  sudo -v || die "sudo failed; your account needs sudo rights."
  ok "sudo works"
}

preflight_tools() {
  local t missing=()
  for t in apt-get dpkg-query sha256sum cp mv mktemp df awk flock sed grep; do
    command -v "$t" >/dev/null 2>&1 || missing+=("$t")
  done
  [ "${#missing[@]}" -eq 0 ] || die "Missing basic tools: ${missing[*]}"
  ok "basic tools present"
}

preflight_disk() {
  local need=${MINTI3_MIN_FREE_MB:-4000} free
  free=$(df -Pm / | awk 'NR==2{print $4}')
  [ -n "$free" ] || die "Could not read free disk space."
  [ "$free" -ge "$need" ] || die "Not enough free disk space on /: ${free} MB free, ${need} MB needed."
  ok "disk space: ${free} MB free on /"
}

preflight_network() {
  local u
  for u in https://github.com https://packages.microsoft.com; do
    if curl -sS -o /dev/null -I --max-time 10 "$u/" 2>/dev/null; then ok "network: reached $u"; return 0; fi
  done
  die "No network (could not reach github.com). Connect, or use --skip-packages / --only-files."
}

# ------------------------------------------------------------- manifest -----
# Append-only journal, tab separated, one record per line, written BEFORE the action:
#   RUN               <runid> <version> <profile>
#   DIR_CREATED       <path>
#   FILE_CREATED      <path> <sha256 written>
#   FILE_REPLACED     <path> <backup> <sha256 written>
#   SYS_FILE_CREATED  <path> <sha256 written>
#   SYS_FILE_REPLACED <path> <backup> <sha256 written>
#   SYS_FILE_REMOVED  <path> <backup>
#   LINE_ADDED        <file> <line>
#   PKG_INSTALLED     <name>   (newly installed by minti3)
#   PKG_PRESENT       <name>   (already there: never removed)
#   GROUP_ADDED       <group> <user>
#   USER_UNIT_ENABLED <unit>
manifest_add() {
  [ "$DRY_RUN" = 1 ] && return 0
  mkdir -p -- "$STATE_DIR"
  local IFS=$'\t'
  printf '%s\n' "$*" >>"$MANIFEST"
}

manifest_has() { # manifest_has TYPE VALUE
  [ -r "$MANIFEST" ] && awk -F'\t' -v t="$1" -v v="$2" '$1==t && $2==v {f=1} END{exit !f}' "$MANIFEST"
}

backup_dir_init() {
  [ -n "$BACKUP_DIR" ] && return 0
  local base="$BACKUPS_ROOT/$RUN_ID" n=0
  BACKUP_DIR=$base
  while [ -e "$BACKUP_DIR" ]; do n=$((n + 1)); BACKUP_DIR="$base-$n"; done
  mkdir -p -- "$BACKUP_DIR"
}

ensure_dir() {
  local d=$1
  [ -d "$d" ] && return 0
  path_ok "$d/x" || die "Refusing to create directory outside \$HOME: $d"
  { [ -e "$d" ] || [ -L "$d" ]; } && die "$d exists but is not a directory."
  ensure_dir "$(dirname "$d")"
  if [ "$DRY_RUN" = 1 ]; then
    if [ -z "${DRY_SEEN[$d]:-}" ]; then DRY_SEEN[$d]=1; note "would create directory $d"; fi
    return 0
  fi
  manifest_add DIR_CREATED "$d"
  mkdir -- "$d"
}

# install_file SRC DST MODE POLICY   (user files under $HOME)
#   managed : replace (after a dated backup) when content differs
#   seed    : create only if the path does not exist; never overwrite
install_file() {
  local src=$1 dst=$2 mode=$3 policy=${4:-managed}
  path_ok "$dst" || die "Refusing to write outside \$HOME: $dst"
  [ -f "$src" ] || die "Pack file missing: $src"
  if [ -d "$dst" ] && [ ! -L "$dst" ]; then die "$dst is a directory; move it away and retry."; fi
  local newsha; newsha=$(sha256_of "$src")
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    if [ "$policy" = seed ]; then note "kept (seed, yours): $dst"; return 0; fi
    if [ -f "$dst" ] && [ "$(sha256_of "$dst")" = "$newsha" ]; then
      if [ "$DRY_RUN" != 1 ] && [ "$(stat -L -c %a "$dst")" != "$mode" ]; then chmod "$mode" -- "$dst"; fi
      note "unchanged: $dst"; return 0
    fi
    if [ "$DRY_RUN" = 1 ]; then note "would back up and replace: $dst"; return 0; fi
    backup_dir_init
    local rel=${dst#"$HOME"/} bpath
    bpath="$BACKUP_DIR/home/$rel"
    mkdir -p -- "$(dirname "$bpath")"
    cp -a -P -- "$dst" "$bpath"
    manifest_add FILE_REPLACED "$dst" "$bpath" "$newsha"
    note "backed up $dst -> $bpath"
    # Write THROUGH a symlink (e.g. a dotfiles link) is never done: replace the link itself.
  else
    if [ "$DRY_RUN" = 1 ]; then ensure_dir "$(dirname "$dst")"; note "would create: $dst"; return 0; fi
    ensure_dir "$(dirname "$dst")"
    manifest_add FILE_CREATED "$dst" "$newsha"
  fi
  local tmp
  tmp=$(mktemp "$dst.minti3-tmp.XXXXXX") || die "Cannot write next to $dst"
  if ! { cp -- "$src" "$tmp" && chmod "$mode" -- "$tmp" && mv -fT -- "$tmp" "$dst"; }; then
    rm -f -- "$tmp"; die "Failed to write $dst"
  fi
  note "wrote: $dst"
}

# sys_install_file SRC DST MODE    (system files; DST is an absolute path like /etc/x)
# Always "managed": a differing existing file is backed up into the state dir first.
sys_install_file() {
  local src=$1 dst=$2 mode=$3 real
  case $dst in /*) ;; *) die "sys_install_file needs an absolute path: $dst" ;; esac
  [ -f "$src" ] || die "Pack file missing: $src"
  real="$SYSROOT$dst"
  local newsha; newsha=$(sha256_of "$src")
  if [ -e "$real" ]; then
    if [ "$(sudo_sha "$real")" = "$newsha" ]; then note "unchanged: $dst"; return 0; fi
    if [ "$DRY_RUN" = 1 ]; then note "would back up and replace (sudo): $dst"; return 0; fi
    backup_dir_init
    local bpath="$BACKUP_DIR/system$dst"
    mkdir -p -- "$(dirname "$bpath")"
    # shellcheck disable=SC2024  # read as root, write the backup as the user (intended)
    sudo cat -- "$real" >"$bpath"
    manifest_add SYS_FILE_REPLACED "$dst" "$bpath" "$newsha"
    note "backed up $dst -> $bpath"
  else
    if [ "$DRY_RUN" = 1 ]; then note "would create (sudo): $dst"; return 0; fi
    manifest_add SYS_FILE_CREATED "$dst" "$newsha"
  fi
  sudo install -D -m "$mode" -o root -g root -- "$src" "$real" 2>/dev/null ||
    sudo install -D -m "$mode" -- "$src" "$real" || die "Failed to install $dst"
  note "wrote (sudo): $dst"
}

# sys_write_content DST MODE   (content on stdin)
sys_write_content() {
  local dst=$1 mode=$2 tmp
  tmp=$(mktemp) || die "mktemp failed"
  cat >"$tmp"
  sys_install_file "$tmp" "$dst" "$mode"
  rm -f -- "$tmp"
}

sudo_sha() { # sha256 of a possibly root-only file
  if [ -r "$1" ]; then sha256_of "$1"; else sudo sha256sum -- "$1" 2>/dev/null | cut -d' ' -f1; fi
}

# sys_cat PATH  – print a SYSROOT-aware system file (PATH is absolute, e.g. /etc/default/grub)
sys_cat() {
  local real="$SYSROOT$1"
  if [ -r "$real" ]; then cat -- "$real"
  elif [ -e "$real" ]; then sudo cat -- "$real"
  else return 1
  fi
}

# sys_mode PATH – octal mode of a system file, default 644
sys_mode() {
  local real="$SYSROOT$1"
  stat -c %a -- "$real" 2>/dev/null || echo 644
}

# sys_set_kv FILE KEY VALUE [MODE]
# Idempotent KEY=VALUE edit of a sysconfig-style file. VALUE is written as-is
# (include quotes when the file uses them). Commented-out KEY= lines are replaced.
sys_set_kv() {
  local dst=$1 key=$2 value=$3 mode=${4:-} real line cur new
  case $dst in /*) ;; *) die "sys_set_kv needs an absolute path: $dst" ;; esac
  real="$SYSROOT$dst"
  line="$key=$value"
  if [ ! -e "$real" ]; then warn "$dst missing; skipped $key"; return 0; fi
  [ -n "$mode" ] || mode=$(sys_mode "$dst")
  cur=$(sys_cat "$dst") || { warn "cannot read $dst; skipped $key"; return 0; }
  if grep -qxF -- "$line" <<<"$cur"; then note "unchanged: $dst ($key)"; return 0; fi
  new=$(awk -v k="$key" -v line="$line" '
    BEGIN { done=0 }
    $0 ~ "^[[:space:]]*#?[[:space:]]*" k "=" {
      if (!done) { print line; done=1 }
      next
    }
    { print }
    END { if (!done) print line }
  ' <<<"$cur")
  printf '%s\n' "$new" | sys_write_content "$dst" "$mode"
}

# sys_ensure_quoted_token FILE KEY TOKEN [MODE]
# Ensure TOKEN appears in KEY="..." (or KEY=...) without duplicating it.
sys_ensure_quoted_token() {
  local dst=$1 key=$2 token=$3 mode=${4:-} real cur line val new_line new
  case $dst in /*) ;; *) die "sys_ensure_quoted_token needs an absolute path: $dst" ;; esac
  real="$SYSROOT$dst"
  if [ ! -e "$real" ]; then warn "$dst missing; skipped $key token $token"; return 0; fi
  [ -n "$mode" ] || mode=$(sys_mode "$dst")
  cur=$(sys_cat "$dst") || { warn "cannot read $dst; skipped $key"; return 0; }
  line=$(grep -E "^[[:space:]]*${key}=" <<<"$cur" | tail -n1 || true)
  if [ -z "$line" ]; then
    new_line="$key=\"$token\""
    printf '%s\n%s\n' "$cur" "$new_line" | sys_write_content "$dst" "$mode"
    return 0
  fi
  val=${line#*=}
  case $val in
    \"*\") val=${val#\"}; val=${val%\"} ;;
    \'*\') val=${val#\'}; val=${val%\'} ;;
  esac
  case " $val " in
    *" $token "*) note "unchanged: $dst ($key already has $token)"; return 0 ;;
  esac
  if [ -n "$val" ]; then new_line="$key=\"$val $token\""
  else new_line="$key=\"$token\""
  fi
  new=$(awk -v k="$key" -v line="$new_line" '
    BEGIN { done=0 }
    $0 ~ "^[[:space:]]*" k "=" {
      if (!done) { print line; done=1 }
      next
    }
    { print }
    END { if (!done) print line }
  ' <<<"$cur")
  printf '%s\n' "$new" | sys_write_content "$dst" "$mode"
}

# sys_remove_file PATH – backup then remove a leftover system file (e.g. a stale drop-in)
sys_remove_file() {
  local dst=$1 real bpath
  case $dst in /*) ;; *) die "sys_remove_file needs an absolute path: $dst" ;; esac
  real="$SYSROOT$dst"
  [ -e "$real" ] || [ -L "$real" ] || return 0
  if [ "$DRY_RUN" = 1 ]; then note "would remove (sudo): $dst"; return 0; fi
  backup_dir_init
  bpath="$BACKUP_DIR/system$dst"
  mkdir -p -- "$(dirname "$bpath")"
  # shellcheck disable=SC2024
  sudo cat -- "$real" >"$bpath"
  manifest_add SYS_FILE_REMOVED "$dst" "$bpath"
  sudo rm -f -- "$real" || die "Failed to remove $dst"
  note "removed (sudo): $dst (backup: $bpath)"
}

# add_line_once FILE LINE  – append LINE to a regular user file if missing.
# Never edits through a symlink (your synced dotfiles stay untouched).
add_line_once() {
  local f=$1 line=$2
  path_ok "$f" || die "Refusing to edit outside \$HOME: $f"
  if [ -L "$f" ]; then note "skipped (symlink, managed by your dotfiles): $f"; return 0; fi
  if [ -f "$f" ] && grep -qxF -- "$line" "$f"; then note "line already present: $f"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then note "would add a line to $f: $line"; return 0; fi
  if [ ! -e "$f" ]; then ensure_dir "$(dirname "$f")"; manifest_add FILE_CREATED "$f" "-"; fi
  manifest_add LINE_ADDED "$f" "$line"
  printf '%s\n' "$line" >>"$f"
  note "added line to $f"
}

# ----------------------------------------------------------------- apt ------
pkg_installed() {
  local s
  s=$(dpkg-query -W -f='${db:Status-Abbrev}' -- "$1" 2>/dev/null) || return 1
  case $s in ii*) return 0 ;; *) return 1 ;; esac
}

APT_UPDATED=0
apt_update() {
  if [ "$DRY_RUN" = 1 ]; then note "would run (sudo): apt-get update"; return 0; fi
  info "apt-get update"
  sudo DEBIAN_FRONTEND=noninteractive apt-get update -q || die "apt-get update failed."
  APT_UPDATED=1
}
apt_update_once() { [ "$APT_UPDATED" = 1 ] || apt_update; }

# apt_simulate PKG... : fills SIM_NEW[] and SIM_REMV[]; returns apt's status (no root needed)
apt_simulate() {
  SIM_NEW=(); SIM_REMV=(); SIM_OUT=''
  local rc=0 line rest
  SIM_OUT=$(LC_ALL=C apt-get -s install "${APT_EXTRA[@]}" -- "$@" 2>&1) || rc=$?
  while IFS= read -r line; do
    case $line in
      "Inst "*) rest=${line#Inst }; case $rest in *" ["*"]"*) ;; *) SIM_NEW+=("${rest%% *}") ;; esac ;;
      "Remv "*) rest=${line#Remv }; SIM_REMV+=("${rest%% *}") ;;
    esac
  done <<<"$SIM_OUT"
  return "$rc"
}

# apt_install [--recommends] PKG...
# Simulates first and REFUSES if apt would remove anything (removal guard).
apt_install() {
  APT_EXTRA=(--no-install-recommends)
  if [ "${1:-}" = --recommends ]; then APT_EXTRA=(); shift; fi
  local p want=()
  for p in "$@"; do
    if pkg_installed "$p"; then
      manifest_has PKG_INSTALLED "$p" || manifest_has PKG_PRESENT "$p" || manifest_add PKG_PRESENT "$p"
    else
      want+=("$p")
    fi
  done
  if [ "${#want[@]}" -eq 0 ]; then note "already installed: $*"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then note "would install (apt): ${want[*]}"; return 0; fi
  apt_update_once
  if ! apt_simulate "${want[@]}"; then
    err "apt cannot install: ${want[*]}"; printf '%s\n' "$SIM_OUT" | tail -n 15 >&2
    die "Fix the apt problem above and re-run (nothing was installed in this step)."
  fi
  if [ "${#SIM_REMV[@]}" -gt 0 ]; then
    die "Refusing: installing ${want[*]} would REMOVE: ${SIM_REMV[*]}. Nothing was changed."
  fi
  for p in "${want[@]}"; do manifest_add PKG_INSTALLED "$p"; done
  info "apt-get install ${want[*]}"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${APT_EXTRA[@]}" -- "${want[@]}" ||
    die "apt-get install failed for: ${want[*]}"
}

# apt_install_deb FILE  – local .deb through apt (resolves deps), same removal guard
apt_install_deb() {
  local deb=$1 name
  name=$(dpkg-deb -f "$deb" Package 2>/dev/null) || die "Not a valid .deb: $deb"
  if [ "$DRY_RUN" = 1 ]; then note "would install local deb: $deb"; return 0; fi
  APT_EXTRA=(--no-install-recommends)
  apt_simulate "$deb" || { printf '%s\n' "$SIM_OUT" | tail -n 15 >&2; die "apt cannot install $deb"; }
  [ "${#SIM_REMV[@]}" -eq 0 ] || die "Refusing: installing $deb would REMOVE: ${SIM_REMV[*]}."
  if pkg_installed "$name"; then manifest_add PKG_PRESENT "$name"; else manifest_add PKG_INSTALLED "$name"; fi
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends -- "$deb" ||
    die "Failed to install $deb"
}

# ------------------------------------------------------------- downloads ----
dl_dir() {
  if [ -z "$DL_DIR" ]; then DL_DIR=$(mktemp -d "${TMPDIR:-/tmp}/minti3-dl.XXXXXX"); fi
  printf '%s' "$DL_DIR"
}
fetch() { # fetch URL OUTFILE
  curl -fsSL --retry 3 --connect-timeout 15 -o "$2" -- "$1" || die "Download failed: $1"
}
# github_latest_tag OWNER/REPO  – via the /releases/latest redirect (no API rate limit)
github_latest_tag() {
  local loc
  loc=$(curl -sSL -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest" 2>/dev/null) || loc=''
  case $loc in */releases/tag/*) printf '%s' "${loc##*/releases/tag/}" ;; *) return 1 ;; esac
}

# apt repo helpers --------------------------------------------------------
# add_apt_key URL KEYRING_PATH [armor|dearmor]
add_apt_key() {
  local url=$1 dst=$2 mode=${3:-dearmor} tmp
  if [ -e "$SYSROOT$dst" ]; then note "key present: $dst"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then note "would fetch key $url -> $dst"; return 0; fi
  tmp=$(dl_dir)/key.$$; fetch "$url" "$tmp.raw"
  if [ "$mode" = dearmor ] && grep -q 'BEGIN PGP' "$tmp.raw"; then
    gpg --dearmor <"$tmp.raw" >"$tmp" || die "gpg --dearmor failed for $url"
  else
    cp -- "$tmp.raw" "$tmp"
  fi
  sys_install_file "$tmp" "$dst" 644
  APT_UPDATED=0
}
# add_apt_source FILE   (deb822/one-line content on stdin); skipped if FILE exists
add_apt_source() {
  local dst=$1
  if [ -e "$SYSROOT$dst" ]; then note "apt source present: $dst"; cat >/dev/null; return 0; fi
  sys_write_content "$dst" 644
  APT_UPDATED=0
}

# --------------------------------------------------------------- file map ---
# src (relative to files/) | destination | mode | policy
minti3_file_map() {
  local profile=$1 host
  host=$(minti3_hostname)
  cat <<EOM
shared/config/i3/config|$HOME/.config/i3/config|644|managed
shared/config/polybar/launch.sh|$HOME/.config/polybar/launch.sh|755|managed
shared/config/polybar/desktop-config.ini|$HOME/.config/polybar/desktop-config.ini|644|managed
shared/config/polybar/laptop-config.ini|$HOME/.config/polybar/laptop-config.ini|644|managed
shared/config/polybar/scripts/apt-updates.sh|$HOME/.config/polybar/scripts/apt-updates.sh|755|managed
shared/config/polybar/scripts/connected-audio.sh|$HOME/.config/polybar/scripts/connected-audio.sh|755|managed
shared/config/polybar/scripts/wifi-ssid-monitor.sh|$HOME/.config/polybar/scripts/wifi-ssid-monitor.sh|755|managed
shared/config/rofi/config.rasi|$HOME/.config/rofi/config.rasi|644|managed
shared/config/rofi/themes/dracula.rasi|$HOME/.config/rofi/themes/dracula.rasi|644|managed
shared/config/dunst/dunstrc|$HOME/.config/dunst/dunstrc|644|managed
shared/config/alacritty/alacritty.toml|$HOME/.config/alacritty/alacritty.toml|644|managed
shared/config/minti3/editor.sh|$HOME/.config/minti3/editor.sh|644|managed
shared/bin-personal/vol-control|$HOME/.bin-personal/vol-control|755|managed
shared/bin-personal/displaysetup.sh|$HOME/.bin-personal/displaysetup.sh|755|managed
shared/bin-personal/lockscreen.sh|$HOME/.bin-personal/lockscreen.sh|755|managed
shared/bin-personal/freshwrapper.sh|$HOME/.bin-personal/freshwrapper.sh|755|managed
shared/bin-personal/autotiling.py|$HOME/.bin-personal/autotiling.py|755|managed
shared/bin-personal/qbittorrentwatcher.sh|$HOME/.bin-personal/qbittorrentwatcher.sh|755|managed
shared/bin-personal/qbittorrentautostop.sh|$HOME/.bin-personal/qbittorrentautostop.sh|755|managed
EOM
  case $profile in
    desktop)
      cat <<EOM
desktop/i3/host.conf|$HOME/.config/i3/host-$host.conf|644|seed
desktop/bin-personal/receiver-reset.sh|$HOME/.bin-personal/receiver-reset.sh|755|managed
desktop/bin-personal/bt-auto-sbc-dbus.sh|$HOME/.bin-personal/bt-auto-sbc-dbus.sh|755|managed
desktop/bin-personal/setcodecsbc.sh|$HOME/.bin-personal/setcodecsbc.sh|755|managed
desktop/systemd-user/bt-auto-sbc.service|$HOME/.config/systemd/user/bt-auto-sbc.service|644|managed
EOM
      ;;
    laptop)
      cat <<EOM
laptop/i3/host.conf|$HOME/.config/i3/host-$host.conf|644|seed
laptop/home/xprofile|$HOME/.xprofile|644|seed
laptop/bin-personal/disablewifipowermgmt.sh|$HOME/.bin-personal/disablewifipowermgmt.sh|755|managed
EOM
      ;;
  esac
}

# Packages minti3 deliberately does NOT install any more (doctor reports leftovers).
MINTI3_DROPPED_PKGS=(mpv xfce4-terminal xfce4-panel xfce4-power-manager xfce4-settings pasystray pinta realvnc-vnc-viewer realvnc-vnc-server docker-ce docker.io)
